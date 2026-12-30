/// 一次在线安装或升级的进度由应用持有，收起弹窗不会中止任务。
/// 仅将下载并校验成功的项目一次交给 Runtime，最终状态以安装结果和刷新后的待生效版本为准。
/// 小文件暂存在内存，超过预算的部分短暂写入独立缓存目录，事务结束统一释放。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart' show ChangeNotifierProvider;
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:path_provider/path_provider.dart';

import 'plugin_runtime_models.dart';
import 'source_collection_import.dart';
import 'source_plugin_transfer_gateway.dart';

final sourceInstallProgressProvider = ChangeNotifierProvider<SourceInstallProgress>((ref) => SourceInstallProgress());

enum SourceInstallPhase { queued, downloading, verifying, ready, installing, installed, pending, failed, paused }

final class SourceInstallItem {
  SourceInstallItem(this.candidate);
  final SourceCollectionCandidate candidate;
  SourceInstallPhase phase = SourceInstallPhase.queued;
  int received = 0;
  String? error;

  SourceCollectionPlugin get plugin => candidate.plugin;
  double get fraction => (received / plugin.byteLength).clamp(0.0, 1.0);
}

final class SourceInstallProgress extends ChangeNotifier {
  Map<String, SourceInstallItem> _items = {};
  Iterable<SourceInstallItem> get items => _items.values;
  bool updating = false;
  bool automatic = false;
  bool running = false;
  bool visible = false;
  bool refreshFailed = false;
  bool submitted = false;
  bool _disposed = false;
  final _elapsed = Stopwatch();
  Duration downloadTime = Duration.zero;
  Duration get installTime => _elapsed.elapsed - downloadTime;

  int get failed => items.where((item) => item.phase == SourceInstallPhase.failed).length;
  int get pending => items.where((item) => item.phase == SourceInstallPhase.pending).length;
  int get totalBytes => items.fold(0, (sum, item) => sum + item.plugin.byteLength);
  int get receivedBytes => items.fold(0, (sum, item) => sum + item.received);
  bool get installing => items.any((item) => item.phase == SourceInstallPhase.installing);
  bool get paused => items.any((item) => item.phase == SourceInstallPhase.paused);
  bool get downloading =>
      running &&
      !installing &&
      items.any(
        (item) => switch (item.phase) {
          SourceInstallPhase.queued || SourceInstallPhase.downloading || SourceInstallPhase.verifying || SourceInstallPhase.ready => true,
          _ => false,
        },
      );

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void dismiss() {
    if (running) return;
    visible = false;
    _changed();
  }

  void _setPhase(String id, SourceInstallPhase phase, {int? received, String? error}) {
    final item = _items[id]!;
    item.phase = phase;
    item.error = error;
    if (received != null) item.received = received;
    _changed();
  }

  void _failedDownload(String id, Object error) {
    if (_items[id]!.phase == SourceInstallPhase.failed) return;
    _setPhase(
      id,
      SourceInstallPhase.failed,
      error: switch (error) {
        SourceCollectionImportException() => error.message,
        FileSystemException() => '无法保存文件，请检查可用空间。',
        _ => '下载中断，请检查网络后重试。',
      },
    );
  }

  /// The caller holds the source management lock until [finish] after catalog refresh.
  Future<List<PluginTransferImportResult>?> install(
    List<SourceCollectionCandidate> candidates,
    SourcePluginTransferGateway gateway, {
    required bool updating,
    Set<String> forceUpgradePluginIds = const {},
    bool Function()? mayStart,
    bool Function()? canActivate,
  }) async {
    if (running || candidates.isEmpty) throw StateError('Invalid source installation batch');
    this.updating = updating;
    automatic = canActivate != null;
    running = visible = true;
    refreshFailed = false;
    submitted = false;
    _items = {for (final item in candidates) item.plugin.id: SourceInstallItem(item)};
    _elapsed
      ..reset()
      ..start();
    downloadTime = Duration.zero;
    _changed();
    final downloads = SourcePluginDownloads(
      candidates.map((item) => item.plugin),
      mayStart: mayStart,
      onProgress: (id, received) => _setPhase(id, SourceInstallPhase.downloading, received: received),
      onVerifying: (id) => _setPhase(id, SourceInstallPhase.verifying),
      onReady: (id) => _setPhase(id, SourceInstallPhase.ready, received: _items[id]!.plugin.byteLength),
      onFailure: _failedDownload,
    );
    final files = _VerifiedDownloads();
    final inputs = <({PluginTransferArtifact artifact, Stream<List<int>> bytes})>[];
    try {
      for (final item in items) {
        final plugin = item.plugin;
        try {
          final bytes = await downloads.take(plugin.id);
          inputs.add((artifact: plugin.artifact, bytes: await files.keep(bytes)));
        } on SourcePluginDownloadDeferred {
          rethrow;
        } on Object catch (error) {
          _failedDownload(plugin.id, error);
        }
      }
      downloadTime = _elapsed.elapsed;
      if (inputs.isEmpty) return null;
      submitted = true;
      for (final input in inputs) {
        _items[input.artifact.pluginId]!.phase = SourceInstallPhase.installing;
      }
      _changed();
      final results = canActivate != null
          ? await gateway.installUpdates(inputs, canActivate: canActivate)
          : await gateway.importArtifacts(
              inputs,
              forceUpgradePluginIds: {
                for (final input in inputs)
                  if (forceUpgradePluginIds.contains(input.artifact.pluginId)) input.artifact.pluginId,
              },
            );
      final byId = {for (final result in results ?? const <PluginTransferImportResult>[]) result.pluginId: result};
      for (final input in inputs) {
        final item = _items[input.artifact.pluginId]!;
        final result = byId[item.plugin.id];
        if (results == null) {
          item.phase = SourceInstallPhase.pending;
        } else if (result?.status == PluginTransferImportStatus.installed && result?.version == item.plugin.version) {
          item.phase = SourceInstallPhase.installed;
        } else {
          item.phase = SourceInstallPhase.failed;
          item.error = '安装失败或已隔离';
        }
      }
      _changed();
      return results;
    } on SourcePluginDownloadDeferred {
      for (final item in items.where((item) => item.phase != SourceInstallPhase.failed)) {
        item.phase = SourceInstallPhase.paused;
      }
      rethrow;
    } on Object catch (error) {
      for (final item in items.where((item) => item.phase != SourceInstallPhase.failed)) {
        item.phase = SourceInstallPhase.failed;
        item.error = switch (error) {
          PluginRuntimeException(code: 'disk_full') => '存储空间不足',
          PluginRuntimeException(code: 'invalid_request') => '安装计划已变化，请重新检查。',
          _ => '未能完成安装，请重新检查。',
        };
      }
      return null;
    } finally {
      downloads.close();
      await files.close();
    }
  }

  void finish({List<PluginRuntimePlugin> installed = const [], bool refreshFailed = false}) {
    _elapsed.stop();
    this.refreshFailed = refreshFailed;
    for (final plugin in installed) {
      final item = _items[plugin.id];
      if (item != null && item.phase == SourceInstallPhase.installed && plugin.pendingVersion == item.plugin.version) {
        item.phase = SourceInstallPhase.pending;
      }
    }
    running = false;
    _changed();
  }
}

final class _VerifiedDownloads {
  static const _memoryLimit = 8 * 1024 * 1024;
  int _buffered = 0;
  int _next = 0;
  Directory? _directory;

  Future<Stream<List<int>>> keep(Uint8List bytes) async {
    if (_buffered + bytes.length <= _memoryLimit) {
      _buffered += bytes.length;
      return Stream.value(bytes);
    }
    final directory = _directory ??= await (Platform.isAndroid ? await getTemporaryDirectory() : Directory.systemTemp).createTemp(
      'mgread-source-',
    );
    final file = File('${directory.path}/${_next++}.part');
    await file.writeAsBytes(bytes);
    return file.openRead();
  }

  Future<void> close() async {
    try {
      await _directory?.delete(recursive: true);
    } on FileSystemException {
      // The OS can reclaim the cache if a file is still open.
    }
  }
}
