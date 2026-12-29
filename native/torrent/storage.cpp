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
#include <array>
#include <cstring>
#include <filesystem>
#include <stdexcept>
#ifdef _WIN32
#include <io.h>
#include <windows.h>
#include <winioctl.h>
#else
#include <sys/stat.h>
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
    if (p.movie && (!p.movie->active || p.movie->sealed)) {
      // A paused download may already have been reopened by another worker.
      // Never flush later playback writes into its file or journal.
      p.dirty |= (1u << ((p.saved + block - 1) / block)) - 1;
      p.movie.reset();
      p.edge = false;
      p.backing = -1;
      p.saved = 0;
    }
    if (p.backing == -1 && !movies_.empty()) {
      auto const offset = key * page;
      auto it = movies_.upper_bound(offset);
      if (it != movies_.begin()) {
        auto& movie = (--it)->second;
        if (movie->active && !movie->sealed && offset + page <= movie->end) {
          p.movie = movie;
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
      auto* output = p.stream(file_);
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
        auto* input_file = p.stream(file_);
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

void Cache::read_locked(std::int64_t offset, char* output, int count, bool touch) {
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
        if (touch) order_.splice(order_.begin(), order_, p.position);
        std::memcpy(output, p.data.data() + start, n);
      } else {
        int const saved = std::clamp(p.saved - start, 0, n);
        if (saved) {
          auto* input = p.stream(file_);
          seek(input, p.backing + start);
          check(std::fread(output, 1, saved, input) == std::size_t(saved));
          backing_reads.fetch_add(1, std::memory_order_relaxed);
        }
        std::memset(output + saved, 0, n - saved);
      }
    }
    output += n;
    offset += n;
    count -= n;
  }
}

namespace {
// A sparse file's logical length can include a multi-GiB gap after a seek.
// Only discount blocks already allocated on this volume.
std::int64_t allocated_bytes(std::filesystem::path const& path) {
#ifdef _WIN32
  DWORD high = 0;
  auto const low = GetCompressedFileSizeW(path.c_str(), &high);
  if (low == INVALID_FILE_SIZE && GetLastError() != NO_ERROR) return 0;
  return std::int64_t(high) * (std::int64_t(1) << 32) + low;
#else
  struct stat64 info{};
  return ::stat64(path.c_str(), &info) == 0 ? std::int64_t(info.st_blocks) * 512 : 0;
#endif
}

std::FILE* open_sparse(std::filesystem::path const& path, bool reopen) {
  auto const status = std::filesystem::symlink_status(path);
  if (std::filesystem::exists(status) && !std::filesystem::is_regular_file(status)) return nullptr;
#ifdef _WIN32
  auto* file = _wfopen(path.c_str(), reopen ? L"r+b" : L"w+b");
  if (file && !reopen) {
    auto const handle = reinterpret_cast<HANDLE>(_get_osfhandle(_fileno(file)));
    DWORD returned = 0;
    DeviceIoControl(handle, FSCTL_SET_SPARSE, nullptr, 0, nullptr, 0, &returned, nullptr);
  }
  return file;
#else
  return std::fopen(path.c_str(), reopen ? "r+b" : "w+b");
#endif
}
} // namespace

bool Cache::begin_save(std::int64_t offset, std::int64_t size, std::string const& path, bool resume) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (offset < 0 || size <= 0 || offset > INT64_MAX - size) return false;
  auto const file = std::filesystem::u8path(path);
  auto const regular = std::filesystem::is_regular_file(std::filesystem::symlink_status(file));
  auto it = movies_.find(offset);
  if (it != movies_.end() && it->second->end != offset + size) return false;
  if (it == movies_.end() || it->second->path != path || !regular) {
    if (it != movies_.end() && it->second->active) return false;
    // The support directory may live on a different volume from the cache.
    std::error_code error;
    auto const reopen = resume && regular;
    if (reopen && std::filesystem::file_size(file) > std::uintmax_t(size)) return false;
    auto const existing = reopen ? std::min(size, allocated_bytes(file)) : 0;
    std::int64_t needed = size - existing;
    auto const space = std::filesystem::space(file.parent_path(), error);
    if (!error && space.available < std::uintmax_t(needed) + 128 * 1024 * 1024) return false;
    for (auto const& [base, other] : movies_)
      if (other->active && !other->sealed) needed += other->end - base - other->existing_bytes;
    if (disk_ >= 0 && needed > disk_) return false;
    // A new job for the same video gets a fresh progress bitmap and files.
    // Leave the previous backing untouched if opening the new one fails.
    auto next = std::make_shared<Movie>();
    next->path = path;
    next->end = offset + size;
    next->existing_bytes = existing;
    next->reopening = reopen;
    next->file = open_sparse(file, reopen);
    if (!next->file) return false;
    movies_[offset] = std::move(next);
  }
  auto& movie = *movies_.at(offset);
  movie.cursor = offset;
  movie.active = true;
  return true;
}

// One fixed-size digest slot per intersecting piece, followed by the pages
// outside the movie's full-page interior. This also preserves the bytes of a
// neighbouring file needed to serve a shared v1 piece. No paths or URLs are
// serialized. A torn slot or a short read invalidates only its own piece.
struct Cache::Layout {
  static constexpr int digest = 32;
  int first, count;
  std::int64_t head, inner, tail, journal_size;
  std::string stamp;

  Layout(std::int64_t offset, std::int64_t end, int piece_size, std::int64_t total,
         std::string const& identity) {
    if (piece_size <= 0 || end > total || total > std::int64_t(piece_size) * 524288 ||
        identity.empty() || identity.size() > 128) throw std::invalid_argument("invalid piece layout");
    first = int(offset / piece_size);
    count = int((end - 1) / piece_size) + 1 - first;
    head = std::int64_t(first) * piece_size / page * page;
    inner = (offset + page - 1) / page * page;
    tail = std::max(inner, end / page * page);
    auto const limit = std::min(total, std::int64_t(first + count) * piece_size);
    journal_size = std::int64_t(count) * digest + (limit - head) - (tail - inner);
    stamp = "mg-bt-1:" + identity + ":" + std::to_string(offset) + ":" + std::to_string(end) +
            ":" + std::to_string(piece_size) + ":" + std::to_string(total) + ":";
  }

  bool edge(std::int64_t pos) const { return pos < inner || pos >= tail; }

  std::int64_t edge_position(std::int64_t pos) const {
    return std::int64_t(count) * digest + pos - head - (pos >= tail ? tail - inner : 0);
  }

  lt::hasher256 hasher(int piece) const {
    auto const label = stamp + std::to_string(piece) + ":";
    return lt::hasher256(label.data(), int(label.size()));
  }
};

void Cache::open_journal(Movie& movie, Layout const& layout) {
  if (movie.journal) {
    if (movie.layout != layout.stamp) throw std::invalid_argument("changed piece layout");
    return;
  }
  auto const path = std::filesystem::u8path(movie.path + ".resume");
  bool const existing = movie.reopening && std::filesystem::is_regular_file(std::filesystem::symlink_status(path));
  movie.layout = layout.stamp;
  movie.durable.resize(layout.count);
  movie.journal = open_sparse(path, existing);
  if (!movie.journal) throw std::runtime_error("cannot open BT progress");
  movie.reopening = existing;
  if (!existing && layout.journal_size > std::int64_t(layout.count) * Layout::digest) {
    // v2 padding has no write callback. A sparse tail gives those absent
    // bytes their correct value without writing up to a full piece of zeros.
    seek(movie.journal, layout.journal_size - 1);
    check(std::fputc(0, movie.journal) != EOF);
    ++written;
  }
}

void Cache::persist_piece(std::int64_t offset, int piece, int piece_size,
                          std::int64_t total_size, std::string const& identity) {
  std::unique_lock<std::mutex> lock(mutex_);
  auto const owner = movies_.at(offset);
  auto& movie = *owner;
  if (!movie.active || movie.sealed) return;
  Layout const layout(offset, movie.end, piece_size, total_size, identity);
  if (piece < layout.first || piece >= layout.first + layout.count)
    throw std::out_of_range("piece outside selected file");
  open_journal(movie, layout);
  int const slot = piece - layout.first;
  if (movie.durable[slot]) return;
  auto hash = layout.hasher(piece);
  std::unique_ptr<char[]> buffer(new char[page]);
  auto const end = std::min(total_size, std::int64_t(piece + 1) * piece_size);
  for (auto pos = std::int64_t(piece) * piece_size; pos < end;) {
    auto const key = pos / page;
    auto const base = key * page;
    int const n = int(std::min(base + page, end) - pos);
    auto const edge = layout.edge(pos);
    auto* file = edge ? movie.journal : movie.file;
    auto const backing = edge ? layout.edge_position(base) : base - offset;
    auto it = pages_.find(key);
    // A page may already be owned by another selected file in the same
    // session. Retain that backing when copying its shared boundary bytes.
    if (it != pages_.end() && (!edge || !it->second.movie || it->second.movie->end == movie.end)) {
      auto& p = it->second;
      if (p.stream(nullptr) != file) {
        if (p.saved && p.data.empty()) {
          // The user opted in after this page spilled to temporary storage.
          read_locked(base, buffer.get(), p.saved, false);
          seek(file, backing);
          check(std::fwrite(buffer.get(), 1, p.saved, file) == std::size_t(p.saved));
          written += p.saved;
        } else if (p.saved) {
          p.dirty |= (1u << ((p.saved + block - 1) / block)) - 1;
        }
        p.movie = owner;
        p.edge = edge;
        p.backing = backing;
      }
    }
    if (it != pages_.end() && it->second.stream(nullptr) == file) flush(key, it->second);
    read_locked(pos, buffer.get(), n, false);
    bool const shared = it != pages_.end() && it->second.stream(nullptr) != file;
    if (shared || it == pages_.end() || it->second.saved < pos - base + n) {
      check(edge);
      if (shared || movie.reopening) {
        // Replace stale bytes if this is a repair of a damaged journal.
        int const skip = shared || it == pages_.end() ? 0 : std::max(0, it->second.saved - int(pos - base));
        auto const count = std::size_t(n - skip);
        seek(file, backing + pos - base + skip);
        check(std::fwrite(buffer.get() + skip, 1, count, file) == count);
        written += count;
      }
    }
    // Hash on the persistence worker without holding the playback cache lock.
    lock.unlock();
    hash.update({buffer.get(), n});
    pos += n;
    lock.lock();
    if (!movie.active || movie.sealed) return;
  }
  if (movie.durable[slot]) return;
  // Flush stdio before publishing the digest. A process kill can lose the
  // unfinished slot but cannot make us trust a hole or a half-written block.
  auto const value = hash.final();
  check(std::fflush(movie.file) == 0);
  seek(movie.journal, std::int64_t(slot) * Layout::digest);
  check(std::fwrite(value.data(), 1, Layout::digest, movie.journal) == Layout::digest);
  check(std::fflush(movie.journal) == 0);
  written += Layout::digest;
  movie.durable[slot] = true;
}

std::vector<int> Cache::restore_pieces(std::int64_t offset, int piece_size,
                                      std::int64_t total_size, std::string const& identity,
                                      std::atomic<bool> const* cancelled) {
  std::unique_lock<std::mutex> lock(mutex_);
  auto const owner = movies_.at(offset);
  auto& movie = *owner;
  auto stopped = [&] { return !movie.active || (cancelled && cancelled->load(std::memory_order_relaxed)); };
  if (stopped()) return {};
  Layout const layout(offset, movie.end, piece_size, total_size, identity);
  open_journal(movie, layout);
  std::vector<int> verified;
  std::array<char, 256 * Layout::digest> slots;
  std::unique_ptr<char[]> buffer(new char[page]);
  for (int batch = 0; batch < layout.count; batch += 256) {
    seek(movie.journal, std::int64_t(batch) * Layout::digest);
    int const count = int(std::fread(slots.data(), Layout::digest, std::min(256, layout.count - batch), movie.journal));
    if (!count) break;
    for (int i = 0; i < count; ++i) {
      if (stopped()) return verified;
      lt::sha256_hash const expected(slots.data() + i * Layout::digest);
      if (expected.is_all_zeros()) continue;
      auto const piece = layout.first + batch + i;
      auto const start = std::int64_t(piece) * piece_size;
      auto const end = std::min(total_size, start + piece_size);
      auto hash = layout.hasher(piece);
      auto pos = start;
      while (pos < end) {
        int const n = int(std::min((pos / page + 1) * page, end) - pos);
        bool const edge = layout.edge(pos);
        auto* file = edge ? movie.journal : movie.file;
        seek(file, edge ? layout.edge_position(pos) : pos - offset);
        if (std::fread(buffer.get(), 1, n, file) != std::size_t(n)) {
          std::clearerr(file);
          break;
        }
        lock.unlock();
        hash.update({buffer.get(), n});
        pos += n;
        lock.lock();
        if (stopped()) return verified;
      }
      if (pos != end || hash.final() != expected) continue;
      // Install only proven pages. Even a multi-GiB recovery retains no extra
      // video buffers; a small piece can share a page with another valid slot.
      for (auto base = start / page * page; base < end; base += page) {
        auto& p = pages_[base / page];
        if (layout.edge(base) && p.movie && p.movie->end != movie.end) continue;
        p.movie = owner;
        p.edge = layout.edge(base);
        p.backing = p.edge ? layout.edge_position(base) : base - offset;
        p.saved = std::max(p.saved, int(std::min(base + page, end) - base));
      }
      movie.durable[batch + i] = true;
      verified.push_back(piece);
    }
  }
  return verified;
}

void Cache::cancel_save(std::int64_t offset) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto it = movies_.find(offset);
  if (it != movies_.end()) it->second->active = false;
}

// Only called after libtorrent has verified every overlapping piece. Bound
// work per turn so finalizing a large RAM window cannot starve Range reads.
bool Cache::finish_save(std::int64_t offset) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto const& owner = movies_.at(offset);
  auto& movie = *owner;
  if (movie.sealed) return true;
  if (!movie.active) return false;
  auto* output = movie.file;
  std::vector<char> scratch;
  int budget = 8;
  for (int scanned = 0; movie.cursor < movie.end && budget > 0 && scanned < 512; ++scanned) {
    auto const key = movie.cursor / page;
    auto& p = pages_.at(key);
    int const n = int(std::min(movie.end, (key + 1) * page) - movie.cursor);
    if (p.movie == owner && !p.edge) {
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
        p.movie = owner;
        p.edge = false;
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
  movie.sealed = true;
  movie.active = false;
  return true;
}

bool Cache::link_save(std::int64_t offset, std::string const& destination) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto& movie = *movies_.at(offset);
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
    int const window = std::min(Cache::page, files_->piece_length());
    // The v2 span points into the completion callback's captured vector.
    // Move that owner through both queues. Copying it invalidates the span
    // as soon as async_hash returns to the library.
    post(jobs_, [=, owner = std::move(done)]() mutable {
      lt::sha1_hash result;
      Error error;
      try {
        lt::hasher hasher;
        // One cache page per lock acquisition and file read. Hash outside the
        // lock. A v1 piece can start mid-page, v2 blocks are always aligned.
        static_assert(Cache::page % lt::default_block_size == 0);
        if (hash_buffer_.size() < std::size_t(window)) hash_buffer_.resize(window);
        auto* data = hash_buffer_.data();
        for (int i = 0, j = 0; i < length;) {
          int const room = int(Cache::page - (start + i) % Cache::page);
          int const n = std::min(length - i, room);
          cache_->read(start + i, data, n);
          if (v1) hasher.update({data, n});
          int const payload = std::min(n, v2 - i);
          for (int pos = 0; pos < payload && j < hashes.size(); pos += lt::default_block_size, ++j) {
            auto const bytes = std::min(lt::default_block_size, payload - pos);
            hashes[j] = lt::hasher256(lt::span<char const>{data + pos, bytes}).final();
          }
          i += n;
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
  // Only the single storage worker touches this scratch buffer. Queue depth
  // does not multiply its size, even for multi-MiB pieces.
  std::vector<char> hash_buffer_;
  boost::asio::thread_pool jobs_{1};
};
} // namespace

std::unique_ptr<lt::disk_interface> make_storage(lt::io_context& io, std::shared_ptr<Cache> cache) {
  return std::make_unique<Storage>(io, std::move(cache));
}
} // namespace mg
