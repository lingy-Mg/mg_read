/// One compact layer for adjustments to the page currently being read.
/// Sliders never require a preliminary mode change or a second save action.
part of 'reader_settings_sheet.dart';

extension _ReaderSettingsMainSections on _ReaderSettingsSheetState {
  Widget _buildMainPage(ReaderPalette palette) => LayoutBuilder(
    builder: (context, constraints) {
      final horizontal =
          constraints.maxWidth >= 544 && constraints.maxHeight < 480;
      // On short screens the full paper picker stays reachable from the
      // color row without pushing the frequent controls below the fold.
      final previewPaper = !horizontal && constraints.maxHeight >= 460;
      final gap = previewPaper ? 6.0 : 2.0;
      final first = [_brightness(palette), _fontSize(palette)];
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _header(palette),
          Divider(height: 1, color: palette.divider),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (horizontal)
                    Row(
                      spacing: 20,
                      children: [
                        Expanded(child: Column(children: first)),
                        Expanded(
                          child: Column(
                            children: [_paging(palette), _backgrounds(palette)],
                          ),
                        ),
                      ],
                    )
                  else ...[
                    Column(
                      spacing: gap,
                      children: [...first, _paging(palette)],
                    ),
                    Divider(
                      height: previewPaper ? 16 : 8,
                      color: palette.divider,
                    ),
                    _backgrounds(palette),
                    if (previewPaper) ...[
                      SizedBox(height: gap),
                      _textureRow(palette, ReaderBackgroundPreset.values),
                    ],
                  ],
                  SizedBox(height: gap),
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
                        Icons.more_horiz_rounded,
                        ReaderStrings.moreSettings,
                        _SettingsPage.more,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _header(ReaderPalette palette) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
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
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: ReaderSettingsTokens.accentText(palette),
            backgroundColor: palette.accent.withValues(alpha: .12),
            minimumSize: const Size(0, 34),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          icon: const Icon(Icons.play_arrow_rounded, size: 19),
          label: const Text(
            ReaderStrings.autoReading,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          onPressed: () => _finish(autoRead: true),
        ),
        const SizedBox(width: 4),
        MotionIconButtonSurface(
          child: IconButton(
            key: const ValueKey('reader-settings-done'),
            tooltip: '关闭设置，返回正文',
            onPressed: _finish,
            icon: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ReaderSettingsTokens.mutedControl(palette),
              ),
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: Icon(Icons.close_rounded, size: 20),
              ),
            ),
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
    child: ReaderSettingsCapsule(
      palette: palette,
      onTap: () => _openPage(page),
      semanticLabel: label,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          spacing: 8,
          children: [
            Icon(icon, size: 19, color: palette.secondaryText),
            Text(label, style: const TextStyle(fontSize: 14)),
          ],
        ),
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
    final active = system ? palette.secondaryText : palette.accent;
    return ReaderSettingsSectionRow(
      icon: Icons.light_mode_outlined,
      label: ReaderStrings.brightness,
      value: system ? null : percentage(value),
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
                  icon: DecoratedBox(
                    decoration: BoxDecoration(
                      color: system
                          ? palette.accent.withValues(alpha: .12)
                          : ReaderSettingsTokens.mutedControl(palette),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Icon(
                        system
                            ? Icons.brightness_auto_rounded
                            : Icons.brightness_auto_outlined,
                        size: 22,
                        color: system
                            ? ReaderSettingsTokens.accentText(palette)
                            : palette.secondaryText,
                      ),
                    ),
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
    child: ReaderSettingsSegmentedControl<_PagingChoice>(
      values: _PagingChoice.values,
      selected: _selectedPagingChoice,
      labelFor: _pagingLabel,
      onSelected: _updatePaging,
      palette: palette,
    ),
  );
}
