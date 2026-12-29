/// Verifies byte-accurate streaming and demand cancellation over real sockets.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/media/data/torrent_range_server.dart';

void main() {
  late TorrentRangeServer server;
  late HttpClient client;
  late Uri uri;
  final released = <int>[];
  final payload = Uint8List.fromList(List.generate(400000, (i) => i % 251));
  final offsets = <int>[];

  int read(int id, int position, Uint8List target) {
    offsets.add(position);
    expect(target.length, lessThanOrEqualTo(128 * 1024));
    target.setRange(0, target.length, payload, position);
    return target.length;
  }

  setUp(() async {
    offsets.clear();
    released.clear();
    client = HttpClient()..findProxy = (_) => 'DIRECT';
    server = await TorrentRangeServer.bind();
    uri = server.select(name: '目录/private.MKV', size: payload.length, read: read, cancel: released.add);
  });

  tearDown(() async {
    client.close(force: true);
    await server.close();
  });

  Future<HttpClientResponse> request({String method = 'GET', String? range, Uri? url}) async {
    final request = await client.openUrl(method, url ?? uri);
    if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
    return request.close();
  }

  Future<List<int>> body(HttpClientResponse response) async => (await response.toList()).expand((data) => data).toList();

  test('HEAD and invalid routes never activate the torrent', () async {
    expect(uri.host, '127.0.0.1');
    expect(uri.path, isNot(contains('private')));
    final head = await request(method: 'HEAD', range: 'bytes=0-1');
    expect(head.statusCode, 200);
    expect(head.contentLength, payload.length);
    expect(head.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
    expect(head.headers.contentType?.mimeType, 'video/x-matroska');
    expect(await body(head), isEmpty);
    final denied = await request(url: uri.replace(path: '/wrong'));
    expect(denied.statusCode, 404);
    await denied.drain<void>();
    final post = await request(method: 'POST');
    expect(post.statusCode, 405);
    await post.drain<void>();
    expect(offsets, isEmpty);
    expect(released, isEmpty);
  });

  test('a full GET streams exact bytes in bounded blocks', () async {
    final response = await request();
    expect(response.statusCode, 200);
    expect(response.contentLength, payload.length);
    expect(response.headers.value(HttpHeaders.contentRangeHeader), isNull);
    expect(await body(response), payload);
    expect(offsets, [0, 131072, 262144, 393216]);
    expect(released, [1]);
  });

  test('a seek reads only the requested bytes, including suffixes and clipped endings', () async {
    for (final (raw, start, end) in [
      ('bytes=280000-280012', 280000, 280012),
      ('bytes=399997-', 399997, 399999),
      ('bytes=-4', 399996, 399999),
      ('bytes=399998-500000', 399998, 399999),
      ('bytes=0-0', 0, 0),
    ]) {
      final response = await request(range: raw);
      expect(response.statusCode, 206);
      expect(response.contentLength, end - start + 1);
      expect(response.headers.value(HttpHeaders.contentRangeHeader), 'bytes $start-$end/400000');
      expect(await body(response), payload.sublist(start, end + 1));
    }
    expect(offsets, [280000, 399997, 399996, 399998, 0]);
    expect(released, [1, 2, 3, 4, 5]);
  });

  test('unsupported, malformed and out-of-bounds ranges are rejected before reading', () async {
    for (final raw in ['bytes=2-1', 'bytes=400000-', 'bytes=-0', 'bytes=1-2,6-7', 'bytes=-', 'bytes=999999999999999999999999-']) {
      final response = await request(range: raw);
      expect(response.statusCode, 416);
      expect(response.headers.value(HttpHeaders.contentRangeHeader), 'bytes */400000');
      expect(await body(response), isEmpty);
    }
    expect(offsets, isEmpty);
  });

  test('waits for a missing piece and continues short reads past the 32-bit boundary', () async {
    const base = 1 << 33;
    uri = server.select(
      name: 'video.mp4',
      size: base + 8,
      read: (_, position, target) {
        offsets.add(position);
        if (offsets.length == 1) return 0;
        final count = min(3, target.length);
        target.fillRange(0, count, position - base);
        return count;
      },
      cancel: released.add,
    );
    final response = await request(range: 'bytes=$base-');
    expect(response.statusCode, 206);
    expect(await body(response), [0, 0, 0, 3, 3, 3, 6, 6]);
    expect(offsets, [base, base, base + 3, base + 6]);
    expect(released, [1]);
  });

  test('ready short pieces flush before a gap and resume at the exact cursor', () async {
    const first = 31;
    const chunk = 16 << 10;
    const gap = first + 3 * chunk;
    const last = first + 11 * chunk + 35;
    final resume = Completer<void>();
    uri = server.select(
      name: 'v.mp4',
      size: payload.length,
      read: (id, position, target) {
        offsets.add(position);
        if (position == gap && !resume.isCompleted) return 0;
        final count = min(chunk, target.length);
        target.setRange(0, count, payload, position);
        return count;
      },
      cancel: released.add,
    );
    final response = await request(range: 'bytes=$first-$last');
    final received = BytesBuilder(copy: false);
    await for (final bytes in response.timeout(const Duration(seconds: 3))) {
      received.add(bytes);
      if (received.length == gap - first && !resume.isCompleted) resume.complete();
    }
    expect(resume.isCompleted, isTrue);
    expect(received.takeBytes(), payload.sublist(first, last + 1));
    expect(offsets.toSet(), {for (var i = first; i <= last; i += chunk) i});
    expect(released, [1]);
  });

  test('a short read followed by an error only delivers the verified prefix', () async {
    uri = server.select(
      name: 'v.mp4',
      size: 96,
      read: (id, position, target) {
        offsets.add(position);
        if (position >= 48) return -1;
        target.setRange(0, 16, payload, position);
        return 16;
      },
      cancel: released.add,
    );
    final response = await request();
    final received = BytesBuilder();
    await expectLater(response.forEach(received.add), throwsA(isA<HttpException>()));
    expect(received.takeBytes(), payload.sublist(0, 48));
    expect(offsets, [0, 16, 32, 48]);
    expect(released, [1]);
  });

  test('a newer seek gets priority while the original reader survives a temporary index probe', () async {
    final original = Completer<void>();
    var foregroundMisses = 0;
    var backgroundMisses = 0;
    uri = server.select(
      name: 'v.mp4',
      size: payload.length,
      read: (id, position, target) {
        if (id == 1 && released.isEmpty) {
          if (!original.isCompleted) original.complete();
          if (foregroundMisses > 0) backgroundMisses++;
          return 0;
        }
        if (id == 2 && ++foregroundMisses <= 7) return 0;
        return read(id, position, target);
      },
      cancel: released.add,
    );
    final first = request(range: 'bytes=10-49').then(body);
    await original.future.timeout(const Duration(seconds: 2));
    expect(await body(await request(range: 'bytes=-24')), payload.sublist(payload.length - 24));
    expect(await first.timeout(const Duration(seconds: 2)), payload.sublist(10, 50));
    expect(backgroundMisses, lessThan(foregroundMisses ~/ 2));
    expect(released, [2, 1]);
  });

  test('reader errors and unready timeouts are retryable, not EOF or 416', () async {
    await server.close();
    server = await TorrentRangeServer.bind(readTimeout: const Duration(milliseconds: 90));
    for (final code in [0, -1]) {
      uri = server.select(name: 'v.mp4', size: 50, read: (_, _, _) => code, cancel: released.add);
      final response = await request(range: 'bytes=2-');
      expect(response.statusCode, 503);
      expect(await body(response), isEmpty);
    }
    expect(released, [1, 2]);
  });

  test('an error after the first bytes terminates a truncated response', () async {
    uri = server.select(name: 'v.mp4', size: 50, read: (_, position, target) => position == 0 ? 1 : -1, cancel: released.add);
    final response = await request();
    expect(response.statusCode, 200);
    await expectLater(response.drain<void>(), throwsA(isA<HttpException>()));
    expect(released, [1]);
  });

  test('client disconnect while waiting for a piece releases only that request', () async {
    final pending = Completer<void>();
    final cancelled = Completer<int>();
    uri = server.select(
      name: 'v.mp4',
      size: payload.length,
      read: (id, position, target) {
        if (position > 0) return read(id, position, target);
        if (!pending.isCompleted) pending.complete();
        return 0;
      },
      cancel: (id) {
        released.add(id);
        if (id == 1) cancelled.complete(id);
      },
    );
    final socket = await Socket.connect(uri.host, uri.port);
    addTearDown(socket.destroy);
    socket.write('GET ${uri.path} HTTP/1.1\r\nHost: ${uri.authority}\r\n\r\n');
    await socket.flush();
    await pending.future.timeout(const Duration(seconds: 2));
    expect(await body(await request(range: 'bytes=900-902')), payload.sublist(900, 903));
    expect(released, [2]);
    socket.destroy();
    expect(await cancelled.future.timeout(const Duration(seconds: 2)), 1);
    expect(released, [2, 1]);
  });

  test('unavailable data cannot accumulate an unbounded number of hot buffers', () async {
    final pending = Completer<void>();
    final readers = <int>{};
    uri = server.select(
      name: 'v.mp4',
      size: payload.length,
      read: (id, _, _) {
        if (readers.add(id) && readers.length == 8) pending.complete();
        return 0;
      },
      cancel: released.add,
    );
    final requests = List.generate(8, (_) => expectLater(request(), throwsA(isA<IOException>())));
    await pending.future.timeout(const Duration(seconds: 2));
    final rejected = await request();
    expect(rejected.statusCode, 503);
    await rejected.drain<void>();
    expect(readers.length, 8);
    await server.close();
    await Future.wait(requests);
    expect(released, unorderedEquals(readers));
  });

  test('reselection and shutdown synchronously revoke pending requests and credentials', () async {
    for (final id in [1, 2]) {
      final pending = Completer<void>();
      final old = uri = server.select(
        name: 'v.mp4',
        size: 100,
        read: (id, _, _) {
          offsets.add(id);
          if (!pending.isCompleted) pending.complete();
          return 0;
        },
        cancel: released.add,
      );
      final result = expectLater(request(), throwsA(isA<IOException>()));
      await pending.future.timeout(const Duration(seconds: 2));
      if (id == 1) {
        uri = server.select(name: 'v.mp4', size: 100, read: read, cancel: released.add);
        expect(uri, isNot(old));
        expect(released, [1]);
        final stale = await request(url: old);
        expect(stale.statusCode, 404);
        await stale.drain<void>();
      } else {
        await server.close();
        expect(released, [1, 2]);
      }
      final count = offsets.length;
      await result;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(offsets.length, count);
      expect(released.length, id);
    }
    expect(() => server.select(name: 'v.mp4', size: 100, read: read, cancel: released.add), throwsStateError);
  });
}
