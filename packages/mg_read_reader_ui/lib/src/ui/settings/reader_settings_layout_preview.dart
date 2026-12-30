/// 字体与间距页的即时排版样张；只复用当前偏好，不读取正文或持久化。
/// 恢复默认仅影响字号、字重和间距，保留字体、纸张、亮度与翻页偏好。
part of 'reader_settings_sheet.dart';

extension _ReaderSettingsLayoutPreview on _ReaderSettingsSheetState {
  TextStyle _previewTextStyle(ReaderPalette palette) => TextStyle(
    fontSize: _preferences.fontSize,
    height: _preferences.lineHeight,
    letterSpacing: _preferences.letterSpacing,
    fontWeight:
        FontWeight.values[(_preferences.fontWeight ~/ 100 - 1).clamp(0, 8)],
    color: palette.text,
  );

  BoxDecoration _paperDecoration(ReaderPalette palette) => BoxDecoration(
    color: palette.background,
    borderRadius: BorderRadius.circular(ReaderSettingsTokens.controlRadius),
    border: Border.all(color: palette.divider),
  );

  Widget _buildTypePreview(ReaderPalette palette) => Container(
    margin: const EdgeInsets.symmetric(vertical: 8),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: _paperDecoration(palette),
    child: DefaultTextStyle.merge(
      style: _previewTextStyle(palette).copyWith(height: 1.45),
      textAlign: TextAlign.center,
      child: const Wrap(
        alignment: WrapAlignment.center,
        children: [Text('山色入帘，'), Text('风翻书页。')],
      ),
    ),
  );

  Widget _buildLayoutPreview(ReaderPalette palette) {
    Widget sample(String text) => ReaderBodyText(
      text: text,
      style: _previewTextStyle(palette),
      firstLineIndent: _preferences.firstLineIndent,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth <
                MediaQuery.textScalerOf(context).scale(184);
            return Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _fieldLabel('排版预览', palette),
                TextButton.icon(
                  key: const ValueKey('reader-reset-layout'),
                  onPressed: _resetLayout,
                  style: TextButton.styleFrom(
                    foregroundColor: ReaderSettingsTokens.accentText(palette),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  icon: compact
                      ? null
                      : const Icon(Icons.restart_alt_rounded, size: 18),
                  label: Text(
                    compact ? '恢复默认' : '恢复默认排版',
                    semanticsLabel: '恢复默认排版',
                    style: const TextStyle(
                      fontSize: ReaderSettingsTokens.controlTextSize,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        Container(
          key: const ValueKey('reader-layout-preview'),
          decoration: _paperDecoration(palette),
          padding: EdgeInsets.symmetric(
            horizontal: _preferences.horizontalPadding,
            vertical: 12,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Preserve the actual type size, indentation and paragraph gap.
              // Use shorter copy instead of shrinking the type on narrow paper.
              final em = MediaQuery.textScalerOf(
                context,
              ).scale(_preferences.fontSize);
              final compact = constraints.maxWidth < em * 12.5;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  sample(compact ? '风起。' : '窗外起风，书页翻动。'),
                  SizedBox(height: _preferences.paragraphSpacing),
                  sample(compact ? '雨歇。' : '雨声渐远。'),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  void _resetLayout() {
    const defaults = TextReaderPreferences.defaults;
    _commit(
      _preferences.copyWith(
        fontSize: defaults.fontSize,
        fontWeight: defaults.fontWeight,
        letterSpacing: defaults.letterSpacing,
        lineHeight: defaults.lineHeight,
        paragraphSpacing: defaults.paragraphSpacing,
        firstLineIndent: defaults.firstLineIndent,
        horizontalPadding: defaults.horizontalPadding,
        topPadding: defaults.topPadding,
        bottomPadding: defaults.bottomPadding,
      ),
    );
  }
}
