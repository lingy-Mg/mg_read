/// One compact layer for adjustments to the page currently being read.
/// Sliders never require a preliminary mode change or a second save action.
part of 'reader_settings_sheet.dart';

extension _ReaderSettingsMainSections on _ReaderSettingsSheetState {
  Widget _buildMainPage(ReaderPalette palette) {
    final first = [_brightness(palette), _fontSize(palette)];
    final second = [_backgrounds(palette), _paging(palette)];
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontal =
            constraints.maxWidth >= 544 && constraints.maxHeight < 380;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (horizontal)
                Row(
                  children: [
                    Expanded(child: Column(children: first)),
                    const SizedBox(width: 16),
                    Expanded(child: Column(children: second)),
                  ],
                )
              else ...[
                ...first,
                ...second,
              ],
              Divider(height: 8, color: palette.divider),
              Row(
                children: [
                  _shortcut(
                    icon: Icons.play_arrow_rounded,
                    label: ReaderStrings.autoReading,
                    color: ReaderSettingsTokens.accentText(palette),
                    flex: 4,
                    onTap: () => _finish(autoRead: true),
                  ),
                  _shortcut(
                    icon: Icons.format_line_spacing_rounded,
                    label: '排版',
                    onTap: () => _openPage(_SettingsPage.spacing),
                  ),
                  _shortcut(
                    icon: Icons.tune_rounded,
                    label: ReaderStrings.moreSettings,
                    onTap: () => _openPage(_SettingsPage.more),
                  ),
                  const SizedBox(width: 6),
                  _doneButton(palette),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _shortcut({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
    int flex = 3,
  }) => Expanded(
    flex: flex,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: ReaderSettingsTokens.touchTarget,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _brightness(ReaderPalette palette) {
    final system = _preferences.brightnessMode == ReaderBrightnessMode.system;
    String percentage(double value) => '${(value * 100).round()}%';
    TextReaderPreferences manual(double value) => _preferences.copyWith(
      brightnessMode: ReaderBrightnessMode.manual,
      brightness: value,
    );
    final active = system ? palette.secondaryText : palette.accent;
    void followSystem() => _commit(
      _preferences.copyWith(
        brightnessMode: system
            ? ReaderBrightnessMode.manual
            : ReaderBrightnessMode.system,
      ),
    );
    return ReaderSettingsSectionRow(
      label: ReaderStrings.brightness,
      value: system ? null : percentage(_preferences.brightness),
      child: Row(
        children: [
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 4,
                activeTrackColor: system ? palette.divider : active,
                inactiveTrackColor: palette.divider,
                thumbColor: active,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 8,
                  elevation: 0,
                ),
                tickMarkShape: SliderTickMarkShape.noTickMark,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
              ),
              child: SizedBox(
                height: ReaderSettingsTokens.touchTarget,
                child: MotionSlider(
                  key: const ValueKey('reader-settings-brightness-slider'),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  value: _preferences.brightness,
                  min: .05,
                  max: 1,
                  divisions: 38,
                  label: percentage(_preferences.brightness),
                  semanticFormatterCallback: (value) =>
                      system ? '亮度跟随系统，拖动可手动调整' : '亮度 ${percentage(value)}',
                  onChanged: (value) => _preview(manual(value)),
                  onChangeEnd: (value) => _commit(manual(value)),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Semantics(
            key: const ValueKey('reader-settings-brightness-mode'),
            checked: system,
            label: '亮度跟随系统',
            onTap: followSystem,
            excludeSemantics: true,
            child: InkWell(
              onTap: followSystem,
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: ReaderSettingsTokens.touchTarget,
                child: Row(
                  children: [
                    Icon(
                      system
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: system ? palette.accent : palette.secondaryText,
                      size: 18,
                    ),
                    const SizedBox(width: 5),
                    const Text('跟随系统', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fontSize(ReaderPalette palette) {
    final name = _preferences.customFontId != null
        ? ReaderStrings.externalFonts
        : switch (_preferences.font) {
            ReaderFontPreset.system => ReaderStrings.miSans,
            ReaderFontPreset.sansSerif => ReaderStrings.sansSerif,
            ReaderFontPreset.serif => ReaderStrings.serif,
          };
    return ReaderSettingsSectionRow(
      label: ReaderStrings.fontSize,
      child: Row(
        children: [
          Expanded(
            flex: 6,
            child: ReaderSettingsFontSizeControl(
              value: _preferences.fontSize,
              min: _fontSizeMin,
              max: _fontSizeMax,
              palette: palette,
              onDecrease: () => _adjustFontSize(-1),
              onIncrease: () => _adjustFontSize(1),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 5,
            child: ReaderSettingsCapsule(
              palette: palette,
              onTap: () => _openPage(_SettingsPage.font),
              semanticLabel: '字体，$name',
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Expanded(
                    child: FittedBox(fit: BoxFit.scaleDown, child: Text(name)),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 18),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _backgrounds(ReaderPalette palette) {
    const fixed = [
      ReaderThemePreset.day,
      ReaderThemePreset.parchment,
      ReaderThemePreset.eyeCare,
    ];
    // Keep a less common choice available after returning from the full
    // palette. The last swatch always restores the reader's preferred night.
    final day = _preferences.lastNonNightTheme;
    final choices = [
      ...fixed,
      fixed.contains(day) ? ReaderThemePreset.mistBlue : day,
      _preferences.lastNightTheme,
    ];
    return ReaderSettingsSectionRow(
      label: '背景',
      child: Row(
        children: [
          for (final theme in choices) Expanded(child: _swatch(theme)),
          Expanded(
            child: MotionIconButtonSurface(
              child: IconButton(
                key: const ValueKey('reader-settings-paper'),
                tooltip: '全部配色和纹理',
                padding: EdgeInsets.zero,
                onPressed: () => _openPage(_SettingsPage.paper),
                icon: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ReaderSettingsTokens.mutedControl(palette),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.more_horiz_rounded, size: 20),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _swatch(ReaderThemePreset theme) => ReaderThemeSwatch(
    preset: theme,
    selected: theme == _preferences.theme,
    label: _themeLabel(theme),
    onTap: () => _commit(_preferences.copyWith(theme: theme)),
  );

  Widget _paging(ReaderPalette palette) => ReaderSettingsSectionRow(
    label: ReaderStrings.paging,
    child: ReaderSettingsSegmentedControl<_PagingChoice>(
      values: _PagingChoice.values,
      selected: _selectedPagingChoice,
      labelFor: _pagingLabel,
      onSelected: _updatePaging,
      palette: palette,
    ),
  );
}
