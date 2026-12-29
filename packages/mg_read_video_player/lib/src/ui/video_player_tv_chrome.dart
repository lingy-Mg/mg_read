/// Remote-first video controls; receives callbacks and owns no playback state.
/// A neutral black gradient and red timeline keep controls consistent with touch
/// and desktop. Bottom controls keep a visible focus ring and leave the picture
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
import 'video_tv_shortcuts.dart';
import 'video_player_rate.dart';
import 'video_player_visuals.dart';

part 'video_player_tv_input.dart';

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
    // Enlarged labels keep their original wrapping and scroll behaviour.
    final compact =
        size.width > size.height &&
        size.width < 1100 &&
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
                      colors: [Colors.transparent, Color(0xE6000000)],
                    ),
                  ),
                  padding: compact
                      ? const EdgeInsets.fromLTRB(16, 12, 16, 6)
                      : size.height < 500
                      ? const EdgeInsets.fromLTRB(16, 24, 16, 12)
                      : const EdgeInsets.fromLTRB(28, 44, 28, 20),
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
                          _TvTimeline(snapshot: snapshot, onSeek: onSeek),
                          _actions(context, compact: compact, pointer: pointer),
                          if (!compact) const SizedBox(height: 12),
                          ListenableBuilder(
                            listenable: stageFocus,
                            builder: (context, _) {
                              final hint = !stageFocus.hasPrimaryFocus
                                  ? '方向键选择 · OK 确认 · 返回收起'
                                  : pointer
                                  ? '长按左右键快退或快进 · 单击播放或暂停 · 双击全屏 · 滚轮调音量 · Esc 返回'
                                  : '左右跳 10 秒，长按加速 · 上下打开控制栏 · OK 播放或暂停';
                              return Text(
                                compact
                                    ? '${snapshot.rate}× · 音量 ${snapshot.volume.round()}%   $hint'
                                    : hint,
                                maxLines: compact ? 1 : null,
                                overflow: compact
                                    ? TextOverflow.ellipsis
                                    : null,
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: Colors.white70,
                                ),
                              );
                            },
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

  Widget _actions(
    BuildContext context, {
    required bool compact,
    required bool pointer,
  }) {
    Widget button(
      String key,
      String label,
      Future<void> Function() action, {
      FocusNode? focus,
      IconData? icon,
    }) {
      final glyph = Icon(
        icon ??
            switch (key) {
              'tv-video-play' =>
                snapshot.playing
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
              'tv-video-backward' => Icons.replay_10_rounded,
              'tv-video-forward' => Icons.forward_10_rounded,
              'tv-video-episodes' => Icons.playlist_play_rounded,
              'tv-video-previous' => Icons.skip_previous_rounded,
              'tv-video-next' => Icons.skip_next_rounded,
              'tv-video-rate' => Icons.speed_rounded,
              'tv-video-fit' => Icons.aspect_ratio_rounded,
              _ => Icons.close_rounded,
            },
        size: compact ? 26 : 22,
        semanticLabel: compact ? label : null,
      );
      final control = FilledButton.icon(
        key: Key(key),
        focusNode: focus,
        onPressed: () => unawaited(_perform(action)),
        onFocusChange: (focused) {
          if (focused) onInteractionEnd();
        },
        style: ButtonStyle(
          visualDensity: compact ? VisualDensity.standard : null,
          minimumSize: WidgetStatePropertyAll(Size(compact ? 48 : 72, 48)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          padding: WidgetStatePropertyAll(
            compact
                ? EdgeInsets.zero
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.focused)
                  ? Colors.white
                  : Colors.transparent,
              width: 3,
            ),
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? videoPlayerAccent
                : states.contains(WidgetState.hovered)
                ? const Color(0x50FFFFFF)
                : const Color(0x20FFFFFF),
          ),
          foregroundColor: const WidgetStatePropertyAll(Colors.white),
        ),
        icon: compact ? null : glyph,
        label: compact
            ? glyph
            : Text(label, style: const TextStyle(fontSize: 16)),
      );
      if (!compact) return control;
      return MotionTooltip(
        key: ValueKey('tooltip-$key'),
        message: label,
        excludeFromSemantics: true,
        preferBelow: false,
        child: control,
      );
    }

    return Wrap(
      spacing: compact ? 2 : 8,
      alignment: compact ? WrapAlignment.spaceBetween : WrapAlignment.start,
      runSpacing: 8,
      children: [
        button(
          'tv-video-play',
          snapshot.playing ? '暂停' : '播放',
          onPlay,
          focus: playFocus,
        ),
        button(
          'tv-video-backward',
          '后退 10 秒',
          () => onSeek(snapshot.position - const Duration(seconds: 10)),
        ),
        button(
          'tv-video-forward',
          '前进 10 秒',
          () => onSeek(snapshot.position + const Duration(seconds: 10)),
        ),
        button('tv-video-episodes', '选集 / 线路', onEpisodes),
        if (snapshot.hasPreviousEpisode)
          button('tv-video-previous', '上一集', onPrevious),
        if (snapshot.hasNextEpisode) button('tv-video-next', '下一集', onNext),
        button(
          'tv-video-rate',
          '${snapshot.rate}× 倍速',
          () => _chooseRate(context),
        ),
        button('tv-video-fit', '画面比例', onFit),
        button(
          'tv-video-volume',
          snapshot.volume == 0 ? '取消静音' : '音量 ${snapshot.volume.round()}%',
          controller.toggleMute,
          icon: snapshot.volume == 0
              ? Icons.volume_off_rounded
              : Icons.volume_up_rounded,
        ),
        if (pointer)
          button(
            'tv-video-fullscreen',
            snapshot.fullscreenRequested ? '退出全屏' : '全屏',
            () => controller.requestFullscreen(!snapshot.fullscreenRequested),
            icon: snapshot.fullscreenRequested
                ? Icons.fullscreen_exit_rounded
                : Icons.fullscreen_rounded,
          ),
        if (hostAction case final action?)
          button(
            'tv-video-host-action',
            action.label,
            action.onPressed,
            icon: action.icon,
          ),
        button('tv-video-exit', '退出播放', onExit),
      ],
    );
  }

  Future<void> _perform(Future<void> Function() action) async {
    onInteractionStart();
    try {
      await action();
    } finally {
      onInteractionEnd();
    }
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
            child: MotionAlertDialog(
              backgroundColor: const Color(0xFF181818),
              surfaceTintColor: Colors.transparent,
              scrollable: true,
              title: const Text('播放速度'),
              content: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final value in videoPlayerRates)
                    TextButton(
                      autofocus: value == snapshot.rate,
                      onPressed: () => Navigator.pop(context, value),
                      child: Text(
                        '$value×',
                        style: const TextStyle(fontSize: 24),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (rate != null && context.mounted) await onRate(rate);
  }
}
