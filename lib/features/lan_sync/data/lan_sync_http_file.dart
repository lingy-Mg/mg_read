/// Single-range HTTP responses and temporary downloads shared by the LAN
/// transports. The caller owns the payload descriptor and digest algorithm.
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:mg_read/features/lan_sync/data/lan_sync_checksum.dart';
import 'package:mg_read/features/lan_sync/data/lan_sync_http_client.dart';

Future<void> serveLanSyncFile(
  HttpRequest request,
  File file, {
  required int bytes,
  required String etag,
  bool advertiseMethods = true,
}) async {
  final response = request.response;
  if (request.method != 'GET' && request.method != 'HEAD') {
    response.statusCode = HttpStatus.methodNotAllowed;
    if (advertiseMethods) response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
    await response.close();
    return;
  }
  response.headers
    ..set(HttpHeaders.acceptRangesHeader, 'bytes')
    ..set(HttpHeaders.etagHeader, etag)
    ..contentType = ContentType.binary;

  final range = request.headers.value(HttpHeaders.rangeHeader);
  final ifRange = request.headers.value(HttpHeaders.ifRangeHeader);
  var start = 0;
  var end = bytes - 1;
  if (range != null && (ifRange == null || ifRange == etag)) {
    final parsed = _parseRange(range, bytes);
    if (parsed == null) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$bytes');
      response.contentLength = 0;
      await response.close();
      return;
    }
    (start, end) = parsed;
    response.statusCode = HttpStatus.partialContent;
    response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$bytes');
  } else {
    response.statusCode = HttpStatus.ok;
  }
  response.contentLength = end - start + 1;
  if (request.method == 'GET') await response.addStream(file.openRead(start, end + 1));
  await response.close();
}

(int, int)? _parseRange(String raw, int length) {
  final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(raw);
  if (length <= 0 || match == null) return null;
  final first = match.group(1)!;
  final second = match.group(2)!;
  if (first.isEmpty) {
    final suffix = int.tryParse(second);
    if (suffix == null || suffix <= 0) return null;
    return (length - suffix.clamp(1, length), length - 1);
  }
  final start = int.tryParse(first);
  final end = second.isEmpty ? length - 1 : int.tryParse(second);
  if (start == null || end == null || start >= length || end < start) return null;
  return (start, end.clamp(start, length - 1));
}

// The transfer protocol fixes the tag and digest per payload. Both document
// originals and their covers use SHA-256. Plugins retain the CRC32 fast path.
enum LanSyncFileKind {
  plugin('crc32', 'lan_sync_plugin'),
  document('sha256', 'lan_sync_local_document');

  const LanSyncFileKind(this._algorithm, this._errorPrefix);
  final String _algorithm;
  final String _errorPrefix;

  String etag(String digest) => '"$_algorithm-$digest"';
  LanSyncTransportException failure(String reason) => LanSyncTransportException('${_errorPrefix}_$reason');
}

Future<LanSyncDownload> downloadLanSyncFile(
  Uri uri, {
  required LanSyncFileKind kind,
  required int bytes,
  required String digest,
  required int maximumAttempts,
  HttpClient? client,
  void Function(HttpClientRequest request, String contentChecksum)? authenticate,
  void Function(int completedBytes, int totalBytes)? onVerificationProgress,
}) async {
  final directory = await Directory.systemTemp.createTemp('mgread-lan-receive-');
  final file = File.fromUri(directory.uri.resolve('download.part'));
  final http = client ?? createLanSyncHttpClient();
  final etag = kind.etag(digest);
  final document = kind == LanSyncFileKind.document;
  const idleTimeout = Duration(seconds: 30);
  var offset = 0;
  String? verifiedDigest;
  try {
    for (var attempt = 0; attempt < maximumAttempts && offset < bytes; attempt++) {
      try {
        final request = await http.getUrl(uri);
        authenticate?.call(request, lanSyncChecksum(const <int>[]));
        if (offset > 0) {
          request.headers
            ..set(HttpHeaders.rangeHeader, 'bytes=$offset-')
            ..set(HttpHeaders.ifRangeHeader, etag);
        }
        final response = await (document ? request.close().timeout(idleTimeout) : request.close());
        if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
          await response.listen(null).cancel();
          await file.writeAsBytes(const <int>[]);
          offset = 0;
          continue;
        }
        // A changed If-Range response starts at zero and replaces the prefix.
        if (response.statusCode == HttpStatus.ok) offset = 0;
        try {
          _validateResponse(response, kind, etag, offset, bytes);
        } on Object {
          await response.listen(null).cancel();
          rethrow;
        }

        final checksum = !document && response.statusCode == HttpStatus.ok ? LanSyncChecksumSink() : null;
        final sink = file.openWrite(mode: offset == 0 ? FileMode.write : FileMode.append);
        var pending = 0;
        try {
          final chunks = document ? response.timeout(idleTimeout) : response;
          await for (final chunk in chunks) {
            offset += chunk.length;
            if (offset > bytes) throw kind.failure('size_mismatch');
            sink.add(chunk);
            pending += chunk.length;
            if (pending >= 256 * 1024) {
              await sink.flush();
              pending = 0;
            }
            if (checksum != null) {
              checksum.add(chunk);
              onVerificationProgress?.call(offset, bytes);
            }
          }
          await sink.close();
        } on Object {
          await sink.close().catchError((_) {});
          rethrow;
        }
        if (offset == bytes) verifiedDigest = checksum?.close();
      } on LanSyncTransportException {
        rethrow;
      } on Object {
        if (attempt + 1 >= maximumAttempts) rethrow;
        // Only the prefix which actually reached disk can be resumed.
        offset = await file.exists() ? await file.length() : 0;
      }
    }
    if (offset != bytes) throw const LanSyncTransportException('lan_sync_transfer_incomplete');

    // Resumed transfers verify the assembled file, never just the last range.
    verifiedDigest ??= document
        ? (await crypto.sha256.bind(file.openRead()).first).toString()
        : await _checksumFile(file, onProgress: onVerificationProgress, totalBytes: bytes);
    if (verifiedDigest != digest) throw kind.failure('hash_mismatch');
    return LanSyncDownload._(file);
  } on Object {
    if (await file.exists()) await file.delete();
    if (await directory.exists()) await directory.delete();
    rethrow;
  } finally {
    if (client == null) http.close(force: true);
  }
}

void _validateResponse(HttpClientResponse response, LanSyncFileKind kind, String etag, int offset, int bytes) {
  if (response.statusCode != HttpStatus.ok && response.statusCode != HttpStatus.partialContent) {
    throw LanSyncTransportException('lan_sync_http_failed', reason: 'status_${response.statusCode}');
  }
  if (response.headers.value(HttpHeaders.etagHeader) != etag) throw kind.failure('version_changed');
  if (response.statusCode == HttpStatus.partialContent &&
      response.headers.value(HttpHeaders.contentRangeHeader) != 'bytes $offset-${bytes - 1}/$bytes') {
    throw kind.failure('range_mismatch');
  }
  if (response.contentLength > bytes - offset) throw kind.failure('size_mismatch');
}

Future<String> _checksumFile(File file, {void Function(int, int)? onProgress, required int totalBytes}) async {
  final sink = LanSyncChecksumSink();
  var completedBytes = 0;
  await for (final chunk in file.openRead()) {
    sink.add(chunk);
    completedBytes += chunk.length;
    onProgress?.call(completedBytes, totalBytes);
  }
  return sink.close();
}

/// Owns one verified temporary file. Listen once, or explicitly dispose if the
/// import is skipped. Stream callbacks belong to the consumer and may change,
/// so cleanup runs upstream of them, including for asFuture and cancellation.
final class LanSyncDownload extends Stream<List<int>> {
  LanSyncDownload._(this._file);
  final File _file;
  Directory get directory => _file.parent;
  Future<void>? _cleanup;
  StreamSubscription<List<int>>? _source;
  late final _controller = StreamController<List<int>>(
    sync: true,
    onListen: _listen,
    onPause: () => _source?.pause(),
    onResume: () => _source?.resume(),
    onCancel: dispose,
  );

  void _listen() {
    if (_cleanup != null) return;
    _source = _file.openRead().listen(_controller.add, onError: _controller.addError, onDone: dispose);
  }

  Future<void> dispose() => _cleanup ??= _close();

  Future<void> _close() async {
    await _source?.cancel();
    try {
      if (await _file.exists()) await _file.delete();
      if (await directory.exists()) await directory.delete();
    } finally {
      // An unconsumed stream may never get a listener. Closing it must not wait.
      unawaited(_controller.close());
    }
  }

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _controller.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
}
