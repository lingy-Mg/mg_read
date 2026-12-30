part of 'profile_general_setting_page.dart';

/// 外观与音频偏好共用选择样式与可伸缩命中区；所有状态经显式回调写回设置。
class _PreferenceChoiceGroup extends StatelessWidget {
  const _PreferenceChoiceGroup({required this.keyPrefix, required this.value, required this.options, required this.onChanged, super.key});

  final String keyPrefix;
  final String value;
  final List<(String, String, IconData)> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      return Wrap(
        spacing: AppSpacing.compact,
        runSpacing: AppSpacing.compact,
        children: [
          for (final (id, name, icon) in options)
            TvFocusable(
              key: Key('$keyPrefix-$id'),
              selected: value == id,
              onPressed: () => onChanged(id),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(value == id ? Icons.check_circle : icon),
                  const SizedBox(width: AppSpacing.compact),
                  Text(name, style: Theme.of(context).textTheme.titleMedium),
                ],
              ),
            ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // 同行用独立的图标和文字两行。宽度不足时切换为带文字的整行按钮。
        final longest = options.fold<int>(0, (length, option) => option.$2.length > length ? option.$2.length : length);
        final labelWidth = MediaQuery.textScalerOf(context).scale(AppTypography.body) * longest;
        final vertical = constraints.maxWidth / options.length < labelWidth + AppSpacing.comfortable;
        final choices = [for (final (id, name, icon) in options) _option(context, id, name, icon, vertical: vertical)];
        if (vertical) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: choices);
        }
        return Row(children: [for (final choice in choices) Expanded(child: choice)]);
      },
    );
  }

  Widget _option(BuildContext context, String id, String name, IconData icon, {required bool vertical}) {
    final selected = value == id;
    final tokens = AppThemeTokens.of(context);
    final color = selected ? tokens.accent : tokens.mutedText;
    final leading = Icon(icon, color: color, size: AppSpacing.section);
    final label = Text(
      name,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: color),
    );
    return Semantics(
      selected: selected,
      button: true,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        key: Key('$keyPrefix-$id'),
        borderRadius: AppRadii.control,
        onTap: () => onChanged(id),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.compact),
          child: vertical
              ? ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget - AppSpacing.comfortable),
                  child: Row(
                    children: [
                      leading,
                      const SizedBox(width: AppSpacing.regular),
                      Expanded(child: Text(name, style: label.style)),
                      if (selected) Icon(Icons.check_rounded, color: color),
                    ],
                  ),
                )
              : Column(
                  children: [
                    leading,
                    const SizedBox(height: AppSpacing.compact),
                    label,
                    const SizedBox(height: AppSpacing.compact),
                    AnimatedContainer(
                      duration: AppMotion.effectiveDuration(context, AppMotion.navigationSelection),
                      curve: AppMotion.navigationCurve,
                      width: selected ? AppSpacing.section : 0,
                      height: 2,
                      decoration: BoxDecoration(color: tokens.accent, borderRadius: AppRadii.pill),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _AppearanceFieldLabel extends StatelessWidget {
  const _AppearanceFieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(header: true, child: Text(text, style: Theme.of(context).textTheme.titleMedium));
}
