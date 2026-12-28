import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/media/data/torrent_metadata_cache.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('bt-info-test-'));
  tearDown(() => root.deleteSync(recursive: true));
  test('a new session reads metadata without rewriting it, and expires old entries', () {
    final cache = TorrentMetadataCache(root, 'first');
    expect(cache.read(), isNull);
    cache.save(Uint8List.fromList([1, 2, 3]));
    final file = root.listSync(recursive: true).whereType<File>().single;
    final original = file.lastModifiedSync();
    expect(TorrentMetadataCache(root, 'first').read(), [1, 2, 3]);
    expect(file.lastModifiedSync(), original);
    expect(TorrentMetadataCache(root, 'other').read(), isNull);
    file.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 8)));
    expect(cache.read(), isNull);
    TorrentMetadataCache(root, 'other').save(Uint8List(1));
    expect(file.existsSync(), false);
  });
  test('directory is bounded, corrupt or empty entries are misses', () {
    for (var i = 0; i < 66; i++) {
      TorrentMetadataCache(root, '$i').save(Uint8List(1));
    }
    expect(root.listSync(recursive: true).whereType<File>().length, 64);
    final empty = TorrentMetadataCache(root, 'empty')..save(Uint8List(0));
    expect(empty.read(), isNull);
  });
}
