// Bounded storage for the active torrent.
// The disk thread coalesces incoming 16 KiB blocks. It writes only dirty
// spans on eviction. Reads, seeks and teardown never flush a hot page.
#include "storage.hpp"

#include <boost/asio/post.hpp>
#include <boost/asio/thread_pool.hpp>
#include <libtorrent/hasher.hpp>
#include <libtorrent/disk_observer.hpp>
#include <libtorrent/file_storage.hpp>
#include <libtorrent/peer_request.hpp>
#include <libtorrent/storage_defs.hpp>
#include <algorithm>
#include <cstring>
#include <filesystem>
#include <stdexcept>
#ifdef _WIN32
#include <io.h>
#include <windows.h>
#include <winioctl.h>
#else
#include <unistd.h>
#endif

namespace mg {
Cache::Cache(std::string dir, int memory, std::int64_t disk)
    : directory_(std::move(dir)), memory_(memory), disk_(disk) {}
Cache::~Cache() {
  if (file_) std::fclose(file_);
}

int Cache::replay_limit() const {
  constexpr int MiB = 1024 * 1024;
  return constrained() ? 0 : std::min(64 * MiB, memory_ / 2);
}

bool Cache::take_piece(Pages& pages, std::int64_t offset, int length) {
  if (offset % page != 0 || length <= 0) return false;
  auto const start = offset / page;
  auto const end = (offset + length + page - 1) / page;
  if ((pages.size() + end - start) * page > std::size_t(replay_limit())) return false;
  for (auto i = start; i < end; ++i) {
    auto const it = pages_.find(i);
    if (it == pages_.end() || it->second.data.empty()) return false;
  }
  for (auto i = start; i < end; ++i) {
    auto& p = pages_.at(i);
    pages.emplace(i, std::move(p.data));
    order_.erase(p.position);
    resident -= page;
  }
  return true;
}

void Cache::restore(Pages pages) {
  for (auto& [index, bytes] : pages) {
    auto& p = pages_[index];
    p.data = std::move(bytes);
    order_.push_front(index);
    p.position = order_.begin();
    // The previous session's temporary file has already been deleted.
    p.dirty = 0xffff;
    resident += page;
  }
}

void Cache::check(bool ok) {
  if (!ok) {
    failed = true;
    throw std::runtime_error("torrent cache IO");
  }
}

void Cache::seek(std::FILE* file, std::int64_t offset) {
  check(file != nullptr);
#ifdef _WIN32
  check(_fseeki64(file, offset, SEEK_SET) == 0);
#else
  check(fseeko64(file, offset, SEEK_SET) == 0);
#endif
}

void Cache::flush(std::int64_t key, Page& p) {
  if (p.dirty) {
    if (p.backing == -1 && !movies_.empty()) {
      auto const offset = key * page;
      auto it = movies_.upper_bound(offset);
      if (it != movies_.begin()) {
        auto& movie = (--it)->second;
        if (movie.active && !movie.sealed && offset + page <= movie.end) {
          p.movie = &movie;
          p.backing = offset - it->first;
        }
      }
    }
    if (!p.movie && !file_) {
      auto const path = std::filesystem::u8path(directory_) / "pieces.tmp";
#ifdef _WIN32
      file_ = _wfopen(path.c_str(), L"w+bTD");
#else
      file_ = std::fopen(path.c_str(), "w+b");
      if (file_) ::unlink(path.c_str());
#endif
      check(file_ != nullptr);
    }
    if (p.backing == -1) {
      check(disk_ < 0 || end_ + page <= disk_);
      p.backing = end_;
      end_ += page;
    }
    for (int start = 0; start < 16;) {
      if (!(p.dirty & (1u << start))) {
        ++start;
        continue;
      }
      int stop = start + 1;
      while (stop < 16 && (p.dirty & (1u << stop))) ++stop;
      auto* output = p.movie ? p.movie->file : file_;
      seek(output, p.backing + start * block);
      auto count = std::size_t((stop - start) * block);
      check(std::fwrite(p.data.data() + start * block, 1, count, output) == count);
      written += count;
      p.saved = std::max(p.saved, stop * block);
      start = stop;
    }
    p.dirty = 0;
  }
}

void Cache::evict() {
  auto& p = pages_.at(order_.back());
  flush(order_.back(), p);
  std::vector<char>().swap(p.data);
  resident -= page;
  order_.pop_back();
}

void Cache::pressure() {
  std::lock_guard<std::mutex> lock(mutex_);
  memory_ = std::min(memory_, 8 * 1024 * 1024);
  // Called by the worker's regular poll while under pressure. Shrink in
  // batches, so a large hot cache never turns into one giant synchronous IO.
  for (int i = 0; i < 16 && resident > memory_; ++i) evict();
}

void Cache::write(std::int64_t offset, char const* input, int count) {
  std::lock_guard<std::mutex> lock(mutex_);
  while (count > 0) {
    auto const key = offset / page;
    auto& p = pages_[key];
    if (p.data.empty()) {
      if (resident + page > memory_) evict();
      if (resident > memory_) evict();
      p.data.resize(page);
      if (p.saved) {
        auto* input_file = p.movie ? p.movie->file : file_;
        seek(input_file, p.backing);
        check(std::fread(p.data.data(), 1, p.saved, input_file) == std::size_t(p.saved));
      }
      resident += page;
    } else {
      order_.erase(p.position);
    }
    order_.push_front(key);
    p.position = order_.begin();
    int const start = int(offset % page);
    int const n = std::min(count, page - start);
    if (start + n > p.saved || std::memcmp(p.data.data() + start, input, n) != 0) {
      if (p.movie && p.movie->sealed) {
        // Published files are immutable even if a later recheck invalidates a piece.
        p.movie = nullptr;
        p.backing = -1;
        p.saved = 0;
        p.dirty = 0xffff;
      }
      std::memcpy(p.data.data() + start, input, n);
      for (int i = start / block; i <= (start + n - 1) / block; ++i) p.dirty |= 1u << i;
    }
    input += n;
    offset += n;
    count -= n;
  }
}

void Cache::read(std::int64_t offset, char* output, int count) {
  std::lock_guard<std::mutex> lock(mutex_);
  read_locked(offset, output, count);
}

void Cache::read_locked(std::int64_t offset, char* output, int count) {
  while (count > 0) {
    auto const it = pages_.find(offset / page);
    int const start = int(offset % page);
    int const n = std::min(count, page - start);
    // libtorrent checks the hash over zero padding. HTTP access additionally
    // requires have_piece(), so an incomplete piece is never exposed.
    if (it == pages_.end()) {
      std::memset(output, 0, n);
    } else {
      auto& p = it->second;
      if (!p.data.empty()) {
        order_.splice(order_.begin(), order_, p.position);
        std::memcpy(output, p.data.data() + start, n);
      } else {
        int const saved = std::clamp(p.saved - start, 0, n);
        if (saved) {
          auto* input = p.movie ? p.movie->file : file_;
          seek(input, p.backing + start);
          check(std::fread(output, 1, saved, input) == std::size_t(saved));
        }
        std::memset(output + saved, 0, n - saved);
      }
    }
    output += n;
    offset += n;
    count -= n;
  }
}

bool Cache::begin_save(std::int64_t offset, std::int64_t size, std::string const& path) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto it = movies_.find(offset);
  if (it == movies_.end()) {
    // The support directory may live on a different volume from the cache.
    std::error_code error;
    auto const space = std::filesystem::space(std::filesystem::u8path(path).parent_path(), error);
    if (!error && space.available < std::uintmax_t(size) + 128 * 1024 * 1024) return false;
    std::int64_t needed = size;
    for (auto const& [base, other] : movies_) needed += other.end - base;
    if (disk_ >= 0 && needed > disk_) return false;
    auto& movie = movies_[offset];
    movie.path = path;
    movie.end = offset + size;
#ifdef _WIN32
    movie.file = _wfopen(std::filesystem::u8path(path).c_str(), L"w+b");
    if (movie.file) {
      // An early tail probe can evict a page many GiB beyond the prefix.
      // On NTFS, leave this gap unallocated until its real pieces arrive.
      auto const handle = reinterpret_cast<HANDLE>(_get_osfhandle(_fileno(movie.file)));
      DWORD returned = 0;
      DeviceIoControl(handle, FSCTL_SET_SPARSE, nullptr, 0, nullptr, 0, &returned, nullptr);
    }
#else
    movie.file = std::fopen(path.c_str(), "w+b");
#endif
    if (!movie.file) {
      movies_.erase(offset);
      return false;
    }
  }
  auto& movie = movies_.at(offset);
#ifndef _WIN32
  // If the user removed a published download while still playing, rebuild it
  // from the original open file. No network transfer is needed for a retry.
  if (movie.sealed && !movie.replacement && !std::filesystem::exists(movie.path)) {
    movie.replacement = std::fopen(movie.path.c_str(), "w+b");
    if (!movie.replacement) return false;
  }
#endif
  movie.cursor = offset;
  movie.active = true;
  return true;
}

void Cache::cancel_save(std::int64_t offset) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto it = movies_.find(offset);
  if (it != movies_.end()) it->second.active = false;
}

// Only called after libtorrent has verified every overlapping piece. Bound
// work per turn so finalizing a large RAM window cannot starve Range reads.
bool Cache::finish_save(std::int64_t offset) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto& movie = movies_.at(offset);
  if (movie.sealed && !movie.replacement) return true;
  auto* output = movie.replacement ? movie.replacement : movie.file;
  std::vector<char> scratch;
  int budget = 8;
  for (int scanned = 0; movie.cursor < movie.end && budget > 0 && scanned < 512; ++scanned) {
    auto const key = movie.cursor / page;
    auto& p = pages_.at(key);
    int const n = int(std::min(movie.end, (key + 1) * page) - movie.cursor);
    if (p.movie == &movie && !movie.replacement) {
      if (p.dirty) {
        flush(key, p);
        --budget;
      }
      check(p.saved == page);
    } else {
      // A page that predates the download or crosses a file boundary.
      scratch.resize(n);
      read_locked(movie.cursor, scratch.data(), n);
      seek(output, movie.cursor - offset);
      check(std::fwrite(scratch.data(), 1, n, output) == std::size_t(n));
      written += n;
      if (n == page) {
        p.movie = &movie;
        p.backing = movie.cursor - offset;
        p.saved = page;
        p.dirty = 0;
      }
      --budget;
    }
    movie.cursor += n;
  }
  if (movie.cursor < movie.end) return false;
  check(std::fflush(output) == 0);
  if (movie.replacement) {
    std::fclose(movie.file);
    movie.file = movie.replacement;
    movie.replacement = nullptr;
  }
  movie.sealed = true;
  movie.active = false;
  return true;
}

bool Cache::link_save(std::int64_t offset, std::string const& destination) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto& movie = movies_.at(offset);
  if (!movie.sealed) throw std::logic_error("unverified movie");
  auto const src = std::filesystem::u8path(movie.path);
  auto const dst = std::filesystem::u8path(destination);
  std::error_code error;
#ifdef _WIN32
  // An open writer prevents link creation on Windows. Keep the player on
  // the original path so the app can atomically rename its staging directory.
  std::fclose(movie.file);
  std::filesystem::create_hard_link(src, dst, error);
  movie.file = _wfopen(src.c_str(), L"rb");
  check(movie.file != nullptr);
#else
  // Android disallows hard links in app data. POSIX rename keeps the open
  // playback descriptor valid even as the host publishes the whole folder.
  std::filesystem::rename(src, dst, error);
#endif
  return !error;
}

namespace {
using Error = lt::storage_error;
using Index = lt::storage_index_t;
using Piece = lt::piece_index_t;
using Priorities = lt::aux::vector<lt::download_priority_t, lt::file_index_t>;
using boost::asio::post;

Error failure() {
  return Error(make_error_code(boost::system::errc::io_error));
}

// One torrent per session. All block writes and hash jobs execute in order
// on the same worker. Deliver their completions on libtorrent's io_context.
class Storage final : public lt::disk_interface, public lt::buffer_allocator_interface {
 public:
  Storage(lt::io_context& io, std::shared_ptr<Cache> cache) : io_(io), cache_(std::move(cache)) {}
  lt::storage_holder new_torrent(lt::storage_params const& p, std::shared_ptr<void> const&) override {
    files_ = &p.files;
    return lt::storage_holder(Index(0), *this);
  }
  void remove_torrent(Index) override {}
  void abort(bool wait) override { if (wait) jobs_.join(); }
  void settings_updated() override {}
  void submit_jobs() override {}
  void update_stats_counters(lt::counters&) const override {}
  std::vector<lt::open_file_state> get_status(Index) const override { return {}; }

  void async_read(Index, lt::peer_request const& r,
                  std::function<void(lt::disk_buffer_holder, Error const&)> done, lt::disk_job_flags_t) override {
    auto const offset = base(r.piece) + r.start;
    post(jobs_, [=] {
      std::unique_ptr<char[]> bytes;
      Error error;
      try {
        bytes.reset(new char[r.length]);
        cache_->read(offset, bytes.get(), r.length);
      } catch (...) { error = failure(); }
      lt::disk_buffer_holder result(*this, bytes.release());
      post(io_, [done, error, buf = std::move(result)]() mutable {
        done(std::move(buf), error);
      });
    });
  }

  bool async_write(Index, lt::peer_request const& r, char const* data,
                   std::shared_ptr<lt::disk_observer> observer, std::function<void(Error const&)> done,
                   lt::disk_job_flags_t) override {
    auto const offset = base(r.piece) + r.start;
    bool const full = ++queued_ >= 64;
    post(jobs_, [=, block = std::vector<char>(data, data + r.length)] {
      Error error;
      try { cache_->write(offset, block.data(), r.length); } catch (...) { error = failure(); }
      --queued_;
      post(io_, [=] {
        done(error);
        if (full && observer) observer->on_disk();
      });
    });
    return full;
  }

  void async_hash(Index, Piece piece, lt::span<lt::sha256_hash> hashes, lt::disk_job_flags_t flags,
                  std::function<void(Piece, lt::sha1_hash const&, Error const&)> done) override {
    auto const start = base(piece);
    int const v2 = hashes.empty() ? 0 : files_->piece_size2(piece);
    bool const v1 = bool(flags & lt::disk_interface::v1_hash);
    int const length = v1 ? files_->piece_size(piece) : v2;
    // The v2 span points into the completion callback's captured vector.
    // Move that owner through both queues. Copying it invalidates the span
    // as soon as async_hash returns to the library.
    post(jobs_, [=, owner = std::move(done)]() mutable {
      lt::sha1_hash result;
      Error error;
      try {
        lt::hasher hasher;
        char block[lt::default_block_size];
        for (int i = 0, j = 0; i < length; i += lt::default_block_size, ++j) {
          int const n = std::min(lt::default_block_size, length - i);
          cache_->read(start + i, block, n);
          if (v1) hasher.update({block, n});
          if (i < v2 && j < hashes.size()) hashes[j] = lt::hasher256(lt::span<char const>{block, std::min(n, v2 - i)}).final();
        }
        if (v1) result = hasher.final();
      } catch (...) { error = failure(); }
      post(io_, [=, finish = std::move(owner)] { finish(piece, result, error); });
    });
  }

  void async_hash2(Index, Piece piece, int offset, lt::disk_job_flags_t,
                   std::function<void(Piece, lt::sha256_hash const&, Error const&)> done) override {
    auto const start = base(piece) + offset;
    int const n = std::min(lt::default_block_size, files_->piece_size2(piece) - offset);
    post(jobs_, [=] {
      Error error;
      lt::sha256_hash hash;
      try {
        char block[lt::default_block_size];
        if (n <= 0) throw std::runtime_error("invalid torrent block");
        cache_->read(start, block, n);
        hash = lt::hasher256(lt::span<char const>{block, n}).final();
      } catch (...) { error = failure(); }
      post(io_, [=] { done(piece, hash, error); });
    });
  }

  void async_move_storage(Index, std::string path, lt::move_flags_t,
      std::function<void(lt::status_t, std::string const&, Error const&)> done) override {
    post(io_, [=] { done(lt::disk_status::fatal_disk_error, path, failure()); });
  }
  void async_check_files(Index, lt::add_torrent_params const*, lt::aux::vector<std::string,lt::file_index_t>,
      std::function<void(lt::status_t, Error const&)> done) override {
    post(io_, [=] { done({}, {}); });
  }
  void async_set_file_priority(Index, Priorities priorities, std::function<void(Error const&, Priorities)> done) override {
    post(io_, [=] { done({}, priorities); });
  }
  void async_rename_file(Index, lt::file_index_t i, std::string name,
      std::function<void(std::string const&, lt::file_index_t, Error const&)> done) override {
    post(io_, [=] { done(name, i, failure()); });
  }
  void async_clear_piece(Index, Piece p, std::function<void(Piece)> done) override {
    post(jobs_, [=] { post(io_, [=] { done(p); }); });
  }
  void async_release_files(Index, std::function<void()> done) override {
    if (done) post(jobs_, [=] { post(io_, done); });
  }
  void async_stop_torrent(Index index, std::function<void()> done) override { async_release_files(index, done); }
  void async_delete_files(Index, lt::remove_flags_t, std::function<void(Error const&)> done) override {
    if (done) post(io_, [=] { done({}); });
  }
  void free_disk_buffer(char* p) override { delete[] p; }
  void free_multiple_buffers(lt::span<char*> buffers) override { for (auto p : buffers) delete[] p; }
#if TORRENT_DEBUG_BUFFER_POOL
  void rename_buffer(char*, char const*) override {}
#endif
 private:
  std::int64_t base(Piece p) const { return std::int64_t(int(p)) * files_->piece_length(); }
  lt::io_context& io_;
  std::shared_ptr<Cache> cache_;
  lt::file_storage const* files_ = nullptr;
  std::atomic<int> queued_{0};
  boost::asio::thread_pool jobs_{1};
};
} // namespace

std::unique_ptr<lt::disk_interface> make_storage(lt::io_context& io, std::shared_ptr<Cache> cache) {
  return std::make_unique<Storage>(io, std::move(cache));
}
} // namespace mg
