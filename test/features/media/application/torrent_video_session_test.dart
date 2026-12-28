/// The UI is allowed to reorder entries but must never renumber the original
/// files or let a cancelled picker open a native session.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/media/application/torrent_video_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('filters non-media and unsafe names, keeps original torrent indexes after sorting', () {
    final files = torrentVideoFiles([
      (0, 'movie/subs.srt', 1024),
      (1, 'movie/show 10.mp4', 8589934592),
      (2, 'movie/unused.mkv', 0),
      (3, r'movie\show 2.MKV', 9000),
      (4, '../elsewhere.mp4', 9000),
      (5, '/other.mp4', 22),
      (6, 'movie/show 1.webm', 15000),
    ]);
    expect(files.map((f) => f.index), [6, 3, 1]);
    expect(files[1].name, 'show 2.MKV');
    expect(files.last.size, 8589934592);
  });

  test('rejects invalid input before starting a network session', () async {
    final session = TorrentVideoSession();
    expect(() => session.openMagnet('not a magnet'), throwsA(isA<TorrentVideoException>()));
    expect(() => session.openMagnet('magnet:?xt=invalid\x00data'), throwsA(isA<TorrentVideoException>()));
    expect(() => session.openTorrent(Uint8List(0)), throwsA(isA<TorrentVideoException>()));
    expect(() => session.openTorrent(Uint8List(8 * 1024 * 1024 + 1)), throwsA(isA<TorrentVideoException>()));
    await session.close();
    await session.close();
    expect(() => session.openTorrent(Uint8List(64)), throwsA(isA<TorrentVideoException>()));
  });

  test('early cancellation rejects in-flight metadata and releases the session once', () async {
    final session = TorrentVideoSession.loopback();
    final opening = expectLater(session.openTorrent(Uint8List(4)), throwsA(isA<TorrentVideoException>()));
    await Future.wait([opening, session.close(), session.close()]);
  });
}
