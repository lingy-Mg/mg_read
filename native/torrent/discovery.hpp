// Short-lived discovery hints shared by independent playback sessions.
// No session, video blocks, tracker URLs or credentials survive teardown here.
#pragma once

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/aux_/ip_helpers.hpp>
#include <libtorrent/bdecode.hpp>
#include <libtorrent/peer_info.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/torrent_info.hpp>
#include <algorithm>
#include <chrono>
#include <deque>
#include <iterator>
#include <memory>
#include <mutex>
#include <vector>

namespace mg {
namespace discovery {
using Clock = std::chrono::steady_clock;
constexpr auto lifetime = std::chrono::minutes(10);
constexpr int max_info = 512 * 1024;

// The HTTP handoff waits for a whole verified piece. A trickle from one peer
// (or a verified tail) must not exhaust discovery 24s into a 90s startup.
struct StartupDiscovery {
  Clock::time_point last;
  int attempts = 0;

  static bool slow_header(bool priming, int rate) {
    return priming && rate < 256 * 1024;
  }

  bool due(Clock::time_point now, bool initial, bool slow) {
    constexpr int delays[] = {2, 8, 14, 20, 24};
    if ((!slow && (!initial || attempts >= 3)) || attempts >= int(std::size(delays)) ||
        now - last < std::chrono::seconds(delays[attempts])) return false;
    last = now;
    ++attempts;
    return true;
  }
};

struct Entry {
  Clock::time_point expires;
  lt::info_hash_t hashes;
  std::vector<char> info;
  std::vector<lt::tcp::endpoint> peers;
};

struct Hints {
  std::mutex mutex;
  std::deque<Entry> recent;
  lt::dht::dht_state routes;
  Clock::time_point routes_expire{};

  void expire(Clock::time_point now) {
    while (!recent.empty() && recent.front().expires <= now) recent.pop_front();
    if (routes_expire <= now) routes.clear();
  }
};

inline Hints& hints() {
  static Hints state;
  return state;
}

// libtorrent waits for every configured router lookup before starting the
// DHT. A recent route table already contains numeric bootstrap endpoints.
// Try those immediately, falling back once if e.g. the network changed.
struct Bootstrap {
  static constexpr char const* routers =
    "dht.libtorrent.org:25401,dht.transmissionbt.com:6881,router.bittorrent.com:6881";
  Clock::time_point retry{};

  void prepare(lt::session_params& options, Clock::time_point now) {
    bool const enabled = options.settings.get_bool(lt::settings_pack::enable_dht);
    auto const& dht = options.dht_state;
    bool const warm = enabled && (dht.nodes.size() >= 8 || dht.nodes6.size() >= 8);
    options.settings.set_str(lt::settings_pack::dht_bootstrap_nodes, enabled && !warm ? routers : "");
    retry = warm ? now + std::chrono::seconds(3) : Clock::time_point{};
  }

  bool fallback(Clock::time_point now, std::int64_t nodes, bool enabled) {
    if (retry == Clock::time_point{}) return false;
    if (!enabled || nodes >= 4) {
      retry = {};
      return false;
    }
    if (now < retry) return false;
    retry = {};
    return true;
  }
};

inline bool matches(lt::info_hash_t const& requested, lt::info_hash_t const& known) {
  // A hybrid can be opened by either full hash. If supplied, both must match.
  return (requested.has_v1() || requested.has_v2()) &&
         (!requested.has_v1() || requested.v1 == known.v1) &&
         (!requested.has_v2() || requested.v2 == known.v2);
}

template <typename Endpoint>
inline bool usable(Endpoint const& ep) {
  auto const addr = ep.address();
  if (!ep.port() || !lt::aux::is_global(addr)) return false;
  if (addr.is_v6()) return true;
  auto const first = addr.to_v4().to_bytes()[0];
  return first > 0 && first < 224;
}

inline std::vector<lt::udp::endpoint> routes(std::vector<lt::udp::endpoint> const& nodes) {
  std::vector<lt::udp::endpoint> result;
  for (auto const& ep : nodes) {
    if (usable(ep)) result.push_back(ep);
    if (result.size() == 32) break;
  }
  return result;
}

// Persist only the verified info dictionary. Recompute both hashes on every
// read, including when a hybrid torrent was opened with just one of them.
constexpr int max_metadata = 8 * 1024 * 1024;
inline std::shared_ptr<lt::torrent_info> parse(lt::span<char const> info, lt::info_hash_t const& expected) {
  if (info.empty() || info.size() > max_metadata) return {};
  lt::error_code ec;
  lt::load_torrent_limits limits;
  limits.max_buffer_size = max_metadata;
  limits.max_pieces = 524288;
  limits.max_directory_depth = 40;
  auto const node = lt::bdecode(info, ec, nullptr, 50, 500000);
  if (ec || node.data_section().size() != info.size()) return {};
  auto ti = std::make_shared<lt::torrent_info>(node, ec, limits, lt::from_info_section);
  if (ec || ti->priv() || !matches(expected, ti->info_hashes())) return {};
  return ti;
}
} // namespace discovery

inline void clear_discovery() noexcept {
  auto& state = discovery::hints();
  std::lock_guard<std::mutex> lock(state.mutex);
  state.recent.clear();
  state.routes.clear();
}

inline void recall(lt::add_torrent_params& p, lt::session_params& options, bool local) noexcept try {
  using namespace discovery;
  if (local || (p.ti && p.ti->priv()) || (p.flags & lt::torrent_flags::disable_dht)) return;
  auto const requested = p.ti ? p.ti->info_hashes() : p.info_hashes;
  Entry saved;
  {
    auto& state = hints();
    std::lock_guard<std::mutex> lock(state.mutex);
    state.expire(Clock::now());
    options.dht_state = state.routes;
    auto const it = std::find_if(state.recent.begin(), state.recent.end(),
        [&](Entry const& e) { return matches(requested, e.hashes); });
    if (it == state.recent.end()) return;
    saved = *it;
  }
  // Preserve the user's fresh .torrent, including any v2 piece layers.
  // Only reconstruct the info dictionary for a matching magnet.
  if (!p.ti) p.ti = parse(saved.info, saved.hashes);
  for (auto const& ep : saved.peers) {
    if (p.peers.size() >= 128) break;
    if (!options.ip_filter.access(ep.address()) &&
        std::find(p.peers.begin(), p.peers.end(), ep) == p.peers.end())
      p.peers.push_back(ep);
  }
} catch (...) {} // A cache miss must not abort a new torrent.

inline void remember(lt::torrent_handle const& handle, lt::session& session, bool local) noexcept try {
  using namespace discovery;
  if (local) return;
  auto const ti = handle.torrent_file();
  if (!ti || !ti->is_valid() || ti->priv()) return;
  Entry entry;
  entry.hashes = ti->info_hashes();
  auto const info = ti->info_section();
  if (info.size() <= max_info) entry.info.assign(info.begin(), info.end());

  // A peer snapshot includes a piece bitmap per connection. Bound the
  // one-off copy, and never treat a remote incoming port as a listener.
  if (ti->num_pieces() <= 32768) {
    std::vector<lt::peer_info> peers;
    handle.get_peer_info(peers);
    std::sort(peers.begin(), peers.end(), [](auto const& a, auto const& b) {
      return a.total_download > b.total_download;
    });
    using Peer = lt::peer_info;
    for (auto const& peer : peers) {
      if (!(peer.flags & Peer::outgoing_connection) ||
          (peer.flags & (Peer::connecting | Peer::handshake | Peer::on_parole | Peer::i2p_socket)) ||
          peer.connection_type != Peer::standard_bittorrent) continue;
      auto const ep = peer.remote_endpoint();
      if (usable(ep)) entry.peers.push_back(ep);
      if (entry.peers.size() == 32) break;
    }
  }
  auto const dht = session.session_state(lt::session::save_dht_state).dht_state;
  auto& state = hints();
  std::lock_guard<std::mutex> lock(state.mutex);
  auto const now = Clock::now();
  state.expire(now);
  // Keep only public bootstrap endpoints, never the previous local node IDs.
  if (!dht.nodes.empty() || !dht.nodes6.empty()) {
    state.routes.nodes = routes(dht.nodes);
    state.routes.nodes6 = routes(dht.nodes6);
    state.routes_expire = now + lifetime;
  }
  if (entry.info.empty() && entry.peers.empty()) return;
  auto const old = std::find_if(state.recent.begin(), state.recent.end(),
      [&](Entry const& e) { return e.hashes == entry.hashes; });
  if (old != state.recent.end()) {
    if (entry.peers.empty() && !old->peers.empty()) return;
    state.recent.erase(old);
  }
  if (state.recent.size() >= 3) state.recent.pop_front();
  entry.expires = now + lifetime;
  state.recent.push_back(std::move(entry));
} catch (...) {} // Best effort only during playback teardown.
} // namespace mg
