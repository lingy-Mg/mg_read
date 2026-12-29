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
  fs::remove(dir);
  std::cout << "PASS offline discovery, resident replay and movie publication\n";
  return 0;
} catch (std::exception const& e) {
  std::cerr << e.what() << '\n';
  return 1;
}
