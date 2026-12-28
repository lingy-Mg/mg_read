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
  Cache(std::string directory, int memory, std::int64_t disk);
  ~Cache();
  void write(std::int64_t offset, char const* input, int count);
  void read(std::int64_t offset, char* output, int count);
  void pressure();

  // Exclusive, after the old network stops or before the new one starts.
  // Transfer whole resident pages without a copy or a trip to disk.
  using Pages = std::map<std::int64_t, std::vector<char>>;
  bool take_piece(Pages& pages, std::int64_t offset, int length);
  void restore(Pages pages);
  bool constrained() const { return memory_ < 64 * 1024 * 1024; }
  int replay_limit() const;

  std::atomic<std::int64_t> written{0};
  std::atomic<int> resident{0};
  std::atomic<bool> failed{false};

 private:
  static constexpr int block = 16384;
  static constexpr int page = 16 * block;
  struct Page {
    std::vector<char> data;
    std::list<std::int64_t>::iterator position;
    unsigned dirty = 0;
    int saved = 0;
    std::int64_t backing = -1;
  };
  void evict();
  void seek(std::int64_t offset);
  void check(bool ok);
  std::mutex mutex_;
  std::string directory_;
  std::FILE* file_ = nullptr;
  int memory_;
  const std::int64_t disk_;
  std::int64_t end_ = 0;
  std::map<std::int64_t, Page> pages_;
  std::list<std::int64_t> order_;
};

std::unique_ptr<lt::disk_interface> make_storage(lt::io_context&, std::shared_ptr<Cache>);
} // namespace mg
