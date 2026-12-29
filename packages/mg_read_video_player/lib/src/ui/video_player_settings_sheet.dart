/// Player-styled presentation of settings that do not belong beside progress.
///
/// Responsibilities:
/// - Show the active episode's navigation, auto-advance, speed and fit.
/// - Keep touch settings reachable in one or two columns depending on width.
///
/// Notes:
/// - This panel only emits existing chrome callbacks and owns no playback state.
library;

// Cross-file UI helpers are intentionally package-private despite Dart's
// library-level public naming rules.
// ignore_for_file: public_member_api_docs

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import '../api/controller.dart';
import '../api/models.dart';
import 'video_player_rate.dart';
import 'video_player_visuals.dart';
import 'video_player_modal.dart';
import 'video_player_compact_panel.dart';
import 'video_player_input_guide.dart';

Future<void> showVideoPlayerSettingsSheet({
  required BuildContext context,
  required VideoPlayerController controller,
  required Future<void> Function(double) onRate,
  required Future<void> Function(VideoEnhancementMode) onEnhancementMode,
  required Future<void> Function() onFit,
  required Future<void> Function() onPreviousEpisode,
  required Future<void> Function() onNextEpisode,
  required Future<void> Function(bool) onAutoAdvance,
}) => showVideoPlayerModal<void>(
  context: context,
  maxWidth: videoPlayerUsesPointerControls(context) ? 360 : 680,
  builder: (_) => _VideoPlayerSettingsSheet(
    controller: controller,
    onRate: onRate,
    onEnhancementMode: onEnhancementMode,
    onFit: onFit,
    onPreviousEpisode: onPreviousEpisode,
    onNextEpisode: onNextEpisode,
    onAutoAdvance: onAutoAdvance,
  ),
);

final class _VideoPlayerSettingsSheet extends StatefulWidget {
  const _VideoPlayerSettingsSheet({
    required this.controller,
    required this.onRate,
    required this.onEnhancementMode,
    required this.onFit,
    required this.onPreviousEpisode,
    required this.onNextEpisode,
    required this.onAutoAdvance,
  });

  final VideoPlayerController controller;
  final Future<void> Function(double) onRate;
  final Future<void> Function(VideoEnhancementMode) onEnhancementMode;
  final Future<void> Function() onFit;
  final Future<void> Function() onPreviousEpisode;
  final Future<void> Function() onNextEpisode;
  final Future<void> Function(bool) onAutoAdvance;

  @override
  State<_VideoPlayerSettingsSheet> createState() =>
      _VideoPlayerSettingsSheetState();
}

final class _VideoPlayerSettingsSheetState
    extends State<_VideoPlayerSettingsSheet> {
  // Playback time updates frequently. Refresh only when a visible setting or
  // the set of available adjacent episodes changes, including auto-advance.
  late var _settings = _readSettings();
  bool _applyingEnhancement = false;
  String? _enhancementError;

  ({
    double rate,
    VideoFitMode fit,
    bool autoAdvance,
    VideoEnhancementMode enhancement,
    bool previous,
    bool next,
  })
  _readSettings() {
    final snapshot = widget.controller.snapshot;
    return (
      rate: snapshot.rate,
      fit: snapshot.fitMode,
      autoAdvance: snapshot.autoAdvance,
      enhancement: snapshot.enhancementMode,
      previous: snapshot.hasPreviousEpisode,
      next: snapshot.hasNextEpisode,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refreshSettings);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refreshSettings);
    super.dispose();
  }

  void _refreshSettings() {
    final next = _readSettings();
    if (next != _settings) setState(() => _settings = next);
  }

  Future<void> _setEnhancementMode(bool enabled) async {
    if (_applyingEnhancement) return;
    final mode = enabled
        ? VideoEnhancementMode.anime4kFast
        : VideoEnhancementMode.off;
    setState(() {
      _applyingEnhancement = true;
      _enhancementError = null;
    });
    String? error;
    try {
      await widget.onEnhancementMode(mode);
      if (widget.controller.snapshot.enhancementMode != mode) {
        error = '当前设备或播放方式不支持该设置';
      }
    } on Object {
      error = '切换失败，请重试';
    }
    if (mounted) {
      setState(() {
        _applyingEnhancement = false;
        _enhancementError = error;
      });
    }
  }

  Future<void> _switchEpisode(Future<void> Function() action) async {
    Navigator.of(context).pop();
    await action();
  }

  @override
  Widget build(BuildContext context) {
    final pointer = videoPlayerUsesPointerControls(context);
    final enhancementEnabled =
        _settings.enhancement != VideoEnhancementMode.off;
    final speed = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 2, bottom: 4),
          child: Text(
            '播放速度',
            style: TextStyle(color: videoPlayerSecondary, fontSize: 12),
          ),
        ),
        VideoPlayerRateChoices(rate: _settings.rate, onSelected: widget.onRate),
      ],
    );
    final advance = _SettingsRow(
      icon: Icons.repeat_rounded,
      label: '自动连播',
      detail: _settings.autoAdvance ? '播完后播放本组下一集' : '播完后停留在当前集',
      onTap: () => widget.onAutoAdvance(!_settings.autoAdvance),
      trailing: _smallSwitch(
        context,
        key: const Key('video-player-auto-advance'),
        value: _settings.autoAdvance,
        onChanged: widget.onAutoAdvance,
      ),
    );
    final fit = _SettingsRow(
      icon: Icons.aspect_ratio_rounded,
      label: '画面比例',
      detail: _fitLabel(_settings.fit),
      detailHint: _settings.fit == VideoFitMode.contain ? '默认' : null,
      onTap: widget.onFit,
      trailing: TextButton(
        key: const Key('video-player-fit'),
        onPressed: widget.onFit,
        style: TextButton.styleFrom(
          foregroundColor: videoPlayerForeground,
          minimumSize: Size(44, pointer ? 32 : 44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        child: const Text('切换', style: TextStyle(fontSize: 13)),
      ),
    );
    final enhancement = _SettingsRow(
      icon: Icons.auto_awesome_outlined,
      label: '动漫高清修复',
      detail:
          _enhancementError ??
          (_applyingEnhancement
              ? '正在切换…'
              : enhancementEnabled
              ? 'Anime4K 快速模式'
              : '当前关闭'),
      onTap: _applyingEnhancement
          ? null
          : () => _setEnhancementMode(!enhancementEnabled),
      trailing: _smallSwitch(
        context,
        key: const Key('video-player-anime4k'),
        value: enhancementEnabled,
        onChanged: _applyingEnhancement ? null : _setEnhancementMode,
      ),
    );
    final guide = _SettingsRow(
      icon: pointer ? Icons.keyboard_outlined : Icons.touch_app_outlined,
      label: pointer ? '鼠标与快捷键' : '手势指南',
      detail: pointer ? '点击、滚轮和键盘操作' : '双击快进、长按调速等操作',
      onTap: () => showVideoPlayerInputGuide(context),
      trailing: const Icon(
        Icons.chevron_right_rounded,
        color: videoPlayerSecondary,
        size: 18,
      ),
    );
    final episodes = Row(
      children: [
        Expanded(
          child: _EpisodeAction(
            key: const Key('video-player-previous-episode'),
            icon: Icons.skip_previous_rounded,
            label: '上一集',
            enabled: _settings.previous,
            onPressed: () => _switchEpisode(widget.onPreviousEpisode),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _EpisodeAction(
            key: const Key('video-player-next-episode'),
            icon: Icons.skip_next_rounded,
            label: '下一集',
            enabled: _settings.next,
            onPressed: () => _switchEpisode(widget.onNextEpisode),
          ),
        ),
      ],
    );
    return VideoPlayerCompactPanel(
      key: const Key('video-player-settings-sheet'),
      title: '播放设置',
      closeKey: const Key('video-player-settings-close'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                !pointer &&
                constraints.maxWidth >= 560 &&
                MediaQuery.textScalerOf(context).scale(14) <= 18;
            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      children: [speed, const _MenuDivider(), episodes],
                    ),
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(children: [advance, fit, enhancement, guide]),
                  ),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                speed,
                const _MenuDivider(),
                advance,
                fit,
                enhancement,
                const _MenuDivider(),
                guide,
                const _MenuDivider(),
                episodes,
              ],
            );
          },
        ),
      ),
    );
  }
}

Widget _smallSwitch(
  BuildContext context, {
  required Key key,
  required bool value,
  required ValueChanged<bool>? onChanged,
}) => SizedBox(
  width: 44,
  height: videoPlayerUsesPointerControls(context) ? 36 : 44,
  child: Transform.scale(
    scale: .76,
    child: MotionSwitch.adaptive(
      key: key,
      value: value,
      activeTrackColor: videoPlayerAccent,
      onChanged: onChanged,
    ),
  ),
);

class _MenuDivider extends StatelessWidget {
  const _MenuDivider();
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 7),
    child: Divider(height: 1, color: Color(0x14FFFFFF)),
  );
}

final class _EpisodeAction extends StatelessWidget {
  const _EpisodeAction({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onPressed,
    super.key,
  });
  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: enabled ? onPressed : null,
    style: TextButton.styleFrom(
      foregroundColor: videoPlayerSecondary,
      backgroundColor: const Color(0x08FFFFFF),
      disabledForegroundColor: const Color(0x55FFFFFF),
      minimumSize: Size(44, videoPlayerUsesPointerControls(context) ? 32 : 44),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
    ),
    icon: Icon(icon, size: 16),
    label: Text(
      label,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
    ),
  );
}

final class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.label,
    required this.detail,
    required this.trailing,
    required this.onTap,
    this.detailHint,
  });
  final IconData icon;
  final String label, detail;
  final Widget trailing;
  final String? detailHint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => MotionMaterial(
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
        child: Row(
          children: [
            Icon(icon, color: videoPlayerSecondary, size: 19),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      color: videoPlayerForeground,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    key: detailHint == null
                        ? null
                        : const Key('video-player-fit-default-hint'),
                    TextSpan(
                      children: [
                        TextSpan(text: detail),
                        if (detailHint case final hint?)
                          TextSpan(
                            text: '  $hint',
                            style: const TextStyle(
                              color: Colors.white38,
                              fontSize: 10,
                            ),
                          ),
                      ],
                    ),
                    style: const TextStyle(
                      color: videoPlayerSecondary,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            trailing,
          ],
        ),
      ),
    ),
  );
}

String _fitLabel(VideoFitMode mode) => switch (mode) {
  VideoFitMode.contain => '适应',
  VideoFitMode.cover => '填充',
  VideoFitMode.stretch => '拉伸',
};
