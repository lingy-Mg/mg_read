/// Worker-only, disposable cache of public BT info dictionaries. No tracker
/// URLs, peer addresses, account data, video blocks or separate file indexes.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

final class TorrentMetadataCache {
  TorrentMetadataCache(Directory root, String hash)
    : _root = Directory('${root.path}/mg-bt-info-v1'),
      _key = sha256.convert(utf8.encode(hash)).toString();

  final Directory _root;
  final String _key;
  File get _file => File('${_root.path}/$_key.info');
  static const maxBytes = 8 * 1024 * 1024;
  static const _lifetime = Duration(days: 7);

  // Native parsing revalidates the full hash and file limits before use.
  // A hit does not touch mtime or rewrite a serialized file listing.
  Uint8List? read() {
    try {
      final stat = _file.statSync();
      if (stat.type != FileSystemEntityType.file ||
          stat.size <= 0 ||
          stat.size > maxBytes ||
          DateTime.now().difference(stat.modified) > _lifetime) {
        return null;
      }
      return _file.readAsBytesSync();
    } on FileSystemException {
      return null;
    }
  }

  void save(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) return;
    File? pending;
    try {
      _root.createSync(recursive: true);
      final now = DateTime.now();
      pending = File('${_file.path}.${now.microsecondsSinceEpoch}.tmp');
      pending.writeAsBytesSync(bytes);
      pending.renameSync(_file.path);
      pending = null;
      final entries = <(File, FileStat)>[];
      for (final file in _root.listSync(followLinks: false).whereType<File>()) {
        final stat = file.statSync();
        if (now.difference(stat.modified) > _lifetime) {
          file.deleteSync();
        } else if (file.path.endsWith('.info')) {
          entries.add((file, stat));
        }
      }
      entries.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
      var total = 0;
      for (final (index, (file, stat)) in entries.indexed) {
        total += stat.size;
        if (index >= 64 || total > 32 * 1024 * 1024) file.deleteSync();
      }
    } on FileSystemException {
      // Space pressure or concurrent eviction must never interrupt playback.
      try {
        if (pending?.existsSync() ?? false) pending?.deleteSync();
      } on FileSystemException {
        // A subsequent sweep also expires interrupted writes.
      }
    }
  }
}
