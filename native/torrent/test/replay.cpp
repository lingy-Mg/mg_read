// Offline regression test. Synthetic metadata and resident pages need no media files.
#include "../discovery.hpp"
#include "../trackers.hpp"
#include "../storage.hpp"
#include <libtorrent/aux_/enum_net.hpp>
#include <libtorrent/create_torrent.hpp>
#include <libtorrent/hasher.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/storage_defs.hpp>
#include <libtorrent/write_resume_data.hpp>
#include <filesystem>
#include <fstream>
#include <future>
#include <iostream>
#include <random>
#include <stdexcept>
#include <thread>

namespace {
constexpr int MiB = 1024 * 1024;
constexpr int page = MiB / 4;

void check(bool ok, char const* reason) {
  if (!ok) throw std::runtime_error(reason);
}

void windows_routes() {
  lt::aux::ip_route route{};
  route.name[0] = 'x';
  lt::span<lt::aux::ip_route const> routes(&route, 1);
  auto verify = [&](char const* address, bool expected) {
    route.destination = lt::make_address(address);
    auto const family = lt::aux::family(route.destination);
    check(lt::aux::has_internet_route("x", family, routes) == expected, address);
    check(lt::aux::has_any_internet_route(routes) == expected, address);
  };
  verify("255.255.255.255", false);
  verify("192.168.50.0", false);
  verify("0.0.0.0", true);
  verify("128.0.0.0", true);
  verify("::", true);
}

// Keep all traffic on loopback. Substitute numeric endpoints only after
// applying the policy to the synthetic public hostnames.
void check_udp_batch(lt::add_torrent_params plan, lt::settings_pack settings, std::string const& dir) {
  using S = lt::settings_pack;
  lt::io_context io;
  std::vector<lt::udp::socket> sockets;
  for (auto& url : plan.trackers) {
    sockets.emplace_back(io, lt::udp::endpoint(lt::make_address("127.0.0.1"), 0));
    url = "udp://127.0.0.1:" + std::to_string(sockets.back().local_endpoint().port()) + "/announce";
  }
  settings.set_str(S::listen_interfaces, "127.0.0.1:0");
  settings.set_str(S::dht_bootstrap_nodes, "");
  for (auto key : {S::enable_dht, S::enable_lsd, S::enable_natpmp, S::enable_upnp,
                   S::enable_outgoing_tcp, S::enable_outgoing_utp}) settings.set_bool(key, false);
  plan.flags = lt::torrent_flags::disable_dht | lt::torrent_flags::disable_lsd;
  plan.save_path = dir;
  lt::session session(settings);
  auto handle = session.add_torrent(plan);
  auto const until = std::chrono::steady_clock::now() + std::chrono::seconds(2);
  for (std::size_t i = 0; i < sockets.size(); ++i) {
    while (i < 6 && !sockets[i].available() && std::chrono::steady_clock::now() < until)
      std::this_thread::sleep_for(std::chrono::milliseconds(10));
    if (bool(sockets[i].available()) != (i < 6))
      throw std::runtime_error("wrong initial UDP announce at index " + std::to_string(i));
  }
  handle.force_reannounce(0, plan.trackers[6]);
  auto const deadline = std::chrono::steady_clock::now() + std::chrono::seconds(1);
  while (!sockets[6].available() && std::chrono::steady_clock::now() < deadline)
    std::this_thread::sleep_for(std::chrono::milliseconds(10));
  check(sockets[6].available() && !sockets[7].available(), "targeted standby announce failed");
}

void tracker_input() {
  lt::announce_entry tracker;
  lt::sha1_hash hash;
  hash[0] = 1;
  lt::info_hash_t hashes(hash);
  using mg::tracker_detail::untried;
  tracker.endpoints.resize(2);
  auto& a = tracker.endpoints[0].info_hashes[lt::protocol_version::V1];
  auto& b = tracker.endpoints[1].info_hashes[lt::protocol_version::V1];
  a.fails = 1;
  check(untried(tracker, hashes), "one failed interface suppressed a fresh one");
  b.updating = true;
  check(!untried(tracker, hashes), "repeated an in-flight request");
  b.updating = false;
  b.start_sent = true;
  check(!untried(tracker, hashes), "repeated a successful announce");
  b.start_sent = false;
  b.fails = 1;
  check(!untried(tracker, hashes), "repeated failed endpoints");
  using mg::tracker_detail::parse;
  auto const urls = [](std::string const& raw) { return parse(raw.data(), int(raw.size())); };
  auto const canonical = urls("UDP://OpEn.Demonii.com:01337\nhttp://tracker.dler.com:80/announce\nudp://tracker.dler.com:80/");
  check(canonical == std::vector<std::string>{"udp://open.demonii.com:1337/announce",
        "http://tracker.dler.com/announce", "udp://tracker.dler.com:80/announce"}, "tracker normalization");
  std::string all;
  for (auto const* url : mg::trackers) {
    if (!all.empty()) all += '\n';
    all += url;
  }
  check(urls(all).size() == 10 && urls(all + "\nudp://open.demonii.com:1").empty(), "tracker count limit");
  check(parse(nullptr, 100).empty() && parse("x", -1).empty() && parse("x", 8193).empty(), "tracker input length");
  std::string const good = "http://tracker.dler.com/announce";
  for (std::string const bad : {
      "", "\n", "http://tracker.dler.com:80/announce", "https://tracker.dler.com/announce",
      "udp://tracker.dler.com", "udp://tracker.dler.com:0", "udp://tracker.dler.com:65536",
      "udp://tracker.dler.com:000001", "udp://tracker.dler.com:+80", "udp://tracker.dler.com:1x",
      "http://tracker.dler.com/", "http://tracker.dler.com/announce?passkey=x", "http://tracker.dler.com/announce#x",
      "http://a:secret@tracker.dler.com/announce", "http://tracker%2edler.com/announce", "udp://localhost:1",
      "udp://localhost.localdomain:1", "udp://tracker.internal:1", "udp://tracker.local:1", "udp://name.home.arpa:1",
      "udp://127.0.0.1:1", "udp://127.1:1", "udp://2130706433:1", "udp://[::1]:1", "udp://0x7f.0x01:1",
      "udp://xn--fake.com:1", "udp://tracker..com:1", "udp://-tracker.com:1", "udp://tracker.com.:1",
      "udp://tracker.dler.com:80\r", "udp://tr\xC3\xA4x.com:1"}) {
    check(urls(good + "\n" + bad).empty(), "accepted malformed, duplicate or unsafe tracker batch");
  }
  check(urls(good + '\0' + good).empty() && urls("udp://" + std::string(64, 'a') + ".com:1").empty(),
        "accepted embedded NUL or oversized DNS label");
  lt::ip_filter filter;
  filter.add_rule(lt::make_address("127.0.0.0"), lt::make_address("127.255.255.255"), lt::ip_filter::blocked);
  auto const blocked = [&](char const* ip) { return filter.access(lt::make_address(ip)) == lt::ip_filter::blocked; };
  lt::add_torrent_params p;
  lt::settings_pack settings;
  mg::PublicTrackers policy(true);
  policy.protect(filter);
  check(!blocked("100.64.0.1"), "unexpected filter on a session without an update");
  check(policy.configure(p, false, good.data(), int(good.size())) && policy.apply(p, settings), "selection rejected");
  policy.protect(filter);
  for (auto const* ip : {"100.64.0.1", "224.0.0.1", "::ffff:7f00:1", "2002:7f00:1::", "64:ff9b::7f00:1",
                         "64:ff9b::6440:1", "64:ff9b:1::1", "ff02::1"})
    check(blocked(ip), "non-public DNS address admitted");
  for (auto const* ip : {"8.8.8.8", "2606:4700:4700::1111", "64:ff9b::808:808"})
    check(!blocked(ip), "public address or NAT64 blocked");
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
  std::string const update = "http://tracker.dler.com/announce\nudp://tracker.dler.com:1";
  auto const configure = [&](mg::PublicTrackers& policy, lt::add_torrent_params const& input, bool restoring = false) {
    return policy.configure(input, restoring, update.data(), int(update.size()));
  };
  mg::PublicTrackers original(true);
  check(!configure(original, p) && !original.apply(p, settings), "original tracker overridden");
  auto tiers = p;
  tiers.trackers.push_back("udp://127.0.0.1:8080/announce");
  tiers.tracker_tiers = {0, 1};
  using S = lt::settings_pack;
  auto check_timeout = [](lt::add_torrent_params const& source, bool fast) {
    auto plan = source;
    S policy;
    check(!mg::PublicTrackers(true).apply(plan, policy), "source trackers replaced");
    check(plan.trackers == source.trackers && plan.tracker_tiers == source.tracker_tiers,
          "source tracker order changed");
    check(fast ? policy.get_int(S::tracker_receive_timeout) == 3 : !policy.has_val(S::tracker_receive_timeout),
          "unexpected source tracker timeout");
  };
  check_timeout(p, false);
  check_timeout(tiers, !priv);
  tiers.ti.reset();
  check_timeout(tiers, false);
  {
    auto plan = p;
    plan.trackers.clear();
    plan.tracker_tiers.clear();
    for (int i = 0; i < 11; ++i) {
      plan.trackers.push_back("udp://tracker" + std::to_string(i) + ".example.com:6969/announce");
      plan.tracker_tiers.push_back(i);
    }
    plan.trackers[8] += "?token=private";
    auto const source = plan;
    mg::PublicTrackers policy(true);
    S config;
    check(!policy.apply(plan, config) && !policy.injected(), "source trackers treated as injected");
    std::vector<std::string> backup;
    policy.try_standby([&](auto const& url) { backup.push_back(url); });
    if (priv) check(backup.empty(), "private fallback");
    else check(backup == std::vector<std::string>{plan.trackers[6], plan.trackers[7], plan.trackers[9], plan.trackers[10]},
               "standby must skip first batch and token URLs");
    check(!policy.has_standby(), "standby replayed");
    auto disabled_plan = source;
    mg::PublicTrackers disabled(false);
    S disabled_config;
    disabled.apply(disabled_plan, disabled_config);
    check(!disabled.has_standby(), "standby used without public tracker opt-in");
    if (!priv) {
      auto many = source;
      for (int i = 11; i < 40; ++i) {
        many.trackers.push_back("udp://tracker" + std::to_string(i) + ".example.com:6969/announce");
        many.tracker_tiers.push_back(i);
      }
      mg::PublicTrackers bounded(true);
      many.trackers[12] = many.trackers[11];
      S many_config;
      bounded.apply(many, many_config);
      std::vector<std::string> attempted;
      for (int round = 1; round <= 4; ++round) {
        bounded.try_standby([&](auto const& url) { attempted.push_back(url); });
        check(int(attempted.size()) == std::min(18, 6 * round), "unexpected tracker retry volume");
      }
      std::sort(attempted.begin(), attempted.end());
      check(std::adjacent_find(attempted.begin(), attempted.end()) == attempted.end(), "duplicate standby");
    }
    check(plan.trackers == source.trackers && config.get_bool(S::announce_to_all_trackers) == !priv &&
          !config.get_bool(S::announce_to_all_tiers), "changed tracker URL or unexpected fanout");
    if (!priv) {
      check(plan.tracker_tiers == std::vector<int>{0,0,0,0,0,0,6,6,8,9,9}, "unbounded or unsafe UDP group");
      if (flags == lt::create_torrent::v1_only) check_udp_batch(plan, config, dir);
      std::reverse(plan.trackers.begin(), plan.trackers.end());
    }
    policy.strip(plan);
    check(plan.trackers == source.trackers && plan.tracker_tiers == source.tracker_tiers, "temporary groups persisted");
    plan.tracker_tiers[1] = 0;
    check_timeout(plan, !priv);
    plan = source;
    plan.ti.reset();
    check_timeout(plan, false);
  }
  auto bare = lt::parse_magnet_uri(uri);
  bare.trackers.clear();
  bare.tracker_tiers.clear();
  mg::PublicTrackers disabled, late(true), selected(true);
  late.seal();
  check(!configure(disabled, bare) && !disabled.apply(bare, settings) && !configure(late, bare),
        "disabled or late update accepted");
  check(configure(selected, bare) && !configure(selected, bare), "magnet tracker snapshot was not single-use");
  auto online = bare;
  check(selected.apply(online, settings) && selected.using_selection() &&
        online.trackers == std::vector<std::string>{"http://tracker.dler.com/announce", "udp://tracker.dler.com:1/announce"} &&
        online.tracker_tiers == std::vector<int>{0, 0} && !settings.get_bool(lt::settings_pack::prefer_udp_trackers),
        "selected trackers lost priority");
  online.ti = p.ti;
  std::reverse(online.trackers.begin(), online.trackers.end());
  selected.strip(online);
  auto const restart = lt::write_resume_data_buf(online);
  auto const clean = lt::read_resume_data(restart);
  check(clean.trackers.empty() && clean.tracker_tiers.empty(), "dynamic trackers persisted in restart plan");
  mg::PublicTrackers after_restore(true);
  check(configure(after_restore, bare) && after_restore.apply(online, settings) == !priv,
        "privacy not rechecked after metadata restore");
  if (priv) bare.ti = p.ti;
  mg::PublicTrackers fallback(true);
  check(!fallback.configure(bare, false, "bad", 3) && !configure(fallback, bare), "invalid update replaced fallback");
  check(fallback.apply(bare, settings) == !priv, "tracker eligibility");
  check(priv ? bare.trackers.empty() : bare.trackers.size() == std::size(mg::trackers), "tracker count");
  check(!mg::PublicTrackers(true).apply(bare, settings), "duplicate public trackers");
  auto const check_policy = [](lt::add_torrent_params plan, bool restoring, bool parallel) {
    auto const urls = plan.trackers;
    auto const tiers = plan.tracker_tiers;
    S policy;
    check(!mg::PublicTrackers(true).apply(plan, policy, restoring), "existing trackers marked as injected");
    check(plan.trackers == urls && plan.tracker_tiers == tiers, "tracker list changed");
    check(policy.get_bool(S::announce_to_all_trackers) == parallel &&
          !policy.get_bool(S::announce_to_all_tiers), "unexpected tracker parallelism");
    check(parallel ? policy.get_int(S::stop_tracker_timeout) == 1 : !policy.has_val(S::stop_tracker_timeout),
          "unexpected tracker shutdown timeout");
  };
  check_policy(p, true, false);
  auto legacy = p;
  legacy.trackers.assign(std::rbegin(mg::trackers), std::rend(mg::trackers));
  legacy.tracker_tiers.assign(legacy.trackers.size(), 0);
  check_policy(legacy, false, false);
  check_policy(legacy, true, !priv);
  mg::PublicTrackers replacement(true), preserved(true);
  check(!configure(preserved, legacy) && configure(replacement, legacy, true) == !priv,
        "ambiguous legacy tracker ownership");
  check(replacement.apply(legacy, settings, true) == !priv, "legacy replacement eligibility");
  if (!priv) {
    check(legacy.trackers.size() == 2, "old fallback did not adopt new selection");
    replacement.strip(legacy);
    check(legacy.trackers.empty() && legacy.tracker_tiers.empty(), "replacement leaked into restart plan");
    legacy.trackers = bare.trackers;
    legacy.tracker_tiers = bare.tracker_tiers;
    check_policy(bare, true, false); // Metadata has not arrived.
    auto source = legacy;
    source.flags |= lt::torrent_flags::disable_dht;
    check_policy(source, true, false);
    source = legacy;
    source.tracker_tiers.back() = 1;
    check_policy(source, true, false);
    source = legacy;
    source.trackers.front() = source.trackers.back();
    check_policy(source, true, false);
    source.trackers.erase(source.trackers.begin());
    source.tracker_tiers.pop_back();
    check_policy(source, true, false);
    source.trackers.push_back("http://127.0.0.1/new");
    source.tracker_tiers.push_back(0);
    check_policy(source, true, false);
    auto const supplied = source.trackers;
    original.strip(source);
    check(source.trackers == supplied && source.tracker_tiers == legacy.tracker_tiers,
          "source tracker lost from plan");
    fallback.strip(bare);
    check(bare.trackers.empty() && bare.tracker_tiers.empty(), "injected trackers persisted");
    S restored;
    check(mg::PublicTrackers(true).apply(bare, restored, true) && restored.get_bool(S::announce_to_all_trackers) &&
          restored.get_int(S::stop_tracker_timeout) == 1, "fresh plan did not restore tracker policy");
  }
  p.save_path = dir;
  p.flags = lt::torrent_flags::paused | lt::torrent_flags::default_dont_download;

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

void verify_piece(std::string const& dir, int size, int payload, bool v1, bool v2, int index) {
  constexpr int block = lt::default_block_size;
  int const offset = index * size;
  lt::file_storage files;
  files.set_piece_length(size);
  files.add_file("test/video.mp4", offset + payload);
  if (payload < size) files.add_file("test/.pad/data", size - payload, lt::file_storage::flag_pad_file);
  files.set_num_pieces(index + 1);
  auto cache = std::make_shared<mg::Cache>(dir, page, size + 2 * page);
  std::vector<char> input(size);
  for (int i = 0; i < payload; ++i) input[i] = char((i + i / block + payload) % 251);
  cache->write(offset, input.data(), payload);
  cache->write(offset + size + page, input.data(), 1); // evict the entire piece
  auto const written = cache->written.load();
  if (payload == size && offset == 0) {
    // The old per-block loop on exactly the same cold backing.
    char scratch[block];
    for (int i = 0; i < size; i += block) cache->read(i, scratch, block);
    check(cache->backing_reads == size / block, "unexpected per-block read count");
  }
  auto const before = cache->backing_reads.load();
  lt::io_context io;
  auto disk = mg::make_storage(io, cache);
  auto storage = disk->new_torrent({files, {}, dir, {}, lt::storage_mode_sparse, {}, {}, v1, v2}, {});
  std::vector<lt::sha256_hash> hashes(v2 ? (payload + block - 1) / block : 0);
  auto const flags = v1 ? lt::disk_interface::v1_hash : lt::disk_job_flags_t{};
  bool completed = false;
  disk->async_hash(storage, lt::piece_index_t(index), hashes, flags,
    [&](lt::piece_index_t p, lt::sha1_hash const& value, lt::storage_error const& e) {
      check(!e && int(p) == index, "piece verification failed");
      if (v1) check(value == lt::hasher(input.data(), size).final(), "wrong v1 digest");
      for (int j = 0; j < int(hashes.size()); ++j) {
        int const pos = j * block;
        check(hashes[j] == lt::hasher256(input.data() + pos, std::min(block, payload - pos)).final(),
              "wrong v2 block digest");
      }
      completed = true;
    });
  disk->abort(true);
  io.run();
  check(completed && cache->resident == page && cache->written == written, "hashing modified the page cache");
  auto const pages = (offset % page + payload + page - 1) / page;
  check(cache->backing_reads - before == pages, "verification did not batch cold reads by page");
}

void verify_concurrently(std::filesystem::path const& dir) {
  namespace fs = std::filesystem;
  auto start = [&](char const* name, int size, int payload, bool v1, bool v2, int index = 0) {
    auto const folder = dir / name;
    fs::create_directory(folder);
    return std::async(std::launch::async, [=] {
      verify_piece(folder.u8string(), size, payload, v1, v2, index);
      fs::remove(folder);
    });
  };
  auto small = start("small", page, page, true, false);
  auto large = start("large", 4 * MiB, 4 * MiB, true, true);
  auto padded = start("hybrid", MiB, 2 * page + 713, true, true);
  auto tail = start("tail", page, 15117, false, true);
  auto split = start("unaligned", page + 17, page + 17, true, false, 1);
  small.get();
  large.get();
  padded.get();
  tail.get();
  split.get();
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

void bootstrap_policy() {
  using mg::discovery::Bootstrap;
  using Clock = mg::discovery::Clock;
  auto const start = Clock::now();
  {
    using mg::discovery::StartupDiscovery;
    StartupDiscovery search{start};
    auto at = [&](int seconds) { return start + std::chrono::seconds(seconds); };
    check(!search.due(at(1), true, false), "retried before routers could respond");
    for (int seconds : {2, 10, 24})
      check(search.due(at(seconds), true, false), "missing initial discovery");
    check(!search.due(at(44), true, false), "metadata lookup exceeded its retry budget");
    check(!StartupDiscovery::slow_header(false, 0), "idle player triggered startup discovery");
    check(!StartupDiscovery::slow_header(true, 512 * 1024), "healthy transfer still searching");
    bool const slow = StartupDiscovery::slow_header(true, 16 * 1024);
    check(!search.due(at(43), false, slow) && search.due(at(44), false, slow),
          "slow header with a cached tail needs a bounded retry");
    check(!search.due(at(68), false, false), "discovery continued after first byte");
    check(search.due(at(68), false, slow) && !search.due(at(100), false, slow), "startup retry budget");
  }
  auto const early = start + std::chrono::seconds(2);
  auto const late = start + std::chrono::seconds(4);
  Bootstrap policy;
  lt::session_params opts;
  auto const key = lt::settings_pack::dht_bootstrap_nodes;
  opts.settings.set_bool(lt::settings_pack::enable_dht, true);
  policy.prepare(opts, start);
  check(opts.settings.get_str(key) == Bootstrap::routers && !policy.fallback(late, 0, true), "cold routers");
  for (int i = 0; i < 8; ++i)
    opts.dht_state.nodes.emplace_back(lt::make_address("192.0.2." + std::to_string(i + 1)), 6881);
  policy.prepare(opts, start);
  check(opts.settings.get_str(key).empty() && !policy.fallback(early, 0, true), "waited for DNS on warm DHT");
  check(policy.fallback(late, 0, true) && !policy.fallback(late, 0, true), "stale DHT fallback must run once");
  policy.prepare(opts, start);
  check(!policy.fallback(early, 8, true) && !policy.fallback(late, 0, true), "healthy table restarted");
  policy.prepare(opts, start);
  check(!policy.fallback(late, 0, false), "private magnet attempted bootstrap");
  opts.settings.set_bool(lt::settings_pack::enable_dht, false);
  policy.prepare(opts, start);
  check(opts.settings.get_str(key).empty() && !policy.fallback(late, 0, true), "disabled DHT contacted routers");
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
  windows_routes();
  namespace fs = std::filesystem;
  auto const dir = fs::temp_directory_path() / ("mg-bt-replay-" + std::to_string(std::random_device{}()));
  check(fs::create_directory(dir), "could not reserve an empty directory");
  tracker_input();
  metadata(dir.u8string(), lt::create_torrent::v1_only);
  metadata(dir.u8string(), lt::create_torrent::v2_only);
  metadata(dir.u8string(), {});
  metadata(dir.u8string(), {}, true);
  bootstrap_policy();
  replay(dir.u8string());
  verify_concurrently(dir);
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
