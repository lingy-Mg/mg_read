/// One compact layer for adjustments to the page currently being read.
/// Sliders never require a preliminary mode change or a second save action.
part of 'reader_settings_sheet.dart';

extension _ReaderSettingsMainSections on _ReaderSettingsSheetState {
  Widget _buildMainPage(ReaderPalette palette) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _header(palette),
      Flexible(
        child: MotionScrollbar(
          controller: _mainScroll,
          thumbVisibility: true,
          thickness: 2,
          child: SingleChildScrollView(
            controller: _mainScroll,
            // Preserve the user's place when returning from a subpage. The
            // same order and paper previews apply at every window size.
            key: const PageStorageKey<String>('reader-settings-main'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Column(
              children: [
                Column(
                  spacing: 6,
                  children: [
                    _brightness(palette),
                    _fontSize(palette),
                    _paging(palette),
                  ],
                ),
                Divider(height: 20, thickness: .5, color: palette.divider),
                _backgrounds(palette),
                const SizedBox(height: 8),
                _textureRow(palette, ReaderBackgroundPreset.values),
                const SizedBox(height: 14),
                Row(
                  spacing: 10,
                  children: [
                    _entry(
                      palette,
                      Icons.format_line_spacing_rounded,
                      '排版',
                      _SettingsPage.spacing,
                    ),
                    _entry(
                      palette,
                      Icons.tune_rounded,
                      ReaderStrings.moreSettings,
                      _SettingsPage.more,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );

  Widget _header(ReaderPalette palette) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 6, 6, 2),
    child: Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              header: true,
              child: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  ReaderStrings.readerSettings,
                  style: ReaderSettingsTokens.titleStyle,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        if (MediaQuery.textScalerOf(context).scale(17) * 8 + 120 >
            MediaQuery.sizeOf(context).width)
          MotionIconButtonSurface(
            child: IconButton(
              tooltip: ReaderStrings.autoReading,
              color: ReaderSettingsTokens.accentText(palette),
              onPressed: () => _finish(autoRead: true),
              icon: const Icon(Icons.play_circle_outline_rounded),
            ),
          )
        else
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: ReaderSettingsTokens.accentText(palette),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
            label: const Text(
              ReaderStrings.autoReading,
              style: TextStyle(
                fontSize: 13,
                fontWeight: ReaderSettingsTokens.regular,
              ),
            ),
            onPressed: () => _finish(autoRead: true),
          ),
        MotionIconButtonSurface(
          child: IconButton(
            key: const ValueKey('reader-settings-done'),
            tooltip: '关闭设置，返回正文',
            onPressed: _finish,
            color: palette.secondaryText,
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ),
      ],
    ),
  );

  Widget _entry(
    ReaderPalette palette,
    IconData icon,
    String label,
    _SettingsPage page,
  ) => Expanded(
    child: TextButton.icon(
      onPressed: () => _openPage(page),
      icon: Icon(
        icon,
        size: 19,
        color: ReaderSettingsTokens.accentText(palette),
      ),
      label: Text(label, style: ReaderSettingsTokens.labelStyle),
      style: TextButton.styleFrom(
        foregroundColor: palette.text,
        backgroundColor: ReaderSettingsTokens.mutedControl(palette),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            ReaderSettingsTokens.controlRadius,
          ),
        ),
        minimumSize: const Size(0, ReaderSettingsTokens.touchTarget),
      ),
    ),
  );

  Widget _brightness(ReaderPalette palette) {
    final system = _preferences.brightnessMode == ReaderBrightnessMode.system;
    final value = system
        ? (_systemBrightness ?? _preferences.brightness).clamp(.05, 1.0)
        : _preferences.brightness;
    String percentage(double value) => '${(value * 100).round()}%';
    TextReaderPreferences manual(double value) => _preferences.copyWith(
      brightnessMode: ReaderBrightnessMode.manual,
      brightness: value,
    );
    final active = system
        ? Color.lerp(palette.panel, palette.secondaryText, .8)!
        : palette.accent;
    return ReaderSettingsSectionRow(
      icon: Icons.light_mode_outlined,
      label: ReaderStrings.brightness,
      value: system ? null : percentage(value),
      child: Row(
        children: [
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: system ? palette.divider : active,
                inactiveTrackColor: palette.divider,
                thumbColor: active,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 7,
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
                  value: value,
                  min: .05,
                  max: 1,
                  divisions: 38,
                  label: percentage(value),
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
            button: true,
            selected: system,
            label: '跟随系统亮度',
            hint: system ? '拖动亮度条可手动调节' : '恢复系统亮度',
            onTap: system ? null : _followSystemBrightness,
            excludeSemantics: true,
            child: Tooltip(
              message: system ? '已跟随系统，拖动可手动调节' : '恢复系统亮度',
              triggerMode: system
                  ? TooltipTriggerMode.tap
                  : TooltipTriggerMode.longPress,
              child: MotionIconButtonSurface(
                child: IconButton(
                  onPressed: system ? null : _followSystemBrightness,
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    system
                        ? Icons.brightness_auto_rounded
                        : Icons.brightness_auto_outlined,
                    size: 21,
                    color: system
                        ? ReaderSettingsTokens.accentText(palette)
                        : palette.secondaryText,
                  ),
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
      icon: Icons.text_fields_rounded,
      label: ReaderStrings.fontSize,
      child: Row(
        children: [
          Expanded(
            flex: 9,
            child: ReaderSettingsFontSizeControl(
              value: _preferences.fontSize,
              min: _fontSizeMin,
              max: _fontSizeMax,
              palette: palette,
              onDecrease: () => _adjustFontSize(-1),
              onIncrease: () => _adjustFontSize(1),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 7,
            child: ReaderSettingsCapsule(
              palette: palette,
              onTap: () => _openPage(_SettingsPage.font),
              semanticLabel: '字体，$name',
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(name, style: const TextStyle(fontSize: 14)),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: palette.secondaryText,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _backgrounds(ReaderPalette palette) => LayoutBuilder(
    builder: (context, constraints) {
      // Keep the preferred day/night pair reachable even when there isn't
      // room for five full-size color targets plus the paper picker.
      final wide = constraints.maxWidth >= 6 * ReaderSettingsTokens.touchTarget;
      final fixed = [
        ReaderThemePreset.day,
        ReaderThemePreset.parchment,
        if (wide) ReaderThemePreset.eyeCare,
      ];
      final day = _preferences.lastNonNightTheme;
      final fallback = wide
          ? ReaderThemePreset.mistBlue
          : ReaderThemePreset.eyeCare;
      return Row(
        children: [
          for (final theme in fixed) Expanded(child: _swatch(theme)),
          Expanded(child: _swatch(fixed.contains(day) ? fallback : day)),
          Expanded(child: _swatch(_preferences.lastNightTheme)),
          Expanded(
            child: MotionIconButtonSurface(
              child: IconButton(
                key: const ValueKey('reader-settings-paper'),
                tooltip: '全部配色和纹理',
                padding: EdgeInsets.zero,
                onPressed: () => _openPage(_SettingsPage.paper),
                icon: Icon(
                  Icons.chevron_right_rounded,
                  color: palette.secondaryText,
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _swatch(ReaderThemePreset theme) => ReaderThemeSwatch(
    preset: theme,
    selected: theme == _preferences.theme,
    label: _themeLabel(theme),
    onTap: () => _commit(_preferences.copyWith(theme: theme)),
  );

  Widget _paging(ReaderPalette palette) => ReaderSettingsSectionRow(
    icon: Icons.auto_stories_outlined,
    label: ReaderStrings.paging,
    child: LayoutBuilder(
      builder: (context, constraints) =>
          ReaderSettingsSegmentedControl<_PagingChoice>(
            values: _PagingChoice.values,
            // Distribute the available space per glyph instead of shrinking only
            // the three-character mode when enlarged labels no longer fit.
            proportionalLabels:
                (MediaQuery.textScalerOf(
                              context,
                            ).scale(ReaderSettingsTokens.controlTextSize) *
                            ReaderStrings.noAnimation.length +
                        6) *
                    _PagingChoice.values.length >
                constraints.maxWidth,
            selected: _selectedPagingChoice,
            labelFor: _pagingLabel,
            onSelected: _updatePaging,
            palette: palette,
          ),
    ),
  );
}
