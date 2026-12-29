/// Remote-first video controls; receives callbacks and owns no playback state.
/// A neutral black gradient and red timeline keep controls consistent with touch
/// and desktop. Bottom controls keep a high contrast focus and leave the picture
/// visible; enlarged text can wrap and scroll without losing remote focus.
library;

// Internal package composition, not part of the public import surface.
// ignore_for_file: public_member_api_docs

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

import '../api/contracts.dart';
import '../api/controller.dart';
import '../api/models.dart';
import 'video_episode_selection.dart';
import 'video_player_rate.dart';
import 'video_player_tv_style.dart';
import 'video_player_visuals.dart';
import 'video_tv_shortcuts.dart';

part 'video_player_tv_input.dart';
part 'video_player_tv_rate.dart';

class VideoPlayerTvChrome extends StatelessWidget {
  const VideoPlayerTvChrome({
    required this.controller,
    required this.snapshot,
    required this.stageFocus,
    required this.playFocus,
    required this.onPlay,
    required this.onSeek,
    required this.onEpisodes,
    required this.onNext,
    required this.onPrevious,
    required this.onRate,
    required this.onFit,
    required this.onExit,
    required this.onReveal,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    required this.onControlsHoverChanged,
    this.hostAction,
    super.key,
  });
  final VideoPlayerController controller;
  final VideoPlayerSnapshot snapshot;
  final FocusNode stageFocus;
  final FocusNode playFocus;
  final Future<void> Function() onPlay;
  final Future<void> Function(Duration) onSeek;
  final Future<void> Function() onEpisodes;
  final Future<void> Function() onNext;
  final Future<void> Function() onPrevious;
  final Future<void> Function(double) onRate;
  final Future<void> Function() onFit;
  final Future<void> Function() onExit;
  final Future<void> Function() onReveal;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;
  final ValueChanged<bool> onControlsHoverChanged;
  final VideoPlayerTvAction? hostAction;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // Leave room for a full row of 48 dp targets on short landscape displays.
    // Larger text uses labelled rows and can scroll vertically.
    final short = size.height < 500;
    final compact =
        size.width > size.height &&
        (size.width < 1000 || size.height < 460) &&
        MediaQuery.textScalerOf(context).scale(16) <= 20;
    final pointer = videoPlayerUsesPointerControls(context);
    return VideoTvShortcuts(
      child: Stack(
        children: [
          Positioned.fill(
            child: _TvStageInput(
              controller: controller,
              stageFocus: stageFocus,
              onReveal: onReveal,
            ),
          ),
          if (snapshot.controlsVisible)
            Align(
              alignment: Alignment.bottomCenter,
              child: _TvControlsPointerRegion(
                onChanged: onControlsHoverChanged,
                child: Container(
                  constraints: BoxConstraints(maxHeight: size.height * .8),
                  key: const Key('tv-video-bottom-band'),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Color(0xB8000000),
                        Color(0xF5000000),
                      ],
                      stops: [0, .31, 1],
                    ),
                  ),
                  padding: compact
                      ? const EdgeInsets.fromLTRB(16, 26, 16, 8)
                      : short
                      ? const EdgeInsets.fromLTRB(16, 24, 16, 12)
                      : const EdgeInsets.fromLTRB(36, 64, 36, 22),
                  child: SafeArea(
                    top: false,
                    child: SingleChildScrollView(
                      key: const Key('tv-video-controls-scroll'),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: compact
                            ? CrossAxisAlignment.stretch
                            : CrossAxisAlignment.start,
                        children: [
                          _TvTimeline(
                            snapshot: snapshot,
                            onSeek: onSeek,
                            compact: compact || short,
                          ),
                          _TvActionBar(
                            chrome: this,
                            compact: compact,
                            short: short,
                            pointer: pointer,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<_TvAction> _actions(BuildContext context, bool pointer, bool short) {
    final rate = videoPlayerRateLabel(snapshot.rate);
    final muted = snapshot.volume == 0;
    final fit = switch (snapshot.fitMode) {
      VideoFitMode.contain => '适应',
      VideoFitMode.cover => '裁切',
      VideoFitMode.stretch => '拉伸',
    };
    final canSeek = snapshot.duration > Duration.zero;
    return [
      _TvAction(
        'play',
        snapshot.completed
            ? '重播'
            : snapshot.playing
            ? '暂停'
            : '播放',
        snapshot.completed
            ? Icons.replay_rounded
            : snapshot.playing
            ? Icons.pause_rounded
            : Icons.play_arrow_rounded,
        snapshot.completed ? controller.replay : onPlay,
      ),
      _TvAction(
        'backward',
        short ? '−10秒' : '后退 10 秒',
        Icons.replay_10_rounded,
        () => controller.skip(const Duration(seconds: -10)),
        description: '后退 10 秒',
        enabled: canSeek,
      ),
      _TvAction(
        'forward',
        short ? '+10秒' : '前进 10 秒',
        Icons.forward_10_rounded,
        () => controller.skip(const Duration(seconds: 10)),
        description: '前进 10 秒',
        enabled: canSeek,
      ),
      _TvAction(
        'episodes',
        '选集',
        Icons.grid_view_rounded,
        onEpisodes,
        description: '选集 / 线路',
        opensMenu: true,
      ),
      if (snapshot.hasPreviousEpisode)
        _TvAction('previous', '上一集', Icons.skip_previous_rounded, onPrevious),
      if (snapshot.hasNextEpisode)
        _TvAction('next', '下一集', Icons.skip_next_rounded, onNext),
      _TvAction(
        'rate',
        rate,
        Icons.speed_rounded,
        () => _chooseRate(context),
        description: '倍速 $rate',
        opensMenu: true,
      ),
      _TvAction(
        'fit',
        fit,
        Icons.aspect_ratio_rounded,
        onFit,
        description: '画面比例 · $fit',
      ),
      _TvAction(
        'volume',
        muted ? '静音' : '${snapshot.volume.round()}%',
        muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
        controller.toggleMute,
        description: muted ? '取消静音' : '音量 ${snapshot.volume.round()}% · 确认静音',
      ),
      if (snapshot.hasPreviousEpisode || snapshot.hasNextEpisode)
        _TvAction(
          'auto-advance',
          '自动连播',
          snapshot.autoAdvance
              ? Icons.toggle_on_rounded
              : Icons.toggle_off_outlined,
          () => controller.setAutoAdvance(!snapshot.autoAdvance),
          description: snapshot.autoAdvance ? '自动连播已开启' : '自动连播已关闭',
        ),
      if (pointer)
        _TvAction(
          'fullscreen',
          snapshot.fullscreenRequested ? '退出全屏' : '全屏',
          snapshot.fullscreenRequested
              ? Icons.fullscreen_exit_rounded
              : Icons.fullscreen_rounded,
          () => controller.requestFullscreen(!snapshot.fullscreenRequested),
        ),
      if (hostAction case final action?)
        _TvAction(
          'host-action',
          action.label,
          action.icon,
          action.onPressed,
          opensMenu: true,
        ),
      _TvAction('exit', '退出播放', Icons.logout_rounded, onExit),
    ];
  }

  Future<void> _chooseRate(BuildContext context) async {
    final rate = await showDialog<double>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: motionOverlayBuilder(
        context,
        (context) => VideoTvShortcuts(
          child: MotionTheme(
            data: videoPlayerTheme(),
            child: _TvRatePicker(rate: snapshot.rate),
          ),
        ),
      ),
    );
    if (rate != null && context.mounted) await onRate(rate);
  }
}

class _TvAction {
  const _TvAction(
    this.name,
    this.label,
    this.icon,
    this.run, {
    String? description,
    this.enabled = true,
    this.opensMenu = false,
  }) : description = description ?? label;

  final String name;
  final String label;
  final String description;
  final IconData icon;
  final Future<void> Function() run;
  final bool enabled;
  final bool opensMenu;
}

class _TvActionBar extends StatefulWidget {
  const _TvActionBar({
    required this.chrome,
    required this.compact,
    required this.short,
    required this.pointer,
  });

  final VideoPlayerTvChrome chrome;
  final bool compact;
  final bool short;
  final bool pointer;

  @override
  State<_TvActionBar> createState() => _TvActionBarState();
}

class _TvActionBarState extends State<_TvActionBar> {
  // The play node belongs to the session. Other nodes survive changes in the
  // row count, button label and active input method, including phone commands.
  final _nodes = <String, FocusNode>{};

  FocusNode _focus(_TvAction action) => action.name == 'play'
      ? widget.chrome.playFocus
      : _nodes.putIfAbsent(
          action.name,
          () => FocusNode(debugLabel: 'tv-video-${action.name}'),
        );

  @override
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  Future<void> _perform(_TvAction action) async {
    final chrome = widget.chrome;
    final trigger = _focus(action);
    trigger.requestFocus();
    chrome.onInteractionStart();
    try {
      await action.run();
    } finally {
      // Repair a missing route focus only. A slow command must not steal
      // focus from a button the user has already moved to after dismissal.
      if (mounted) {
        if (action.opensMenu &&
            (!chrome.stageFocus.hasFocus ||
                chrome.stageFocus.hasPrimaryFocus) &&
            trigger.canRequestFocus &&
            (ModalRoute.of(context)?.isCurrent ?? true) &&
            chrome.controller.snapshot.controlsVisible) {
          trigger.requestFocus();
        }
        widget.chrome.onInteractionEnd();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final actions = widget.chrome._actions(
      context,
      widget.pointer,
      widget.short,
    );
    final compact = widget.compact;
    final scale = MediaQuery.textScalerOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final gap = compact ? 2.0 : 8.0;
            final minWidth = compact
                ? 48.0
                : scale.scale(widget.short ? 16 : 18) * 4.2 + 10;
            final available = constraints.maxWidth + gap;
            final columns = (available / (minWidth + gap)).floor().clamp(
              1,
              actions.length,
            );
            final width = available / columns - gap;
            return Wrap(
              spacing: gap,
              runSpacing: 8,
              children: [
                for (final action in actions)
                  SizedBox(
                    key: ValueKey(action.name),
                    width: width,
                    child: _button(context, action),
                  ),
              ],
            );
          },
        ),
        if (!widget.short || compact) ...[
          SizedBox(height: compact ? 6 : 14),
          ListenableBuilder(
            listenable: FocusManager.instance,
            builder: (context, _) {
              final current = actions
                  .where((a) => _focus(a).hasPrimaryFocus)
                  .firstOrNull;
              return Text(
                _hint(current),
                key: const Key('tv-video-hint'),
                maxLines: compact ? 1 : null,
                overflow: compact ? TextOverflow.ellipsis : null,
                style: TextStyle(
                  fontSize: compact ? 14 : 18,
                  color: Colors.white70,
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  String _hint(_TvAction? current) {
    if (current != null) {
      const help = '方向键选择    OK 确认    返回收起';
      if (!widget.compact && current.label == current.description) return help;
      return '${current.description}    ·    $help';
    }
    final snapshot = widget.chrome.snapshot;
    if (snapshot.completed) return 'OK 重新播放    上下进入控制栏    返回收起';
    if (snapshot.duration <= Duration.zero) return '上下进入控制栏    OK 播放或暂停';
    if (widget.compact) {
      return '${videoPlayerRateLabel(snapshot.rate)}   音量 ${snapshot.volume.round()}%    左右跳 10 秒，长按加速    上下进入控制栏';
    }
    if (widget.pointer) return '长按左右键加速    单击播放或暂停    双击全屏    滚轮调音量    Esc 返回';
    return '左右跳 10 秒，长按加速    上下进入控制栏    OK 播放或暂停';
  }

  Widget _button(BuildContext context, _TvAction action) {
    final compact = widget.compact;
    final key = 'tv-video-${action.name}';
    final focus = _focus(action);
    final button = FilledButton(
      key: Key(key),
      focusNode: focus,
      onPressed: action.enabled ? () => unawaited(_perform(action)) : null,
      onFocusChange: (focused) {
        // A restored node does not pass through directional traversal, which
        // normally scrolls the focused control into view.
        if (focused && focus.context != null) {
          Scrollable.ensureVisible(focus.context!, alignment: 1);
        }
      },
      style: videoPlayerTvButtonStyle(context, compact: compact).copyWith(
        padding: widget.short && !compact
            ? const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              )
            : null,
      ),
      child: Semantics(
        label: action.description,
        excludeSemantics: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(action.icon, size: compact || widget.short ? 27 : 31),
            if (!compact) ...[
              const SizedBox(height: 3),
              Text(
                action.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: widget.short ? 16 : 18,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    if (!compact) return button;
    return MotionTooltip(
      key: ValueKey('tooltip-$key'),
      message: action.description,
      excludeFromSemantics: true,
      preferBelow: false,
      child: button,
    );
  }
}
