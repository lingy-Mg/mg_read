// Curated from https://github.com/XIU2/TrackersListCollection/blob/master/best.txt
// Keep a fallback for offline startup and rejected updates.
#pragma once

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/announce_entry.hpp>
#include <libtorrent/ip_filter.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/torrent_info.hpp>
#include <algorithm>
#include <iterator>
#include <string>
#include <string_view>
#include <tuple>
#include <utility>
#include <vector>

namespace mg {
inline constexpr char const* trackers[] = {
    "http://tracker.dler.com:6969/announce",
    "http://tracker.renfei.net:8080/announce",
    "http://nyaa.tracker.wf:7777/announce",
    "http://static.nyap2p.com:8080/announce",
    "http://tracker.opentrackr.org:1337/announce",
    "udp://tracker.cn.nyaa.net:6969/announce",
    "udp://tracker.dler.org:6969/announce",
    "udp://open.demonii.com:1337/announce",
    "udp://open.stealth.si:80/announce",
    "udp://tracker.opentrackr.org:1337/announce",
};

namespace tracker_detail {
// One failed interface (e.g. IPv6 without a route) does not mean the tracker
// has been tried on IPv4. Leave active and successful announces alone.
inline bool untried(lt::announce_entry const& tracker, lt::info_hash_t const& hashes) {
  bool fresh = tracker.endpoints.empty();
  for (auto const& ep : tracker.endpoints) {
    for (auto const version : lt::all_versions) {
      if (!hashes.has(version)) continue;
      auto const& h = ep.info_hashes[version];
      if (h.start_sent || h.updating) return false;
      if (!h.fails) fresh = true;
    }
  }
  return fresh;
}

inline bool alpha(char c) { return c >= 'a' && c <= 'z'; }
inline bool digit(char c) { return c >= '0' && c <= '9'; }

// Match parsePublicTracker in Dart. Accept only multi-label ASCII DNS names
// with an alphabetic TLD. Resolved addresses still pass through the IP filter.
inline bool valid_host(std::string_view host) {
  constexpr std::string_view reserved[] = {
    "localhost", "local", "lan", "internal", "home", "localdomain", "onion", "invalid",
    "test", "example", "arpa", "corp", "intranet", "private", "alt"
  };
  if (host.size() > 253 || host.find('.') == host.npos) return false;
  for (;;) {
    auto const dot = host.find('.');
    auto const label = host.substr(0, dot);
    if (label.empty() || label.size() > 63 || label.front() == '-' || label.back() == '-' ||
        label.substr(0, 4) == "xn--") return false;
    if (dot == host.npos)
      return label.size() >= 2 && std::all_of(label.begin(), label.end(), alpha) &&
             std::find(std::begin(reserved), std::end(reserved), label) == std::end(reserved);
    for (char c : label) if (!alpha(c) && !digit(c) && c != '-') return false;
    host.remove_prefix(dot + 1);
  }
}

inline std::string canonical_url(std::string_view input) {
  if (input.empty() || input.size() > 512) return {};
  auto const scheme = input.find("://");
  if (scheme == input.npos) return {};
  auto const slash = input.find('/', scheme + 3);
  auto const path = slash == input.npos ? std::string_view{} : input.substr(slash);
  std::string head(input.substr(0, slash));
  for (char& c : head) if (c >= 'A' && c <= 'Z') c = char(c + ('a' - 'A'));
  bool const udp = head.compare(0, 6, "udp://") == 0;
  if (!udp && head.compare(0, 7, "http://") != 0) return {};
  if (path != "/announce" && !(udp && (path.empty() || path == "/"))) return {};
  auto const authority = std::string_view(head).substr(scheme + 3);
  auto const colon = authority.find(':');
  auto const host = authority.substr(0, colon);
  if (!valid_host(host) || (udp && colon == authority.npos)) return {};
  int port = 80;
  if (colon != authority.npos) {
    auto const digits = authority.substr(colon + 1);
    if (digits.empty() || digits.size() > 5) return {};
    port = 0;
    for (char c : digits) {
      if (!digit(c)) return {};
      port = port * 10 + (c - '0');
    }
    if (port == 0 || port > 65535) return {};
  }
  std::string url = udp ? "udp://" : "http://";
  url.append(host);
  if (udp || port != 80) url += ":" + std::to_string(port);
  return url + "/announce";
}

// Never accept a good prefix of a malformed update.
inline std::vector<std::string> parse(char const* data, int length) {
  if (!data || length < 1 || length > 8192) return {};
  std::string_view lines(data, std::size_t(length));
  std::vector<std::string> urls;
  while (urls.size() < 10) {
    auto const lf = lines.find('\n');
    auto url = canonical_url(lines.substr(0, lf));
    if (url.empty() || std::find(urls.begin(), urls.end(), url) != urls.end()) return {};
    urls.push_back(std::move(url));
    if (lf == lines.npos) return urls;
    lines.remove_prefix(lf + 1);
  }
  return {};
}

// libtorrent can reorder trackers within a tier. Old restart plans saved
// the complete injected list with an explicit zero tier for every URL.
inline bool legacy(lt::add_torrent_params const& p, bool restoring) {
  return restoring && p.ti && p.ti->is_valid() && !p.ti->priv() &&
         p.trackers.size() == std::size(trackers) && p.tracker_tiers.size() == p.trackers.size() &&
         std::all_of(p.tracker_tiers.begin(), p.tracker_tiers.end(), [](int tier) { return tier == 0; }) &&
         std::all_of(std::begin(trackers), std::end(trackers), [&](char const* url) {
           return std::count(p.trackers.begin(), p.trackers.end(), url) == 1;
         });
}
} // namespace tracker_detail

class PublicTrackers {
  bool enabled_, sealed_ = false, injected_ = false;
  std::vector<std::string> selected_;
  std::vector<std::string> source_urls_;
  std::vector<int> source_tiers_;
  std::vector<std::string> standby_;
  std::size_t next_ = 0;

  // Many public torrents put each UDP tracker in its own tier. One empty
  // reply can then hide every other peer source. Race up to six consecutive
  // public UDP endpoints at a time, preserving explicit multi-tracker groups.
  void batch_udp(lt::add_torrent_params& p, lt::settings_pack& settings) {
    auto& tiers = p.tracker_tiers;
    if ((p.flags & lt::torrent_flags::disable_dht) || tiers.size() < 2 || tiers.size() != p.trackers.size() ||
        tiers.front() < 0 || tiers.back() > 255 ||
        std::adjacent_find(tiers.begin(), tiers.end(), [](int a, int b) { return a >= b; }) != tiers.end() ||
        std::any_of(p.trackers.begin(), p.trackers.end(), [](auto const& url) { return url.size() > 512; })) return;
    int batch = 0;
    for (std::size_t i = 0; i < tiers.size(); ++i) {
      if (tracker_detail::canonical_url(p.trackers[i]).compare(0, 6, "udp://") != 0) {
        batch = 0;
        continue;
      }
      if (batch++ > 0) {
        if (source_tiers_.empty()) {
          source_urls_ = p.trackers;
          source_tiers_ = tiers;
        }
        tiers[i] = tiers[i - 1];
      }
      if (batch == 6) batch = 0;
    }
    if (source_tiers_.empty()) return;
    // A successful announce can return only unreachable peers. Keep a bounded
    // fallback drawn exclusively from this torrent's public UDP endpoints.
    if (enabled_) {
      for (std::size_t i = 0; i < tiers.size() && standby_.size() < 18; ++i) {
        if (tiers[i] != tiers.front() &&
            std::find(p.trackers.begin(), p.trackers.begin() + i, p.trackers[i]) == p.trackers.begin() + i &&
            tracker_detail::canonical_url(p.trackers[i]).compare(0, 6, "udp://") == 0)
          standby_.push_back(p.trackers[i]);
      }
    }
    settings.set_bool(lt::settings_pack::announce_to_all_trackers, true);
    settings.set_bool(lt::settings_pack::prefer_udp_trackers, false);
    settings.set_int(lt::settings_pack::stop_tracker_timeout, 1);
  }

  bool eligible(lt::add_torrent_params const& p, bool restoring) const {
    return enabled_ && !(p.flags & lt::torrent_flags::disable_dht) && !(p.ti && p.ti->priv()) &&
           (p.trackers.empty() || tracker_detail::legacy(p, restoring));
  }

public:
  explicit PublicTrackers(bool enabled = false) : enabled_(enabled) {}

  void seal() { sealed_ = true; }
  bool injected() const { return injected_; }
  bool using_selection() const { return injected_ && !selected_.empty(); }

  bool has_standby() const { return next_ < standby_.size(); }

  template<class Announce>
  void try_standby(Announce announce) {
    for (int i = 0; i < 6 && has_standby(); ++i)
      announce(standby_[next_++]);
  }

  bool configure(lt::add_torrent_params const& p, bool restoring, char const* data, int length) {
    if (sealed_) return false;
    seal();
    if (!eligible(p, restoring)) return false;
    selected_ = tracker_detail::parse(data, length);
    return !selected_.empty();
  }

  bool apply(lt::add_torrent_params& p, lt::settings_pack& settings, bool restoring = false) {
    seal();
    // Recheck after any metadata restore, before starting the network.
    if (!eligible(p, restoring)) {
      if (!enabled_ && tracker_detail::legacy(p, restoring)) {
        p.trackers.clear();
        p.tracker_tiers.clear();
      }
      // Source trackers are tried in order. A silent first endpoint would
      // otherwise block the next tier for 10 seconds. Keep the normal timeout
      // for private or unresolved metadata and when there is no alternative.
      if (p.ti && p.ti->is_valid() && !p.ti->priv() && p.trackers.size() > 1) {
        settings.set_int(lt::settings_pack::tracker_receive_timeout, 3);
        batch_udp(p, settings);
      }
      return false;
    }
    injected_ = p.trackers.empty() || !selected_.empty();
    if (!selected_.empty()) {
      p.trackers = selected_;
      // Preserve the measured order even when two protocols share a host.
      settings.set_bool(lt::settings_pack::prefer_udp_trackers, false);
      settings.set_bool(lt::settings_pack::apply_ip_filter_to_trackers, true);
    } else if (p.trackers.empty()) {
      p.trackers.assign(std::begin(trackers), std::end(trackers));
    }
    p.tracker_tiers.assign(p.trackers.size(), 0);
    settings.set_bool(lt::settings_pack::announce_to_all_trackers, true);
    settings.set_int(lt::settings_pack::stop_tracker_timeout, 1);
    return injected_;
  }

  // Extend the session's existing LAN exclusions. libtorrent checks DNS
  // results for UDP, HTTP and HTTP redirects. The filter also affects peers,
  // so keep public IPv6 and carrier NAT64 addresses reachable.
  void protect(lt::ip_filter& filter) const {
    if (!using_selection() && source_tiers_.empty()) return;
    auto block = [&](char const* first, char const* last) {
      filter.add_rule(lt::make_address(first), lt::make_address(last), lt::ip_filter::blocked);
    };
    block("100.64.0.0", "100.127.255.255");
    block("192.0.0.0", "192.0.0.255");
    block("192.0.2.0", "192.0.2.255");
    block("192.88.99.0", "192.88.99.255");
    block("198.18.0.0", "198.19.255.255");
    block("198.51.100.0", "198.51.100.255");
    block("203.0.113.0", "203.0.113.255");
    block("224.0.0.0", "255.255.255.255");
    block("::", "::ffff:ffff");
    block("::ffff:0:0", "::ffff:ffff:ffff");
    block("64:ff9b:1::", "64:ff9b:1:ffff:ffff:ffff:ffff:ffff");
    block("2001::", "2001:0:ffff:ffff:ffff:ffff:ffff:ffff");
    block("2001:db8::", "2001:db8:ffff:ffff:ffff:ffff:ffff:ffff");
    block("2002::", "2002:ffff:ffff:ffff:ffff:ffff:ffff:ffff");
    block("3fff::", "3fff:fff:ffff:ffff:ffff:ffff:ffff:ffff");
    block("fec0::", "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff");
    // Mirror blocked IPv4 ranges into the well-known 64:ff9b::/96 prefix.
    auto nat64 = [](lt::address_v4 const& address) {
      lt::address_v6::bytes_type bytes{0, 0x64, 0xff, 0x9b};
      auto const v4 = address.to_bytes();
      std::copy(v4.begin(), v4.end(), bytes.begin() + 12);
      return lt::address_v6(bytes);
    };
    auto const rules = filter.export_filter();
    for (auto const& rule : std::get<0>(rules))
      if (rule.flags & lt::ip_filter::blocked)
        filter.add_rule(nat64(rule.first), nat64(rule.last), lt::ip_filter::blocked);
  }

  // Only an empty source list or the exact legacy fallback can be replaced.
  // Strip by session ownership even if libtorrent changed the order or URLs.
  void strip(lt::add_torrent_params& plan) const {
    if (!source_tiers_.empty()) {
      // libtorrent can reorder URLs after a successful response. Persist
      // the exact original pair, never the session's temporary batches.
      plan.trackers = source_urls_;
      plan.tracker_tiers = source_tiers_;
      return;
    }
    if (!injected_) return;
    plan.trackers.clear();
    plan.tracker_tiers.clear();
  }
};
} // namespace mg
