// Curated from https://github.com/XIU2/TrackersListCollection/blob/master/best.txt
// Keep discovery independent of GitHub reachability and of remote list changes.
#pragma once

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/torrent_info.hpp>
#include <algorithm>
#include <iterator>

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

// libtorrent can reorder trackers within a tier. Old restart plans saved
// the complete injected list with an explicit zero tier for every URL.
inline bool is_public_tracker_list(lt::add_torrent_params const& p) {
  return p.trackers.size() == std::size(trackers) && p.tracker_tiers.size() == p.trackers.size() &&
         std::all_of(p.tracker_tiers.begin(), p.tracker_tiers.end(), [](int tier) { return tier == 0; }) &&
         std::all_of(std::begin(trackers), std::end(trackers), [&](char const* url) {
           return std::count(p.trackers.begin(), p.trackers.end(), url) == 1;
         });
}

// Only call for a session that injected the list. Keep the restart plan
// independent of the current built-in URLs and never strip individual URLs.
inline void strip_public_trackers(lt::add_torrent_params& data) {
  if (!is_public_tracker_list(data)) return;
  data.trackers.clear();
  data.tracker_tiers.clear();
}

inline bool add_public_trackers(lt::add_torrent_params& p, lt::settings_pack& settings, bool restoring = false) {
  if ((p.ti && p.ti->priv()) || (p.flags & lt::torrent_flags::disable_dht)) return false;
  // Both load_torrent_buffer and parse_magnet_uri populate p.trackers.
  // Restore the legacy policy without marking pre-existing URLs as injected.
  bool const inject = p.trackers.empty();
  if (inject) {
    p.trackers.assign(std::begin(trackers), std::end(trackers));
    p.tracker_tiers.assign(p.trackers.size(), 0);
  } else if (!restoring || !p.ti || !p.ti->is_valid() || !is_public_tracker_list(p)) {
    return false;
  }
  settings.set_bool(lt::settings_pack::announce_to_all_trackers, true);
  settings.set_int(lt::settings_pack::stop_tracker_timeout, 1);
  return inject;
}
} // namespace mg
