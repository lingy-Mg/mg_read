/// 阅读器与播放器设置页的真实可修改控件。
///
/// 本文件承载章节预加载、音频续播、退出行为与迷你播放条应用级设置；书内字体、
/// 主题、排版等偏好仍由阅读器自己的设置面板负责。
part of 'profile_general_setting_page.dart';

class _AudioRememberPosition extends StatefulWidget {
  const _AudioRememberPosition({required this.value, required this.onChanged});

  final bool value;
  final Future<void> Function(bool) onChanged;

  @override
  State<_AudioRememberPosition> createState() => _AudioRememberPositionState();
}

class _AudioRememberPositionState extends State<_AudioRememberPosition> {
  late bool _value = widget.value;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant _AudioRememberPosition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _value = widget.value;
  }

  Future<void> _change(bool value) async {
    final previous = _value;
    setState(() {
      _value = value;
      _saving = true;
    });
    try {
      await widget.onChanged(value);
    } on Object {
      if (mounted) setState(() => _value = previous);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      return TvSettingTile(
        key: const Key('profile-audio-remember-position'),
        title: '记住上次播放位置',
        description: '再次打开书架音频时，从上次的章节和时间点继续播放',
        selected: _value,
        toggle: true,
        onPressed: () {
          if (!_saving) _change(!_value);
        },
      );
    }
    return MotionSwitchListTile(
      key: const Key('profile-audio-remember-position'),
      contentPadding: EdgeInsets.zero,
      title: Text('记住上次播放位置', style: Theme.of(context).textTheme.titleMedium),
      subtitle: Text(
        _value ? '再次打开时从上次的位置继续。关闭后保留已有记录。' : '从所选章节开头播放，已有记录保留。',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText),
      ),
      value: _value,
      onChanged: _saving ? null : _change,
    );
  }
}

class _NovelPreloadChapterCount extends StatefulWidget {
  const _NovelPreloadChapterCount({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_NovelPreloadChapterCount> createState() => _NovelPreloadChapterCountState();
}

class _NovelPreloadChapterCountState extends State<_NovelPreloadChapterCount> {
  late int _value = widget.value;

  @override
  void didUpdateWidget(covariant _NovelPreloadChapterCount oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _value = widget.value;
  }

  void _change(int next) {
    if (next == _value || next < 0 || next > 5) return;
    setState(() => _value = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      return Column(
        key: const Key('novel-preload-chapter-count'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('阅读预加载章节数量', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: AppSpacing.compact),
          Wrap(
            spacing: AppSpacing.compact,
            runSpacing: AppSpacing.compact,
            children: [
              for (var i = 0; i <= 5; i++)
                TvFocusable(
                  key: Key('novel-preload-$i'),
                  selected: _value == i,
                  onPressed: () => _change(i),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_value == i ? Icons.check_circle : Icons.radio_button_unchecked),
                      const SizedBox(width: AppSpacing.compact),
                      Text(i == 0 ? '关闭' : '$i 章', style: Theme.of(context).textTheme.titleMedium),
                    ],
                  ),
                ),
            ],
          ),
        ],
      );
    }
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return LayoutBuilder(
      key: const Key('novel-preload-chapter-count'),
      builder: (context, space) {
        final heading = ProfileSectionHeading(title: '章节预加载', description: _value == 0 ? '翻到下一章时再加载。' : '提前加载小说和漫画的后续章节。');
        final stepper = DecoratedBox(
          decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.control),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MotionIconButtonSurface(
                child: IconButton(
                  key: const Key('novel-preload-count-decrease'),
                  tooltip: '减少预加载章节',
                  onPressed: _value > 0 ? () => _change(_value - 1) : null,
                  color: tokens.accent,
                  icon: const Icon(Icons.remove_rounded),
                ),
              ),
              Semantics(
                label: '当前预加载章节数量',
                value: '$_value 章',
                liveRegion: true,
                excludeSemantics: true,
                child: SizedBox(
                  width: MediaQuery.textScalerOf(context).scale(42).clamp(42, 120),
                  child: Text(_value == 0 ? '关闭' : '$_value 章', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleSmall),
                ),
              ),
              MotionIconButtonSurface(
                child: IconButton(
                  key: const Key('novel-preload-count-increase'),
                  tooltip: '增加预加载章节',
                  onPressed: _value < 5 ? () => _change(_value + 1) : null,
                  color: tokens.accent,
                  icon: const Icon(Icons.add_rounded),
                ),
              ),
            ],
          ),
        );
        if (space.maxWidth < 320 || MediaQuery.textScalerOf(context).scale(14) > 18) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading,
              const SizedBox(height: AppSpacing.compact),
              Align(alignment: Alignment.centerRight, child: stepper),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: heading),
            const SizedBox(width: AppSpacing.regular),
            stepper,
          ],
        );
      },
    );
  }
}

/// 只展示当前选项的效果，偏好由上层设置管理器持有并通知刷新。
class _AudioChoice extends StatelessWidget {
  const _AudioChoice({required this.title, required this.prefix, required this.options, required this.value, required this.onChanged});
  final String title, prefix, value;
  final List<(String, String, IconData, String)> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final tv = TvModeScope.isEnabled(context);
    return Column(
      key: Key(prefix),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text(title, style: text.titleMedium)),
        const SizedBox(height: AppSpacing.regular),
        if (tv)
          for (final (id, label, _, description) in options)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.unit),
              child: TvSettingTile(
                key: Key('$prefix-$id'),
                title: label,
                description: description,
                selected: value == id,
                onPressed: () => onChanged(id),
              ),
            )
        else ...[
          _PreferenceChoiceGroup(
            keyPrefix: prefix,
            value: value,
            options: [for (final (id, label, icon, _) in options) (id, label, icon)],
            onChanged: onChanged,
          ),
          const SizedBox(height: AppSpacing.compact),
          for (final (id, _, _, description) in options)
            if (id == value)
              Semantics(
                liveRegion: true,
                child: Text(description, style: text.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText)),
              ),
        ],
      ],
    );
  }
}

class _ReadingTip extends StatelessWidget {
  const _ReadingTip({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Column(
      children: [
        Divider(height: 1, color: tokens.divider),
        const SizedBox(height: AppSpacing.comfortable),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: tokens.mutedText),
            const SizedBox(width: AppSpacing.compact),
            Expanded(
              child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.mutedText)),
            ),
          ],
        ),
      ],
    );
  }
}
