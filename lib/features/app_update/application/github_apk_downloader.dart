/// Schedules bounded HTTP ranges and writes each APK byte at its file offset.
part of 'github_apk_update.dart';

const int _apkDownloadWorkers = 4;
const int _apkRangeBytes = 4 * 1024 * 1024;
const int _apkMinSplitBytes = 256 * 1024;
const int _apkRangeAttempts = 3;
const Duration _apkRangeIdleTimeout = Duration(seconds: 5);
const Duration _apkRangeProgressWindow = Duration(seconds: 10);
const int _apkRangeProgressBytes = 8 * 1024;

Future<int> _downloadApkToFile(
  HttpClient http,
  Uri apkUrl,
  File file,
  int expectedSize,
  void Function(int receivedBytes, int totalBytes) reportProgress,
) async {
  final (rangeUrl, probe) = await _openApkResponse(http, apkUrl, range: 'bytes=0-0');
  if (probe.statusCode == HttpStatus.ok) {
    return _downloadSequentialResponse(probe, file, expectedSize, reportProgress);
  }

  final totalBytes = await _validateApkResponse(probe, () {
    if (probe.statusCode != HttpStatus.partialContent) throw const HttpException('github_apk_download_failed');
    final totalBytes = _parseContentRange(probe, start: 0, end: 0);
    _validateApkSize(totalBytes, expectedSize);
    return totalBytes;
  });
  final firstByte = await _readBounded(probe, 1);
  if (firstByte.length != 1) throw const FormatException('github_apk_range_invalid');

  final output = await file.open(mode: FileMode.write);
  try {
    await output.writeFrom(firstByte);
    reportProgress(1, totalBytes);
    if (totalBytes > 1) {
      await _ApkRangeDownload(http, apkUrl, rangeUrl, output, totalBytes, reportProgress).run();
    }
    await output.flush();
    return totalBytes;
  } finally {
    await output.close();
  }
}

final class _ApkRange {
  _ApkRange(this.next, this.end);

  int next;
  int end; // Exclusive. Idle workers can take ownership of an unwritten suffix.

  int get remaining => end - next;
}

final class _ApkRangeDownload {
  _ApkRangeDownload(this.http, this.apkUrl, this.rangeUrl, this.output, this.totalBytes, this.reportProgress)
    : _rangeCount = math.max(math.min(_apkDownloadWorkers, totalBytes - 1), (totalBytes - 2) ~/ _apkRangeBytes + 1);

  final HttpClient http;
  final Uri apkUrl;
  final Uri rangeUrl;
  final RandomAccessFile output;
  final int totalBytes;
  final void Function(int receivedBytes, int totalBytes) reportProgress;
  final int _rangeCount;
  final _active = <_ApkRange>{};
  Future<void> _pendingWrite = Future<void>.value();
  int _nextRange = 0;
  int _receivedBytes = 1;
  bool _failed = false;

  Future<void> run() async {
    await Future.wait(List.generate(math.min(_apkDownloadWorkers, _rangeCount), (_) => _work()));
    if (_receivedBytes != totalBytes) throw const FormatException('github_apk_size_invalid');
  }

  Future<void> _work() async {
    try {
      while (!_failed) {
        final range = _takeRange();
        if (range == null) return;
        _active.add(range);
        try {
          await _downloadRange(range);
        } finally {
          _active.remove(range);
        }
      }
    } catch (_) {
      _failed = true;
      rethrow;
    }
  }

  _ApkRange? _takeRange() {
    if (_nextRange < _rangeCount) {
      final remaining = totalBytes - 1;
      final start = 1 + remaining * _nextRange ~/ _rangeCount;
      _nextRange++;
      return _ApkRange(start, 1 + remaining * _nextRange ~/ _rangeCount);
    }

    _ApkRange? largest;
    var splitThreshold = 2 * _apkMinSplitBytes - 1;
    for (final range in _active) {
      if (range.remaining > splitThreshold) {
        largest = range;
        splitThreshold = range.remaining;
      }
    }
    if (largest == null) return null;
    final end = largest.end;
    largest.end -= largest.remaining ~/ 2;
    return _ApkRange(largest.end, end);
  }

  Future<void> _downloadRange(_ApkRange range) async {
    for (var attempt = 1; !_failed; attempt++) {
      try {
        // Refresh the signed asset URL on retry if the probe followed a redirect.
        await _transferRange(range, attempt == 1 ? rangeUrl : apkUrl);
        return;
      } on Object catch (error) {
        if (_failed) return;
        final retryable = error is TimeoutException || error is SocketException || error is HttpException || error is TlsException;
        if (!retryable || attempt == _apkRangeAttempts || range.remaining == 0) rethrow;
      }
    }
  }

  Future<void> _transferRange(_ApkRange range, Uri url) async {
    final start = range.next;
    final end = range.end;
    final expectedBytes = end - start;
    final (_, response) = await _openApkResponse(http, url, range: 'bytes=$start-${end - 1}');
    if (_failed) {
      await response.listen(null).cancel();
      return;
    }
    await _validateApkResponse(response, () {
      final status = response.statusCode;
      if (status >= 500 || status == HttpStatus.requestTimeout || status == HttpStatus.tooManyRequests || status == HttpStatus.forbidden) {
        throw HttpException('github_apk_range_request_failed ($status)');
      }
      if (status != HttpStatus.partialContent) throw const FormatException('github_apk_range_unsupported');
      if (_parseContentRange(response, start: start, end: end - 1) != totalBytes) {
        throw const FormatException('github_apk_size_invalid');
      }
      if (response.contentLength >= 0 && response.contentLength != expectedBytes) {
        throw const FormatException('github_apk_range_invalid');
      }
    });

    var responseBytes = 0;
    var windowBytes = 0;
    final responseTime = Stopwatch()..start();
    await for (final chunk in response.timeout(_apkRangeIdleTimeout)) {
      if (_failed) return;
      responseBytes += chunk.length;
      if (responseBytes > expectedBytes) throw const FormatException('github_apk_range_invalid');

      final count = math.min(chunk.length, range.remaining);
      if (count > 0) {
        // Reserve the write before yielding, so another worker can split only
        // the suffix beyond this write. File position and writes stay serialized.
        final offset = range.next;
        range.next += count;
        responseTime.stop();
        final write = _pendingWrite.then((_) async {
          await output.setPosition(offset);
          await output.writeFrom(chunk, 0, count);
        });
        _pendingWrite = write;
        await write;
        _receivedBytes += count;
        reportProgress(_receivedBytes, totalBytes);
        responseTime.start();
      }

      if (range.remaining == 0 && range.end < end) return;
      // A connection that trickles bytes still needs a chance to recover.
      windowBytes += count;
      if (windowBytes >= _apkRangeProgressBytes) {
        windowBytes = 0;
        responseTime.reset();
      } else if (responseTime.elapsed >= _apkRangeProgressWindow && range.remaining > 0) {
        throw TimeoutException('github_apk_range_slow');
      }
    }
    if (range.remaining > 0) throw const HttpException('github_apk_range_incomplete');
  }
}

Future<int> _downloadSequentialResponse(
  HttpClientResponse response,
  File file,
  int expectedSize,
  void Function(int receivedBytes, int totalBytes) reportProgress,
) async {
  final totalBytes = await _validateApkResponse(response, () {
    final totalBytes = response.contentLength > 0 ? response.contentLength : expectedSize;
    _validateApkSize(totalBytes, expectedSize);
    return totalBytes;
  });

  final output = await file.open(mode: FileMode.write);
  try {
    var receivedBytes = 0;
    await for (final chunk in response.timeout(_requestTimeout)) {
      receivedBytes += chunk.length;
      if (receivedBytes > totalBytes) throw const FormatException('github_apk_size_invalid');
      await output.writeFrom(chunk);
      reportProgress(receivedBytes, totalBytes);
    }
    if (receivedBytes != totalBytes) throw const FormatException('github_apk_size_invalid');
    await output.flush();
    return receivedBytes;
  } finally {
    await output.close();
  }
}

Future<(Uri, HttpClientResponse)> _openApkResponse(HttpClient http, Uri url, {required String range}) async {
  final elapsed = Stopwatch()..start();
  final visited = <Uri>{};
  while (visited.length <= 5 && visited.add(url)) {
    final pending = http.getUrl(url);
    final request = await pending.timeout(
      _requestTimeout - elapsed.elapsed,
      onTimeout: () {
        unawaited(pending.then<void>((request) => request.abort(), onError: (Object _, StackTrace _) {}));
        throw TimeoutException('github_apk_connection_timeout');
      },
    );
    // Keep the current request handle so a header timeout can abort the CDN
    // connection as well as the initial GitHub request.
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream');
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    request.headers.set(HttpHeaders.userAgentHeader, 'MgRead-Android-Updater');
    request.headers.set(HttpHeaders.rangeHeader, range);

    final response = await request.close().timeout(
      _requestTimeout - elapsed.elapsed,
      onTimeout: () {
        request.abort();
        throw TimeoutException('github_apk_response_timeout');
      },
    );
    if (!response.isRedirect) return (url, response);
    final location = response.headers.value(HttpHeaders.locationHeader);
    await response.listen(null).cancel();
    if (location == null) throw const HttpException('github_apk_redirect_missing_location');
    url = url.resolve(location);
  }
  throw const HttpException('github_apk_redirect_limit');
}

Future<T> _validateApkResponse<T>(HttpClientResponse response, T Function() validate) async {
  try {
    return validate();
  } catch (_) {
    await response.listen(null).cancel();
    rethrow;
  }
}

int _parseContentRange(HttpClientResponse response, {required int start, required int end}) {
  final value = response.headers.value(HttpHeaders.contentRangeHeader);
  final match = value == null ? null : RegExp(r'^bytes (\d+)-(\d+)/(\d+)$', caseSensitive: false).firstMatch(value.trim());
  if (match == null || int.parse(match.group(1)!) != start || int.parse(match.group(2)!) != end) {
    throw const FormatException('github_apk_range_invalid');
  }
  return int.parse(match.group(3)!);
}

void _validateApkSize(int totalBytes, int expectedSize) {
  if (totalBytes <= 0 || totalBytes > appUpdateMaxPackageBytes || (expectedSize > 0 && expectedSize != totalBytes)) {
    throw const FormatException('github_apk_size_invalid');
  }
}
