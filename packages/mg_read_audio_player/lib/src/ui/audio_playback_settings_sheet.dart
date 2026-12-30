/// Cohesive playback-adjustment sheet for a single audio session.
///
/// Responsibilities:
/// - Present rate, volume and sleep-timer state as one compact control surface.
/// - Keep controls visually distinct while preserving stable automation keys.
/// - Forward changes immediately through the public player controller.
/// - Forward durable position preferences to the host without changing playback.
///
/// Notes:
/// - This package-private surface owns only optimistic sheet-local presentation.
/// - Compact phones may scroll the groups, while completion remains reachable.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/audio_controller.dart';
import '../api/audio_models.dart';
import 'audio_player_surface.dart';
import 'audio_player_theme.dart';

part 'audio_playback_settings_components.dart';

enum AudioSettingsSection { rate, timer }

Future<void> showAudioPlaybackSettingsSheet(
  BuildContext context, {
  required AudioPlayerSnapshot snapshot,
  required AudioPlayerController controller,
  required bool keepScreenOn,
  Future<void> Function(bool enabled)? onKeepScreenOnChanged,
  bool rememberPosition = true,
  AudioSettingsSection? initialSection,
  Future<void> Function(bool enabled)? onRememberPositionChanged,
}) => showModalBottomSheet<void>(
  enableDrag: !motionDisabled(context),
  context: context,
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  barrierColor: AudioPlayerColors.scrim,
  builder: motionOverlayBuilder(
    context,
    (sheetContext) => MotionTheme(
      data: Theme.of(sheetContext),
      child: _AudioPlaybackSettingsSheet(
        snapshot: snapshot,
        controller: controller,
        keepScreenOn: keepScreenOn,
        onKeepScreenOnChanged: onKeepScreenOnChanged,
        rememberPosition: rememberPosition,
        initialSection: initialSection,
        onRememberPositionChanged: onRememberPositionChanged,
      ),
    ),
  ),
);

final class _AudioPlaybackSettingsSheet extends StatefulWidget {
  const _AudioPlaybackSettingsSheet({
    required this.snapshot,
    required this.controller,
    required this.keepScreenOn,
    this.onKeepScreenOnChanged,
    required this.rememberPosition,
    this.initialSection,
    this.onRememberPositionChanged,
  });

  final AudioPlayerSnapshot snapshot;
  final AudioPlayerController controller;
  final bool keepScreenOn;
  final Future<void> Function(bool enabled)? onKeepScreenOnChanged;
  final bool rememberPosition;
  final AudioSettingsSection? initialSection;
  final Future<void> Function(bool enabled)? onRememberPositionChanged;

  @override
  State<_AudioPlaybackSettingsSheet> createState() =>
      _AudioPlaybackSettingsSheetState();
}

final class _AudioPlaybackSettingsSheetState
    extends State<_AudioPlaybackSettingsSheet> {
  static const _rates = <double>[0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3];
  static const _timers = <Duration?>[
    null,
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(minutes: 45),
    Duration(minutes: 60),
    Duration(minutes: 90),
  ];

  late double _rate;
  late double _volume;
  late double _lastAudibleVolume;
  Duration? _timer;

  @override
  void initState() {
    super.initState();
    _rate = widget.snapshot.rate;
    _volume = widget.snapshot.volume.clamp(0, 1);
    _lastAudibleVolume = _volume > 0 ? _volume : 1;
    _timer = widget.snapshot.sleepTimerDuration;
    widget.controller.addListener(_syncTimer);
  }

  // The session can end the timer while the sheet remains open.
  void _syncTimer() {
    final current = widget.controller.snapshot.sleepTimerDuration;
    if (_timer != current) setState(() => _timer = current);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncTimer);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final section = widget.initialSection;
    final disableAnimations = motionDisabled(context);
    final title = switch (section) {
      AudioSettingsSection.rate => '播放速度',
      AudioSettingsSection.timer => '定时停止',
      null => '播放设置',
    };
    final rate = _RateTrack(
      key: const Key('audio-rate'),
      rates: _rates,
      selectedRate: _rate,
      disableAnimations: disableAnimations,
      onSelected: _setRate,
    );
    final timer = _TimerSelector(
      key: const Key('audio-timer'),
      timers: _timers,
      selectedTimer: _timer,
      disableAnimations: disableAnimations,
      onSelected: _setTimer,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: AudioPlayerMetrics.pageMaxWidth,
        maxHeight: MediaQuery.sizeOf(context).height * .9,
      ),
      child: AudioSurfacePanel(
        key: const Key('audio-settings-sheet'),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AudioPlayerMetrics.sheetRadius),
        ),
        tone: AudioSurfaceTone.strong,
        child: MotionMaterial(
          color: Colors.transparent,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _SettingsHandle(),
                _SettingsHeader(title: title, onClose: _close),
                Flexible(
                  child: SingleChildScrollView(
                    key: const Key('audio-settings-scroll'),
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    child: switch (section) {
                      AudioSettingsSection.rate => rate,
                      AudioSettingsSection.timer => timer,
                      null => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const _SectionLabel(
                            icon: Icons.speed_rounded,
                            title: '播放速度',
                          ),
                          rate,
                          const SizedBox(height: 8),
                          _VolumeControl(
                            key: const Key('audio-volume'),
                            volume: _volume,
                            onToggleMute: _toggleMute,
                            onChanged: _setVolume,
                          ),
                          const Divider(height: 26),
                          const _SectionLabel(
                            icon: Icons.bedtime_outlined,
                            title: '定时停止',
                          ),
                          timer,
                          if (widget.onRememberPositionChanged != null ||
                              widget.onKeepScreenOnChanged != null)
                            const Divider(height: 26),
                          if (widget.onRememberPositionChanged case final save?)
                            _PlaybackPreference(
                              name: 'audio-remember-position',
                              title: '记住上次播放位置',
                              hint: '关闭后从所选章节开头播放，保留已有记录',
                              initialValue: widget.rememberPosition,
                              save: save,
                            ),
                          if (widget.onKeepScreenOnChanged case final save?)
                            _PlaybackPreference(
                              name: 'audio-keep-screen-on',
                              title: '播放时防止自动锁屏',
                              hint: '无操作时允许系统自动调暗，手动锁屏后仍会继续后台播放',
                              initialValue: widget.keepScreenOn,
                              save: save,
                            ),
                        ],
                      ),
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _setRate(double value) {
    setState(() => _rate = value);
    unawaited(widget.controller.setRate(value));
  }

  void _setVolume(double value) {
    setState(() {
      _volume = value;
      if (value > 0) _lastAudibleVolume = value;
    });
    unawaited(widget.controller.setVolume(value));
  }

  void _toggleMute() {
    final next = _volume > 0 ? 0.0 : math.max(0.1, _lastAudibleVolume);
    if (_volume > 0) _lastAudibleVolume = _volume;
    _setVolume(next);
  }

  void _setTimer(Duration? value) {
    setState(() => _timer = value);
    unawaited(widget.controller.setSleepTimer(value));
  }

  void _close() {
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
  }
}
