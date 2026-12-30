/// 字体与排版共用的面板布局。内置字样来自阅读器的字体映射。
/// 仅在用户主动进入外部字体目录后挂载 ReaderFontCatalog，避免后台加载仓库。
part of 'reader_settings_sheet.dart';

extension _ReaderSettingsTypography on _ReaderSettingsSheetState {
  Widget _buildFontPage(ReaderPalette palette) {
    final preferences = _preferences;
    return _typePanel(
      lead: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            for (final preset in ReaderFontPreset.values) ...[
              if (preset != ReaderFontPreset.values.first)
                const SizedBox(width: 8),
              Expanded(child: _fontOption(preset, palette)),
            ],
          ],
        ),
      ),
      controls: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _typeField(
            ReaderStrings.fontSize,
            _buildFontSizeControl(palette),
            shortLabel: true,
          ),
          _typeChoice<int>(
            palette,
            ReaderStrings.fontWeight,
            const [400, 500, 600],
            preferences.fontWeight,
            (weight) => switch (weight) {
              400 => ReaderStrings.regular,
              500 => ReaderStrings.medium,
              _ => ReaderStrings.bold,
            },
            (weight) => _commit(_preferences.copyWith(fontWeight: weight)),
            shortLabel: true,
          ),
          _typeChoice<double>(
            palette,
            ReaderStrings.letterSpacing,
            const [0, .2, .8],
            preferences.letterSpacing,
            (spacing) => switch (spacing) {
              0 => ReaderStrings.compact,
              .2 => ReaderStrings.standard,
              _ => ReaderStrings.relaxed,
            },
            (spacing) => _commit(_preferences.copyWith(letterSpacing: spacing)),
            shortLabel: true,
          ),
          Wrap(
            alignment: widget.fontRepository == null
                ? WrapAlignment.end
                : WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.fontRepository != null)
                TextButton.icon(
                  key: const ValueKey('reader-external-fonts'),
                  onPressed: () => _openPage(_SettingsPage.catalog),
                  style: TextButton.styleFrom(
                    foregroundColor: ReaderSettingsTokens.accentText(palette),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                  icon: Icon(
                    preferences.customFontId == null
                        ? Icons.font_download_outlined
                        : Icons.check_circle_rounded,
                    size: 18,
                  ),
                  label: const Text(ReaderStrings.externalFonts),
                ),
              TextButton.icon(
                key: const ValueKey('reader-reset-type'),
                onPressed: _resetType,
                style: TextButton.styleFrom(
                  foregroundColor: palette.secondaryText,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                ),
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text('重置字体设置'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _fontOption(ReaderFontPreset preset, ReaderPalette palette) {
    final selected =
        _preferences.customFontId == null && _preferences.font == preset;
    final label = switch (preset) {
      ReaderFontPreset.system => ReaderStrings.miSans,
      ReaderFontPreset.sansSerif => ReaderStrings.sansSerif,
      ReaderFontPreset.serif => ReaderStrings.serif,
    };
    final accent = ReaderSettingsTokens.accentText(palette);
    void select() =>
        _commit(_preferences.copyWith(font: preset, clearCustomFontId: true));
    return Semantics(
      button: true,
      label: label,
      selected: selected,
      excludeSemantics: true,
      onTap: select,
      child: MotionMaterial(
        color: selected
            ? palette.accent.withValues(alpha: .10)
            : ReaderSettingsTokens.mutedControl(palette),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            ReaderSettingsTokens.controlRadius,
          ),
          side: selected
              ? BorderSide(color: palette.accent, width: 1.4)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: select,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Column(
              children: [
                SizedBox(
                  height: 36,
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '清风',
                        style: TextStyle(
                          fontFamily: preset == ReaderFontPreset.system
                              ? readerPackageFontFamily
                              : readerFontFamily(preset),
                          fontFamilyFallback: [
                            ...readerFontFallback(preset),
                            readerPackageFontFamily,
                          ],
                          fontSize: _preferences.fontSize,
                          letterSpacing: _preferences.letterSpacing,
                          fontWeight: FontWeight
                              .values[_preferences.fontWeight ~/ 100 - 1],
                          height: 1.1,
                          color: palette.text,
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height:
                      MediaQuery.textScalerOf(
                        context,
                      ).scale(ReaderSettingsTokens.controlTextSize) *
                      1.45,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        color: selected ? accent : palette.secondaryText,
                        fontSize: ReaderSettingsTokens.controlTextSize,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFontSizeControl(ReaderPalette palette) => SliderTheme(
    data: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: palette.accent,
      inactiveTrackColor: palette.divider,
      thumbColor: palette.accent,
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 8,
        elevation: 0,
      ),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
    ),
    child: ReaderSettingsFontSizeControl(
      value: _preferences.fontSize,
      min: _fontSizeMin,
      max: _fontSizeMax,
      palette: palette,
      showProgress: true,
      onDecrease: () => _adjustFontSize(-1),
      onIncrease: () => _adjustFontSize(1),
      onProgressChanged: (value) =>
          _preview(_preferences.copyWith(fontSize: value)),
      onProgressChangeEnd: (value) =>
          _commit(_preferences.copyWith(fontSize: value)),
    ),
  );

  void _resetType() {
    const defaults = TextReaderPreferences.defaults;
    _commit(
      _preferences.copyWith(
        font: defaults.font,
        clearCustomFontId: true,
        fontSize: defaults.fontSize,
        fontWeight: defaults.fontWeight,
        letterSpacing: defaults.letterSpacing,
      ),
    );
  }

  Widget _buildFontCatalogPage(ReaderPalette palette) {
    final repository = widget.fontRepository;
    if (repository == null) return const SizedBox.shrink();
    return ReaderFontCatalog(
      repository: repository,
      palette: palette,
      selectedFontId: _preferences.customFontId,
      onSelected: _handleCustomFontSelected,
      onError: widget.onFontError,
    );
  }

  Future<void> _handleCustomFontSelected(
    ReaderFontDescriptor descriptor,
    String runtimeFamily,
  ) async {
    await widget.onCustomFontSelected(descriptor, runtimeFamily);
    if (!mounted) return;
    _commit(_preferences.copyWith(customFontId: descriptor.id));
  }

  Widget _buildSpacingPage(ReaderPalette palette) => _typePanel(
    lead: _buildLayoutPreview(palette),
    controls: _buildLayoutAdjustments(palette),
  );

  Widget _typePanel({required Widget lead, required Widget controls}) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final wide =
              constraints.maxWidth >= 500 && constraints.maxHeight < 300;
          return MotionScrollbar(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: ReaderSettingsTokens.contentHorizontalPadding,
                vertical: 4,
              ),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 4, child: lead),
                        const SizedBox(width: 16),
                        Expanded(flex: 6, child: controls),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [lead, controls],
                    ),
            ),
          );
        },
      );

  Widget _typeChoice<T>(
    ReaderPalette palette,
    String title,
    List<T> values,
    T selected,
    String Function(T) labelFor,
    ValueChanged<T> onSelected, {
    bool shortLabel = false,
  }) => _typeField(
    title,
    ReaderSettingsSegmentedControl<T>(
      values: values,
      selected: selected,
      labelFor: labelFor,
      onSelected: onSelected,
      palette: palette,
    ),
    shortLabel: shortLabel,
  );

  Widget _typeField(String title, Widget control, {bool shortLabel = false}) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final label = Text(title, style: ReaderSettingsTokens.labelStyle);
          final em = MediaQuery.textScalerOf(
            context,
          ).scale(ReaderSettingsTokens.sectionLabelFontSize);
          final width = (shortLabel ? 2 : 4) * em + 14;
          if (constraints.maxWidth < width + 180) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [label, control],
            );
          }
          return Row(
            children: [
              SizedBox(width: width, child: label),
              Expanded(child: control),
            ],
          );
        },
      );
}
