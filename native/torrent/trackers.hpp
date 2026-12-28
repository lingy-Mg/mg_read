// Curated from https://github.com/XIU2/TrackersListCollection/blob/master/best.txt
// Keep discovery independent of GitHub reachability and of remote list changes.
#pragma once

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/torrent_info.hpp>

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

inline bool add_public_trackers(lt::add_torrent_params& p, lt::settings_pack& settings) {
  // Both load_torrent_buffer and parse_magnet_uri populate p.trackers.
  if (!p.trackers.empty() || (p.ti && p.ti->priv()) ||
      (p.flags & lt::torrent_flags::disable_dht)) return false;
  p.trackers.assign(std::begin(trackers), std::end(trackers));
  p.tracker_tiers.assign(p.trackers.size(), 0);
  settings.set_bool(lt::settings_pack::announce_to_all_trackers, true);
  settings.set_int(lt::settings_pack::stop_tracker_timeout, 1);
  return true;
}
} // namespace mg
