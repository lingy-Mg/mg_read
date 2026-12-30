/// Video-source route launcher for the independently maintained player.
///
/// This host keeps source groups neutral, creates video playback sessions, and
/// owns route-scoped orientation, system UI, screen-awake and brightness
/// lifetimes. It retains no media URL, request header, cookie or Runtime state.
/// Shelf launches discard their placeholder catalog before player setup.
/// Playback failures also dismiss the entry cover so retry remains reachable.
/// Native hardware policy, sampled once per setup, selects compatible Android
/// video output independently of the TV layout setting.
/// User decoder/output overrides are also sampled once; rebuilds never replace
/// the live player's native configuration.
/// Covered routes cannot reclaim the companion binding from a newer player.
/// Download tasks outlive this route. Offline playback keeps a file lease until
/// its route has been removed. Torrent playback borrows a loopback stream
/// from the import flow until the route's exit transition has completed.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/byte_size.dart';
import 'package:mg_read/core/lifecycle/app_startup.dart';
import 'package:mg_read/shared/presentation/app_navigation_activity.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/media/application/source_audio_playback_service.dart';
import 'package:mg_read/features/media/application/source_video_cache.dart';
import 'package:mg_read/features/media/application/source_video_data_source.dart';
import 'package:mg_read/features/media/application/source_video_audio_session_controller.dart';
import 'package:mg_read/features/media/application/source_video_fullscreen_controller.dart';
import 'package:mg_read/features/media/application/source_video_playback_platform_controller.dart';
import 'package:mg_read/features/media/application/source_video_preferences.dart';
import 'package:mg_read/features/media/application/torrent_video_playback.dart';
import 'package:mg_read/features/media/application/torrent_video_catalog.dart';
import 'package:mg_read/features/media/application/torrent_video_session.dart';
import 'package:mg_read/features/media/application/transient_source_video_playback_state_store.dart';
import 'package:mg_read/features/media/data/torrent_range_server.dart';
import 'package:mg_read/features/media/presentation/media_entry_cover.dart';
import 'package:mg_read/features/media/presentation/source_video_downloads_page.dart';
import 'package:mg_read/features/network_proxy/application/flutter_network_proxy_manager.dart';
import 'package:mg_read/features/network_proxy/application/network_proxy_settings.dart';
import 'package:mg_read/features/lan_sync/application/device_identity_store.dart';
import 'package:mg_read/features/tv_companion/application/companion_media_host.dart';
import 'package:mg_read/features/tv_companion/domain/companion_models.dart';
import 'package:mg_read/features/tv_companion/presentation/video_play_on_tv_action.dart';
import 'package:mg_read/shared/presentation/motion/app_motion.dart';

/// Opens one selected neutral video group/episode in the video player.
Future<void> openTransientSourceVideoPlayer(
  BuildContext context, {
  required NavigatorState navigator,
  required PluginContentDetail detail,
  required PluginChaptersResult firstCatalogPage,
  required PluginChapterSummary chapter,
  String? libraryItemId,
  String? initialGroupId,
  Duration? initialPosition,
  String? playbackSessionId,
  String? controllerDeviceId,
}) async {
  if (!context.mounted || !navigator.mounted) return;
  if (firstCatalogPage.isTorrentCatalog) {
    final release = firstCatalogPage.torrentRelease(chapter.id);
    if (release == null || firstCatalogPage.pluginId != detail.pluginId) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('磁力资源不可用，请刷新后重试。')));
      return;
    }
    return showTorrentVideoImport(context, source: release, onPlay: openTorrentVideoPlayer);
  }
  final groups = firstCatalogPage.groups;
  final explicitlySelected = initialGroupId == null
      ? null
      : groups.where((group) => group.id == initialGroupId && group.episodes.any((episode) => episode.id == chapter.id)).firstOrNull;
  final identicalMatches = groups.where((group) => group.episodes.any((episode) => identical(episode, chapter))).toList();
  final idMatches = groups.where((group) => group.episodes.any((episode) => episode.id == chapter.id)).toList();
  final group =
      explicitlySelected ??
      (identicalMatches.length == 1
          ? identicalMatches.single
          : idMatches.length == 1
          ? idMatches.single
          : null);
  if (group == null && idMatches.length > 1) throw StateError('ambiguous_video_group');
  final container = ProviderScope.containerOf(context, listen: false);
  final diagnostics = container.read(diagnosticsManagerProvider);
  final startupSession = VideoStartupSession(diagnostics.idGenerator.nextId('video_startup'));
  _recordStartupEvent(diagnostics, startupSession.mark(VideoStartupPhase.click, state: VideoStartupState.started));
  final audioStop = container.read(sourceAudioPlaybackServiceProvider.notifier).stop();
  if (!navigator.mounted) {
    await audioStop;
    return;
  }
  return navigator.push<void>(
    MaterialPageRoute<void>(
      settings: const RouteSettings(name: appContentSessionRouteName),
      builder: (_) => SourceVideoPlayerDestination(
        container: container,
        navigator: navigator,
        detail: detail,
        initialCatalog: firstCatalogPage,
        initialGroupId: group?.id ?? initialGroupId ?? 'default',
        initialEpisodeId: chapter.id,
        libraryItemId: libraryItemId,
        initialPosition: initialPosition,
        playbackSessionId: playbackSessionId ?? diagnostics.idGenerator.nextId('video_session'),
        controllerDeviceId: controllerDeviceId,
        playbackGate: audioStop,
        startupSession: startupSession,
        diagnostics: diagnostics,
      ),
    ),
  );
}

final class SourceVideoPlayerDestination extends StatefulWidget {
  const SourceVideoPlayerDestination({
    super.key,
    required this.container,
    required this.navigator,
    required this.detail,
    required this.initialCatalog,
    required this.initialGroupId,
    required this.initialEpisodeId,
    required this.libraryItemId,
    required this.initialPosition,
    required this.playbackSessionId,
    required this.controllerDeviceId,
    required this.playbackGate,
    required this.startupSession,
    required this.diagnostics,
    this.initialSetup,
    this.preparedSession,
    this.activeCompleter,
    this.autoPlay = true,
    this.deferPlatformActivation = false,
    this.beforePlaybackActivation,
    this.ensurePlaybackActivationCurrent,
    this.stateCompleter,
  });

  final ProviderContainer container;
  final NavigatorState navigator;
  final PluginContentDetail detail;
  final PluginChaptersResult initialCatalog;
  final String initialGroupId;
  final String initialEpisodeId;
  final String? libraryItemId;
  final Duration? initialPosition;
  final String playbackSessionId;
  final String? controllerDeviceId;
  final SourceVideoPlayerSetup? initialSetup;
  final VideoPreparedSession? preparedSession;
  final Completer<void>? activeCompleter;
  final bool autoPlay;
  final bool deferPlatformActivation;
  final Future<void> Function()? beforePlaybackActivation;
  final VoidCallback? ensurePlaybackActivationCurrent;
  final Completer<SourceVideoPlayerDestinationState>? stateCompleter;
  final Future<void> playbackGate;
  final VideoStartupSession startupSession;
  final DiagnosticsManager diagnostics;

  @override
  State<SourceVideoPlayerDestination> createState() => SourceVideoPlayerDestinationState();
}

final class SourceVideoPlayerDestinationState extends State<SourceVideoPlayerDestination> {
  late SourceVideoFullscreenController _fullscreenController;
  late SourceVideoPlaybackPlatformController _playbackPlatformController;
  late SourceVideoAudioSessionController _audioSessionController;
  late final VideoPlayerController _playerController;
  SourceVideoPlayerSetup? _setup;
  Object? _setupFailure;
  bool _firstFramePresented = false;
  bool _registeredWithCompanion = false;
  bool _preparedPlaybackStarted = false;
  final Completer<void> _closedCompleter = Completer<void>();
  int _generation = 0;

  Future<Uri?> _findCachedEpisode(String contentId, String groupId, String episodeId) => widget.container
      .read(sourceVideoCacheProvider)
      .findPlaybackUri((pluginId: widget.detail.pluginId, contentId: contentId, groupId: groupId, episodeId: episodeId));

  @override
  void initState() {
    super.initState();
    _fullscreenController = SourceVideoFullscreenController(tvMode: widget.container.read(appSettingsProvider).get(AppSettingKeys.tvMode));
    _playbackPlatformController = SourceVideoPlaybackPlatformController();
    _playerController = VideoPlayerController();
    _audioSessionController = SourceVideoAudioSessionController(onPauseRequested: _pauseForSystemInterruption);
    if (widget.stateCompleter case final completer?) {
      if (!completer.isCompleted) completer.complete(this);
    }
    if (!widget.deferPlatformActivation) unawaited(_fullscreenController.activate());
    _recordStartupEvent(
      widget.diagnostics,
      widget.startupSession.mark(VideoStartupPhase.routePresented, state: VideoStartupState.completed),
    );
    _playerController.addListener(_completeActivationIfReady);
    final initialSetup = widget.initialSetup;
    if (initialSetup != null) {
      _setup = initialSetup;
      _completeActivationIfReady();
    } else {
      unawaited(_prepare());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final setup = _setup;
    if (setup != null) _registerCompanionMedia(setup);
  }

  Future<void> _prepare() async {
    final generation = ++_generation;
    setState(() {
      _setup = null;
      _setupFailure = null;
      _firstFramePresented = false;
    });
    try {
      final libraryFuture = widget.container.read(appStartupControllerProvider).contentLibrary;
      final itemId = widget.libraryItemId == null ? null : LibraryItemId(widget.libraryItemId!);
      final proxyUri = widget.container.read(configuredFlutterNetworkProxyManagerProvider).playerProxyUriFor(NetworkProxyTraffic.video);
      final preferAndroidSurface = await readSourceVideoDirectSurfacePreference();
      final videoPreferences = SourceVideoPreferences.fromSettings(widget.container.read(appSettingsProvider));
      if (!mounted || generation != _generation) return;
      final sources = await widget.container.read(sourceContentGatewayProvider).listSources();
      final pluginVersion = sources.where((source) => source.id == widget.detail.pluginId).firstOrNull?.pluginVersion ?? 'unknown';
      final identityFuture = widget.container
          .read(deviceIdentityStoreProvider)
          .loadOrCreateIdentity()
          .then((identity) => identity.deviceId);
      final library = await libraryFuture;
      final privateContent = itemId == null ? false : (await library.getLibraryItem(itemId))?.visibility == LibraryVisibility.private;
      if (!mounted || generation != _generation) return;
      final setup = SourceVideoPlayerSetup(
        dataSource: SourceVideoDataSource(
          gateway: widget.container.read(sourceContentGatewayProvider),
          pluginId: widget.detail.pluginId,
          initialDetail: widget.detail,
          // Shelf entry data may contain only the stable launch placeholder.
          // Force the player to resolve the real source catalog in that case.
          initialCatalog: widget.libraryItemId == null ? widget.initialCatalog : null,
          playbackGate: widget.playbackGate,
          findCachedEpisode: privateContent ? null : _findCachedEpisode,
          adFilterEnabled: videoPreferences.adFilterEnabled,
        ),
        stateStore: TransientSourceVideoPlaybackStateStore(
          contentId: widget.detail.summary.id,
          initialGroupId: widget.initialGroupId,
          initialEpisodeId: widget.initialEpisodeId,
          libraryFuture: libraryFuture,
          libraryItemId: itemId,
          initialPosition: widget.initialPosition,
          pluginId: widget.detail.pluginId,
          pluginVersion: pluginVersion,
          title: widget.detail.summary.title,
          originDeviceIdFuture: identityFuture,
          playbackSessionId: widget.playbackSessionId,
          controllerDeviceId: widget.controllerDeviceId,
          privateContent: privateContent,
        ),
        proxyUri: proxyUri,
        preferAndroidSurface: preferAndroidSurface,
        preferences: videoPreferences,
        pluginVersion: pluginVersion,
        privateContent: privateContent,
        canSystemVolume: await _canControlSystemVolume(),
      );
      setState(() => _setup = setup);
      _registerCompanionMedia(setup);
      _completeActivationIfReady();
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _setupFailure = error);
    }
  }

  void _registerCompanionMedia(SourceVideoPlayerSetup setup) {
    if (!mounted) return;
    final host = widget.container.read(companionMediaHostProvider);
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    if (_registeredWithCompanion && host.active?.owner == this && host.active?.route == route) return;
    _registeredWithCompanion = true;
    host.register(
      CompanionMediaBinding(
        owner: this,
        controller: _playerController,
        content: CompanionContentRef(
          pluginId: setup.dataSource.pluginId,
          pluginVersion: setup.pluginVersion,
          contentId: widget.detail.summary.id,
          title: widget.detail.summary.title,
          groupId: widget.initialGroupId,
          episodeId: widget.initialEpisodeId,
        ),
        sessionId: widget.playbackSessionId,
        systemVolumeRead: _playbackPlatformController.readSystemVolume,
        systemVolumeWrite: _playbackPlatformController.setSystemVolume,
        canSystemVolume: setup.canSystemVolume,
        privateContent: setup.privateContent,
        onSaveFailure: () => setup.stateStore.saveFailure,
        route: route,
      ),
    );
  }

  void _completeActivationIfReady() {
    final snapshot = _playerController.snapshot;
    if (widget.preparedSession != null && widget.deferPlatformActivation && snapshot.firstFrameReady && !_preparedPlaybackStarted) {
      _preparedPlaybackStarted = true;
      unawaited(_activatePreparedPlayback());
    }
    final completer = widget.activeCompleter;
    if (completer == null || completer.isCompleted) return;
    if (snapshot.failure != null) {
      _presentPlayer();
      completer.completeError(StateError(snapshot.failure?.code ?? 'player_failed'));
      return;
    }
    if (snapshot.firstFrameReady && snapshot.playing) {
      _presentPlayer();
      completer.complete();
    }
  }

  Future<void> _activatePreparedPlayback() async {
    try {
      widget.ensurePlaybackActivationCurrent?.call();
      await widget.beforePlaybackActivation?.call();
      widget.ensurePlaybackActivationCurrent?.call();
      if (!mounted) return;
      await _fullscreenController.activate();
      widget.ensurePlaybackActivationCurrent?.call();
      if (!mounted) return;
      await _playbackPlatformController.setPlaybackActive(true);
      widget.ensurePlaybackActivationCurrent?.call();
      if (!mounted) return;
      await _audioSessionController.setPlaybackActive(true);
      widget.ensurePlaybackActivationCurrent?.call();
      if (!mounted) return;
      await _playerController.play();
      try {
        widget.ensurePlaybackActivationCurrent?.call();
      } on Object {
        await _playerController.pause();
        rethrow;
      }
    } on Object catch (error) {
      final completer = widget.activeCompleter;
      if (completer != null && !completer.isCompleted) completer.completeError(error);
    }
  }

  bool get isCurrentRoute => ModalRoute.of(context)?.isCurrent == true;
  Route<dynamic>? get modalRoute => ModalRoute.of(context);
  Future<void> get closedFuture => _closedCompleter.future;

  Future<void> relinquishPlatformSession() async {
    await Future.wait<void>(<Future<void>>[
      _fullscreenController.restoreAndClose(),
      _playbackPlatformController.restoreAndClose(),
      _audioSessionController.restoreAndClose(),
    ], eagerError: false);
  }

  Future<void> reclaimPlatformSession() async {
    if (!mounted) return;
    _fullscreenController = SourceVideoFullscreenController(tvMode: widget.container.read(appSettingsProvider).get(AppSettingKeys.tvMode));
    _playbackPlatformController = SourceVideoPlaybackPlatformController();
    _audioSessionController = SourceVideoAudioSessionController(onPauseRequested: _pauseForSystemInterruption);
    // A failed handoff can restore a player that Escape already windowed.
    if (!_fullscreenController.initiallyFullscreen || _playerController.snapshot.fullscreenRequested) {
      await _fullscreenController.activate();
    }
    await _playbackPlatformController.setPlaybackActive(_playerController.snapshot.playing);
    await _audioSessionController.setPlaybackActive(_playerController.snapshot.playing);
  }

  Future<bool> _canControlSystemVolume() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      final fixed = await const MethodChannel(
        'mgread/media_system_volume',
      ).invokeMethod<bool>('isSystemVolumeFixed').timeout(const Duration(seconds: 2));
      return fixed == false;
    } on Object {
      return false;
    }
  }

  void _exit() {
    if (widget.navigator.mounted && widget.navigator.canPop()) widget.navigator.pop();
  }

  void _presentPlayer() {
    if (mounted && !_firstFramePresented) setState(() => _firstFramePresented = true);
  }

  Future<void> _pauseForSystemInterruption() async {
    if (!mounted || !_playerController.snapshot.playing) return;
    await _playerController.pause();
  }

  Future<void> _showDownloadActions(SourceVideoPlayerSetup setup) async {
    final snapshot = _playerController.snapshot;
    final groupId = snapshot.activeGroupId;
    final episodeId = snapshot.activeEpisodeId;
    if (groupId == null || episodeId == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('请先选择要下载的集数。')));
      return;
    }
    final episode = snapshot.groups
        .where((group) => group.id == groupId)
        .firstOrNull
        ?.episodes
        .where((item) => item.id == episodeId)
        .firstOrNull;
    final detail = widget.detail;
    final contentId = snapshot.contentId;
    final source = SourceVideoDataSource(
      gateway: setup.dataSource.gateway,
      pluginId: detail.pluginId,
      initialDetail: setup.dataSource.initialDetail,
      initialCatalog: setup.dataSource.initialCatalog,
      adFilterEnabled: setup.preferences.adFilterEnabled,
    );
    await showSourceVideoDownloadActions(
      context,
      cache: widget.container.read(sourceVideoCacheProvider),
      key: (pluginId: detail.pluginId, contentId: contentId, groupId: groupId, episodeId: episodeId),
      title: snapshot.title,
      episodeTitle: episode?.title ?? episodeId,
      coverBytes: detail.summary.coverBytes,
      resolve: () => source.resolveDownloadEpisode(contentId, groupId: groupId, episodeId: episodeId),
      onPlay: (downloadContext, entry) async {
        if (!mounted) return;
        await _playerController.pause();
        if (downloadContext.mounted) await openCachedSourceVideoPlayer(downloadContext, entry);
      },
      onPlayTorrent: (downloadContext, session, file) async {
        if (!mounted) return;
        await _playerController.pause();
        if (downloadContext.mounted) await openTorrentVideoPlayer(downloadContext, session, file);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final setup = _setup;
    if (setup == null) {
      return PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) _exit();
        },
        child: MediaEntryCoverSurface(
          kind: MediaEntryKind.video,
          title: widget.detail.summary.title,
          coverBytes: widget.detail.summary.coverBytes,
          failureMessage: _setupFailure == null ? null : '播放器准备失败，请重试。',
          onRetry: _setupFailure == null ? null : () => unawaited(_prepare()),
          onExit: _exit,
        ),
      );
    }
    return MediaEntryCoverTransition(
      kind: MediaEntryKind.video,
      title: widget.detail.summary.title,
      coverBytes: widget.detail.summary.coverBytes,
      presented: _firstFramePresented,
      loadingDetail: ValueListenableBuilder<int?>(
        valueListenable: _playerController.downloadBytesPerSecond,
        builder: (_, speed, _) => speed == null
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '下载 ${formatStorageBytes(speed)}/s',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white),
                ),
              ),
      ),
      onExit: _exit,
      child: VideoPlayerView(
        showNetworkStats: widget.container.read(appSettingsProvider).get(AppSettingKeys.videoNetworkStats),
        tvMode: widget.container.read(appSettingsProvider).get(AppSettingKeys.tvMode),
        initiallyFullscreen: _fullscreenController.initiallyFullscreen,
        key: const Key('source-video-player'),
        contentId: widget.detail.summary.id,
        dataSource: setup.dataSource,
        stateStore: setup.stateStore,
        controller: _playerController,
        topRightAction: setup.privateContent
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  IconButton(
                    key: const Key('source-video-download'),
                    tooltip: '下载缓存',
                    icon: const Icon(Icons.download_rounded, color: Colors.white),
                    onPressed: () => unawaited(_showDownloadActions(setup)),
                  ),
                  const VideoPlayOnTvAction(),
                ],
              ),
        tvAction: setup.privateContent ? null : (label: '下载缓存', icon: Icons.download_rounded, onPressed: () => _showDownloadActions(setup)),
        preparedSession: widget.preparedSession,
        autoPlay: widget.autoPlay,
        observer: _VideoEntryObserver(
          delegate: _DismissVideoPlayerObserver(
            widget.navigator,
            _fullscreenController,
            _playbackPlatformController,
            _audioSessionController,
            route: ModalRoute.of(context),
          ),
          onPresented: _presentPlayer,
          onActivationFailure: (failure) {
            final pending = widget.activeCompleter;
            if (pending != null && !pending.isCompleted) {
              pending.completeError(
                VideoPlayerLoadException(message: failure.message, code: failure.code ?? 'video_activation_failed', location: '激活候选视频'),
              );
            }
          },
          diagnostics: widget.diagnostics,
        ),
        startupSession: widget.startupSession,
        backendFactory:
            setup.backendFactory ??
            () => createMediaKitVideoPlaybackBackend(
              proxyUri: setup.proxyUri,
              preferAndroidSurface: setup.preferAndroidSurface,
              decoderMode: setup.preferences.decoderMode,
              androidOutputMode: setup.preferences.androidOutputMode,
            ),
      ),
    );
  }

  @override
  void dispose() {
    _generation++;
    widget.container.read(companionMediaHostProvider).unregister(this);
    _playerController.removeListener(_completeActivationIfReady);
    widget.preparedSession?.dispose();
    unawaited(
      relinquishPlatformSession().whenComplete(() {
        if (!_closedCompleter.isCompleted) _closedCompleter.complete();
      }),
    );
    _playerController.dispose();
    super.dispose();
  }
}

/// Active BT jobs lend the existing worker. Completed downloads need no swarm.
Future<void> openCachedSourceVideoPlayer(BuildContext context, SourceVideoCacheEntry entry) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final cache = container.read(sourceVideoCacheProvider);
  final torrent = entry.key.pluginId == torrentVideoDownloadSource;
  if (torrent && entry.status != SourceVideoCacheStatus.completed) {
    if (await cache.watchTorrent(entry.key, (session, file) => _openTorrentSession(context, session, file))) return;
    if (cache.entryOf(entry.key)?.status != SourceVideoCacheStatus.completed) {
      throw SourceVideoCacheException(cache.entryOf(entry.key)?.error ?? '暂时无法继续观看，请重试。');
    }
  }
  await cache.withExportFile<void>(entry.key, (file, _, _) async {
    if (!context.mounted) return;
    await _openLocalVideoPlayer(
      context,
      contentId: entry.key.contentId,
      source: _CachedVideoDataSource(entry, file.uri),
      stateStore: torrent
          ? TorrentVideoPlaybackStateStore.offline(
              contentId: entry.key.contentId,
              fileIndex: int.parse(entry.key.episodeId),
              openLibrary: () => container.read(appStartupControllerProvider).contentLibrary,
            )
          : _CachedVideoStateStore(),
    );
  });
}

/// Uses the same player and device preferences as an offline video. The engine
/// handles remote traffic separately. Its HTTP address must stay on loopback.
Future<void> openTorrentVideoPlayer(BuildContext context, TorrentVideoSession session, TorrentVideoFile selectedFile) async {
  if (!context.mounted) return;
  final cache = ProviderScope.containerOf(context, listen: false).read(sourceVideoCacheProvider);
  final key = (pluginId: torrentVideoDownloadSource, contentId: session.id, groupId: 'files', episodeId: '${selectedFile.index}');
  await cache.findPlaybackUri(key);
  if (!context.mounted) return;
  final existing = cache.entryOf(key);
  if (existing != null && existing.status != SourceVideoCacheStatus.completed) {
    return openCachedSourceVideoPlayer(context, existing);
  }
  await _openTorrentSession(context, session, selectedFile);
}

Future<void> _openTorrentSession(BuildContext context, TorrentVideoSession session, TorrentVideoFile selectedFile) async {
  if (!context.mounted) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final startup = container.read(appStartupControllerProvider);
  container.read(sourceVideoCacheProvider).configureTorrentSession(session);
  final source = TorrentVideoDataSource(
    session,
    cache: container.read(sourceVideoCacheProvider),
    autoDownload: container.read(appSettingsProvider).get(AppSettingKeys.videoTorrentAutoDownload),
  );
  try {
    await _openLocalVideoPlayer(
      context,
      contentId: session.id,
      source: source,
      stateStore: TorrentVideoPlaybackStateStore(
        session: session,
        selectedFileIndex: selectedFile.index,
        openLibrary: () => startup.contentLibrary,
      ),
    );
  } finally {
    await source.dispose();
  }
}

Future<void> _openLocalVideoPlayer(
  BuildContext context, {
  required String contentId,
  required VideoDataSource source,
  required VideoPlaybackStateStore stateStore,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final navigator = Navigator.of(context);
  final settings = container.read(appSettingsProvider);
  final tvMode = settings.get(AppSettingKeys.tvMode);
  final preferences = SourceVideoPreferences.fromSettings(settings);
  final controller = VideoPlayerController();
  final fullscreen = SourceVideoFullscreenController(tvMode: tvMode);
  final platform = SourceVideoPlaybackPlatformController();
  final audio = SourceVideoAudioSessionController(
    onPauseRequested: () async {
      if (controller.snapshot.playing) await controller.pause();
    },
  );
  try {
    final preferAndroidSurface = await readSourceVideoDirectSurfacePreference();
    if (!context.mounted || !navigator.mounted) return;
    await container.read(sourceAudioPlaybackServiceProvider.notifier).stop();
    if (!context.mounted || !navigator.mounted) return;
    await fullscreen.activate();
    if (!context.mounted || !navigator.mounted) return;
    final torrent = source is TorrentVideoDataSource ? source : null;
    final prefetch = torrent == null ? null : TorrentPlaybackPrefetch.forSource(controller, torrent);
    final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: appContentSessionRouteName),
      builder: (playerContext) => VideoPlayerView(
        showNetworkStats: settings.get(AppSettingKeys.videoNetworkStats),
        networkStats: torrent == null ? null : (preparing) => TorrentNetworkStats(source: torrent, preparing: preparing),
        contentId: contentId,
        dataSource: source,
        stateStore: stateStore,
        controller: controller,
        observer: _DismissVideoPlayerObserver(
          navigator,
          fullscreen,
          platform,
          audio,
          route: ModalRoute.of(playerContext),
          prefetch: prefetch,
        ),
        tvMode: tvMode,
        initiallyFullscreen: fullscreen.initiallyFullscreen,
        // BT may need separate verified pieces for the header and index.
        firstFrameTimeout: torrent == null ? const Duration(seconds: 25) : const Duration(minutes: 2),
        // Pauses, episode changes and exit always flush the last position.
        progressSaveThrottle: torrent == null ? const Duration(seconds: 2) : const Duration(seconds: 30),
        topRightAction: torrent == null
            ? null
            : IconButton(
                tooltip: 'BT 传输状态',
                icon: const Icon(Icons.swap_vert_rounded, color: Colors.white),
                onPressed: () => _showTorrentStats(playerContext, torrent, controller),
              ),
        tvAction: torrent == null
            ? null
            : (label: 'BT 传输状态', icon: Icons.swap_vert_rounded, onPressed: () => _showTorrentStats(playerContext, torrent, controller)),
        backendFactory: () => createMediaKitVideoPlaybackBackend(
          loopbackReadTimeout: torrent == null ? null : TorrentRangeServer.defaultReadTimeout,
          preferAndroidSurface: preferAndroidSurface,
          decoderMode: preferences.decoderMode,
          androidOutputMode: preferences.androidOutputMode,
        ),
      ),
    );
    try {
      await navigator.push(route);
    } finally {
      prefetch?.dispose();
    }
    await route.completed;
  } finally {
    controller.dispose();
    await Future.wait<void>([fullscreen.restoreAndClose(), platform.restoreAndClose(), audio.restoreAndClose()]);
  }
}

/// A new episode ID is visible before its resource resolves. Its snapshot can
/// still carry the old duration, so wait for the matching backend open.
final class TorrentPlaybackPrefetch extends VideoPlayerObserver {
  TorrentPlaybackPrefetch(VideoPlayerController controller, TorrentVideoSession session) : this._(controller, () => session);

  TorrentPlaybackPrefetch.forSource(VideoPlayerController controller, TorrentVideoDataSource source)
    : this._(controller, () => source.activeSession);

  TorrentPlaybackPrefetch._(this._controller, this._session) {
    _controller.addListener(_update);
  }

  final VideoPlayerController _controller;
  final TorrentVideoSession? Function() _session;
  bool _opened = false;
  ({String? episode, Duration duration, double rate})? _last;

  @override
  void onStartupEvent(VideoStartupEvent event) {
    if (event.phase == VideoStartupPhase.episodeResolutionStarted) {
      _opened = false;
      _last = null; // An explicit retry creates a fresh stream even for the same file.
    } else if (event.phase == VideoStartupPhase.backendOpenCompleted) {
      _opened = true;
    }
  }

  void _update() {
    if (!_opened) return;
    final snapshot = _controller.snapshot;
    if (snapshot.status != VideoPlayerStatus.ready || snapshot.duration <= Duration.zero || !snapshot.rate.isFinite || snapshot.rate <= 0) {
      return;
    }
    final next = (episode: snapshot.activeEpisodeId, duration: snapshot.duration, rate: snapshot.rate);
    if (next == _last) return;
    final index = int.tryParse(next.episode ?? '');
    if (index == null) return;
    _last = next;
    _session()?.updatePlayback(fileIndex: index, duration: next.duration, rate: next.rate);
  }

  void dispose() => _controller.removeListener(_update);
}

String _torrentDownloadStatus(VideoDataSource source, String? episodeId) {
  if (source is! TorrentVideoDataSource || episodeId == null) return '';
  final entry = source.downloadFor(episodeId);
  if (entry == null) return '';
  final progress = entry.progress;
  final state = switch (entry.status) {
    SourceVideoCacheStatus.queued => entry.paused ? '已暂停' : '等待下载',
    SourceVideoCacheStatus.downloading =>
      progress == null
          ? '下载中'
          : '${(progress * 100).floor()}%  ${formatStorageBytes(entry.receivedBytes)} / ${formatStorageBytes(entry.totalBytes!)}',
    SourceVideoCacheStatus.completed => '已保存到「视频下载」',
    SourceVideoCacheStatus.failed => entry.error ?? '下载失败',
  };
  return '完整视频  $state\n\n';
}

/// Measure the swarm, since the player only reads a local HTTP stream.
class TorrentNetworkStats extends StatelessWidget {
  const TorrentNetworkStats({required this.source, required this.preparing, super.key});

  final TorrentVideoDataSource source;
  final bool preparing;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TorrentVideoSession?>(
    valueListenable: source.sessionChanges,
    builder: (_, session, _) {
      if (session == null) return const SizedBox.shrink();
      return ValueListenableBuilder<TorrentVideoStats>(
        valueListenable: session.stats,
        builder: (_, value, _) {
          final speed = '下载 ${formatStorageBytes(value.bytesPerSecond)}/s';
          final peers = value.knownPeers == null
              ? (value.peers == 0 ? '等待节点' : '${value.peers} 个节点')
              : '已连接 ${value.peers}/${value.knownPeers} · 做种 ${value.connectedSeeds}';
          if (preparing) {
            final phase = switch (value) {
              TorrentVideoStats(firstPieceReady: true) => '首片已就绪',
              TorrentVideoStats(peers: 0, knownPeers: 0) => '正在寻找节点',
              TorrentVideoStats(peers: 0) => '正在连接节点',
              _ => '等待首片完成',
            };
            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('$speed · $phase\n$peers', textAlign: TextAlign.center),
            );
          }
          return Container(
            decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(6)),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text('BT  $speed · $peers\n连续预取 ${formatStorageBytes(value.bufferedBytes)} · 请求节点 ${value.requestingPeers}'),
          );
        },
      );
    },
  );
}

Future<void> _showTorrentStats(BuildContext context, TorrentVideoDataSource source, VideoPlayerController controller) => showDialog<void>(
  context: context,
  animationStyle: AppMotion.overlayStyle(context),
  builder: (context) => AlertDialog(
    scrollable: true,
    title: const Text('BT 传输状态'),
    content: ListenableBuilder(
      listenable: controller,
      builder: (_, _) {
        final stats = source.activeSession?.stats;
        if (stats == null) {
          return Text(
            source.downloadFor(controller.snapshot.activeEpisodeId ?? '')?.status == SourceVideoCacheStatus.completed
                ? '正在播放已下载的本地视频。'
                : '正在打开视频…',
          );
        }
        return ValueListenableBuilder<TorrentVideoStats>(
          valueListenable: stats,
          builder: (_, value, _) => Text(
            '${_torrentDownloadStatus(source, controller.snapshot.activeEpisodeId)}'
            '连续预取  ${formatStorageBytes(value.bufferedBytes)}'
            '${value.targetBytes > 0 ? ' / 目标 ${formatStorageBytes(value.targetBytes)}' : ''}\n'
            '仅统计当前读取位置之后的连续数据\n\n'
            '下载速度  ${formatStorageBytes(value.bytesPerSecond)}/s\n'
            '上传速度  ${formatStorageBytes(value.uploadBytesPerSecond)}/s\n'
            '已上传  ${formatStorageBytes(value.uploadedBytes)}\n'
            '已连接节点  ${value.peers}\n'
            '${value.knownPeers == null ? '' : '已知节点  ${value.knownPeers}（含未连通）\n已连接做种者  ${value.connectedSeeds}\n'}'
            '并发请求节点  ${value.requestingPeers}\n'
            '已校验数据  ${formatStorageBytes(value.downloadedBytes)}\n'
            '内存缓存  ${formatStorageBytes(value.memoryBytes)}\n'
            '累计写入磁盘  ${formatStorageBytes(value.writtenBytes)}',
          ),
        );
      },
    ),
    actions: [TextButton(autofocus: true, onPressed: () => Navigator.of(context).pop(), child: const Text('关闭'))],
  ),
);

final class _CachedVideoDataSource implements VideoDataSource {
  const _CachedVideoDataSource(this.entry, this.uri);

  final SourceVideoCacheEntry entry;
  final Uri uri;

  @override
  Future<VideoContent> load(String contentId) async => VideoContent(
    id: contentId,
    title: entry.title,
    groups: [
      VideoEpisodeGroup(
        id: entry.key.groupId,
        title: '已缓存',
        episodes: [VideoEpisode(id: entry.key.episodeId, title: entry.episodeTitle, uri: uri.toString())],
      ),
    ],
  );
}

final class _CachedVideoStateStore implements VideoPlaybackStateStore {
  VideoPlaybackProgress? _progress;

  @override
  Future<VideoPlaybackProgress?> load(String contentId) async => _progress;

  @override
  Future<void> save(VideoPlaybackProgress progress) async {
    _progress = progress;
  }
}

final class SourceVideoPlayerSetup {
  const SourceVideoPlayerSetup({
    required this.dataSource,
    required this.stateStore,
    required this.proxyUri,
    required this.preferAndroidSurface,
    required this.preferences,
    required this.pluginVersion,
    required this.privateContent,
    required this.canSystemVolume,
    this.backendFactory,
  });

  final SourceVideoDataSource dataSource;
  final TransientSourceVideoPlaybackStateStore stateStore;
  final Uri? proxyUri;
  final bool preferAndroidSurface;
  final SourceVideoPreferences preferences;
  final String pluginVersion;
  final bool privateContent;
  final bool canSystemVolume;
  final VideoPlaybackBackendFactory? backendFactory;
}

final class _VideoEntryObserver extends VideoPlayerObserver {
  const _VideoEntryObserver({required this.delegate, required this.onPresented, required this.diagnostics, this.onActivationFailure});

  final VideoPlayerObserver delegate;
  final VoidCallback onPresented;
  final DiagnosticsManager diagnostics;
  final ValueChanged<VideoPlayerFailure>? onActivationFailure;

  @override
  FutureOr<void> onStartupEvent(VideoStartupEvent event) {
    _recordStartupEvent(diagnostics, event);
    return delegate.onStartupEvent(event);
  }

  @override
  FutureOr<void> onFirstFrame(VideoPlayerSnapshot snapshot) {
    onPresented();
    return delegate.onFirstFrame(snapshot);
  }

  @override
  FutureOr<void> onFailure(VideoPlayerFailure failure) {
    onActivationFailure?.call(failure);
    if (failure.kind == VideoPlayerFailureKind.data || failure.kind == VideoPlayerFailureKind.playback) onPresented();
    return delegate.onFailure(failure);
  }

  @override
  FutureOr<void> onFullscreenRequested(bool fullscreen) => delegate.onFullscreenRequested(fullscreen);

  @override
  FutureOr<void> onPlaybackActiveChanged(bool active) => delegate.onPlaybackActiveChanged(active);

  @override
  FutureOr<double?> onBrightnessReadRequested() => delegate.onBrightnessReadRequested();

  @override
  FutureOr<void> onBrightnessRequested(double brightness) => delegate.onBrightnessRequested(brightness);

  @override
  FutureOr<double?> onSystemVolumeReadRequested() => delegate.onSystemVolumeReadRequested();

  @override
  FutureOr<void> onSystemVolumeRequested(double volume) => delegate.onSystemVolumeRequested(volume);

  @override
  FutureOr<void> onExitRequested(VideoPlaybackProgress? progress) => delegate.onExitRequested(progress);
}

void _recordStartupEvent(DiagnosticsManager diagnostics, VideoStartupEvent event) {
  if (diagnostics.isClosed) return;
  try {
    diagnostics.emit(
      AppDiagnosticEvents.videoPlaybackStartup,
      attributes: () => DiagnosticObjectValue(<String, DiagnosticValue>{
        'sessionId': DiagnosticValue.string(event.sessionId),
        'phase': DiagnosticValue.string(event.phase.name),
        'elapsedMicros': DiagnosticValue.int64(event.elapsed.inMicroseconds),
        'resultState': DiagnosticValue.string(event.state.name),
        if (event.resourceRole != null) 'resourceRole': DiagnosticValue.string(event.resourceRole!.name),
        if (event.byteCount != null) 'bytes': DiagnosticValue.int64(event.byteCount!),
      }),
    );
  } on Object {
    // Startup diagnostics must never delay or fail playback.
  }
}

final class _DismissVideoPlayerObserver extends VideoPlayerObserver {
  const _DismissVideoPlayerObserver(
    this._navigator,
    this._fullscreenController,
    this._playbackPlatformController,
    this._audioSessionController, {
    required this.route,
    this.prefetch,
  });

  final NavigatorState _navigator;
  final ModalRoute<dynamic>? route;
  final SourceVideoFullscreenController _fullscreenController;
  final SourceVideoPlaybackPlatformController _playbackPlatformController;
  final SourceVideoAudioSessionController _audioSessionController;
  final TorrentPlaybackPrefetch? prefetch;

  @override
  void onStartupEvent(VideoStartupEvent event) => prefetch?.onStartupEvent(event);

  @override
  Future<void> onFullscreenRequested(bool fullscreen) => _fullscreenController.setFullscreen(fullscreen);

  @override
  Future<void> onPlaybackActiveChanged(bool active) => Future.wait<void>(<Future<void>>[
    _playbackPlatformController.setPlaybackActive(active),
    _audioSessionController.setPlaybackActive(active),
  ], eagerError: false);

  @override
  Future<double?> onBrightnessReadRequested() => _playbackPlatformController.readBrightness();

  @override
  Future<void> onBrightnessRequested(double brightness) => _playbackPlatformController.setBrightness(brightness);

  @override
  Future<double?> onSystemVolumeReadRequested() => _playbackPlatformController.readSystemVolume();

  @override
  Future<void> onSystemVolumeRequested(double volume) => _playbackPlatformController.setSystemVolume(volume);

  @override
  Future<void> onExitRequested(VideoPlaybackProgress? progress) async {
    try {
      await Future.wait<void>(<Future<void>>[
        _fullscreenController.restoreAndClose(),
        _playbackPlatformController.restoreAndClose(),
        _audioSessionController.restoreAndClose(),
      ], eagerError: false);
    } on Object {
      // Platform cleanup failures must not trap the user in the player route.
    } finally {
      // Another back gesture or a replacement session may already have
      // removed this route while native window and audio cleanup ran.
      if (_navigator.mounted && route?.isCurrent == true && _navigator.canPop()) _navigator.pop();
    }
  }
}
