/// Visual building blocks for the cohesive playback-adjustment sheet.
///
/// Responsibilities:
/// - Render focused shortcuts and the main playback controls.
/// - Provide accessible, animated rate, volume and sleep-timer controls.
///
/// This part contains no media state or controller calls.
part of 'audio_playback_settings_sheet.dart';

final class _SettingsHandle extends StatelessWidget {
  const _SettingsHandle();

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 38,
      height: 4,
      margin: const EdgeInsets.only(top: 10, bottom: 6),
      decoration: BoxDecoration(
        color: AudioPlayerColors.track,
        borderRadius: BorderRadius.circular(99),
      ),
    ),
  );
}

final class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader({required this.title, required this.onClose});
  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
        ),
        Tooltip(
          key: const Key('audio-settings-close'),
          message: '关闭$title',
          child: TextButton(
            key: const Key('audio-settings-done'),
            onPressed: onClose,
            style: TextButton.styleFrom(
              foregroundColor: AudioPlayerColors.selected,
              minimumSize: const Size(64, AudioPlayerMetrics.minimumTapTarget),
            ),
            child: const Text('完成'),
          ),
        ),
      ],
    ),
  );
}

final class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.icon, required this.title});
  final IconData icon;
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Icon(icon, size: 18, color: AudioPlayerColors.muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    ),
  );
}

final class _PlaybackPreference extends StatefulWidget {
  const _PlaybackPreference({
    required this.name,
    required this.title,
    required this.hint,
    required this.initialValue,
    required this.save,
  });
  final String name;
  final String title;
  final String hint;
  final bool initialValue;
  final Future<void> Function(bool value) save;

  @override
  State<_PlaybackPreference> createState() => _PlaybackPreferenceState();
}

final class _PlaybackPreferenceState extends State<_PlaybackPreference> {
  late bool _value = widget.initialValue;
  bool _saving = false;

  Future<void> _change(bool next) async {
    if (_saving || next == _value) return;
    final previous = _value;
    setState(() {
      _saving = true;
      _value = next;
    });
    try {
      await widget.save(next);
    } on Object {
      if (mounted) setState(() => _value = previous);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      key: Key(widget.name),
      child: InkWell(
        onTap: _saving ? null : () => _change(!_value),
        excludeFromSemantics: true,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.title, style: text.bodyMedium),
                    const SizedBox(height: 3),
                    Text(
                      widget.hint,
                      style: text.bodySmall?.copyWith(
                        color: AudioPlayerColors.muted,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              MotionSwitch(
                key: Key('${widget.name}-switch'),
                value: _value,
                onChanged: _saving ? null : _change,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _RateTrack extends StatelessWidget {
  const _RateTrack({
    required this.rates,
    required this.selectedRate,
    required this.disableAnimations,
    required this.onSelected,
    super.key,
  });

  final List<double> rates;
  final double selectedRate;
  final bool disableAnimations;
  final ValueChanged<double> onSelected;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const spacing = 8.0;
      const columns = 3;
      final width = (constraints.maxWidth - spacing * (columns - 1)) / columns;
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: <Widget>[
          for (final rate in rates)
            SizedBox(
              width: width,
              height:
                  44 +
                  math.max(0, MediaQuery.textScalerOf(context).scale(14) - 14),
              child: _TimerOption(
                key: Key('audio-rate-${(rate * 100).round()}'),
                label: formatAudioRate(rate),
                semanticLabel: '${formatAudioRate(rate)} 倍速',
                selected: (selectedRate - rate).abs() < 0.01,
                disableAnimations: disableAnimations,
                onTap: () => onSelected(rate),
              ),
            ),
        ],
      );
    },
  );
}

final class _VolumeControl extends StatelessWidget {
  const _VolumeControl({
    required this.volume,
    super.key,
    required this.onToggleMute,
    required this.onChanged,
  });

  final double volume;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: <Widget>[
      MotionIconButtonSurface(
        child: IconButton(
          key: const Key('audio-volume-mute'),
          tooltip: volume > 0 ? '静音' : '恢复音量',
          onPressed: onToggleMute,
          style: IconButton.styleFrom(
            minimumSize: const Size.square(AudioPlayerMetrics.minimumTapTarget),
            foregroundColor: AudioPlayerColors.muted,
          ),
          icon: Icon(
            volume > 0 ? Icons.volume_up_rounded : Icons.volume_off_rounded,
            size: 21,
          ),
        ),
      ),
      Expanded(
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: AudioPlayerColors.selected,
            inactiveTrackColor: AudioPlayerColors.track,
            thumbColor: AudioPlayerColors.accent,
            overlayColor: AudioPlayerColors.accentSoft,
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          ),
          child: MotionSlider(
            key: const Key('audio-volume-slider'),
            value: volume,
            semanticFormatterCallback: (v) => '播放音量 ${formatAudioVolume(v)}',
            onChanged: onChanged,
          ),
        ),
      ),
      SizedBox(
        width: math.max(44, MediaQuery.textScalerOf(context).scale(44)),
        child: Text(
          formatAudioVolume(volume),
          textAlign: TextAlign.right,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: AudioPlayerColors.muted),
        ),
      ),
    ],
  );
}

final class _TimerSelector extends StatelessWidget {
  const _TimerSelector({
    required this.timers,
    required this.selectedTimer,
    required this.disableAnimations,
    required this.onSelected,
    super.key,
  });

  final List<Duration?> timers;
  final Duration? selectedTimer;
  final bool disableAnimations;
  final ValueChanged<Duration?> onSelected;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const spacing = 7.0;
      final width = (constraints.maxWidth - spacing * 2) / 3;
      return Wrap(
        spacing: spacing,
        runSpacing: 7,
        children: <Widget>[
          for (final timer in timers)
            SizedBox(
              width: width,
              height:
                  44 +
                  math.max(0, MediaQuery.textScalerOf(context).scale(14) - 14),
              child: _TimerOption(
                key: Key(
                  timer == null
                      ? 'audio-timer-off'
                      : 'audio-timer-${timer.inMinutes}',
                ),
                label: timer == null ? '关闭' : '${timer.inMinutes} 分钟',
                selected: selectedTimer == timer,
                disableAnimations: disableAnimations,
                onTap: () => onSelected(timer),
              ),
            ),
        ],
      );
    },
  );
}

final class _TimerOption extends StatelessWidget {
  const _TimerOption({
    required this.label,
    required this.selected,
    this.semanticLabel,
    required this.disableAnimations,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool selected;
  final String? semanticLabel;
  final bool disableAnimations;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: semanticLabel ?? '定时停止 $label',
    excludeSemantics: true,
    onTap: onTap,
    child: MotionMaterial(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? AudioPlayerColors.selectedSurface
                : AudioPlayerColors.surface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: selected
                  ? AudioPlayerColors.selected
                  : AudioPlayerColors.muted,
              fontWeight: selected
                  ? Theme.of(context).textTheme.labelLarge?.fontWeight
                  : null,
            ),
          ),
        ),
      ),
    ),
  );
}
