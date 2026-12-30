/// 阅读器与播放器设置页的真实可修改控件。
///
/// 本文件承载章节预加载、音频续播、退出行为与迷你播放条应用级设置；书内字体、
/// 主题、排版等偏好仍由阅读器自己的设置面板负责。
part of 'profile_general_setting_page.dart';

class _AudioRememberPositionCard extends StatefulWidget {
  const _AudioRememberPositionCard({required this.value, required this.onChanged});

  final bool value;
  final Future<void> Function(bool) onChanged;

  @override
  State<_AudioRememberPositionCard> createState() => _AudioRememberPositionCardState();
}

class _AudioRememberPositionCardState extends State<_AudioRememberPositionCard> {
  late bool _value = widget.value;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant _AudioRememberPositionCard oldWidget) {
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
    return ProfilePanel(
      child: MotionSwitchListTile(
        key: const Key('profile-audio-remember-position'),
        title: Text('记住上次播放位置', style: Theme.of(context).textTheme.titleMedium),
        subtitle: Text(
          '再次打开音频时，从上次的位置继续。关闭后会从所选章节开头播放，并保留已有记录。',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText),
        ),
        value: _value,
        onChanged: _saving ? null : _change,
      ),
    );
  }
}

class _NovelPreloadChapterCountCard extends StatefulWidget {
  const _NovelPreloadChapterCountCard({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_NovelPreloadChapterCountCard> createState() => _NovelPreloadChapterCountCardState();
}

class _NovelPreloadChapterCountCardState extends State<_NovelPreloadChapterCountCard> {
  late int _value = widget.value;

  @override
  void didUpdateWidget(covariant _NovelPreloadChapterCountCard oldWidget) {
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
    return ProfilePanel(
      key: const Key('novel-preload-chapter-count'),
      padding: const EdgeInsets.all(AppSpacing.comfortable),
      child: LayoutBuilder(
        builder: (context, space) {
          final heading = ProfileSectionHeading(
            title: '阅读预加载章节数量',
            description: _value == 0 ? '已关闭，翻到下一章时再加载' : '小说与漫画提前加载当前章节之后的 $_value 章',
            icon: Icons.auto_stories_outlined,
          );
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
                  child: SizedBox(
                    width: MediaQuery.textScalerOf(context).scale(42).clamp(42, 120),
                    child: Text(
                      _value == 0 ? '关闭' : '$_value 章',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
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
          if (space.maxWidth < 370 || MediaQuery.textScalerOf(context).scale(14) > 18) {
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
              stepper,
            ],
          );
        },
      ),
    );
  }
}

class _AudioChoiceCard extends StatefulWidget {
  const _AudioChoiceCard({required this.prefix, required this.options, required this.value, required this.onChanged});
  final String prefix, value;
  final List<(String, String, String)> options;
  final ValueChanged<String> onChanged;

  @override
  State<_AudioChoiceCard> createState() => _AudioChoiceCardState();
}

class _AudioChoiceCardState extends State<_AudioChoiceCard> {
  late String _value = widget.value;
  @override
  void didUpdateWidget(covariant _AudioChoiceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _value = widget.value;
  }

  void _select(String value) {
    setState(() => _value = value);
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final style = Theme.of(context).textTheme;
    if (TvModeScope.isEnabled(context)) {
      return _audioChoices(widget.prefix, widget.options, _value, _select);
    }
    return ProfilePanel(
      key: Key(widget.prefix),
      child: Column(
        children: [
          for (final (id, title, description) in widget.options)
            Semantics(
              selected: _value == id,
              button: true,
              child: MotionMaterial(
                color: _value == id ? tokens.accentSoft : Colors.transparent,
                child: InkWell(
                  key: Key('${widget.prefix}-$id'),
                  onTap: () => _select(id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.regular),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title, style: style.titleMedium),
                              const SizedBox(height: 2),
                              Text(description, style: style.bodyMedium?.copyWith(color: tokens.mutedText)),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.regular),
                        Icon(
                          _value == id ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          color: _value == id ? tokens.accent : tokens.mutedText,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Widget _audioChoices(String prefix, List<(String, String, String)> items, String value, ValueChanged<String> onChanged) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    for (final (id, title, description) in items)
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.unit),
        child: TvSettingTile(
          key: Key('$prefix-$id'),
          title: title,
          description: description,
          selected: value == id,
          onPressed: () => onChanged(id),
        ),
      ),
  ],
);
