part of 'source_collection_import.dart';

/// One ordered download window per import. Runtime still receives one batch
/// and never sees an online payload before both catalog checks pass.
/// Call [close] in finally, including when Runtime skips or rejects the batch.
final class SourcePluginDownloads {
  SourcePluginDownloads(
    Iterable<SourceCollectionPlugin> plugins, {
    this.mayStart,
    this.onProgress,
    this.onVerifying,
    this.onReady,
    this.onFailure,
  }) : _plugins = List.unmodifiable(plugins) {
    if (_plugins.map((item) => item.id).toSet().length != _plugins.length) {
      throw const SourceCollectionImportException('下载列表包含重复的数据源。');
    }
  }

  final List<SourceCollectionPlugin> _plugins;
  final bool Function()? mayStart;
  final void Function(String id, int received)? onProgress;
  final void Function(String id)? onVerifying;
  final void Function(String id)? onReady;
  final void Function(String id, Object error)? onFailure;

  // Completed results occupy a slot too. A single larger plugin must be
  // consumed on its own, without buffering the entire catalog in memory.
  static const _parallel = 3;
  static const _windowBytes = 8 * _mib;
  final _window = <Future<Uint8List>>[];
  final _clients = <Future<HttpClient> Function(), Future<HttpClient>>{};
  final _streams = <StreamIterator<List<int>>>{};
  var _index = 0;
  var _taking = false;
  var _closed = false;

  /// Take each plugin once in selection order, including after a failed item.
  /// No HTTP requests are made until the first take.
  Future<Uint8List> take(String id) async {
    if (_closed) throw const SourcePluginDownloadDeferred();
    if (_taking || _index == _plugins.length || _plugins[_index].id != id) {
      throw StateError('数据源下载结果必须按选择顺序依次读取。');
    }
    _taking = true;
    try {
      _fillWindow();
      if (_window.isEmpty) throw const SourcePluginDownloadDeferred();
      final task = _window.removeAt(0);
      _index++;
      try {
        return await task;
      } finally {
        if (_closed) throw const SourcePluginDownloadDeferred();
      }
    } finally {
      _taking = false;
    }
  }

  void _fillWindow() {
    var reserved = 0;
    for (var i = _index; i < _plugins.length && !_closed && i < _index + _parallel; i++) {
      final plugin = _plugins[i];
      reserved += plugin.byteLength;
      if (i > _index && reserved > _windowBytes) break;
      if (i < _index + _window.length) continue;
      if (mayStart?.call() == false) break;
      final task = _download(plugin);
      // A prefetched request can fail before its turn or be abandoned if
      // Runtime rejects another input. Awaiting the same future still throws.
      task.ignore();
      _window.add(task);
    }
  }

  Future<Uint8List> _download(SourceCollectionPlugin plugin) async {
    final id = plugin.id;
    void progress(int received) {
      if (!_closed) onProgress?.call(id, received);
    }

    void verifying() {
      if (!_closed) onVerifying?.call(id);
    }

    progress(0);
    final Uint8List bytes;
    try {
      final entry = plugin._onlineEntry;
      if (entry == null) {
        bytes = await _readStream(plugin, progress);
        verifying();
      } else {
        // Each batch samples its own configured proxy. Only entries from the
        // same catalog factory share the client's persistent connections.
        final client = await _clients.putIfAbsent(entry.httpClientFactory, entry.httpClientFactory);
        if (_closed) throw const SourcePluginDownloadDeferred();
        bytes = await entry.download(client, onProgress: progress, onVerifying: verifying);
      }
    } on Object catch (error) {
      // Report now, even when an earlier item still blocks ordered delivery.
      if (!_closed && error is! SourcePluginDownloadDeferred) onFailure?.call(id, error);
      rethrow;
    }
    if (!_closed) onReady?.call(id);
    return bytes;
  }

  Future<Uint8List> _readStream(SourceCollectionPlugin plugin, void Function(int) progress) async {
    final chunks = StreamIterator(plugin.openBytes());
    _streams.add(chunks);
    final builder = BytesBuilder(copy: false);
    try {
      while (await chunks.moveNext()) {
        if (builder.length + chunks.current.length > plugin.byteLength) {
          throw const SourceCollectionImportException('插件文件超过清单中的大小。');
        }
        builder.add(chunks.current);
        progress(builder.length);
      }
      if (builder.length != plugin.byteLength) throw const SourceCollectionImportException('插件文件与清单中的大小不匹配。');
      return builder.takeBytes();
    } finally {
      if (_streams.remove(chunks)) await chunks.cancel();
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final pending in _clients.values) {
      pending.then((client) => client.close(force: true)).ignore();
    }
    for (final stream in _streams) {
      stream.cancel().ignore();
    }
    _clients.clear();
    _streams.clear();
    _window.clear();
  }
}

final class SourcePluginDownloadDeferred implements Exception {
  const SourcePluginDownloadDeferred();
}

final class _OnlineCatalogEntry {
  const _OnlineCatalogEntry({
    required this.url,
    required this.bytes,
    required this.crc32,
    required this.digest,
    required this.httpClientFactory,
  });

  final Uri url;
  final int bytes;
  final String crc32;
  final String digest;
  final Future<HttpClient> Function() httpClientFactory;

  Stream<List<int>> openBytes() async* {
    final client = await httpClientFactory();
    try {
      yield await download(client);
    } finally {
      client.close(force: true);
    }
  }

  Future<Uint8List> download(HttpClient client, {void Function(int)? onProgress, void Function()? onVerifying}) async {
    try {
      final request = await client.getUrl(url).timeout(const Duration(seconds: 30));
      request.headers.set(HttpHeaders.acceptHeader, 'application/javascript, text/javascript');
      final response = await request.close().timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          request.abort();
          throw const SourceCollectionImportException('插件文件下载超时，请检查网络后重试。');
        },
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.listen(null).cancel();
        throw const SourceCollectionImportException('GitHub 插件文件下载失败。');
      }
      final payload = await _readBoundedResponse(response, bytes, onProgress: onProgress);
      onVerifying?.call();
      if (payload.length != bytes ||
          sha256.convert(payload).toString() != digest ||
          getCrc32(payload).toRadixString(16).padLeft(8, '0') != crc32) {
        throw const SourceCollectionImportException('插件文件与仓库清单中的大小或校验值不匹配。');
      }
      return payload;
    } on SourceCollectionImportException {
      rethrow;
    } on Object {
      throw const SourceCollectionImportException('插件文件下载中断，请检查网络后重试。');
    }
  }
}
