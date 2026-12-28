/// A BT catalog describes releases only. The source has no access to the
/// torrent session, its file list, or the player’s temporary HTTP addresses.
library;

import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

extension TorrentVideoCatalog on PluginChaptersResult {
  bool get isTorrentCatalog => groups.length == 1 && groups.single.id == 'mgread.btih.v1';

  ({String magnet, String title})? torrentRelease(String id) {
    if (!isTorrentCatalog || !RegExp(r'^btih:[a-f0-9]{40}$').hasMatch(id)) return null;
    final entry = groups.single.episodes.where((item) => item.id == id).firstOrNull;
    if (entry == null || entry.isLocked == true) return null;
    // Never pass a plugin-provided URL, arbitrary tracker, or peer to libtorrent.
    return (magnet: 'magnet:?xt=urn:$id', title: entry.title);
  }
}
