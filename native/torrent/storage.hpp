// One cache per session. Each 256 KiB page is addressed by its absolute
// torrent offset, including padding and file boundaries. Only the resident
// pages and the offsets of evicted pages are kept in memory.
#pragma once

#include <libtorrent/disk_interface.hpp>
#include <libtorrent/session_params.hpp>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <list>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace mg {
class Cache {
 public:
  static constexpr int page = 256 * 1024;
  Cache(std::string directory, int memory, std::int64_t disk);
  ~Cache();
  void write(std::int64_t offset, char const* input, int count);
  void read(std::int64_t offset, char* output, int count);
  void pressure();

  // Full interior pages can use the movie as their eviction backing.
  // A verified cross-file page can be read directly from the journal.
  bool begin_save(std::int64_t offset, std::int64_t size, std::string const& path, bool resume = false);
  // The network supplies only verified pieces. Recovery runs before connecting
  // and returns the pieces which still match their durable bytes.
  void persist_piece(std::int64_t offset, int piece, int piece_size,
                     std::int64_t total_size, std::string const& identity);
  // Cancellation returns only the already verified subset. The caller must
  // check the flag before handing these pieces to a network session.
  std::vector<int> restore_pieces(std::int64_t offset, int piece_size,
                                  std::int64_t total_size, std::string const& identity,
                                  std::atomic<bool> const* cancelled = nullptr);
  bool finish_save(std::int64_t offset);
  bool link_save(std::int64_t offset, std::string const& destination);
  void cancel_save(std::int64_t offset);

  // Exclusive, after the old network stops or before the new one starts.
  // Transfer whole resident pages without a copy or a trip to disk.
  using Pages = std::map<std::int64_t, std::vector<char>>;
  bool take_piece(Pages& pages, std::int64_t offset, int length);
  void restore(Pages pages);
  bool constrained() const { return memory_ < 64 * 1024 * 1024; }
  int replay_limit() const;

  std::atomic<std::int64_t> written{0};
  // File reads serving playback, uploads and verification via read_locked.
  std::atomic<std::uint64_t> backing_reads{0};
  std::atomic<int> resident{0};
  std::atomic<bool> failed{false};

 private:
  static constexpr int block = 16384;
  static_assert(page == 16 * block);
  struct Movie {
    std::string path;
    std::int64_t end, cursor;
    std::int64_t existing_bytes = 0;
    std::FILE* file = nullptr;
    std::FILE* journal = nullptr;
    bool reopening = false;
    std::string layout;
    std::vector<bool> durable;
    bool active = true;
    bool sealed = false;
    ~Movie() {
      if (file) std::fclose(file);
      if (journal) std::fclose(journal);
    }
  };
  struct Page {
    std::vector<char> data;
    std::list<std::int64_t>::iterator position;
    unsigned dirty = 0;
    int saved = 0;
    std::int64_t backing = -1;
    // Keep an old file/journal readable after a retry changes directories.
    // Each page releases that handle as it moves to the new destination.
    std::shared_ptr<Movie> movie;
    bool edge = false;
    std::FILE* stream(std::FILE* spool) const {
      return movie ? (edge ? movie->journal : movie->file) : spool;
    }
  };
  struct Layout;
  void open_journal(Movie& movie, Layout const& layout);
  void evict();
  void flush(std::int64_t key, Page& p);
  void seek(std::FILE* file, std::int64_t offset);
  void read_locked(std::int64_t offset, char* output, int count, bool touch = true);
  void check(bool ok);
  std::mutex mutex_;
  std::string directory_;
  std::FILE* file_ = nullptr;
  int memory_;
  const std::int64_t disk_;
  std::int64_t end_ = 0;
  std::map<std::int64_t, std::shared_ptr<Movie>> movies_;
  std::map<std::int64_t, Page> pages_;
  std::list<std::int64_t> order_;
};

std::unique_ptr<lt::disk_interface> make_storage(lt::io_context&, std::shared_ptr<Cache>);
} // namespace mg
