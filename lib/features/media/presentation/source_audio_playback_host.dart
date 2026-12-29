/// App-root host for source audio that survives page navigation.
///
/// Responsibilities:
/// - Mount and discard controlled player views without owning playback.
/// - Collapse the full player into an in-app mini player over one controller.
/// - Ask whether to continue on exit and optionally persist that answer.
///
/// Notes:
/// - Android recovery also uses the system media notification; Windows relies
///   on this app-global mini player after its window is restored.
/// - No system overlay permission is requested on either platform.
/// - Playback settings callbacks persist host preferences without reloads.
/// - A minimized session uses the mobile navigation's trailing cover. Pages
///   without a bottom bar keep the draggable bar or square from settings.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart' show DragStartBehavior, PointerDeviceKind, PointerDownEvent, kBackMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:mg_read_audio_player/mg_read_audio_player.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';
import 'package:mg_read/shared/presentation/widgets/app_cover_image.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/media/application/source_audio_playback_service.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/media/presentation/media_entry_cover.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/shared/presentation/widgets/async_book_cover_loader.dart';

part 'source_audio_mini_player.dart';
part 'source_audio_navigation_player.dart';

/// Owns a transparent local Navigator for playback above the app router.
///
/// [MaterialApp.builder] is above the router's Navigator. Mounting the playback
/// host there directly leaves tooltips without an [Overlay] and bottom sheets
/// without a [Navigator]. The local route is non-opaque so routed app content
/// remains visible whenever playback is minimized.
final class SourceAudioPlaybackNavigator extends ConsumerStatefulWidget {
  const SourceAudioPlaybackNavigator({required this.backButtonDispatcher, this.child = const SizedBox.shrink(), super.key});

  final BackButtonDispatcher backButtonDispatcher;
  final Widget child;

  /// TV captures keyboard and platform back together, even when focus is
  /// in the audio Navigator above the router. Null leaves the page in charge.
  static Future<bool>? handleTvBack(BuildContext context) {
    final host = context.findAncestorStateOfType<_SourceAudioPlaybackNavigatorState>();
    if (host == null) return null;
    if (host._returnFromMini()) return Future.value(true);
    if (host.ref.read(sourceAudioPlaybackServiceProvider).presentation != SourceAudioPresentation.expanded) return null;
    return _handleAudioBack(host.ref, host._navigatorKey.currentState);
  }

  @override
  ConsumerState<SourceAudioPlaybackNavigator> createState() => _SourceAudioPlaybackNavigatorState();
}

final class _SourceAudioPlaybackNavigatorState extends ConsumerState<SourceAudioPlaybackNavigator> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>(debugLabel: 'sourceAudioPlaybackNavigator');
  Offset? _miniPlayerPosition;
  int _navigationPlayers = 0;
  bool _placementScheduled = false;
  bool _showFloatingPlayer = false;
  final _miniEntry = FocusNode(debugLabel: 'Audio mini player');
  final _audioHost = FocusNode(debugLabel: 'Audio shortcuts', skipTraversal: true);
  FocusNode? _pageFocus;
  bool _expanded = false;

  @override
  void dispose() {
    _miniEntry.dispose();
    _audioHost.dispose();
    super.dispose();
  }

  void _restorePageFocus() {
    final previous = _pageFocus;
    _pageFocus = null;
    if (previous?.context?.mounted == true && previous!.canRequestFocus) {
      previous.requestFocus();
    } else {
      _audioHost.requestFocus();
    }
  }

  // ExcludeFocus clears the page Navigator's focus history. Remember the
  // actual control before expansion, including a round trip via the mini.
  void _syncPageFocus(SourceAudioPresentation presentation) {
    final expanded = presentation == SourceAudioPresentation.expanded;
    final closingMini = presentation == SourceAudioPresentation.inactive && _miniEntry.hasFocus;
    if (_expanded == expanded && !closingMini) return;
    _expanded = expanded;
    if (expanded) {
      if (!_miniEntry.hasFocus && _audioHost.hasFocus) _pageFocus = FocusManager.instance.primaryFocus;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_expanded) _restorePageFocus();
    });
  }

  bool _returnFromMini() {
    if (!_miniEntry.hasFocus) return false;
    _restorePageFocus();
    return true;
  }

  // The floating player is a sibling of the routed page, outside its focus
  // scope. Only unhandled menu keys can transfer focus out of that page.
  KeyEventResult _miniKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent || !_showFloatingPlayer) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed || keyboard.isControlPressed || keyboard.isMetaPressed || keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus;
    final target = focus?.context;
    if (target == null || target.findAncestorWidgetOfExactType<EditableText>() != null) return KeyEventResult.ignored;
    final route = ModalRoute.of(target);
    if (route is PopupRoute || route?.isCurrent == false) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.f6) {
      if (!_returnFromMini()) {
        if (_miniEntry.context == null || !_miniEntry.canRequestFocus) return KeyEventResult.ignored;
        _pageFocus = focus;
        _miniEntry.requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (_miniEntry.hasFocus) {
      final delta = switch (key) {
        LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowDown => 1,
        LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowUp => -1,
        _ => 0,
      };
      if (delta != 0) {
        final targets = [_miniEntry, ..._miniEntry.traversalDescendants];
        final index = targets.indexOf(focus!) + delta;
        if (index >= 0 && index < targets.length) targets[index].requestFocus();
        return KeyEventResult.handled;
      }
    }
    final controller = ref.read(sourceAudioPlaybackServiceProvider).controller;
    if (controller == null || !controller.isAttached) return KeyEventResult.ignored;
    switch (key) {
      case LogicalKeyboardKey.mediaPlayPause:
        unawaited(controller.toggle());
      case LogicalKeyboardKey.mediaPlay:
        unawaited(controller.play());
      case LogicalKeyboardKey.mediaPause:
        unawaited(controller.pause());
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // Sheets are separate routes in the playback Navigator. Side-back must
  // reach the top route even when a modal barrier covers the player.
  void _handlePointerDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse || event.buttons & kBackMouseButton == 0) return;
    unawaited(_handleAudioBack(ref, _navigatorKey.currentState));
  }

  // Two routed bars can coexist during a fade. Decide on the floating fallback
  // after the frame, once both entering and leaving bars have reported in.
  void _updatePlacement() {
    if (_placementScheduled) return;
    _placementScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _placementScheduled = false;
      if (!mounted) return;
      final floating =
          _navigationPlayers == 0 && ref.read(sourceAudioPlaybackServiceProvider).presentation == SourceAudioPresentation.minimized;
      if (_showFloatingPlayer != floating) setState(() => _showFloatingPlayer = floating);
    });
  }

  void _navigationPlayerChanged(bool visible) {
    _navigationPlayers += visible ? 1 : -1;
    _updatePlacement();
  }

  @override
  Widget build(BuildContext context) {
    final playback = ref.watch(sourceAudioPlaybackServiceProvider);
    final minimized = playback.presentation == SourceAudioPresentation.minimized;
    final controller = playback.controller;
    final service = ref.read(sourceAudioPlaybackServiceProvider.notifier);
    if (minimized || _showFloatingPlayer) _updatePlacement();
    void stop() => unawaited(service.stop(sessionId: playback.sessionId));

    final tv = TvModeScope.isEnabled(context);
    if (tv) _syncPageFocus(playback.presentation);
    return Focus(
      focusNode: _audioHost,
      canRequestFocus: tv,
      skipTraversal: true,
      onKeyEvent: tv && minimized ? _miniKey : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: playback.presentation == SourceAudioPresentation.expanded,
            child: AppBottomNavigationScope(
              trailing: minimized && controller != null
                  ? _SourceAudioNavigationPlayer(
                      key: ValueKey(playback.sessionId),
                      request: playback.request!,
                      controller: controller,
                      onVisibilityChanged: _navigationPlayerChanged,
                      onExpand: service.expand,
                      onStop: stop,
                    )
                  : null,
              child: widget.child,
            ),
          ),
          // The player Navigator's modal barrier must also leave the semantics
          // tree when minimized, so the routed page and its cover stay reachable.
          if (playback.isActive)
            Offstage(
              offstage: minimized,
              child: Listener(
                onPointerDown: _handlePointerDown,
                child: TvRemoteShortcuts(
                  enabled: tv,
                  child: ExcludeFocus(
                    excluding: minimized,
                    child: HeroControllerScope.none(
                      child: Navigator(
                        key: _navigatorKey,
                        onGenerateRoute: (settings) => PageRouteBuilder<void>(
                          settings: settings,
                          opaque: false,
                          transitionDuration: Duration.zero,
                          reverseTransitionDuration: Duration.zero,
                          pageBuilder: (context, animation, secondaryAnimation) => SourceAudioPlaybackHost(
                            backButtonDispatcher: widget.backButtonDispatcher,
                            playbackNavigatorKey: _navigatorKey,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (minimized && controller != null && _showFloatingPlayer)
            TvRemoteShortcuts(enabled: tv, child: _floatingPlayer(playback.request!, controller, service.expand, stop)),
        ],
      ),
    );
  }

  Widget _floatingPlayer(SourceAudioPlaybackRequest request, AudioPlayerController controller, VoidCallback onExpand, VoidCallback onStop) {
    final settings = ref.read(appSettingsProvider);
    return StreamBuilder<SettingsSnapshot>(
      stream: settings.changes,
      initialData: settings.snapshot,
      builder: (context, settingsSnapshot) {
        final String style = settings.supports(AppSettingKeys.audioMiniPlayerStyle)
            ? settingsSnapshot.data?.get(AppSettingKeys.audioMiniPlayerStyle) ?? settings.get(AppSettingKeys.audioMiniPlayerStyle)
            : 'bar';
        return _SourceAudioMiniOverlay(
          style: style,
          request: request,
          controller: controller,
          initialPosition: _miniPlayerPosition,
          onPositionChanged: (position) => _miniPlayerPosition = position,
          onExpand: onExpand,
          onStop: onStop,
        );
      },
    );
  }
}

/// Renders the active playback above the router while keeping it route-free.
final class SourceAudioPlaybackHost extends ConsumerWidget {
  const SourceAudioPlaybackHost({required this.backButtonDispatcher, required this.playbackNavigatorKey, super.key});

  final BackButtonDispatcher backButtonDispatcher;
  final GlobalKey<NavigatorState> playbackNavigatorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sourceAudioPlaybackServiceProvider);
    if (!state.isActive) return const SizedBox.shrink();
    return _ActiveSourceAudioPlaybackHost(
      key: ValueKey<int>(state.sessionId!),
      playback: state,
      backButtonDispatcher: backButtonDispatcher,
      playbackNavigatorKey: playbackNavigatorKey,
    );
  }
}

final class _ActiveSourceAudioPlaybackHost extends ConsumerStatefulWidget {
  const _ActiveSourceAudioPlaybackHost({
    required this.playback,
    required this.backButtonDispatcher,
    required this.playbackNavigatorKey,
    super.key,
  });

  final SourceAudioPlaybackState playback;
  final BackButtonDispatcher backButtonDispatcher;
  final GlobalKey<NavigatorState> playbackNavigatorKey;

  @override
  ConsumerState<_ActiveSourceAudioPlaybackHost> createState() => _ActiveSourceAudioPlaybackHostState();
}

Future<bool> _handleAudioBack(WidgetRef ref, NavigatorState? navigator) async {
  final playback = ref.read(sourceAudioPlaybackServiceProvider);
  if (playback.presentation != SourceAudioPresentation.expanded) return false;
  final service = ref.read(sourceAudioPlaybackServiceProvider.notifier);
  if (service.usagePrompt.value case final prompt?) {
    if (prompt.stopped) {
      await service.stop(sessionId: playback.sessionId);
    } else {
      service.resolveUsage(false);
    }
  } else if (playback.exitDecisionRequested) {
    service.cancelExitDecision(playback.sessionId!);
  } else if (navigator != null && navigator.canPop()) {
    await navigator.maybePop();
  } else {
    final controller = playback.controller;
    if (controller == null || !controller.isAttached) {
      await service.stop(sessionId: playback.sessionId);
    } else {
      await controller.requestExit();
    }
  }
  return true;
}

final class _ActiveSourceAudioPlaybackHostState extends ConsumerState<_ActiveSourceAudioPlaybackHost> {
  bool _tvMode = false;
  bool _rememberExitChoice = false;
  late final SourceAudioPlaybackService _service;
  late ChildBackButtonDispatcher _backButtonDispatcher;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    FocusManager.instance.addEarlyKeyEventHandler(_moveFromSlider);
    _attachBackButtonDispatcher(widget.backButtonDispatcher);
    _service = ref.read(sourceAudioPlaybackServiceProvider.notifier);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tvMode = TvModeScope.isEnabled(context);
    _syncBackButtonPriority();
  }

  Future<bool> _handlePlatformBack() => _handleAudioBack(ref, widget.playbackNavigatorKey.currentState);

  void _syncBackButtonPriority() {
    if (!_tvMode && widget.playback.presentation == SourceAudioPresentation.expanded) {
      _backButtonDispatcher.takePriority();
    } else {
      widget.backButtonDispatcher.forget(_backButtonDispatcher);
    }
  }

  void _attachBackButtonDispatcher(BackButtonDispatcher parent) {
    _backButtonDispatcher = parent.createChildBackButtonDispatcher()..addCallback(_handlePlatformBack);
    _syncBackButtonPriority();
  }

  @override
  void didUpdateWidget(covariant _ActiveSourceAudioPlaybackHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.playback.exitDecisionRequested) _rememberExitChoice = false;
    if (!identical(oldWidget.backButtonDispatcher, widget.backButtonDispatcher)) {
      _backButtonDispatcher.removeCallback(_handlePlatformBack);
      _attachBackButtonDispatcher(widget.backButtonDispatcher);
    } else if (oldWidget.playback.presentation != widget.playback.presentation) {
      _syncBackButtonPriority();
    }
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (_tvMode ||
        widget.playback.presentation != SourceAudioPresentation.expanded ||
        event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return false;
    }
    unawaited(_handlePlatformBack());
    return true;
  }

  // Both animated and reduced-motion sliders bind all four arrows. In this
  // TV Navigator only, reserve vertical directions for leaving the slider.
  KeyEventResult _moveFromSlider(KeyEvent event) {
    if (!_tvMode || widget.playback.presentation != SourceAudioPresentation.expanded || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => TraversalDirection.up,
      LogicalKeyboardKey.arrowDown => TraversalDirection.down,
      _ => null,
    };
    if (direction == null) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isAltPressed || keys.isControlPressed || keys.isMetaPressed || keys.isShiftPressed) return KeyEventResult.ignored;
    final node = FocusManager.instance.primaryFocus;
    final context = node?.context;
    if (context == null ||
        context.findAncestorWidgetOfExactType<MotionSlider>() == null ||
        Navigator.maybeOf(context) != widget.playbackNavigatorKey.currentState) {
      return KeyEventResult.ignored;
    }
    node!.focusInDirection(direction);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.playback.presentation == SourceAudioPresentation.minimized) {
      return const SizedBox.shrink();
    }
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // Preserve the previous control in the route's focus history so
        // cancelling the dialog restores keyboard playback immediately.
        ExcludeFocusTraversal(excluding: widget.playback.exitDecisionRequested, child: _buildExpandedPlayer(context)),
        if (widget.playback.exitDecisionRequested) FocusScope(autofocus: true, child: _buildExitPrompt(context)),
        ValueListenableBuilder(
          valueListenable: _service.usagePrompt,
          builder: (context, prompt, _) {
            if (prompt == null) return const SizedBox.shrink();
            return FocusScope(
              autofocus: true,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ModalBarrier(dismissible: false, color: Colors.black54),
                  AlertDialog(
                    scrollable: true,
                    title: Text(prompt.stopped ? '听时播放已暂停' : '使用听时收听'),
                    content: Text(
                      prompt.stopped
                          ? prompt.message
                          : '${prompt.message}\n本次播放《${widget.playback.request!.detail.summary.title}》及后续需要听时的章节，将按实际播放时间和倍速扣除听时。暂停、缓冲和拖动进度不计时。',
                    ),
                    actions: prompt.stopped
                        ? [
                            FilledButton(
                              autofocus: true,
                              onPressed: () => _service.stop(sessionId: widget.playback.sessionId),
                              child: const Text('结束播放'),
                            ),
                          ]
                        : [
                            TextButton(autofocus: true, onPressed: () => _service.resolveUsage(false), child: const Text('取消')),
                            FilledButton(onPressed: () => _service.resolveUsage(true), child: const Text('继续收听')),
                          ],
                  ),
                ],
              ),
            );
          },
        ),
      ],
    ).withSourceMediaImmersion(active: true);
  }

  Widget _buildExpandedPlayer(BuildContext context) {
    final playback = widget.playback;
    final controller = playback.controller;
    final request = playback.request!;
    if (controller == null) {
      final failure = playback.setupFailure;
      return MediaEntryCoverSurface(
        kind: MediaEntryKind.audio,
        title: request.detail.summary.title,
        coverBytes: request.detail.summary.coverBytes,
        failureMessage: failure?.message,
        failureLocation: failure?.location,
        failureCode: failure?.code,
        failureDetail: failure?.debugDetail,
        onRetry: failure == null ? null : () => unawaited(_service.retryPreparation()),
        onExit: () => unawaited(_service.stop(sessionId: playback.sessionId)),
      );
    }
    final player = MediaEntryCoverTransition(
      kind: MediaEntryKind.audio,
      title: request.detail.summary.title,
      coverBytes: request.detail.summary.coverBytes,
      presented: playback.playerPresented,
      onExit: () => unawaited(controller.requestExit()),
      child: AudioPlayerView.controlled(
        key: const Key('source-audio-player'),
        controller: controller,
        artworkBuilder: (context, track) => _sourceAudioArtwork(context, track, request),
        queueArtworkBuilder: (context, entry) => _sourceAudioQueueArtwork(context, entry, request),
        resourceUrlDecoder: _decodeSourceResourceUrl,
        keepScreenOn: playback.keepScreenOn,
        onKeepScreenOnChanged: _service.setKeepScreenOn,
        rememberPosition: playback.rememberPosition,
        onRememberPositionChanged: _service.setRememberPosition,
      ),
    );
    if (!_tvMode) return player;
    // The focused button owns OK first. On the playback surface the same
    // action toggles playback. Modal routes own their own shortcuts.
    return Actions(
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => controller.toggle())},
      child: CallbackShortcuts(
        bindings: {
          for (final key in [LogicalKeyboardKey.keyK, LogicalKeyboardKey.mediaPlayPause])
            SingleActivator(key, includeRepeats: false): controller.toggle,
          const SingleActivator(LogicalKeyboardKey.mediaPlay, includeRepeats: false): controller.play,
          const SingleActivator(LogicalKeyboardKey.mediaPause, includeRepeats: false): controller.pause,
          for (final key in [LogicalKeyboardKey.keyN, LogicalKeyboardKey.mediaTrackNext])
            SingleActivator(key, includeRepeats: false): controller.next,
          for (final key in [LogicalKeyboardKey.keyP, LogicalKeyboardKey.mediaTrackPrevious])
            SingleActivator(key, includeRepeats: false): controller.previous,
          for (final key in [LogicalKeyboardKey.keyJ, LogicalKeyboardKey.mediaRewind, LogicalKeyboardKey.mediaSkipBackward])
            SingleActivator(key): () => controller.seekBy(const Duration(seconds: -10)),
          for (final key in [LogicalKeyboardKey.keyL, LogicalKeyboardKey.mediaFastForward, LogicalKeyboardKey.mediaSkipForward])
            SingleActivator(key): () => controller.seekBy(const Duration(seconds: 10)),
        },
        child: player,
      ),
    );
  }

  Future<AudioResourceDecodeResult?> _decodeSourceResourceUrl(Uri resource) async {
    try {
      final decoded = await ref.read(pluginRuntimeFacadeProvider).invoke(SourceResourceDecodeInvocation(url: resource.toString()));
      return AudioResourceDecodeResult(
        pluginId: decoded.pluginId,
        requestJson: const JsonEncoder.withIndent(
          '  ',
        ).convert(<String, Object?>{'pluginId': decoded.pluginId, 'request': decoded.request}),
      );
    } on Object {
      return null;
    }
  }

  Widget _buildExitPrompt(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        const ModalBarrier(key: Key('audio-background-exit-barrier'), dismissible: false, color: Colors.black54),
        SafeArea(
          child: Center(
            child: MotionAlertDialog(
              key: const Key('audio-background-exit-dialog'),
              scrollable: true,
              title: const Text('是否继续播放？'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(_tvMode ? '点按悬浮播放条返回播放器，也可按菜单键或 F6 选中播放条，再按确认键打开。' : '继续后可点按底栏右侧封面或悬浮播放条返回播放器。Android 也可从系统媒体通知控制。'),
                  const SizedBox(height: AppSpacing.compact),
                  MotionCheckboxListTile(
                    key: const Key('audio-background-remember-choice'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('记住我的选择'),
                    value: _rememberExitChoice,
                    onChanged: (value) => setState(() => _rememberExitChoice = value ?? false),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  key: const Key('audio-background-stop'),
                  onPressed: () => unawaited(_resolveExit(false)),
                  child: const Text('停止播放'),
                ),
                FilledButton(
                  key: const Key('audio-background-continue'),
                  autofocus: true,
                  onPressed: () => unawaited(_resolveExit(true)),
                  child: const Text('继续播放'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _resolveExit(bool continuePlaying) async {
    final sessionId = widget.playback.sessionId;
    if (sessionId == null) return;
    final remember = _rememberExitChoice;
    if (mounted) setState(() => _rememberExitChoice = false);
    await _service.resolveExitDecision(sessionId: sessionId, continuePlaying: continuePlaying, remember: remember);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_moveFromSlider);
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _backButtonDispatcher.removeCallback(_handlePlatformBack);
    super.dispose();
  }
}

final class _SourceAudioMiniOverlay extends StatefulWidget {
  const _SourceAudioMiniOverlay({
    required this.style,
    required this.request,
    required this.controller,
    required this.initialPosition,
    required this.onPositionChanged,
    required this.onExpand,
    required this.onStop,
  });

  final String style;
  final SourceAudioPlaybackRequest request;
  final AudioPlayerController controller;
  final Offset? initialPosition;
  final ValueChanged<Offset> onPositionChanged;
  final VoidCallback onExpand;
  final VoidCallback onStop;

  @override
  State<_SourceAudioMiniOverlay> createState() => _SourceAudioMiniOverlayState();
}

final class _SourceAudioMiniOverlayState extends State<_SourceAudioMiniOverlay> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (context) => _DraggableSourceAudioMiniPlayer(
      style: widget.style,
      request: widget.request,
      controller: widget.controller,
      initialPosition: widget.initialPosition,
      onPositionChanged: widget.onPositionChanged,
      onExpand: widget.onExpand,
      onStop: widget.onStop,
    ),
  );

  @override
  void didUpdateWidget(covariant _SourceAudioMiniOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _entry.markNeedsBuild();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: <OverlayEntry>[_entry]);

  @override
  void dispose() {
    _entry.remove();
    _entry.dispose();
    super.dispose();
  }
}

final class _DraggableSourceAudioMiniPlayer extends StatefulWidget {
  const _DraggableSourceAudioMiniPlayer({
    required this.style,
    required this.request,
    required this.controller,
    required this.initialPosition,
    required this.onPositionChanged,
    required this.onExpand,
    required this.onStop,
  });

  final String style;
  final SourceAudioPlaybackRequest request;
  final AudioPlayerController controller;
  final Offset? initialPosition;
  final ValueChanged<Offset> onPositionChanged;
  final VoidCallback onExpand;
  final VoidCallback onStop;

  @override
  State<_DraggableSourceAudioMiniPlayer> createState() => _DraggableSourceAudioMiniPlayerState();
}

final class _DraggableSourceAudioMiniPlayerState extends State<_DraggableSourceAudioMiniPlayer> {
  static const double _maxWidth = 520;
  static const double _squareSize = 100;

  Offset? _position;
  Offset _resolvedPosition = Offset.zero;
  Offset _minimumPosition = Offset.zero;
  Offset _maximumPosition = Offset.zero;
  Offset _dragPointerOrigin = Offset.zero;
  Offset _dragPlayerOrigin = Offset.zero;

  @override
  void initState() {
    super.initState();
    _position = widget.initialPosition;
  }

  @override
  void didUpdateWidget(covariant _DraggableSourceAudioMiniPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_position == null && widget.initialPosition != oldWidget.initialPosition) {
      _position = widget.initialPosition;
    }
  }

  void _startDrag(DragStartDetails details) {
    _dragPointerOrigin = details.globalPosition;
    _dragPlayerOrigin = _resolvedPosition;
  }

  void _drag(DragUpdateDetails details) {
    final pointerDelta = details.globalPosition - _dragPointerOrigin;
    final next = Offset(
      (_dragPlayerOrigin.dx + pointerDelta.dx).clamp(_minimumPosition.dx, _maximumPosition.dx).toDouble(),
      (_dragPlayerOrigin.dy + pointerDelta.dy).clamp(_minimumPosition.dy, _maximumPosition.dy).toDouble(),
    );
    setState(() => _position = next);
    widget.onPositionChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final square = widget.style == 'square';
        final availableWidth = square ? _squareSize : (constraints.maxWidth - AppSpacing.regular * 2).clamp(0.0, _maxWidth).toDouble();
        final availableHeight = square ? _squareSize : _sourceAudioMiniBarHeight(context);
        final minX = AppSpacing.regular;
        final maxX = (constraints.maxWidth - padding.right - AppSpacing.regular - availableWidth).clamp(minX, double.infinity).toDouble();
        final minY = padding.top + AppSpacing.regular;
        final maxY = (constraints.maxHeight - padding.bottom - AppSpacing.regular - availableHeight)
            .clamp(minY, double.infinity)
            .toDouble();
        final defaultPosition = Offset(
          ((constraints.maxWidth - availableWidth) / 2).clamp(minX, maxX).toDouble(),
          (constraints.maxHeight - padding.bottom - AppSpacing.bottomNavigationHeight - AppSpacing.compact - availableHeight)
              .clamp(minY, maxY)
              .toDouble(),
        );
        final requested = _position ?? defaultPosition;
        _minimumPosition = Offset(minX, minY);
        _maximumPosition = Offset(maxX, maxY);
        _resolvedPosition = Offset(requested.dx.clamp(minX, maxX).toDouble(), requested.dy.clamp(minY, maxY).toDouble());
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Positioned(
              left: _resolvedPosition.dx,
              top: _resolvedPosition.dy,
              width: availableWidth,
              height: availableHeight,
              child: Semantics(
                container: true,
                label: square ? '可拖动方块迷你播放器' : '可拖动后台播放条',
                child: GestureDetector(
                  key: const Key('source-audio-mini-drag-region'),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onPanStart: _startDrag,
                  onPanUpdate: _drag,
                  child: _SourceAudioMiniPlayer(
                    style: widget.style,
                    request: widget.request,
                    controller: widget.controller,
                    onExpand: widget.onExpand,
                    onStop: widget.onStop,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

final class _SourceAudioMiniPlayer extends StatefulWidget {
  const _SourceAudioMiniPlayer({
    required this.style,
    required this.request,
    required this.controller,
    required this.onExpand,
    required this.onStop,
  });

  final String style;
  final SourceAudioPlaybackRequest request;
  final AudioPlayerController controller;
  final VoidCallback onExpand;
  final VoidCallback onStop;

  @override
  State<_SourceAudioMiniPlayer> createState() => _SourceAudioMiniPlayerState();
}

final class _SourceAudioMiniPlayerState extends State<_SourceAudioMiniPlayer> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_rebuild);
  }

  @override
  void didUpdateWidget(covariant _SourceAudioMiniPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_rebuild);
      widget.controller.addListener(_rebuild);
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.controller.snapshot;
    final track = snapshot.currentTrack;
    final failure = snapshot.failure;
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final foreground = theme.colorScheme.onSurface;
    final square = widget.style == 'square';
    final artwork = track == null ? null : _buildSourceAudioMiniArtwork(context, track, widget.request);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppRadii.detailControl,
        boxShadow: <BoxShadow>[BoxShadow(color: tokens.shadow.withValues(alpha: 0.12), blurRadius: 20, offset: const Offset(0, 8))],
      ),
      child: ClipRRect(
        borderRadius: AppRadii.detailControl,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (artwork != null) Positioned.fill(child: artwork),
              DecoratedBox(
                key: const Key('source-audio-mini-glass'),
                decoration: BoxDecoration(
                  borderRadius: AppRadii.detailControl,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[tokens.surface.withValues(alpha: 0.58), tokens.mutedSurface.withValues(alpha: 0.38)],
                  ),
                  border: Border.all(color: foreground.withValues(alpha: 0.12)),
                ),
                child: MotionMaterial(
                  key: const Key('source-audio-mini-player'),
                  color: Colors.transparent,
                  borderRadius: AppRadii.detailControl,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const Key('source-audio-mini-expand'),
                    focusNode: context.findAncestorStateOfType<_SourceAudioPlaybackNavigatorState>()?._miniEntry,
                    onTap: widget.onExpand,
                    hoverColor: tokens.accent.withValues(alpha: .14),
                    focusColor: tokens.accent.withValues(alpha: .32),
                    child: square
                        ? _buildSourceAudioMiniSquare(
                            context,
                            snapshot,
                            failure,
                            tokens,
                            foreground,
                            controller: widget.controller,
                            onStop: widget.onStop,
                          )
                        : _buildSourceAudioMiniBar(
                            context,
                            snapshot,
                            track,
                            failure,
                            tokens,
                            foreground,
                            theme,
                            controller: widget.controller,
                            onStop: widget.onStop,
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_rebuild);
    super.dispose();
  }
}

Widget _sourceAudioArtwork(BuildContext context, AudioTrack track, SourceAudioPlaybackRequest request) {
  return _sourceAudioArtworkFor(
    context,
    localBytes: track.artworkBytes ?? request.detail.summary.coverBytes,
    artwork: track.artwork,
    request: request,
    imageKey: const Key('source-audio-artwork'),
  );
}

Widget _sourceAudioQueueArtwork(BuildContext context, AudioQueueEntry entry, SourceAudioPlaybackRequest request) {
  return _sourceAudioArtworkFor(
    context,
    localBytes: request.detail.summary.coverBytes,
    artwork: entry.artwork,
    request: request,
    imageKey: Key('source-audio-queue-cover-${entry.id}'),
  );
}

Widget _sourceAudioArtworkFor(
  BuildContext context, {
  required List<int>? localBytes,
  required Uri? artwork,
  required SourceAudioPlaybackRequest request,
  required Key imageKey,
  Widget placeholder = const _SourceAudioArtworkFallback(),
}) {
  Widget cover(List<int>? bytes, {bool loading = false, bool failed = false}) => AppCoverImage(
    image: bytes?.isNotEmpty == true ? MemoryImage(normalizeBookCoverBytes(bytes!)) : null,
    imageKey: imageKey,
    label: '${request.detail.summary.title} 的封面',
    placeholder: placeholder,
    loading: loading,
    failed: failed,
  );
  if (localBytes?.isNotEmpty == true) return cover(localBytes);
  if (artwork == null || (artwork.scheme != 'http' && artwork.scheme != 'https')) return cover(null);
  final coverRequest = BookCoverRequest(
    pluginId: request.detail.pluginId,
    pluginVersion: request.pluginVersion,
    remoteContentId: request.detail.summary.id,
    coverUrl: artwork,
  );
  return Consumer(
    builder: (context, ref, _) {
      final cached = BookCoverMemoryCache.peek(coverRequest);
      if (cached != null) return cover(cached);
      final state = ref.watch(bookCoverBytesProvider(coverRequest));
      return state.when(
        data: (bytes) =>
            cover(bytes, failed: bytes?.isNotEmpty != true && ref.watch(bookCoverBytesLoaderProvider) is! EmptyBookCoverBytesLoader),
        error: (_, _) => cover(null, failed: true),
        loading: () => cover(null, loading: true),
      );
    },
  );
}

final class _SourceAudioArtworkFallback extends StatelessWidget {
  const _SourceAudioArtworkFallback();

  @override
  Widget build(BuildContext context) => const Center(child: Icon(Icons.headphones_rounded, size: 86, color: Color(0xFFFFF7EB)));
}
