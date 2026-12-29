// Offline regression test. Synthetic metadata and resident pages need no media files.
#include "../discovery.hpp"
#include "../trackers.hpp"
#include "../storage.hpp"
#include <libtorrent/create_torrent.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <random>
#include <stdexcept>

namespace {
constexpr int MiB = 1024 * 1024;
constexpr int page = MiB / 4;

void check(bool ok, char const* reason) {
  if (!ok) throw std::runtime_error(reason);
}

void metadata(std::string const& dir, lt::create_flags_t flags, bool priv = false) {
  std::vector<lt::create_file_entry> files;
  files.emplace_back("movie.mp4", page);
  lt::create_torrent torrent(std::move(files), page, flags);
  torrent.set_priv(priv);
  torrent.add_tracker("http://127.0.0.1/old");
  lt::sha1_hash v1;
  lt::sha256_hash v2;
  v1[0] = v2[0] = 1;
  if (!(flags & lt::create_torrent::v2_only)) torrent.set_hash(lt::piece_index_t(0), v1);
  if (!(flags & lt::create_torrent::v1_only))
    torrent.set_hash2(lt::file_index_t(0), lt::piece_index_t::diff_type(0), v2);
  auto const bytes = torrent.generate_buf();
  auto p = lt::load_torrent_buffer(bytes);
  auto const uri = lt::make_magnet_uri(p);
  auto const id = p.ti->info_hashes();
  auto const data = p.ti->info_section();
  auto decoded = mg::discovery::parse(data, id);
  check(bool(decoded) == !priv, "disk metadata privacy");
  auto mismatch = id;
  if (mismatch.has_v1()) mismatch.v1[0] ^= 1;
  else mismatch.v2[0] ^= 1;
  check(!mg::discovery::parse(data, mismatch), "wrong cached info hash");
  check(!mg::discovery::parse(data.first(data.size() - 1), id), "truncated metadata");
  lt::settings_pack settings;
  check(!mg::add_public_trackers(p, settings), "original tracker overridden");
  auto bare = lt::parse_magnet_uri(uri);
  bare.trackers.clear();
  bare.tracker_tiers.clear();
  if (priv) bare.ti = p.ti;
  check(mg::add_public_trackers(bare, settings) == !priv, "tracker eligibility");
  check(priv ? bare.trackers.empty() : bare.trackers.size() == std::size(mg::trackers), "tracker count");
  check(!mg::add_public_trackers(bare, settings), "duplicate public trackers");
  p.save_path = dir;
  p.flags = lt::torrent_flags::paused | lt::torrent_flags::default_dont_download;

  using S = lt::settings_pack;
  lt::session_params options;
  options.settings.set_str(S::listen_interfaces, "127.0.0.1:0");
  options.settings.set_str(S::dht_bootstrap_nodes, "");
  for (auto key : {S::enable_dht, S::enable_lsd, S::enable_natpmp, S::enable_upnp,
                   S::enable_outgoing_tcp, S::enable_outgoing_utp}) options.settings.set_bool(key, false);
  lt::session session(options);
  auto handle = session.add_torrent(p);
  auto& entries = mg::discovery::hints().recent;
  mg::clear_discovery();
  mg::remember(handle, session, true);
  check(entries.empty(), "loopback fixture leaked");
  mg::remember(handle, session, false);
  check(entries.size() == (priv ? 0u : 1u), "wrong public/private cache eligibility");
  if (priv) return;

  auto q = lt::parse_magnet_uri(uri);
  q.trackers = {"http://127.0.0.1/new"};
  mg::recall(q, options, true);
  check(!q.ti, "local test consumed global metadata");
  mg::recall(q, options, false);
  check(q.ti && q.ti->info_hashes() == id, "metadata miss");
  check(q.trackers.size() == 1 && q.trackers.front() == "http://127.0.0.1/new" &&
        q.ti->trackers().empty(), "previous tracker reused");
  auto bad = lt::parse_magnet_uri(uri);
  if (id.has_v1()) bad.info_hashes.v1[0] ^= 1;
  else bad.info_hashes.v2[0] ^= 1;
  mg::recall(bad, options, false);
  check(!bad.ti, "mismatched hash accepted");
  entries.front().expires = {};
  auto expired = lt::parse_magnet_uri(uri);
  mg::recall(expired, options, false);
  check(!expired.ti && entries.empty(), "expired metadata restored");
}

void save_movie(std::filesystem::path const& dir) {
  namespace fs = std::filesystem;
  auto const part = dir / "movie.tmp";
  auto const staging = dir / "staging";
  auto const published = dir / "published";
  constexpr int offset = 57, size = 19 * page + 498;
  std::vector<char> input(20 * page), output(size);
  for (int i = 0; i < int(input.size()); ++i) input[i] = char(i % 113);
  {
    mg::Cache cache(dir.u8string(), 3 * page, 24 * page);
    check(!cache.begin_save(offset, 25 * page, part.u8string()), "insufficient space accepted");
    cache.write(0, input.data(), 5 * page);
    check(cache.begin_save(offset, size, part.u8string()), "cannot open movie");
    cache.write(16 * page, input.data() + 16 * page, 4 * page);
    cache.cancel_save(offset);
    check(cache.begin_save(offset, size, part.u8string()), "retry failed");
    cache.write(5 * page, input.data() + 5 * page, 11 * page);
    for (int attempt = 0; !cache.finish_save(offset); ++attempt)
      check(attempt < 10, "save never finished");
    check(cache.written <= size + 3 * page, "movie was spilled twice");
    fs::create_directory(staging);
    check(cache.link_save(offset, (staging / "video.mp4").u8string()), "cannot link movie");
    fs::rename(staging, published);
    cache.read(offset, output.data(), size);
    check(std::equal(output.begin(), output.end(), input.begin() + offset), "playback changed after publish");
  }
  fs::remove(part);
  auto const movie = published / "video.mp4";
  check(fs::file_size(movie) == size, "adjacent file leaked");
  std::ifstream file(movie, std::ios::binary);
  check(file.read(output.data(), size) && std::equal(output.begin(), output.end(), input.begin() + offset), "wrong movie bytes");
  file.close();
  fs::remove(movie);
  fs::remove(published);
}

void resume_movie(std::filesystem::path const& dir) {
  namespace fs = std::filesystem;
  auto const path = (dir / "resume.tmp").u8string();
  constexpr int offset = 57, size = 12 * page + 135, total = 14 * page, piece = 4 * page;
  std::vector<char> input(total), output(total);
  for (int i = 0; i < total; ++i) input[i] = char((i * 31 + i / 65536) % 251);
  auto save = [&](mg::Cache& cache, int p) {
    cache.write(p * piece, input.data() + p * piece, std::min(piece, total - p * piece));
    cache.persist_piece(offset, p, piece, total, "test");
  };
  {
    mg::Cache cache(dir.u8string(), 2 * page, 32 * page);
    check(cache.begin_save(offset, size, path), "cannot create checkpoint");
    for (int p : {3, 0, 2}) save(cache, p);
    auto const bytes = cache.written.load();
    cache.persist_piece(offset, 0, piece, total, "test");
    check(cache.written == bytes, "rewrote an already committed piece");
  }
  {
    mg::Cache cache(dir.u8string(), 2 * page, 32 * page);
    check(cache.begin_save(offset, size, path, true), "cannot inspect checkpoint");
    check(cache.restore_pieces(offset, piece, total, "other").empty(), "accepted another torrent's checkpoint");
  }
  {
    mg::Cache cache(dir.u8string(), 2 * page, 32 * page);
    check(cache.begin_save(offset, size, path, true), "cannot resume");
    check(cache.restore_pieces(offset, piece, total, "test") == std::vector<int>({0, 2, 3}), "wrong recovered pieces");
    check(!cache.resident && !cache.written, "resume copied the movie to RAM or disk");
    cache.read(3 * piece, output.data() + 3 * piece, total - 3 * piece);
    check(std::equal(output.begin() + 3 * piece, output.end(), input.begin() + 3 * piece), "shared bytes were lost");
  }
  {
    std::fstream file(fs::u8path(path), std::ios::in | std::ios::out | std::ios::binary);
    file.seekp(2 * piece - offset);
    file.put(char(input[2 * piece] ^ 1));
  }
  {
    mg::Cache cache(dir.u8string(), 2 * page, 32 * page);
    check(cache.begin_save(offset, size, path, true), "cannot reopen damaged movie");
    check(cache.restore_pieces(offset, piece, total, "test") == std::vector<int>({0, 3}), "did not isolate a bad piece");
    save(cache, 1);
    save(cache, 2);
    check(cache.written <= 2 * piece + page, "downloaded ranges were written again");
  }
  {
    mg::Cache cache(dir.u8string(), 2 * page, 32 * page);
    check(cache.begin_save(offset, size, path, true), "cannot restore repaired movie");
    check(cache.restore_pieces(offset, piece, total, "test") == std::vector<int>({0, 1, 2, 3}), "repair was lost");
    for (int i = 0; !cache.finish_save(offset); ++i) check(i < 5, "resume never finished");
    check(cache.written <= 2 * page, "publishing rewrote the movie interior");
  }
  std::ifstream file(fs::u8path(path), std::ios::binary);
  check(fs::file_size(fs::u8path(path)) == size && file.read(output.data(), size) &&
        std::equal(output.begin(), output.begin() + size, input.begin() + offset), "published the wrong bytes");
  file.close();
  fs::remove(fs::u8path(path));
  fs::remove(fs::u8path(path + ".resume"));
}

void retarget_movie(std::filesystem::path const& dir) {
  namespace fs = std::filesystem;
  constexpr int offset = 57, size = 7 * page + 271, piece = 3 * page, total = 3 * piece;
  std::vector<char> input(total), output(total);
  for (int i = 0; i < total; ++i) input[i] = char((i + i / page) % 241);
  auto const first = dir / "first", next = dir / "next", last = dir / "last";
  auto const published = dir / "previous.mp4";
  for (auto const& folder : {first, next, last}) fs::create_directory(folder);
  auto path = [](fs::path const& folder) { return (folder / "save.tmp").u8string(); };
  {
    // The original files are larger than the cache. Switching destinations
    // must not drop the only backing for a cold movie or journal page.
    mg::Cache cache(dir.u8string(), 2 * page, 8 * page);
    auto persist = [&](int p) { cache.persist_piece(offset, p, piece, total, "retry"); };
    check(cache.begin_save(offset, size, path(first)), "cannot create first job");
    for (int p : {0, 2}) {
      cache.write(p * piece, input.data() + p * piece, piece);
      persist(p);
    }
    check(!cache.begin_save(offset, size, path(next)), "replaced an active job");
    cache.cancel_save(offset);
#ifndef _WIN32
    fs::remove(fs::u8path(path(first)));
    fs::remove(fs::u8path(path(first) + ".resume"));
    fs::remove(first);
#endif
    check(!cache.begin_save(offset, size, path(dir / "missing")), "reused a cancelled destination");
    check(cache.begin_save(offset, size, path(next)), "cannot switch destination");
    cache.read(0, output.data(), piece);
    check(std::equal(output.begin(), output.begin() + piece, input.begin()), "retry lost evicted bytes");
    persist(2);
    cache.cancel_save(offset);
    auto const before = cache.written.load();
    check(cache.begin_save(offset, size, path(next)), "cannot continue second job");
    persist(2);
    check(cache.written == before, "same-path retry repeated a durable write");
    persist(0);
    cache.write(piece, input.data() + piece, piece);
    persist(1);
    check(cache.finish_save(offset) && cache.link_save(offset, published.u8string()), "retry failed to publish");
    // Recreate a published download while the player still owns the session.
    check(cache.begin_save(offset, size, path(last)), "cannot replace a published job");
    for (int p : {2, 0, 1}) persist(p);
    cache.read(0, output.data(), total);
    check(output == input, "switching backing changed playback bytes");
  }
  {
    mg::Cache cache(dir.u8string(), 2 * page, 8 * page);
    check(cache.begin_save(offset, size, path(last), true), "cannot reopen replacement");
    std::atomic<bool> cancelled{true};
    check(cache.restore_pieces(offset, piece, total, "retry", &cancelled).empty(), "ignored recovery cancellation");
    cancelled = false;
    check(cache.restore_pieces(offset, piece, total, "retry", &cancelled) == std::vector<int>({0, 1, 2}),
          "replacement did not get independent recovery data");
    check(cache.finish_save(offset), "cannot publish replacement");
  }
  for (auto const& file : {published, fs::u8path(path(last))}) {
    std::ifstream stream(file, std::ios::binary);
    check(fs::file_size(file) == size && stream.read(output.data(), size) &&
          std::equal(output.begin(), output.begin() + size, input.begin() + offset), "bad replacement bytes");
  }
  fs::remove(published);
  for (auto const& folder : {first, next, last}) {
    fs::remove(fs::u8path(path(folder)));
    fs::remove(fs::u8path(path(folder) + ".resume"));
    fs::remove(folder);
  }
}

void resume_small_pieces(std::filesystem::path const& dir) {
  namespace fs = std::filesystem;
  constexpr int block = 16384, size = 3 * page, first = 300000;
  constexpr std::int64_t offset = std::int64_t(first) * block, total = offset + size;
  auto const path = (dir / "small.tmp").u8string();
  std::vector<char> bytes(block), output(block);
  {
    mg::Cache cache(dir.u8string(), 2 * page, 8 * page);
    check(cache.begin_save(offset, size, path), "cannot create small-piece checkpoint");
    for (int p : {3, 0, 31, 1, 47}) {
      std::fill(bytes.begin(), bytes.end(), char(p + 1));
      cache.write(offset + p * block, bytes.data(), block);
      cache.persist_piece(offset, first + p, block, total, "small");
    }
    cache.cancel_save(offset);
    // A viewer keeps streaming into other blocks of a paused page. Evict it
    // to force a write while the next downloader could own the same file.
    std::fill(bytes.begin(), bytes.end(), char(3));
    for (int p : {2, 16, 32}) cache.write(offset + p * block, bytes.data(), block);
    cache.read(offset + 2 * block, output.data(), block);
    check(output == bytes, "pause discarded playback bytes");
  }
  {
    std::ifstream file(fs::u8path(path), std::ios::binary);
    file.seekg(2 * block);
    check(file.read(output.data(), block) && std::all_of(output.begin(), output.end(), [](char c) { return c == 0; }),
          "playback wrote to a paused download");
  }
  // A killed process may leave the last commit partially written.
  fs::resize_file(fs::u8path(path + ".resume"), 47 * 32 + 11);
  {
    mg::Cache cache(dir.u8string(), 2 * page, 8 * page);
    check(cache.begin_save(offset, size, path, true), "cannot restore small pieces");
    auto good = cache.restore_pieces(offset, block, total, "small");
    check(good == std::vector<int>({first, first + 1, first + 3, first + 31}), "wrong torn-slot recovery");
    std::fill(bytes.begin(), bytes.end(), char(3));
    cache.write(offset + 2 * block, bytes.data(), block);
    cache.persist_piece(offset, first + 2, block, total, "small");
    cache.read(offset + 3 * block, output.data(), block);
    check(std::all_of(output.begin(), output.end(), [](char c) { return c == 4; }), "a repaired hole overwrote a sibling");
    check(cache.written == block + 32, "small piece rewrote a page");
  }
  fs::remove(fs::u8path(path));
  fs::remove(fs::u8path(path + ".resume"));
}

void resume_padding(std::filesystem::path const& dir) {
  namespace fs = std::filesystem;
  constexpr int size = page + 1387, piece = 8 * page;
  auto const path = (dir / "padding.tmp").u8string();
  std::vector<char> input(size, 17), output(piece, 41);
  {
    mg::Cache cache(dir.u8string(), 2 * page, 8 * page);
    check(cache.begin_save(0, size, path), "cannot create padded file");
    cache.write(0, input.data(), size); // no disk writes arrive for v2 pad files
    cache.persist_piece(0, 0, piece, piece, "padding");
    check(cache.written < 2 * page, "materialized implicit padding");
  }
  {
    mg::Cache cache(dir.u8string(), 2 * page, page);
    check(cache.begin_save(0, size, path, true), "preflight ignored existing allocation");
    check(cache.restore_pieces(0, piece, piece, "padding") == std::vector<int>({0}), "lost padded piece");
    cache.read(0, output.data(), piece);
    check(std::equal(input.begin(), input.end(), output.begin()) &&
          std::all_of(output.begin() + size, output.end(), [](char c) { return c == 0; }), "wrong v2 padding");
    check(cache.finish_save(0) && fs::file_size(fs::u8path(path)) == size, "padding leaked into movie");
  }
  fs::remove(fs::u8path(path));
  fs::remove(fs::u8path(path + ".resume"));
}

void replay(std::string const& dir) {
  mg::Cache low(dir, 8 * MiB, 0), old(dir, 64 * MiB, 0), next(dir, 256 * MiB, 0);
  check(!low.replay_limit() && old.replay_limit() == 32 * MiB &&
        next.replay_limit() == 64 * MiB, "wrong replay budget");
  std::vector<char> input(page + 71), output(input.size());
  for (int i = 0; i < int(input.size()); ++i) input[i] = char(i % 113);
  mg::Cache::Pages pages;
  low.write(0, input.data(), page);
  check(!low.take_piece(pages, 0, page), "low-memory replay enabled");
  old.write(page, input.data(), page);
  check(!old.take_piece(pages, page, int(input.size())) && pages.empty() &&
        old.resident == page, "partial transfer for nonresident piece");
  old.write(2 * page, input.data() + page, 71);
  check(old.take_piece(pages, page, int(input.size())) && pages.size() == 2 &&
        !old.resident && !old.written, "resident transfer failed");
  next.restore(std::move(pages));
  next.read(page, output.data(), int(output.size()));
  check(input == output && !next.written && next.resident == 2 * page, "replay bytes changed");
  next.pressure();
  check(!next.replay_limit(), "memory pressure did not disable replay");
}
} // namespace

int main() try {
  namespace fs = std::filesystem;
  auto const dir = fs::temp_directory_path() / ("mg-bt-replay-" + std::to_string(std::random_device{}()));
  check(fs::create_directory(dir), "could not reserve an empty directory");
  metadata(dir.u8string(), lt::create_torrent::v1_only);
  metadata(dir.u8string(), lt::create_torrent::v2_only);
  metadata(dir.u8string(), {});
  metadata(dir.u8string(), {}, true);
  replay(dir.u8string());
  save_movie(dir);
  resume_movie(dir);
  retarget_movie(dir);
  resume_small_pieces(dir);
  resume_padding(dir);
  fs::remove(dir);
  std::cout << "PASS offline discovery, resident replay, durable piece recovery and movie publication\n";
  return 0;
} catch (std::exception const& e) {
  std::cerr << e.what() << '\n';
  return 1;
}
