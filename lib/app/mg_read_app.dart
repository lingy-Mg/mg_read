/// 应用路由、主题和后台服务的组合根。
/// 首屏遮罩由 AppStartupGate 持有；Runtime、更新和设备同步在首屏绘制后启动。
/// 异步完成后必须检查 mounted；全局订阅随根组件销毁而取消。
/// TV 根页面始终接管 Android 返回，防止关闭详情后系统直接退出 Activity。
/// 手机辅助 TV 从设置进入，根组件不挂载常驻连接悬浮入口。
/// TV 模式由根组件持有横屏租约，和媒体方向请求统一仲裁；关闭模式或销毁时释放。
library;

import 'package:mg_read/features/local_import/application/local_import_controller.dart';
import 'dart:async';
import 'package:mg_read/features/tv_companion/application/companion_controller.dart';

import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/app/app_router.dart';
import 'package:mg_read/app/app_startup.dart';
import 'package:mg_read/app/app_startup_gate.dart';
import 'package:mg_read/app/app_fatal_error_dialog_host.dart';
import 'package:mg_read/app/app_fatal_error_reporter.dart';
import 'package:mg_read/app/app_runtime_fatal_error_observer.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'app_tv_source_navigation.dart';
import 'package:mg_read/shared/presentation/theme/app_page_transitions.dart';
import '../shared/presentation/motion/app_motion_scope.dart';
import 'package:mg_read/app/app_tv_back_navigation.dart';
import 'package:mg_read/shared/presentation/theme/app_theme_mode_scope.dart';
import 'package:mg_read/app/data_source_system_error_dialog_host.dart';
import 'package:mg_read/app/data_source_system_error_reporter.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'app_background_tasks.dart';
import 'package:mg_read/features/lan_sync/application/device_sync_controller.dart';
import 'package:mg_read/features/lan_sync/application/lan_sync_preference.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/media/presentation/source_audio_playback_host.dart';
import 'package:mg_read/features/media/application/source_media_system_ui_controller.dart';
import 'package:mg_read/features/reader/presentation/chapter_cache_task_bar.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_destination_action.dart';
import 'package:mg_read/features/tv_companion/presentation/companion_connection_notice.dart';

/// The root widget for the MgRead host application.
class MgReadApp extends ConsumerStatefulWidget {
  /// Creates the application shell.
  const MgReadApp({super.key});

  @override
  ConsumerState<MgReadApp> createState() => _MgReadAppState();
}

class _MgReadAppState extends ConsumerState<MgReadApp> with WidgetsBindingObserver {
  Timer? _developmentSyncDebounce;
  StreamSubscription<RuntimeInitializationProgress>? _runtimeInitializationSubscription;
  final SourceMediaSystemUiLease _tvOrientation = SourceMediaSystemUiLease();
  bool _tvMode = false;
  bool _navigatorCanHandlePop = false;
  bool _companionKey(KeyEvent event) {
    if (_tvMode && (event is KeyDownEvent || event is KeyRepeatEvent)) ref.read(companionControllerProvider).localInteraction();
    return false;
  }

  bool _handleNavigationNotification(NavigationNotification notification) {
    _navigatorCanHandlePop = notification.canHandlePop;
    _syncFrameworkBack();
    return true;
  }

  void _syncFrameworkBack() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == null || lifecycle == AppLifecycleState.detached) return;
    unawaited(SystemNavigator.setFrameworkHandlesBack(_tvMode || _navigatorCanHandlePop));
  }

  @override
  void initState() {
    super.initState();
    ref.read(localImportControllerProvider);
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_companionKey);
    // Subscribe before warmup so a Runtime startup failure and later Node
    // lifecycle diagnostics both reach the same root-level fatal boundary.
    ref.read(runtimeFatalErrorObserverProvider);
    // Let the first usable library frame render before warming the process-
    // scoped Runtime. Every feature joins this one global startup Future.
    final startup = ref.read(appStartupControllerProvider);
    _runtimeInitializationSubscription = ref.read(pluginRuntimeGatewayProvider).initialization.listen((progress) {
      final stage = switch (progress.stage) {
        RuntimeInitializationStage.pluginInboxScanned => 'runtimeInbox',
        RuntimeInitializationStage.developmentPluginsScanned => 'runtimeDevelopmentScan',
        RuntimeInitializationStage.installedPluginsSnapshotted => 'runtimeInstalledSnapshot',
        RuntimeInitializationStage.pendingPluginsActivated => 'runtimePendingActivation',
        RuntimeInitializationStage.serviceReady => 'runtimeServiceReady',
        _ => null,
      };
      if (stage == null || startup.isClosed) return;
      startup.recordStage(
        stage,
        resultState: 'complete',
        phaseDurationMicros: progress.durationMicros,
        itemCount: progress.itemCount,
        catalogState: progress.catalogState,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_warmAfterLibrary(startup));
    });
  }

  Future<void> _warmAfterLibrary(AppStartupController startup) async {
    await startup.waitForSuccessfulLibraryTerminalFrame();
    if (!mounted || startup.isClosed) return;
    // Present the uncovered route before scheduling background startup work.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || startup.isClosed) return;
    try {
      final runtimeReady = await _warmPluginRuntime();
      startup.recordStage('runtimeReady', resultState: runtimeReady ? 'ready' : 'failure');
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (mounted && (lifecycle == null || lifecycle == AppLifecycleState.resumed)) {
        if (!_tvMode) await _updateCompanionRole(false);
        if (!mounted || !_isAppVisible) return;
        await ref.read(deviceSyncControllerProvider.notifier).start();
        if (!mounted) return;
        final syncEnabled = ref.read(lanSyncEnabledProvider);
        startup.recordStage(
          'deviceSyncReady',
          resultState: syncEnabled ? (ref.read(deviceSyncControllerProvider).started ? 'ready' : 'failure') : 'skipped',
        );
      }
    } finally {
      // Retention is maintenance, not startup; it must follow Runtime warmup.
      final maintenanceResult = await startup.runDeferredDiagnosticsMaintenance();
      startup.recordStage('maintenanceComplete', resultState: maintenanceResult);
    }
  }

  Future<bool> _warmPluginRuntime() async {
    try {
      final connection = await ref.read(pluginRuntimeConnectionProvider.future);
      if (!mounted) return false;
      ref
          .read(dataSourceSystemErrorReporterProvider)
          .reportQuarantinedSources(quarantinedCount: connection.startupRecovery.quarantinedCount);
      await ref.read(availablePluginSourcesProvider.future);
      return true;
    } on Object catch (error, stackTrace) {
      if (!mounted) return false;
      // The provider preserves the stable failure for feature UI to render.
      // Its application-layer span already records the failure safely.
      final observer = ref.read(runtimeFatalErrorObserverProvider);
      observer.observeLatestDiagnostics();
      if (!observer.hasObservedFatal) {
        ref.read(fatalErrorReporterProvider).reportFatalRuntimeFailure(AppError.fromUnknown(error), stackTrace, originalError: error);
      }
      return false;
    }
  }

  @override
  void didChangeAccessibilityFeatures() => setState(() {});

  void _toggleTheme(Brightness currentBrightness) {
    final AppSettingsManager settings = ref.read(appSettingsProvider);
    unawaited(settings.set(AppSettingKeys.themeMode, currentBrightness == Brightness.dark ? 'light' : 'dark'));
  }

  void _handleDevelopmentChanges(DevelopmentPluginChangeBatch batch) {
    final successful = batch.changes.where((change) => !change.isFailure).toList(growable: false);
    if (successful.isNotEmpty) {
      final pluginIds = successful.map((change) => change.pluginId).whereType<String>().toSet();
      ref.read(pluginRuntimeCatalogChangeProvider.notifier).publish(pluginIds: pluginIds.length == successful.length ? pluginIds : null);
      _developmentSyncDebounce?.cancel();
      _developmentSyncDebounce = Timer(const Duration(seconds: 2), () {
        _developmentSyncDebounce = null;
        if (mounted) unawaited(_syncDevelopmentChanges());
      });
    }
    for (final change in batch.changes.where((change) => change.isFailure)) {
      ref
          .read(dataSourceSystemErrorReporterProvider)
          .reportDevelopmentReloadFailure(
            errorCode: change.kind == DevelopmentPluginChangeKind.buildFailed ? 'plugin_build_failed' : 'plugin_load_failed',
            pluginId: change.pluginId,
            pluginName: change.pluginName,
            buildOutput: change.buildOutput,
          );
    }
  }

  Future<void> _syncDevelopmentChanges() async {
    try {
      await ref.read(availablePluginSourcesProvider.future);
      await ref.read(deviceSyncControllerProvider.notifier).syncAvailablePeers(pushChanges: true);
    } on Object {
      // 自动同步会按退避与低频校准重试；开发热更新本身保持成功。
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        final companion = ref.read(companionControllerProvider);
        companion.setForeground(true);
        if (_tvMode && companion.receiverEnabled) {
          unawaited(ref.read(companionNetworkProvider).setReceiverServiceActive(true));
          unawaited(ref.read(deviceSyncControllerProvider.notifier).setReceiverHostRequested(true));
        }
        if (ref.read(appStartupControllerProvider).isInteractive) {
          unawaited(ref.read(deviceSyncControllerProvider.notifier).start());
        }
        break;
      case AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached:
        final companion = ref.read(companionControllerProvider);
        final keepReceiving = state != AppLifecycleState.detached && _tvMode;
        companion.setForeground(keepReceiving);
        if (keepReceiving) {
          ref.read(deviceSyncControllerProvider.notifier).pauseSyncKeepingPeerServices();
        } else {
          unawaited(ref.read(deviceSyncControllerProvider.notifier).stop());
        }
        break;
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  void dispose() {
    _developmentSyncDebounce?.cancel();
    unawaited(_runtimeInitializationSubscription?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_companionKey);
    unawaited(_tvOrientation.releaseAndClose());
    super.dispose();
  }

  Future<void> _updateCompanionRole(bool tvMode) async {
    final service = ref.read(companionControllerProvider);
    try {
      await service.setTvMode(tvMode);
      if (mounted && _tvMode == tvMode && WidgetsBinding.instance.lifecycleState != AppLifecycleState.detached) {
        await ref.read(deviceSyncControllerProvider.notifier).setReceiverHostRequested(tvMode);
      }
    } on Object {
      // The companion page exposes permission/network failures and retry.
    }
  }

  bool get _isAppVisible {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(localImportControllerProvider, (_, controller) {
      if (!controller.takePendingOpenRequest()) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final router = ref.read(appRouterProvider);
        if (router.routeInformationProvider.value.uri.path != '/local-import') router.push('/local-import');
      });
    });
    // SettingsManager keeps a stable identity, so watch its status stream to
    // rebuild the root when an appearance setting changes.
    ref.watch(appSettingsStatusProvider);
    final AppSettingsManager settings = ref.watch(appSettingsProvider);
    final bool tvMode = settings.get(AppSettingKeys.tvMode);
    if (_tvMode != tvMode) {
      _tvMode = tvMode;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tvMode == tvMode) {
          unawaited(tvMode ? _tvOrientation.setMode(SourceMediaSystemUiMode.landscapeEdgeToEdge) : _tvOrientation.release());
          _syncFrameworkBack();
          unawaited(_updateCompanionRole(tvMode));
        }
      });
    }
    final AppThemeColor themeColor = AppThemeColor.fromId(settings.get(AppSettingKeys.themeColor));
    final AppDarkThemeColor darkThemeColor = AppDarkThemeColor.fromId(settings.get(AppSettingKeys.darkThemeColor));
    final ThemeMode themeMode = switch (settings.get(AppSettingKeys.themeMode)) {
      'dark' => ThemeMode.dark,
      'light' => ThemeMode.light,
      _ => ThemeMode.system,
    };
    ref.listen(pluginRuntimeDevelopmentChangesProvider, (_, next) {
      next.whenData(_handleDevelopmentChanges);
    });
    final router = ref.watch(appRouterProvider);
    final noAnimations = settings.get(AppSettingKeys.noAnimations);
    final disableMotion = noAnimations || WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    ThemeData motionTheme(ThemeData theme) => motionThemeData(
      theme.copyWith(pageTransitionsTheme: AppPageTransitionsBuilder.theme(disabled: disableMotion)),
      disabled: disableMotion,
    );
    return MaterialApp.router(
      title: 'MgRead',
      debugShowCheckedModeBanner: false,
      theme: motionTheme(AppTheme.light(color: themeColor)),
      themeAnimationDuration: disableMotion ? Duration.zero : AppMotion.themeTransition,
      themeAnimationCurve: AppMotion.standardCurve,
      darkTheme: motionTheme(
        tvMode
            ? appTvTheme(AppTheme.dark(color: darkThemeColor), viewport: MediaQuery.sizeOf(context))
            : AppTheme.dark(color: darkThemeColor),
      ),
      themeMode: tvMode ? ThemeMode.dark : themeMode,
      routerConfig: router,
      onNavigationNotification: _handleNavigationNotification,
      builder: (BuildContext context, Widget? child) {
        final pageBackground = AppThemeTokens.of(context).pageBackground;
        return AppMotionScope(
          disabled: noAnimations,
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: (Theme.of(context).brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
              // Android 15 draws the status bar edge-to-edge. Declare its
              // contrast here so a platform default color cannot flash above a
              // loading destination before that page supplies its own chrome.
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: pageBackground,
              systemNavigationBarDividerColor: pageBackground,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                TvModeScope(
                  enabled: tvMode,
                  onChanged: (value) => unawaited(settings.set(AppSettingKeys.tvMode, value)),
                  child: SourceAudioPlaybackNavigator(
                    backButtonDispatcher: router.backButtonDispatcher,
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        AppStartupGate(
                          child: DataSourceSystemErrorDialogHost(
                            reporter: ref.watch(dataSourceSystemErrorReporterProvider),
                            child: AppFatalErrorDialogHost(
                              reporter: ref.watch(fatalErrorReporterProvider),
                              child: AppTvBackNavigation(
                                router: router,
                                enabled: tvMode,
                                child: AppThemeModeScope(
                                  themeMode: themeMode,
                                  onToggleTheme: _toggleTheme,
                                  child: TvNavigationHandoff(
                                    child: AppTvSourceNavigation(
                                      enabled: tvMode,
                                      router: router,
                                      child: Listener(
                                        onPointerDown: tvMode ? (_) => ref.read(companionControllerProvider).localInteraction() : null,
                                        child: TvRemoteShortcuts(enabled: tvMode, child: child ?? const SizedBox.shrink()),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const AppBackgroundTasks(),
                        const ChapterCacheTaskBar(),
                      ],
                    ),
                  ),
                ),
                if (tvMode) CompanionConnectionNotice(connections: ref.watch(companionControllerProvider).receiverConnections),
              ],
            ),
          ),
        );
      },
    );
  }
}
