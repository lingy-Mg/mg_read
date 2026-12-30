/// 首次空闲和定期检查已安装的 Node 来源，按 ID 排除开发项目和同步开发副本。下载与安装共用管理锁，
/// Runtime 在发布前重新确认空闲，已开始阅读或播放时只暂存到下次启动。
/// 自动检查和安装共用失败退避，手动查询不会把尚未安装的更新记为成功。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/app_update/application/update_check_result.dart';

import 'plugin_runtime_connection.dart';
import 'source_collection_import.dart';
import 'source_install_progress.dart';
import 'source_plugin_transfer_gateway.dart';

final sourceUpdateCoordinatorProvider = Provider<SourceUpdateCoordinator>(
  (ref) => SourceUpdateCoordinator(
    settings: ref.read(appSettingsProvider),
    mayStartAutomatic: () =>
        ref.mounted &&
        (WidgetsBinding.instance.lifecycleState == null || WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed),
    catalog: ref.read(onlineSourceCatalogServiceProvider),
    gateway: ref.read(sourcePluginTransferGatewayProvider),
    progress: ref.read(sourceInstallProgressProvider),
    withImportLock: (run) => ref.read(pluginRuntimeSourceImportProvider.notifier).importSourceCollection(run, initialMessage: '正在自动更新数据源'),
    installed: () async => (await ref.read(pluginRuntimeConnectionProvider.future)).plugins,
  ),
);

/// A development project shadows the installed source with the same ID.
/// Synced development builds carry the Runtime's reserved version marker
/// even when their status is active, disabled or pending.
Map<String, PluginRuntimePlugin> _releaseSources(List<PluginRuntimePlugin> plugins) {
  final protected = {
    for (final plugin in plugins)
      if (plugin.status == 'development' ||
          plugin.activeVersion?.contains('-devsync.') == true ||
          plugin.pendingVersion?.contains('-devsync.') == true)
        plugin.id,
  };
  return {
    for (final plugin in plugins)
      if (plugin.engine == 'node' && !protected.contains(plugin.id)) plugin.id: plugin,
  };
}

final class SourceUpdateCoordinator {
  SourceUpdateCoordinator({
    required this.settings,
    required this.catalog,
    required this.gateway,
    required this.installed,
    SourceInstallProgress? progress,
    this.withImportLock,
    DateTime Function()? clock,
    this.mayStartAutomatic,
  }) : progress = progress ?? SourceInstallProgress(),
       _clock = clock ?? DateTime.now;
  final SourceInstallProgress progress;
  final Future<List<PluginTransferImportResult>?> Function(Future<List<PluginTransferImportResult>?> Function() run)? withImportLock;
  final bool Function()? mayStartAutomatic;
  final AppSettingsManager settings;
  final OnlineSourceCatalogReader catalog;
  final SourcePluginTransferGateway gateway;
  final Future<List<PluginRuntimePlugin>> Function() installed;
  final DateTime Function() _clock;
  final AutomaticCheckTiming _timing = AutomaticCheckTiming();
  bool _restored = false;
  bool _downloadPending = false;
  bool _checkedThisLaunch = false;
  Future<UpdateCheckResult<List<SourceCollectionCandidate>>>? _checking;
  Future<void>? _preparing;
  List<SourceCollectionCandidate>? _pending;

  Future<void> prepareAutomaticUpdates({required bool Function() mayContinue}) =>
      _preparing ??= _prepareAutomaticUpdates(mayContinue).whenComplete(() => _preparing = null);

  bool get _automaticEnabled =>
      settings.supports(AppSettingKeys.sourceAutoUpdateCheckEnabled) && settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled);

  Future<void> _prepareAutomaticUpdates(bool Function() mayContinue) async {
    bool allowed() => _automaticEnabled && mayStartAutomatic?.call() != false && mayContinue();
    if (!allowed()) return;
    final updates = _pending ?? (await check()).value;
    if (updates == null) return;
    if (updates.isEmpty) {
      _downloadPending = false;
      await _saveTiming();
      return;
    }
    _pending = updates;
    _downloadPending = true;
    // An interrupted transfer should retry even after the catalog request succeeded.
    await _saveTiming();
    try {
      if (!allowed()) return;
      // A hot reload or directory switch can replace a source while the
      // catalog is loading or while an earlier check is waiting for idle.
      final current = _releaseSources(await installed());
      if (!allowed()) return;
      final eligible = updates.where((update) {
        final plugin = current[update.plugin.id];
        return plugin != null && plugin.activeVersion != update.plugin.version && plugin.pendingVersion != update.plugin.version;
      }).toList();
      if (eligible.isEmpty) {
        _pending = null;
        _downloadPending = false;
        _timing.complete(_clock(), success: true);
        await _saveTiming();
        return;
      }
      var started = false;
      Future<List<PluginTransferImportResult>?> run() {
        started = true;
        return progress.install(
          eligible,
          gateway,
          updating: true,
          // Let a foreground transfer finish if a reader opens. The Runtime
          // will then defer activation rather than interrupting the session.
          mayStart: () => _automaticEnabled && mayStartAutomatic?.call() != false,
          canActivate: () {
            // Turning automation off cancels publication, including next-launch staging.
            if (!_automaticEnabled) throw const SourcePluginDownloadDeferred();
            return allowed();
          },
        );
      }

      try {
        final results = await (withImportLock == null ? run() : withImportLock!(run));
        if (!started) return;
        progress.finish(installed: results == null ? const [] : await installed());
      } on Object {
        if (started) progress.finish(refreshFailed: !progress.paused);
        rethrow;
      }
      _pending = null;
      _downloadPending = false;
      _timing.complete(_clock(), success: progress.failed == 0);
      await _saveTiming();
    } on SourcePluginDownloadDeferred {
      // A lifecycle change is not a download failure.
    } on Object {
      _pending = null;
      _downloadPending = false;
      _timing.complete(_clock(), success: false);
      await _saveTiming();
    }
  }

  Future<UpdateCheckResult<List<SourceCollectionCandidate>>> check({bool force = false}) async {
    if (const bool.fromEnvironment('MGREAD_NATIVE_RUNTIME')) return const UpdateCheckResult(UpdateCheckStatus.unsupported);
    if (!force &&
        (!settings.supports(AppSettingKeys.sourceAutoUpdateCheckEnabled) || !settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled))) {
      return const UpdateCheckResult(UpdateCheckStatus.skipped);
    }
    final active = _checking;
    if (active != null) {
      final result = await active;
      if (!force || result.status != UpdateCheckStatus.skipped) return result;
    }
    return _checking ??= _check(force).whenComplete(() => _checking = null);
  }

  Future<UpdateCheckResult<List<SourceCollectionCandidate>>> _check(bool force) async {
    if (!_restored) {
      _restored = true;
      if (settings.supports(AppSettingKeys.sourceUpdateCheckState)) {
        final state = settings.get(AppSettingKeys.sourceUpdateCheckState);
        _timing.restore(state);
        _downloadPending = state['downloadPending'] == true;
      }
    }
    final now = _clock();
    if (!force && (_timing.failures > 0 || (_checkedThisLaunch && !_downloadPending)) && !_timing.isDue(now, const Duration(hours: 4))) {
      return const UpdateCheckResult(UpdateCheckStatus.skipped);
    }
    try {
      final plugins = await installed();
      if (!force && mayStartAutomatic?.call() == false) return const UpdateCheckResult(UpdateCheckStatus.skipped);
      final node = _releaseSources(plugins);
      if (node.isEmpty) return const UpdateCheckResult(UpdateCheckStatus.upToDate, value: []);
      final catalogPlugins = (await catalog.loadCatalog()).plugins;
      final collection = SourceCollection([
        for (final item in catalogPlugins)
          if (node.containsKey(item.id) && node[item.id]!.pendingVersion != item.version) item,
      ]);
      if (!force && mayStartAutomatic?.call() == false) return const UpdateCheckResult(UpdateCheckStatus.skipped);
      final plan = collection.plugins.isEmpty
          ? const <PluginTransferPlanItem>[]
          : await gateway.plan([for (final item in collection.plugins) item.artifact]);
      final updates = sourceCollectionAvailableUpdates(planSourceCollection(collection: collection, plan: plan, installed: plugins));
      if (force) {
        _pending = null;
      } else {
        _checkedThisLaunch = true;
        if (updates.isEmpty) _timing.complete(now, success: true);
      }
      return UpdateCheckResult(updates.isEmpty ? UpdateCheckStatus.upToDate : UpdateCheckStatus.available, value: updates);
    } on Object catch (error) {
      if (!force) _timing.complete(now, success: false);
      return UpdateCheckResult(UpdateCheckStatus.failed, error: error);
    } finally {
      if (!force) await _saveTiming();
    }
  }

  Future<void> _saveTiming() async {
    if (!settings.supports(AppSettingKeys.sourceUpdateCheckState)) return;
    try {
      await settings.set(AppSettingKeys.sourceUpdateCheckState, {..._timing.toJson(), 'downloadPending': _downloadPending});
    } on Object {
      /* Memory cadence survives IO failure. */
    }
  }
}
