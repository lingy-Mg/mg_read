// Native playback interface for the Dart session worker.
// API calls are serialized by the worker. libtorrent owns the network
// thread and the storage instance, and is destroyed before the cache.
#include "storage.hpp"
#include <libtorrent/alert_types.hpp>
#include <libtorrent/peer_info.hpp>
#include <libtorrent/session_stats.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/torrent_status.hpp>
#include <algorithm>
#include <chrono>
#include <map>
#include <stdexcept>
#include <sstream>

#ifdef _WIN32
#define API extern "C" __declspec(dllexport)
#else
#define API extern "C" __attribute__((visibility("default")))
#endif

namespace {
constexpr int MiB = 1024 * 1024;
using Opt = lt::settings_pack;
using Piece = lt::piece_index_t;
namespace flags = lt::torrent_flags;

struct Video {
  std::string path;
  std::int64_t offset;
  std::int64_t size;
};

struct Reader {
  std::int64_t start;
  std::int64_t cursor;
  bool streaming;
};

struct Window {
  int first, end;
};

struct Session {
  std::shared_ptr<mg::Cache> cache;
  int ahead = 0;
  int initial = 0;
  bool pressured = false;
  bool local = false;
  bool retried_lookup = false;
  std::chrono::steady_clock::time_point joined;
  lt::add_torrent_params params;
  std::unique_ptr<lt::session> network;
  lt::torrent_handle handle;
  std::string title, identity;
  std::vector<Video> files;
  int piece_size = 0;
  Video const* selected = nullptr;
  std::map<int, Reader> readers;
  std::map<int, int> deadlines;
  std::vector<Window> windows;

  void connect() {
    if (network) return;
    lt::session_params options;
    auto& settings = options.settings;
    bool const priv = params.ti && params.ti->priv();
    settings.set_bool(Opt::enable_lsd, false);
    settings.set_bool(Opt::enable_upnp, false);
    settings.set_bool(Opt::enable_natpmp, false);
    // A temporary empty request window (metadata, seeking or switching
    // episodes) is not the end of playback. Keep our existing seeds.
    settings.set_bool(Opt::close_redundant_connections, false);
    settings.set_int(Opt::min_reconnect_time, 3);
    settings.set_bool(Opt::enable_dht, !local && !priv);
    settings.set_bool(Opt::ssrf_mitigation, true);
    settings.set_int(Opt::connections_limit, ahead <= 24 * MiB ? 48 : 160);
    settings.set_int(Opt::connection_speed, 30);
    // A single slow 16 KiB block holds the entire (often multi-MiB) piece.
    // Reassign stalled requests before the player's range request times out.
    settings.set_int(Opt::request_timeout, 8);
    settings.set_int(Opt::piece_timeout, 12);
    settings.set_int(Opt::request_queue_time, 2);
    settings.set_int(Opt::whole_pieces_threshold, 2);
    settings.set_int(Opt::max_metadata_size, 8 * MiB);
    settings.set_int(Opt::max_piece_count, 524288);
    settings.set_int(Opt::max_queued_disk_bytes, MiB);
    settings.set_int(Opt::alert_mask, 0);
    settings.set_str(Opt::listen_interfaces, local ? "127.0.0.1:0" : "0.0.0.0:0,[::]:0");
    auto block = [&](char const* first, char const* last) {
      options.ip_filter.add_rule(lt::make_address(first), lt::make_address(last), lt::ip_filter::blocked);
    };
    if (local) {
      // Local integration fixtures serve several distinct peers on loopback.
      settings.set_bool(Opt::allow_multiple_connections_per_ip, true);
      settings.set_bool(Opt::enable_outgoing_utp, false);
      settings.set_str(Opt::outgoing_interfaces, "127.0.0.1");
      settings.set_str(Opt::dht_bootstrap_nodes, "");
      block("0.0.0.0", "126.255.255.255");
      block("128.0.0.0", "255.255.255.255");
      block("::", "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff");
    } else {
      if (!priv) settings.set_str(Opt::dht_bootstrap_nodes,
        "dht.libtorrent.org:25401,dht.transmissionbt.com:6881,router.bittorrent.com:6881");
      block("0.0.0.0", "0.255.255.255");
      block("10.0.0.0", "10.255.255.255");
      block("127.0.0.0", "127.255.255.255");
      block("169.254.0.0", "169.254.255.255");
      block("172.16.0.0", "172.31.255.255");
      block("192.168.0.0", "192.168.255.255");
      block("::", "::1");
      block("fc00::", "fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff");
      block("fe80::", "febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff");
    }
    if (priv) params.flags |= flags::disable_dht | flags::disable_lsd | flags::disable_pex;
    options.disk_io_constructor = [store = cache](lt::io_context& io, lt::settings_interface const&, lt::counters&) {
      return mg::make_storage(io, store);
    };
    network = std::make_unique<lt::session>(std::move(options));
    handle = network->add_torrent(params);
    joined = std::chrono::steady_clock::now();
    params = {};
  }

  void catalog(lt::torrent_info const& info) {
    auto const& fs = info.files_impl();
    if (fs.num_files() < 1 || fs.num_files() > 10000 || info.num_pieces() > 524288)
      throw std::invalid_argument("torrent too large");
    title = info.name();
    piece_size = fs.piece_length();
    std::ostringstream id;
    auto const& hashes = info.info_hashes();
    if (hashes.has_v2()) id << hashes.v2;
    else id << hashes.v1;
    identity = id.str();
    std::size_t bytes = 0;
    for (auto i : fs.file_range()) {
      if (fs.file_flags(i) & lt::file_storage::flag_symlink) throw std::invalid_argument("link");
      auto path = fs.file_path(i);
      bytes += path.size();
      if (path.size() > 4096 || bytes > 4 * MiB) throw std::invalid_argument("path");
      files.push_back({std::move(path), fs.file_offset(i), fs.pad_file_at(i) ? 0 : fs.file_size(i)});
    }
  }

  // The union matters: an mpv index probe (often the tail of an MP4) may
  // overlap an open-ended GET. Closing it must not cancel the active reader.
  void schedule() {
    std::map<int,int> next;
    std::vector<Window> wanted;
    std::vector<int> boundaries;
    for (auto const& w : windows) {
      boundaries.push_back(w.first);
      boundaries.push_back(w.end);
    }
    if (selected) {
      auto const last = int((selected->offset + selected->size - 1) / piece_size);
      auto const streams = std::count_if(readers.begin(), readers.end(), [](auto const& r) { return r.second.streaming; });
      for (auto const& [id, r] : readers) {
        // Keep short header/index probes cheap. Once the reader is consuming
        // sequential bytes, let ordinary peers fill a much wider window.
        int const bytes = r.streaming ? ahead / std::max(1, int(streams)) : std::min(ahead, 2 * MiB);
        int const first = int(r.cursor / piece_size);
        int const end = std::min(last + 1, first + (bytes + piece_size - 1) / piece_size);
        wanted.push_back({first, end});
        boundaries.push_back(first);
        boundaries.push_back(end);
        // Only the immediate runway uses deadlines. Applying thousands of
        // deadlines suppresses ordinary parallel piece selection.
        int const urgent = std::clamp(4 * MiB / piece_size, 2, 48);
        for (int n = 0; n < urgent && first + n < end; ++n) {
          auto [i, added] = next.emplace(first + n, 60 * n);
          if (!added) i->second = std::min(i->second, 60 * n);
        }
        // mpv commonly asks for the index at EOF immediately after reading
        // the header. Overlap that one piece with startup. A real tail
        // request supersedes this hint, and a seek drops it with the reader.
        if (!r.streaming && r.start == selected->offset && last >= end &&
            !pressured && piece_size <= ahead) {
          wanted.push_back({last, last + 1});
          boundaries.push_back(last);
          boundaries.push_back(last + 1);
          next.emplace(last, 250);
        }
      }
    }
    // Apply only changed intervals. Advancing by one small piece must not
    // resubmit the whole prefetch window to libtorrent on each HTTP read.
    std::sort(boundaries.begin(), boundaries.end());
    auto covers = [](std::vector<Window> const& ranges, int p) {
      return std::any_of(ranges.begin(), ranges.end(), [=](Window w) { return w.first <= p && p < w.end; });
    };
    std::vector<std::pair<Piece,lt::download_priority_t>> priorities;
    for (std::size_t i = 1; i < boundaries.size(); ++i) {
      int const start = boundaries[i - 1];
      bool const active = covers(wanted, start);
      if (active == covers(windows, start)) continue;
      for (int p = start; p < boundaries[i]; ++p)
        priorities.emplace_back(Piece(p), active ? lt::default_priority : lt::dont_download);
    }
    if (!priorities.empty()) handle.prioritize_pieces(priorities);
    windows.swap(wanted);
    for (auto const& [p, ms] : next) {
      auto old = deadlines.find(p);
      if (old == deadlines.end() || (ms == 0 && old->second != 0))
        handle.set_piece_deadline(Piece(p), ms);
    }
    for (auto const& [p, ms] : deadlines) {
      if (next.count(p)) continue;
      handle.reset_piece_deadline(Piece(p));
      if (covers(windows, p)) handle.piece_priority(Piece(p), lt::default_priority);
    }
    deadlines.swap(next);
  }

  void buffer(lt::torrent_status const& state, std::int64_t* stats) const {
    stats[5] = stats[6] = 0;
    if (!selected || readers.empty()) return;
    auto current = readers.rbegin();
    for (auto i = current; i != readers.rend(); ++i) {
      if (i->second.streaming) { current = i; break; }
    }
    auto const cursor = current->second.cursor;
    auto const end = selected->offset + selected->size;
    stats[6] = std::min<std::int64_t>(end - cursor, ahead);
    int piece = int(cursor / piece_size);
    while (piece < state.pieces.size() && state.pieces[Piece(piece)] && std::int64_t(piece) * piece_size < end) ++piece;
    stats[5] = std::max<std::int64_t>(0, std::min(end, std::int64_t(piece) * piece_size) - cursor);
  }

  // Use aggregate counters in production. Copying every remote peer's
  // piece bitmap twice a second would waste memory on large torrents.
  void counters(std::int64_t* stats) {
    static int const indices[] = {
      lt::find_metric_idx("peer.num_peers_down_requests"),
      lt::find_metric_idx("dht.dht_nodes"),
      lt::find_metric_idx("dht.dht_bytes_in"),
      lt::find_metric_idx("dht.dht_bytes_out")
    };
    std::vector<lt::alert*> alerts;
    network->pop_alerts(&alerts);
    for (auto* event : alerts) {
      if (auto* sample = lt::alert_cast<lt::session_stats_alert>(event)) {
        auto values = sample->counters();
        for (int i = 0; i < 4; ++i)
          if (indices[i] >= 0 && indices[i] < values.size()) stats[7 + i] = values[indices[i]];
      }
    }
    network->post_session_stats();
    if (local) {
      std::vector<lt::peer_info> peers;
      handle.get_peer_info(peers);
      stats[7] = std::count_if(peers.begin(), peers.end(), [](auto const& p) {
        return p.payload_down_speed > 0 && p.download_queue_length > 0;
      });
    }
  }
};
} // namespace

API Session* mg_bt_create(char const* data, int length, char const* directory, int memory,
                          int ahead, std::int64_t disk, int local) noexcept try {
  auto s = std::make_unique<Session>();
  s->cache = std::make_shared<mg::Cache>(directory, std::clamp(memory, 8 * MiB, 256 * MiB), disk);
  s->ahead = s->initial = std::clamp(ahead, MiB, 192 * MiB);
  s->local = local != 0;
  auto& p = s->params;
  if (length == 0) {
    p = lt::parse_magnet_uri(data);
  } else {
    lt::load_torrent_limits limits;
    limits.max_buffer_size = 8 * MiB;
    limits.max_pieces = 524288;
    limits.max_decode_depth = 50;
    limits.max_directory_depth = 40;
    limits.max_decode_tokens = 500000;
    p = lt::load_torrent_buffer({data, length}, limits);
    s->catalog(*p.ti);
  }
  if (p.trackers.size() > 128 || p.peers.size() > 128) return nullptr;
  p.url_seeds.clear();
  p.dht_nodes.clear();
  p.save_path = directory;
  p.file_priorities.clear();
  p.flags = flags::default_dont_download | flags::apply_ip_filter | flags::disable_lsd;
  if (!p.ti) s->connect(); // .torrent selection can be performed entirely offline.
  return s.release();
} catch (...) { return nullptr; }

API int mg_bt_poll(Session* s, std::int64_t* stats) noexcept try {
  if (s->cache->failed) return -2;
  if (s->pressured) s->cache->pressure();
  if (s->network) {
    auto const state = s->handle.status(lt::torrent_handle::query_pieces);
    if (state.errc) return -1;
    if (s->files.empty() && state.has_metadata) {
      auto info = s->handle.torrent_file();
      if (info) s->catalog(*info);
    }
    stats[0] = state.download_payload_rate;
    stats[1] = state.num_peers;
    stats[2] = state.total_done;
    stats[3] = s->cache->written;
    stats[4] = s->cache->resident;
    s->buffer(state, stats);
    s->counters(stats);
    // A cold DHT can receive the initial lookup before any routing buckets
    // have filled. Retry once when there are routes and still no peers.
    if (!s->local && !s->retried_lookup && stats[8] >= 8 && !state.num_peers &&
        std::chrono::steady_clock::now() - s->joined > std::chrono::seconds(12)) {
      s->retried_lookup = true;
      s->handle.force_dht_announce();
    }
  }
  return int(s->files.size());
} catch (...) { return -1; }

API char const* mg_bt_name(Session* s, int index) noexcept {
  if (index == -2) return s->identity.c_str();
  if (index == -1) return s->title.c_str();
  return index >= 0 && index < int(s->files.size()) ? s->files[index].path.c_str() : "";
}
API std::int64_t mg_bt_size(Session* s, int index) noexcept {
  return index >= 0 && index < int(s->files.size()) ? s->files[index].size : 0;
}
API int mg_bt_select(Session* s, int index) noexcept try {
  if (mg_bt_size(s, index) <= 0 || s->cache->failed) return 0;
  auto const first = int(s->files[index].offset / s->piece_size);
  if (!s->network) {
    // Start a .torrent with a wanted piece, even before the asynchronous
    // initial file check. Otherwise it can announce as a finished torrent.
    s->params.piece_priorities.assign(first + 1, lt::dont_download);
    s->params.piece_priorities[first] = lt::top_priority;
  }
  s->connect();
  s->readers.clear();
  s->schedule();
  s->selected = &s->files[index];
  s->ahead = s->initial;
  s->windows.push_back({first, first + 1});
  s->handle.set_piece_deadline(Piece(first), 0);
  s->deadlines.emplace(first, 0);
  return 1;
} catch (...) { return 0; }

API int mg_bt_read(Session* s, int reader, std::int64_t pos, char* output, int capacity) noexcept try {
  auto const* file = s->selected;
  if (!file || s->cache->failed || pos < 0 || pos >= file->size || capacity <= 0) return -1;
  auto offset = file->offset + pos;
  int piece = int(offset / s->piece_size);
  auto [it, added] = s->readers.try_emplace(reader, Reader{offset, offset, false});
  auto& r = it->second;
  auto const previous = r.cursor;
  auto const expand = !r.streaming && offset - r.start >= MiB / 2;
  r.cursor = offset;
  if (expand) r.streaming = true;
  if (added || previous / s->piece_size != piece || expand) s->schedule();
  if (!s->handle.have_piece(Piece(piece))) return 0;
  int n = int(std::min<std::int64_t>({capacity, file->size - pos, s->piece_size - offset % s->piece_size}));
  s->cache->read(offset, output, n);
  return n;
} catch (...) { return -1; }

API void mg_bt_cancel(Session* s, int reader) noexcept try {
  if (s->readers.erase(reader)) s->schedule();
} catch (...) {}
API void mg_bt_window(Session* s, int bytes) noexcept try {
  if (s->pressured) return;
  int const next = std::clamp(bytes, MiB, 192 * MiB);
  if (s->ahead == next) return;
  s->ahead = next;
  s->schedule();
} catch (...) {}
API void mg_bt_pressure(Session* s) noexcept try {
  s->pressured = true;
  s->initial = s->ahead = std::min(s->ahead, 4 * MiB);
  s->schedule();
  s->cache->pressure();
} catch (...) {}
API void mg_bt_close(Session* s) noexcept { delete s; }
