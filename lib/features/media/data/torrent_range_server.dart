/// Loopback-only HTTP bridge between mpv and a single selected torrent file.
///
/// Runs on the torrent worker isolate. Read and cancellation callbacks are
/// synchronous so selection changes release all native demands before the
/// old file handle is replaced.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

typedef _Read = int Function(int requestId, int position, Uint8List target);
typedef _Selection = ({String path, String mime, int size, _Read read, void Function(int) cancel});

final class TorrentRangeServer {
  TorrentRangeServer._(this._server, this._readTimeout) {
    _server.listen(_serve, onError: (Object _) {});
  }

  // A whole piece must be verified before mpv can read even its first byte.
  // Cold peers can take tens of seconds to unchoke and finish a large piece.
  static const defaultReadTimeout = Duration(seconds: 75);

  static Future<TorrentRangeServer> bind({Duration readTimeout = defaultReadTimeout}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return TorrentRangeServer._(server, readTimeout);
  }

  final HttpServer _server;
  final Duration _readTimeout;
  final _active = <int, _Reader>{};
  _Reader? _foreground;
  _Selection? _selection;
  int _nextId = 1;
  Future<void>? _closing;

  /// The returned capability is valid for this file until the next selection.
  /// Never put the untrusted torrent path or original file name in a URL.
  Uri select({
    required String name,
    required int size,
    required int Function(int requestId, int position, Uint8List target) read,
    required void Function(int requestId) cancel,
  }) {
    if (_closing != null) throw StateError('Torrent stream server closed');
    if (size < 0) throw ArgumentError.value(size, 'size');
    _revoke();
    final random = Random.secure();
    final token = base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
    final extension = name.split('.').last.toLowerCase();
    final mime = torrentVideoMimeTypes[extension];
    final path = '/$token/video.${mime == null ? 'bin' : extension}';
    _selection = (path: path, mime: mime ?? 'application/octet-stream', size: size, read: read, cancel: cancel);
    return Uri.http('127.0.0.1:${_server.port}', path);
  }

  Future<void> close() {
    _revoke();
    return _closing ??= _server.close(force: true).then<void>((_) {});
  }

  void _revoke() {
    _selection = null;
    for (final id in _active.keys.toList()) {
      _release(id);
    }
  }

  void _release(int id) {
    final reader = _active.remove(id);
    if (reader == null) return;
    reader.socket?.destroy();
    _finishReading(reader);
  }

  void _finishReading(_Reader reader) {
    reader.release();
    if (_foreground != reader) return;
    // mpv may retain its main connection during an index/tail probe. As
    // soon as that probe finishes, restore the previous reader's priority.
    _foreground = null;
    for (final other in _active.values) {
      if (other.socket != null && other.reading) _foreground = other;
    }
    _foreground?.wake();
  }

  Future<void> _serve(HttpRequest request) async {
    final file = _selection;
    final response = request.response;
    response.done.ignore();
    try {
      if (file == null || request.uri.path != file.path || request.uri.hasQuery) {
        response.statusCode = HttpStatus.notFound;
      } else if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      } else if (request.contentLength > 0 || request.headers.chunkedTransferEncoding) {
        response.statusCode = HttpStatus.badRequest;
      } else {
        response.headers
          ..set(HttpHeaders.acceptRangesHeader, 'bytes')
          ..set(HttpHeaders.cacheControlHeader, 'no-store')
          ..set(HttpHeaders.contentTypeHeader, file.mime);
        // Only GET defines byte ranges. HEAD is a metadata probe.
        if (request.method == 'HEAD') {
          response.contentLength = file.size;
        } else {
          final raw = request.headers[HttpHeaders.rangeHeader]?.join(',');
          final range = raw == null ? (0, file.size - 1) : _range(raw, file.size);
          if (range == null) {
            response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
            response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${file.size}');
          } else if (_active.length >= 8) {
            response.statusCode = HttpStatus.serviceUnavailable;
          } else if (file.size > 0) {
            await _stream(response, file, range.$1, range.$2, raw != null);
            return;
          }
        }
      }
      await response.close();
    } on IOException {
      // mpv closes a previous connection when seeking or changing files.
    } on TimeoutException {
      // A stalled consumer is released by the streaming loop's finally block.
    }
  }

  Future<void> _stream(HttpResponse response, _Selection file, int start, int end, bool partial) async {
    final id = _nextId++;
    final reader = _active[id] = _Reader(id, file.cancel);
    try {
      // HttpServer pauses input while a response is outstanding. Observe EOF
      // directly so a seek cancels the old demand even before its first byte.
      // Each detached socket carries exactly one length-delimited response.
      final socket = await response.detachSocket(writeHeaders: false);
      if (!_active.containsKey(id)) {
        socket.destroy();
        return;
      }
      reader.socket = socket;
      if ((_foreground?.id ?? 0) < id) _foreground = reader;
      socket.done.ignore();
      socket.listen(null, onDone: () => _release(id), onError: (Object _) => _release(id));
      final length = end - start + 1;
      final buffer = Uint8List(min(128 * 1024, length));
      final waiting = Stopwatch();
      var misses = 0;
      var position = start;
      while (_active.containsKey(id) && position <= end) {
        final limit = min(buffer.length, end - position + 1);
        var count = 0;
        var failed = false;
        var missing = false;
        // Native reads end at piece boundaries. Send the very first bytes
        // immediately, then coalesce ready short reads in this same buffer.
        // Bound synchronous calls so tiny pieces cannot starve seek events.
        for (var i = 0; i < 8 && count < limit; ++i) {
          final target = count == 0 && limit == buffer.length ? buffer : Uint8List.sublistView(buffer, count, limit);
          final n = file.read(id, position + count, target);
          if (n == 0) {
            missing = true;
            break;
          }
          if (n < 0 || n > target.length) {
            failed = true;
            break;
          }
          count += n;
          if (position == start) break;
        }
        if (count == 0 && (failed || waiting.elapsed >= _readTimeout)) {
          _finishReading(reader);
          // Never finish a partial response with fake bytes or a clean EOF.
          if (position == start) {
            socket.write('HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n');
            await socket.flush();
          }
          return;
        }
        if (count > 0) {
          if (waiting.isRunning) {
            waiting
              ..stop()
              ..reset();
            misses = 0;
          }
          // The last bytes have been copied. Release the native priority window
          // immediately, even if the client takes time to drain the TCP buffer.
          if (position + count > end || failed) _finishReading(reader);
          if (position == start) {
            socket.write(
              'HTTP/1.1 ${partial ? '206 Partial Content' : '200 OK'}\r\n'
              'Connection: close\r\nAccept-Ranges: bytes\r\nCache-Control: no-store\r\n'
              'Content-Type: ${file.mime}\r\nContent-Length: $length\r\n'
              '${partial ? 'Content-Range: bytes $start-$end/${file.size}\r\n' : ''}\r\n',
            );
          }
          socket.add(count == buffer.length ? buffer : Uint8List.sublistView(buffer, 0, count));
          await socket.flush().timeout(const Duration(minutes: 2));
          if (failed) return;
          position += count;
        }
        if (missing && _active.containsKey(id)) {
          waiting.start();
          // No verified-piece event crosses the native boundary. Probe a
          // fresh seek promptly and keep the old 60 ms cap on cold swarms.
          const retryMs = [8, 16, 32, 60];
          final ms = _foreground == reader ? retryMs[min(misses++, retryMs.length - 1)] : 240;
          final delay = Duration(milliseconds: ms);
          final remaining = _readTimeout - waiting.elapsed;
          await reader.wait(delay < remaining ? delay : remaining);
        }
      }
    } finally {
      _release(id);
    }
  }
}

final class _Reader {
  _Reader(this.id, this._cancel);
  final int id;
  void Function(int)? _cancel;
  Socket? socket;
  Timer? _timer;
  Completer<void>? _pending;
  bool get reading => _cancel != null;

  Future<void> wait(Duration delay) {
    final pending = _pending = Completer<void>();
    _timer = Timer(delay, wake);
    return pending.future;
  }

  void wake() {
    _timer?.cancel();
    _timer = null;
    _pending?.complete();
    _pending = null;
  }

  void release() {
    wake();
    final cancel = _cancel;
    _cancel = null;
    cancel?.call(id);
  }
}

(int, int)? _range(String raw, int size) {
  if (size == 0) return null;
  final match = RegExp(r'^bytes=(\d*)-(\d*)$', caseSensitive: false).firstMatch(raw.trim());
  if (match == null) return null;
  final first = match[1]!;
  final last = match[2]!;
  if (first.isEmpty) {
    final suffix = int.tryParse(last);
    return suffix == null || suffix == 0 ? null : (max(0, size - suffix), size - 1);
  }
  final start = int.tryParse(first);
  final end = last.isEmpty ? size - 1 : int.tryParse(last);
  if (start == null || end == null || start >= size || end < start) return null;
  return (start, min(end, size - 1));
}

const torrentVideoMimeTypes = {
  'mp4': 'video/mp4',
  'm4v': 'video/x-m4v',
  'mov': 'video/quicktime',
  'mkv': 'video/x-matroska',
  'webm': 'video/webm',
  'avi': 'video/x-msvideo',
  'flv': 'video/x-flv',
  'ts': 'video/mp2t',
  'm2ts': 'video/mp2t',
  'mpeg': 'video/mpeg',
  'mpg': 'video/mpeg',
  'ogv': 'video/ogg',
  'wmv': 'video/x-ms-wmv',
  '3gp': 'video/3gpp',
  'rmvb': 'application/vnd.rn-realmedia-vbr',
  'vob': 'video/mpeg',
};
