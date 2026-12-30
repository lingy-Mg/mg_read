part of 'profile_general_setting_page.dart';

/// 外观选项使用同一选择样式与可伸缩命中区；所有状态经显式回调写回设置。
class _AppearanceChoiceGroup extends StatelessWidget {
  const _AppearanceChoiceGroup({required this.keyPrefix, required this.value, required this.options, required this.onChanged, super.key});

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
    final tokens = AppThemeTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.unit),
      decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.detailControl),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 窄屏大字号下先为最长标签保留完整一行，避免拆开“跟随系统”等选项。
          final longest = options.fold<int>(0, (length, option) => option.$2.length > length ? option.$2.length : length);
          final labelWidth = MediaQuery.textScalerOf(context).scale(AppTypography.secondary) * longest;
          final vertical = constraints.maxWidth / options.length < labelWidth + AppSpacing.profileSettingsIconSize + AppSpacing.section;
          final choices = [for (final (id, name, icon) in options) _option(context, id, name, icon, vertical: vertical)];
          if (vertical) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: choices);
          }
          return Row(children: [for (final choice in choices) Expanded(child: choice)]);
        },
      ),
    );
  }

  Widget _option(BuildContext context, String id, String name, IconData icon, {required bool vertical}) {
    final selected = value == id;
    final tokens = AppThemeTokens.of(context);
    final color = selected ? tokens.accent : tokens.mutedText;
    final leading = Icon(selected ? Icons.check_rounded : icon, color: color, size: AppSpacing.profileSettingsIconSize);
    final label = Text(
      name,
      textAlign: TextAlign.center,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(color: color, fontWeight: selected ? AppTypography.medium : AppTypography.regular),
    );
    return Semantics(
      selected: selected,
      button: true,
      child: AnimatedContainer(
        duration: AppMotion.effectiveDuration(context, AppMotion.navigationSelection),
        curve: AppMotion.navigationCurve,
        constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
        decoration: BoxDecoration(color: selected ? tokens.surface : Colors.transparent, borderRadius: AppRadii.control),
        child: MotionMaterial(
          color: Colors.transparent,
          borderRadius: AppRadii.control,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: Key('$keyPrefix-$id'),
            onTap: () => onChanged(id),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: vertical ? AppSpacing.regular : AppSpacing.unit, vertical: AppSpacing.compact),
              child: Row(
                mainAxisAlignment: vertical ? MainAxisAlignment.start : MainAxisAlignment.center,
                children: [
                  leading,
                  const SizedBox(width: AppSpacing.compact),
                  Flexible(child: label),
                ],
              ),
            ),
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
  Widget build(BuildContext context) => Text(text, style: Theme.of(context).textTheme.labelLarge);
}
