// Native playback interface for the Dart session worker.
// API calls are serialized by the worker. libtorrent owns the network
// thread and the storage instance, and is destroyed before the cache.
#include "storage.hpp"
#include "discovery.hpp"
#include "trackers.hpp"
#include <boost/asio/post.hpp>
#include <boost/asio/thread_pool.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/write_resume_data.hpp>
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
  int verified = -1;
};

struct Window {
  int first, end;
  lt::download_priority_t priority = lt::default_priority;
};

struct Transfer {
  std::atomic<std::int64_t> stored{0};
  std::atomic<bool> failed{false}, cancelled{false}, checking{false};
  std::atomic<int> pending{0};
  std::vector<int> restored;
};

struct Download {
  int gap;
  std::vector<bool> queued;
  std::shared_ptr<Transfer> transfer = std::make_shared<Transfer>();
  int accounted = 0;
};

// Save only torrent metadata, hash layers and the original announce list.
// Never trust persisted file paths, flags, peers or piece ownership. Only
// Cache::restore_pieces can establish ownership in a new process.
lt::add_torrent_params metadata_only(lt::add_torrent_params data) {
  lt::add_torrent_params result;
  result.ti = std::move(data.ti);
  if (!result.ti) throw std::invalid_argument("missing torrent metadata");
  result.info_hashes = result.ti->info_hashes();
  result.trackers = std::move(data.trackers);
  result.tracker_tiers = std::move(data.tracker_tiers);
  result.merkle_trees = std::move(data.merkle_trees);
  result.merkle_tree_mask = std::move(data.merkle_tree_mask);
  result.verified_leaf_hashes = std::move(data.verified_leaf_hashes);
  return result;
}

// A new Range starts at the demuxer's byte offset, not at a piece boundary.
// If its small probe straddles two large pieces, the first piece alone may
// yield only a few KiB. Start both before waiting for either to verify.
constexpr int probe_bytes = 2 * MiB;
constexpr bool split_probe(std::int64_t cursor, int piece_size, int ahead) {
  return piece_size >= probe_bytes && piece_size <= ahead / 2 &&
         piece_size - cursor % piece_size < probe_bytes;
}
static_assert(split_probe(5LL * 1024 * MiB - 105 * 1024, 16 * MiB, 64 * MiB));
static_assert(!split_probe(14 * MiB, 16 * MiB, 64 * MiB));
static_assert(!split_probe(15 * MiB, 16 * MiB, 24 * MiB));

// One short-lived, RAM-only handoff between independent playback sessions.
// No torrent handle, file or network thread survives the old session.
struct Replay {
  std::chrono::steady_clock::time_point expires{};
  lt::info_hash_t hashes;
  lt::typed_bitfield<Piece> verified;
  mg::Cache::Pages pages;
};
std::mutex replay_mutex;
Replay replay;

void clear_replay() {
  std::lock_guard<std::mutex> lock(replay_mutex);
  replay = {};
}

struct Session {
  std::shared_ptr<mg::Cache> cache;
  int ahead = 0;
  int initial = 0;
  bool pressured = false;
  bool local = false;
  mg::PublicTrackers public_trackers;
  int down_limit = 0, up_limit = 0, peer_limit = 0;
  std::int64_t uploaded = 0;
  int upload_rate = 0;
  mg::discovery::StartupDiscovery discovery;
  mg::discovery::Bootstrap bootstrap;
  std::chrono::steady_clock::time_point next_tracker_batch;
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
  std::map<int, Download> downloads;
  std::unique_ptr<boost::asio::thread_pool> writer;
  std::vector<char> plan;
  std::int64_t total_size = 0;
  bool restoring = false;
  std::deque<int> recently_read;

  void resume() {
    std::lock_guard<std::mutex> lock(replay_mutex);
    if (replay.pages.empty()) return;
    Replay saved = std::move(replay);
    replay = {};
    if (!params.ti || params.ti->priv() || saved.hashes != params.ti->info_hashes() ||
        saved.expires <= std::chrono::steady_clock::now() ||
        saved.verified.size() != params.ti->num_pieces() ||
        saved.pages.size() * saved.pages.begin()->second.size() > std::size_t(cache->replay_limit())) return;
    cache->restore(std::move(saved.pages));
    params.have_pieces = std::move(saved.verified);
  }

  ~Session() noexcept {
    for (auto const& item : downloads) item.second.transfer->cancelled = true;
    if (writer) writer->join();
    if (!network || local || pressured || files.empty() || cache->failed) return;
    mg::remember(handle, *network, false);
    try {
      auto const info = handle.torrent_file();
      if (!selected || !info || info->priv() || !cache->replay_limit() ||
          piece_size < 256 * 1024 || piece_size % (256 * 1024)) return;
      auto const status = handle.status(lt::torrent_handle::query_pieces);
      if (status.errc || status.pieces.size() != info->num_pieces()) return;
      network.reset(); // drain the disk worker before detaching its pages
      if (cache->failed) return;
      Replay next;
      next.hashes = info->info_hashes();
      next.verified.resize(info->num_pieces(), false);
      auto const first = int(selected->offset / piece_size);
      auto const last = int((selected->offset + selected->size - 1) / piece_size);
      auto save = [&](int p) {
        if (p < first || p > last || !status.pieces[Piece(p)] || next.verified[Piece(p)]) return;
        if (cache->take_piece(next.pages, std::int64_t(p) * piece_size, info->piece_size(Piece(p))))
          next.verified.set_bit(Piece(p));
      };
      save(first);
      save(last);
      for (int p : recently_read) save(p);
      if (next.pages.empty()) return;
      next.expires = std::chrono::steady_clock::now() + std::chrono::minutes(2);
      std::lock_guard<std::mutex> lock(replay_mutex);
      replay = std::move(next);
    } catch (...) {} // teardown must also succeed under memory pressure
  }

  void configure_limits(lt::settings_pack& settings) const {
    settings.set_int(Opt::connections_limit, peer_limit ? peer_limit : (cache->constrained() ? 48 : 160));
    settings.set_int(Opt::download_rate_limit, down_limit);
    settings.set_int(Opt::upload_rate_limit, up_limit);
  }

  void connect() {
    if (network) return;
    lt::session_params options;
    auto& settings = options.settings;
#ifdef MG_BT_QB_IDENTITY_TEST
    // Capture from qBittorrent Enhanced 5.2.4.10. The remaining 12 bytes
    // of the peer ID are generated independently for every torrent.
    settings.set_str(Opt::user_agent, "qBittorrent Enhanced/5.2.4.10");
    settings.set_str(Opt::peer_fingerprint, "-qB524A-");
#endif
    bool const priv = params.ti && params.ti->priv();
    settings.set_bool(Opt::enable_lsd, false);
    // A temporary empty request window (metadata, seeking or switching
    // episodes) is not the end of playback. Keep our existing seeds.
    settings.set_bool(Opt::close_redundant_connections, false);
    settings.set_int(Opt::min_reconnect_time, 3);
    settings.set_bool(Opt::enable_dht, !local && !priv);
    settings.set_bool(Opt::ssrf_mitigation, true);
    // Connection capacity is a device constraint. A short prefetch window
    // (e.g. a low bitrate video) must not artificially shrink the peer pool.
    bool const constrained = cache->constrained();
    configure_limits(settings);
    settings.set_int(Opt::connection_speed, constrained ? 30 : 60);
    settings.set_int(Opt::torrent_connect_boost, constrained ? 30 : 60);
    // Bound the send buffers per unchoked peer. An active download can
    // upload verified blocks without starting a second session or seeder.
    settings.set_int(Opt::unchoke_slots_limit, constrained ? 4 : 12);
    settings.set_int(Opt::send_buffer_low_watermark, constrained ? 32 * 1024 : 64 * 1024);
    settings.set_int(Opt::send_buffer_watermark, constrained ? 256 * 1024 : MiB);
    settings.set_int(Opt::peer_connect_timeout, 7);
    // A single slow 16 KiB block holds the entire (often multi-MiB) piece.
    // Reassign stalled requests before the player's range request times out.
    settings.set_int(Opt::request_timeout, 5);
    settings.set_int(Opt::piece_timeout, 8);
    settings.set_int(Opt::request_queue_time, 1);
    settings.set_int(Opt::max_out_request_queue, constrained ? 512 : 2048);
    settings.set_bool(Opt::strict_end_game_mode, false);
    settings.set_int(Opt::whole_pieces_threshold, 0);
    // The default cold picker ignores rarity for its first four pieces.
    // Use the priority-aware picker from the first request, so idle peers
    // help the header before selecting a speculative index or bulk data.
    settings.set_int(Opt::initial_picker_threshold, 0);
    settings.set_int(Opt::max_metadata_size, mg::discovery::max_metadata);
    settings.set_int(Opt::max_piece_count, 524288);
    settings.set_int(Opt::max_queued_disk_bytes, MiB);
    settings.set_int(Opt::alert_mask, 0);
    settings.set_str(Opt::listen_interfaces, local ? "127.0.0.1:0" : "0.0.0.0:0,[::]:0");
    auto block = [&](char const* first, char const* last) {
      options.ip_filter.add_rule(lt::make_address(first), lt::make_address(last), lt::ip_filter::blocked);
    };
    if (local) {
      // Local integration fixtures serve several distinct peers on loopback.
      params.flags |= flags::disable_dht | flags::disable_pex;
      settings.set_bool(Opt::allow_multiple_connections_per_ip, true);
      settings.set_bool(Opt::enable_outgoing_utp, false);
      settings.set_bool(Opt::enable_incoming_utp, false);
      settings.set_str(Opt::outgoing_interfaces, "127.0.0.1");
      block("0.0.0.0", "126.255.255.255");
      block("128.0.0.0", "255.255.255.255");
      block("::", "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff");
    } else {
      // Keep libtorrent's default ut_pex plugin and ut_holepunch negotiation.
      // A failed direct connection can rendezvous through a mutual peer.
      settings.set_bool(Opt::enable_incoming_tcp, true);
      settings.set_bool(Opt::enable_outgoing_tcp, true);
      settings.set_bool(Opt::enable_incoming_utp, true);
      settings.set_bool(Opt::enable_outgoing_utp, true);
      settings.set_int(Opt::utp_connect_timeout, 1000);
      settings.set_int(Opt::utp_syn_resends, 1);
      settings.set_int(Opt::dht_search_branching, 12);
      settings.set_int(Opt::dht_upload_rate_limit, 32000);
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
    if (!local && !pressured) {
      mg::recall(params, options, local);
      if (!restoring) resume();
    }
    bootstrap.prepare(options, mg::discovery::Clock::now());
    // A magnet with unknown privacy must wait for its metadata. libtorrent
    // owns both router mappings and removes them with this session.
    bool const map_ports = !local && params.ti && !params.ti->priv();
    settings.set_bool(Opt::enable_upnp, map_ports);
    settings.set_bool(Opt::enable_natpmp, map_ports);
    public_trackers.apply(params, settings, restoring);
    public_trackers.protect(options.ip_filter);
    options.disk_io_constructor = [store = cache](lt::io_context& io, lt::settings_interface const&, lt::counters&) {
      return mg::make_storage(io, store);
    };
    network = std::make_unique<lt::session>(std::move(options));
    if (local) {
      // libtorrent exempts loopback peers from global limits by default.
      // Exercise the same rate and unchoke policy as a public swarm in QA.
      lt::ip_filter classes;
      classes.add_rule(lt::make_address("127.0.0.0"), lt::make_address("127.255.255.255"),
                       1u << static_cast<std::uint32_t>(lt::session::global_peer_class_id));
      network->set_peer_class_filter(classes);
    }
    handle = network->add_torrent(params);
    discovery.last = std::chrono::steady_clock::now();
    next_tracker_batch = discovery.last + std::chrono::seconds(5);
    params = {};
  }

  void catalog(lt::torrent_info const& info) {
    auto const& fs = info.files_impl();
    if (fs.num_files() < 1 || fs.num_files() > 10000 || info.num_pieces() > 524288)
      throw std::invalid_argument("torrent too large");
    title = info.name();
    piece_size = fs.piece_length();
    total_size = fs.total_size();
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
      for (auto const& [id, r] : readers) {
        // mpv can leave the old connection backpressured during a seek.
        // Keep its requested piece available, but move all speculative
        // downloads and deadlines to the newest Range until it closes.
        bool const latest = id == readers.rbegin()->first;
        int const first = int(r.cursor / piece_size);
        bool const split = latest && !r.streaming && first < last && !pressured &&
                           !cache->constrained() && split_probe(r.cursor, piece_size, ahead);
        int const bytes = r.streaming ? ahead : std::min(ahead, probe_bytes);
        int const count = split ? 2 : (bytes + piece_size - 1) / piece_size;
        int const end = latest ? std::min(last + 1, first + count) : first + 1;
        wanted.push_back({first, end});
        boundaries.push_back(first);
        boundaries.push_back(end);
        if (!latest) continue;
        // Only the immediate runway uses deadlines. Applying thousands of
        // deadlines suppresses ordinary parallel piece selection.
        int const urgent = std::clamp(4 * MiB / piece_size, r.streaming || split ? 2 : 1, 48);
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
          // Large tail probes can cost a second full piece before the
          // first bytes are playable. Allow spare peers to fetch the tail,
          // but reserve urgent requests for the header until a real seek.
          if (piece_size <= probe_bytes) next.emplace(last, 250);
        }
      }
    }
    // Background work follows the first hole, independently of the latest
    // Range. It never acquires a playback deadline or moves its cursor.
    for (auto const& [index, job] : downloads) {
      auto const& file = files[index];
      auto const end = int((file.offset + file.size - 1) / piece_size) + 1;
      if (job.gap >= end) continue;
      // Keep nearby writes clustered. If the first gap is rare or slow,
      // allow idle peers to fetch other pieces of this file only. Both
      // priorities stay below the reader and its short deadline window.
      int const bytes = pressured ? 4 * MiB : cache->constrained() ? 24 * MiB
                                    : std::clamp(ahead, 96 * MiB, 192 * MiB);
      int const near_end = std::min(end, job.gap + std::max(2, bytes / piece_size));
      wanted.push_back({job.gap, near_end, lt::download_priority_t{2}});
      boundaries.push_back(job.gap);
      boundaries.push_back(near_end);
      if (near_end < end) {
        wanted.push_back({near_end, end, lt::low_priority});
        boundaries.push_back(end);
      }
    }
    // Apply only changed intervals. Advancing by one small piece must not
    // resubmit the whole prefetch window to libtorrent on each HTTP read.
    std::sort(boundaries.begin(), boundaries.end());
    auto priority = [](std::vector<Window> const& ranges, int p) {
      auto result = lt::dont_download;
      for (auto const& w : ranges)
        if (w.first <= p && p < w.end) result = std::max(result, w.priority);
      return result;
    };
    std::vector<std::pair<Piece,lt::download_priority_t>> priorities;
    // libtorrent 2.1 resets a deadline to low_priority. Reset first so
    // dropping the old interval below really leaves it at dont_download.
    // Install new deadlines last to cancel stale in-flight requests on seek.
    for (auto const& [p, ms] : deadlines) {
      if (next.count(p)) continue;
      handle.reset_piece_deadline(Piece(p));
      priorities.emplace_back(Piece(p), priority(wanted, p));
    }
    for (std::size_t i = 1; i < boundaries.size(); ++i) {
      int const start = boundaries[i - 1];
      auto const active = priority(wanted, start);
      if (active == priority(windows, start)) continue;
      for (int p = start; p < boundaries[i]; ++p)
        priorities.emplace_back(Piece(p), active);
    }
    if (!priorities.empty()) handle.prioritize_pieces(priorities);
    windows.swap(wanted);
    for (auto const& [p, ms] : next) {
      auto old = deadlines.find(p);
      if (old == deadlines.end() || (ms == 0 && old->second != 0))
        handle.set_piece_deadline(Piece(p), ms);
    }
    deadlines.swap(next);
  }

  void update_downloads(lt::torrent_status const& state) {
    bool moved = false;
    for (auto& [index, job] : downloads) {
      auto const& file = files[index];
      auto const end = file.offset + file.size;
      auto const last = int((end - 1) / piece_size);
      // num_pieces is the total verified count for the entire torrent.
      // Even with multiple files it is an upper bound for this job. Stop
      // once we've found all those pieces, resuming at the first gap.
      if (state.pieces.size() <= last || job.transfer->failed) continue;
      for (int p = job.gap; p <= last && job.accounted < state.num_pieces; ++p) {
        // Backpressure on the journal queue, independent of network speed.
        // Unscheduled pieces stay eligible on the next poll.
        if (job.transfer->pending >= 256) break;
        if (job.queued[p] || !state.pieces[Piece(p)]) continue;
        auto const start = std::int64_t(p) * piece_size;
        auto const count = std::min(end, start + piece_size) - std::max(file.offset, start);
        job.queued[p] = true;
        ++job.accounted;
        ++job.transfer->pending;
        // One bounded, serialized disk writer per active session. The network
        // thread and the Range isolate never wait for journal writes.
        boost::asio::post(*writer, [store = cache, active = job.transfer, offset = file.offset,
                                   p, count, piece = piece_size, total = total_size, id = identity] {
          if (!active->cancelled && !active->failed) {
            try {
              store->persist_piece(offset, p, piece, total, id);
              active->stored += count;
            } catch (...) { active->failed = true; }
          }
          --active->pending;
        });
      }
      auto const previous = job.gap;
      while (job.gap <= last && job.queued[job.gap]) ++job.gap;
      moved |= job.gap != previous;
    }
    if (moved) schedule();
  }

  void buffer(lt::torrent_status const& state, std::int64_t* stats) const {
    stats[5] = stats[6] = 0;
    if (!selected || readers.empty()) return;
    auto const cursor = readers.rbegin()->second.cursor;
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
                          int ahead, std::int64_t disk, int mode) noexcept try {
  auto s = std::make_unique<Session>();
  s->cache = std::make_shared<mg::Cache>(directory, std::clamp(memory, 8 * MiB, 256 * MiB), disk);
  s->ahead = s->initial = std::clamp(ahead, MiB, 192 * MiB);
  s->local = mode == 1;
  s->public_trackers = mg::PublicTrackers(mode == 2);
  auto& p = s->params;
  if (length == 0) {
    p = lt::parse_magnet_uri(data);
    std::ostringstream key;
    if (p.info_hashes.has_v2()) key << p.info_hashes.v2;
    else key << p.info_hashes.v1;
    s->identity = key.str();
  } else {
    lt::load_torrent_limits limits;
    limits.max_buffer_size = 8 * MiB;
    limits.max_pieces = 524288;
    limits.max_decode_depth = 50;
    limits.max_directory_depth = 40;
    limits.max_decode_tokens = 500000;
    if (length < 0) {
      if (length < -32 * MiB) return nullptr;
      limits.max_buffer_size = 32 * MiB;
      p = metadata_only(lt::read_resume_data(lt::span<char const>(data, -length), limits));
      s->restoring = true;
    } else {
      p = lt::load_torrent_buffer({data, length}, limits);
    }
    s->catalog(*p.ti);
  }
  if (p.trackers.size() > 128 || p.peers.size() > 128) return nullptr;
  p.url_seeds.clear();
  p.dht_nodes.clear();
  p.save_path = directory;
  p.file_priorities.clear();
  p.flags = flags::default_dont_download | flags::apply_ip_filter | flags::disable_lsd;
  return s.release();
} catch (...) { return nullptr; }

// A single, length-delimited snapshot from the worker. Invalid input leaves
// the built-in fallback in place. Never reconfigure an active transfer.
API int mg_bt_trackers(Session* s, char const* data, int length) noexcept try {
  if (!s || s->network || s->local) return 0;
  return s->public_trackers.configure(s->params, s->restoring, data, length) ? 1 : 0;
} catch (...) { return 0; }

// The worker can restore metadata before the first poll. Even offline the
// file picker is then usable, and opening it never downloads video pieces.
API int mg_bt_restore(Session* s, char const* bytes, int size) noexcept try {
  if (s->network || s->params.ti || s->local || !bytes || size <= 0) return 0;
  auto ti = mg::discovery::parse({bytes, size}, s->params.info_hashes);
  if (!ti) return 0;
  s->catalog(*ti);
  s->params.ti = std::move(ti);
  return 1;
} catch (...) { s->files.clear(); return 0; }

API int mg_bt_info(Session* s, char* bytes, int capacity) noexcept try {
  if (!s->network || s->local || s->pressured || s->files.empty()) return 0;
  auto const ti = s->handle.torrent_file();
  if (!ti || ti->priv()) return 0;
  auto const info = ti->info_section();
  if (info.empty() || info.size() > mg::discovery::max_metadata) return 0;
  if (!bytes) return int(info.size());
  if (capacity < info.size()) return 0;
  std::copy(info.begin(), info.end(), bytes);
  return int(info.size());
} catch (...) { return 0; }

// Keep limits when metadata is still being prepared. Changes made after
// connect are applied to the existing session, without dropping connections.
API void mg_bt_limits(Session* s, int down_kib, int up_kib, int peers) noexcept try {
  auto bytes = [](int kib) { return std::clamp(kib, 0, 2097151) * 1024; };
  s->down_limit = bytes(down_kib);
  s->up_limit = bytes(up_kib);
  s->peer_limit = peers <= 0 ? 0 : std::clamp(peers, 16, 256);
  if (s->network) {
    lt::settings_pack limits;
    s->configure_limits(limits);
    s->network->apply_settings(limits);
  }
} catch (...) {}

API std::int64_t mg_bt_uploaded(Session* s) noexcept { return s->uploaded; }
API int mg_bt_up_rate(Session* s) noexcept { return s->upload_rate; }
API std::int64_t mg_bt_payload(Session* s) noexcept try {
  return s->network ? s->handle.status({}).total_payload_download : 0;
} catch (...) { return -1; }

static int poll_session(Session* s, std::int64_t* stats, bool extended) noexcept try {
  s->public_trackers.seal();
  if (s->cache->failed) return -2;
  if (s->pressured) s->cache->pressure();
  if (!s->network && !s->params.ti) s->connect();
  if (s->network) {
    // Building a full piece map is linear in torrent size. During metadata
    // browsing and after detaching the last consumer only counters are needed.
    auto const query = s->readers.empty() && s->downloads.empty()
        ? lt::status_flags_t{} : lt::torrent_handle::query_pieces;
    auto const state = s->handle.status(query);
    if (state.errc) return -1;
    bool allow_dht = !s->local && !(state.flags & flags::disable_dht);
    if (s->files.empty() && state.has_metadata) {
      auto info = s->handle.torrent_file();
      if (info) {
        if (info->priv()) {
          allow_dht = false;
          if (s->public_trackers.injected()) s->handle.replace_trackers({});
          s->handle.set_flags(flags::disable_dht | flags::disable_lsd | flags::disable_pex);
          // The privacy flag may only become known after magnet resolution.
          // Stop session-wide DHT traffic for the rest of this private task.
          lt::settings_pack private_settings;
          private_settings.set_bool(Opt::enable_dht, false);
          s->network->apply_settings(private_settings);
        } else if (!s->local) {
          lt::settings_pack mappings;
          mappings.set_bool(Opt::enable_upnp, true);
          mappings.set_bool(Opt::enable_natpmp, true);
          s->network->apply_settings(mappings);
        }
        s->catalog(*info);
      }
    }
    stats[0] = state.download_payload_rate;
    s->uploaded = state.total_payload_upload;
    s->upload_rate = state.upload_payload_rate;
    stats[1] = state.num_peers;
    if (extended) {
      stats[11] = state.list_peers;
      stats[12] = state.num_seeds;
    }
    stats[2] = state.total_done;
    stats[3] = s->cache->written;
    stats[4] = s->cache->resident;
    s->buffer(state, stats);
    s->update_downloads(state);
    s->counters(stats);
    auto const now = std::chrono::steady_clock::now();
    // Only the worker's priming reader has ID 0. Once its first verified
    // byte is available, leave subsequent probes and seeks to the player.
    auto const prime = s->readers.find(0);
    bool const slow = mg::discovery::StartupDiscovery::slow_header(
        prime != s->readers.end() && prime->second.verified < 0, state.download_payload_rate);
    if (!s->local && allow_dht && !s->readers.empty() && (state.total_payload_download == 0 || slow) &&
        s->public_trackers.has_standby() && now >= s->next_tracker_batch) {
      s->next_tracker_batch = now + std::chrono::seconds(5);
      // Target only the unused backup URLs. Keep normal minimum intervals.
      auto const trackers = s->handle.trackers();
      s->public_trackers.try_standby([&](std::string const& url) {
        auto it = std::find_if(trackers.begin(), trackers.end(), [&](auto const& t) { return t.url == url; });
        if (it != trackers.end() && mg::tracker_detail::untried(*it, state.info_hashes))
          s->handle.force_reannounce(0, url);
      });
    }
    if (s->bootstrap.fallback(now, stats[8], allow_dht)) {
      lt::settings_pack fallback;
      fallback.set_str(Opt::dht_bootstrap_nodes, mg::discovery::Bootstrap::routers);
      s->network->apply_settings(fallback);
    }
    // Early lookups can race DHT bootstrap. A few connected but stalled
    // peers should not suppress discovery before the first piece arrives.
    bool const initial = (state.total_done == 0 || (!s->downloads.empty() && state.total_payload_download == 0)) &&
                         (state.num_peers < 4 || state.download_payload_rate < 256 * 1024);
    if (allow_dht && stats[8] > 0 && s->discovery.due(now, initial, slow)) {
      s->handle.force_dht_announce();
    }
  }
  return int(s->files.size());
} catch (...) { return -1; }

// Older workers allocate exactly 11 counters. Keep that ABI for existing hosts.
API int mg_bt_poll(Session* s, std::int64_t* stats) noexcept {
  return poll_session(s, stats, false);
}

API int mg_bt_poll_v2(Session* s, std::int64_t* stats) noexcept {
  return poll_session(s, stats, true);
}

API char const* mg_bt_name(Session* s, int index) noexcept {
  if (index == -2) return s->identity.c_str();
  if (index == -1) return s->title.c_str();
  return index >= 0 && index < int(s->files.size()) ? s->files[index].path.c_str() : "";
}
API std::int64_t mg_bt_size(Session* s, int index) noexcept {
  return index >= 0 && index < int(s->files.size()) ? s->files[index].size : 0;
}

// This transient restart descriptor lives only in the app-private job folder.
API int mg_bt_plan(Session* s, char* bytes, int capacity) noexcept try {
  if (!bytes) {
    auto data = s->network ? s->handle.get_resume_data(lt::torrent_handle::save_info_dict) : s->params;
    s->public_trackers.strip(data);
    s->plan = lt::write_resume_data_buf(metadata_only(std::move(data)));
    if (s->plan.size() > 32 * MiB) { s->plan.clear(); return 0; }
    return int(s->plan.size());
  }
  if (capacity < int(s->plan.size())) return 0;
  auto const n = int(s->plan.size());
  std::copy(s->plan.begin(), s->plan.end(), bytes);
  std::vector<char>().swap(s->plan);
  return n;
} catch (...) { return 0; }

// Paths are generated exclusively by the host. No torrent path goes to disk.
API int mg_bt_save(Session* s, int index, char const* temporary) noexcept try {
  if (!temporary || mg_bt_size(s, index) <= 0 || s->downloads.count(index)) return 0;
  auto const& file = s->files[index];
  bool const restore = s->restoring && !s->network;
  if (!s->cache->begin_save(file.offset, file.size, temporary, restore)) return -1;
  auto const first = int(file.offset / s->piece_size);
  int const pieces = int((s->total_size - 1) / s->piece_size + 1);
  if (!s->writer) s->writer = std::make_unique<boost::asio::thread_pool>(1);
  auto& job = s->downloads.emplace(index, Download{first, std::vector<bool>(pieces)}).first->second;
  if (restore) {
    // Only the disk worker touches the restored list until checking clears.
    // Do not connect or publish the session before rechecking the journal.
    job.transfer->checking = true;
    boost::asio::post(*s->writer, [active = job.transfer, store = s->cache, offset = file.offset,
                                  piece = s->piece_size, total = s->total_size, id = s->identity] {
      try {
        active->restored = store->restore_pieces(offset, piece, total, id, &active->cancelled);
      } catch (...) { active->failed = true; }
      active->checking = false;
    });
  } else if (s->network) {
    s->schedule();
  }
  return 1;
} catch (...) { return 0; }

API std::int64_t mg_bt_save_progress(Session* s, int index) noexcept try {
  auto& job = s->downloads.at(index);
  auto const& file = s->files[index];
  if (job.transfer->checking) return -3;
  if (s->cache->failed || job.transfer->failed || job.transfer->cancelled) return -1;
  if (!s->network && job.transfer->stored < file.size) {
    if (!job.transfer->restored.empty()) {
      auto const pieces = int(job.queued.size());
      s->params.have_pieces.resize(pieces, false);
      std::int64_t verified = 0;
      for (int p : job.transfer->restored) {
        if (p < job.gap || p > (file.offset + file.size - 1) / s->piece_size || job.queued[p]) continue;
        s->params.have_pieces.set_bit(Piece(p));
        job.queued[p] = true;
        ++job.accounted;
        auto const start = std::int64_t(p) * s->piece_size;
        verified += std::min(file.offset + file.size, start + s->piece_size) - std::max(file.offset, start);
      }
      std::vector<int>().swap(job.transfer->restored);
      job.transfer->stored = verified;
      while (job.gap < pieces && job.queued[job.gap]) ++job.gap;
    }
    if (job.transfer->stored < file.size) {
      s->params.piece_priorities.assign(job.gap + 1, lt::dont_download);
      s->params.piece_priorities[job.gap] = lt::default_priority;
      s->connect();
      s->schedule();
    }
  }
  auto const stored = job.transfer->stored.load();
  if (stored == file.size && !s->cache->finish_save(file.offset)) return -2;
  return stored;
} catch (...) { return -1; }

API int mg_bt_save_link(Session* s, int index, char const* destination) noexcept try {
  if (!destination || s->downloads.at(index).transfer->stored != s->files.at(index).size) return -1;
  return s->cache->link_save(s->files[index].offset, destination) ? 1 : 0;
} catch (...) { return -1; }

API void mg_bt_save_stop(Session* s, int index) noexcept try {
  auto const job = s->downloads.find(index);
  if (job == s->downloads.end()) return;
  job->second.transfer->cancelled = true;
  s->downloads.erase(job);
  s->cache->cancel_save(s->files.at(index).offset);
  if (s->network) s->schedule();
} catch (...) {}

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
  s->recently_read.clear();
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
  // have_piece synchronizes with the network thread. A verified piece is
  // immutable in this session, including after it spills to disk. Cache a
  // positive result only, scoped to this reader and this piece.
  if (r.verified != piece) {
    if (!s->handle.have_piece(Piece(piece))) return 0;
    r.verified = piece;
  }
  int n = int(std::min<std::int64_t>({capacity, file->size - pos, s->piece_size - offset % s->piece_size}));
  s->cache->read(offset, output, n);
  if (s->recently_read.empty() || s->recently_read.front() != piece) {
    s->recently_read.push_front(piece);
    if (s->recently_read.size() > 256) s->recently_read.pop_back();
  }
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
  clear_replay();
  mg::clear_discovery();
  s->initial = s->ahead = std::min(s->ahead, 4 * MiB);
  s->schedule();
  s->cache->pressure();
} catch (...) {}
API void mg_bt_clear_idle() noexcept { clear_replay(); }
API void mg_bt_close(Session* s) noexcept { delete s; }
