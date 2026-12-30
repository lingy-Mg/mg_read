part of 'profile_general_setting_page.dart';

/// 日夜配色各自整合预览和色板；宽屏并排，窄屏或大字号上下排列。
/// 预览只消费 AppTheme 的真实语义颜色，不创建新的配色规则或持久化状态。
class _AppearancePreviewCard extends StatelessWidget {
  const _AppearancePreviewCard({
    required this.lightColor,
    required this.darkColor,
    required this.onLightChanged,
    required this.onDarkChanged,
  });

  final AppThemeColor lightColor;
  final AppDarkThemeColor darkColor;
  final ValueChanged<AppThemeColor> onLightChanged;
  final ValueChanged<AppDarkThemeColor> onDarkChanged;

  @override
  Widget build(BuildContext context) {
    final day = _ThemePaletteCard(
      key: const Key('appearance-theme-color'),
      title: '日间配色',
      icon: Icons.light_mode_outlined,
      selectedId: lightColor.id,
      preview: AppTheme.light(color: lightColor),
      keyPrefix: 'appearance-theme-color',
      colors: [for (final color in AppThemeColor.values) (color.id, color.label, color.accent)],
      onChanged: (id) => onLightChanged(AppThemeColor.fromId(id)),
    );
    final night = _ThemePaletteCard(
      key: const Key('appearance-dark-theme-color'),
      title: '夜间配色',
      icon: Icons.dark_mode_outlined,
      selectedId: darkColor.id,
      preview: AppTheme.dark(color: darkColor),
      keyPrefix: 'appearance-dark-theme-color',
      colors: [for (final color in AppDarkThemeColor.values) (color.id, color.label, color.accent)],
      onChanged: (id) => onDarkChanged(AppDarkThemeColor.fromId(id)),
    );
    if (TvModeScope.isEnabled(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          night,
          const SizedBox(height: AppSpacing.section),
          day,
        ],
      );
    }
    return LayoutBuilder(
      key: const Key('appearance-settings-preview'),
      builder: (context, constraints) {
        if (constraints.maxWidth >= AppSpacing.compactLayoutBreakpoint && MediaQuery.textScalerOf(context).scale(1) <= 1.3) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: day),
              const SizedBox(width: AppSpacing.comfortable),
              Expanded(child: night),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            day,
            const SizedBox(height: AppSpacing.section),
            night,
          ],
        );
      },
    );
  }
}

class _ThemePaletteCard extends StatelessWidget {
  const _ThemePaletteCard({
    required this.title,
    required this.icon,
    required this.selectedId,
    required this.preview,
    required this.keyPrefix,
    required this.colors,
    required this.onChanged,
    super.key,
  });

  final String title;
  final IconData icon;
  final String selectedId;
  final ThemeData preview;
  final String keyPrefix;
  final List<(String, String, Color)> colors;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppSpacing.compact,
          runSpacing: AppSpacing.compact,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: tokens.mutedText, size: AppSpacing.profileSettingsIconSize),
                const SizedBox(width: AppSpacing.compact),
                Flexible(
                  child: Semantics(header: true, child: Text(title, style: theme.titleMedium)),
                ),
              ],
            ),
            AnimatedTheme(
              duration: AppMotion.effectiveDuration(context, AppMotion.themeTransition),
              curve: AppMotion.standardCurve,
              data: preview,
              child: _ThemeMiniature(key: Key('$keyPrefix-preview')),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.regular),
        LayoutBuilder(
          builder: (context, constraints) {
            if (TvModeScope.isEnabled(context)) {
              return Wrap(
                spacing: AppSpacing.compact,
                runSpacing: AppSpacing.compact,
                children: [
                  for (final (id, label, color) in colors)
                    TvFocusable(
                      key: Key('$keyPrefix-$id'),
                      selected: selectedId == id,
                      onPressed: () => onChanged(id),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor: color,
                            child: selectedId == id
                                ? Icon(
                                    Icons.check_rounded,
                                    size: 20,
                                    color: ThemeData.estimateBrightnessForColor(color) == Brightness.dark ? Colors.white : Colors.black,
                                  )
                                : null,
                          ),
                          const SizedBox(width: AppSpacing.compact),
                          Text(label, style: Theme.of(context).textTheme.titleMedium),
                        ],
                      ),
                    ),
                ],
              );
            }

            final minWidth = (MediaQuery.textScalerOf(context).scale(AppTypography.secondary) * 3 + AppSpacing.compact).clamp(
              AppSpacing.minimumTouchTarget,
              double.infinity,
            );
            final capacity = (constraints.maxWidth / minWidth).floor().clamp(1, colors.length);
            final count = (colors.length / (colors.length / capacity).ceil()).ceil();
            return Wrap(
              runSpacing: AppSpacing.compact,
              children: [
                for (final (id, label, color) in colors)
                  SizedBox(
                    width: constraints.maxWidth / count,
                    child: Semantics(
                      label: title,
                      selected: selectedId == id,
                      button: true,
                      inMutuallyExclusiveGroup: true,
                      child: InkWell(
                        key: Key('$keyPrefix-$id'),
                        borderRadius: AppRadii.detailControl,
                        onTap: () => onChanged(id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(AppSpacing.unit),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: selectedId == id ? tokens.mutedText : Colors.transparent, width: 1.5),
                                ),
                                child: CircleAvatar(
                                  radius: 13,
                                  backgroundColor: color,
                                  child: selectedId == id
                                      ? Icon(
                                          Icons.check_rounded,
                                          size: 18,
                                          color: ThemeData.estimateBrightnessForColor(color) == Brightness.dark
                                              ? Colors.white
                                              : Colors.black,
                                        )
                                      : null,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.unit),
                              Text(label, textAlign: TextAlign.center, style: theme.bodyMedium),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// 缩略图仅展示当前色板的真实背景、前景和强调色，不提供额外的跳转。
class _ThemeMiniature extends StatelessWidget {
  const _ThemeMiniature({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    return ExcludeSemantics(
      child: Container(
        decoration: BoxDecoration(
          color: tokens.surface,
          border: Border.all(color: tokens.divider),
          borderRadius: AppRadii.detailControl,
        ),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular, vertical: AppSpacing.compact),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_stories_rounded, color: tokens.accent, size: AppSpacing.profileSettingsIconSize),
            const SizedBox(width: AppSpacing.compact),
            Flexible(
              child: Text('我的书架', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurface)),
            ),
            const SizedBox(width: AppSpacing.regular),
            Icon(Icons.bookmark_rounded, color: tokens.accent, size: AppSpacing.comfortable),
          ],
        ),
      ),
    );
  }
}
