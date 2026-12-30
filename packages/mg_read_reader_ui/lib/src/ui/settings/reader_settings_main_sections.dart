/// 设置主页。常用调整与纸张预览共用当前偏好，页面切换不重建阅读会话。
part of 'reader_settings_sheet.dart';

extension _ReaderSettingsMainSections on _ReaderSettingsSheetState {
  Widget _buildMainPage(ReaderPalette palette, {required bool compact}) {
    const inset = ReaderSettingsTokens.contentHorizontalPadding;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: ReaderSettingsTokens.maxContentWidth + 2 * inset,
        ),
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                inset,
                compact ? 0 : 6,
                inset - 8,
                0,
              ),
              child: _buildSettingsHeader(palette),
            ),
            Divider(
              height: compact ? 1 : 4,
              thickness: 1,
              color: palette.divider,
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final controls = [
                    _buildBrightnessRow(palette),
                    _buildFontSizeRow(palette),
                    _buildPagingRow(palette),
                  ];
                  final paper = [
                    _buildThemeRow(palette),
                    _buildBackgroundRow(palette),
                  ];
                  return MotionScrollbar(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: inset),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            if (compact)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: Column(children: controls)),
                                  const SizedBox(width: 20),
                                  Expanded(child: Column(children: paper)),
                                ],
                              )
                            else ...[
                              ...controls,
                              Divider(height: 10, color: palette.divider),
                              ...paper,
                            ],
                            _buildShortcuts(palette),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSettingsHeader(ReaderPalette palette) {
    final accent = ReaderSettingsTokens.accentText(palette);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: const FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: Text(
                ReaderStrings.readerSettings,
                style: TextStyle(
                  fontSize: ReaderSettingsTokens.subpageTitleFontSize,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: accent,
            backgroundColor: palette.accent.withValues(alpha: .12),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            minimumSize: const Size(0, 34),
          ),
          onPressed: _toggleAutoReading,
          icon: Icon(
            _autoReading ? Icons.pause_rounded : Icons.play_arrow_rounded,
            size: 18,
          ),
          label: Text(
            _autoReading
                ? ReaderStrings.stopAutoReading
                : ReaderStrings.startAutoReading,
            style: const TextStyle(
              fontSize: ReaderSettingsTokens.controlTextSize,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 4),
        ReaderSettingsCloseButton(palette: palette),
      ],
    );
  }

  Widget _buildBrightnessRow(ReaderPalette palette) {
    final manual = _preferences.brightnessMode == ReaderBrightnessMode.manual;
    String percentage(double value) => '${(value * 100).round()}%';
    return ReaderSettingsSectionRow(
      label: ReaderStrings.brightness,
      value: manual ? percentage(_preferences.brightness) : null,
      child: Row(
        children: [
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 4,
                activeTrackColor: palette.accent,
                inactiveTrackColor: palette.divider,
                disabledActiveTrackColor: palette.divider,
                disabledInactiveTrackColor: palette.divider,
                disabledThumbColor: palette.secondaryText.withValues(
                  alpha: .55,
                ),
                thumbColor: palette.accent,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 8,
                  elevation: 0,
                ),
                tickMarkShape: SliderTickMarkShape.noTickMark,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
              ),
              child: MotionSlider(
                key: const ValueKey<String>(
                  'reader-settings-brightness-slider',
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                value: _preferences.brightness,
                min: .05,
                max: 1,
                divisions: 38,
                label: manual
                    ? percentage(_preferences.brightness)
                    : ReaderStrings.systemBrightness,
                semanticFormatterCallback: (value) => manual
                    ? '${ReaderStrings.brightness} ${percentage(value)}'
                    : ReaderStrings.systemBrightness,
                onChanged: manual
                    ? (value) =>
                          _preview(_preferences.copyWith(brightness: value))
                    : null,
                onChangeEnd: manual
                    ? (value) =>
                          _commit(_preferences.copyWith(brightness: value))
                    : null,
              ),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: ReaderSettingsTokens.brightnessModeControlWidth,
            child: ReaderSettingsSegmentedControl<ReaderBrightnessMode>(
              key: const ValueKey<String>('reader-settings-brightness-mode'),
              values: const [
                ReaderBrightnessMode.manual,
                ReaderBrightnessMode.system,
              ],
              selected: _preferences.brightnessMode,
              labelFor: (mode) => switch (mode) {
                ReaderBrightnessMode.manual => ReaderStrings.manualBrightness,
                ReaderBrightnessMode.system => ReaderStrings.systemBrightness,
              },
              onSelected: (mode) =>
                  _commit(_preferences.copyWith(brightnessMode: mode)),
              palette: palette,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFontSizeRow(ReaderPalette palette) {
    final String fontLabel = _preferences.customFontId != null
        ? ReaderStrings.externalFonts
        : switch (_preferences.font) {
            ReaderFontPreset.system => ReaderStrings.miSans,
            ReaderFontPreset.sansSerif => ReaderStrings.sansSerif,
            ReaderFontPreset.serif => ReaderStrings.serif,
          };
    final Widget sizeControl = _buildFontSizeControl(
      palette,
      showProgress: false,
      showLabel: false,
    );
    final Widget fontControl = ReaderSettingsCapsule(
      palette: palette,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      onTap: () => _openPage(_SettingsPage.font),
      semanticLabel: ReaderStrings.selectFont,
      child: Row(
        children: <Widget>[
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(fontLabel, maxLines: 1),
            ),
          ),
          const Icon(Icons.chevron_right_rounded, size: 18),
        ],
      ),
    );
    return ReaderSettingsSectionRow(
      label: ReaderStrings.fontSize,
      child: Row(
        children: <Widget>[
          Expanded(child: sizeControl),
          const SizedBox(width: 8),
          Expanded(child: fontControl),
        ],
      ),
    );
  }

  Widget _buildThemeRow(ReaderPalette palette) {
    return Column(
      children: [
        Row(
          children: [
            const Text(
              ReaderStrings.color,
              style: ReaderSettingsTokens.labelStyle,
            ),
            const SizedBox(width: 10),
            Text(
              _themeLabel(_preferences.theme),
              style: TextStyle(
                color: palette.secondaryText,
                fontSize: ReaderSettingsTokens.controlTextSize,
              ),
            ),
          ],
        ),
        SizedBox(
          height: ReaderSettingsTokens.touchTarget,
          child: ReaderSettingsHorizontalList(
            selectedIndex: _themeOrder.indexOf(_preferences.theme),
            paged: true,
            itemCount: _themeOrder.length,
            itemBuilder: (context, index) {
              final preset = _themeOrder[index];
              return ReaderThemeSwatch(
                preset: preset,
                selected: preset == _preferences.theme,
                label: _themeLabel(preset),
                onTap: () => _commit(_preferences.copyWith(theme: preset)),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildBackgroundRow(ReaderPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          ReaderStrings.background,
          style: ReaderSettingsTokens.labelStyle,
        ),
        Row(
          spacing: 4,
          children: [
            for (final preset in ReaderBackgroundPreset.values)
              Expanded(
                child: ReaderBackgroundChoice(
                  preset: preset,
                  palette: palette,
                  selected: preset == _preferences.background,
                  label: _backgroundLabel(preset),
                  onTap: () =>
                      _commit(_preferences.copyWith(background: preset)),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildPagingRow(ReaderPalette palette) {
    return ReaderSettingsSectionRow(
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

  Widget _buildShortcuts(ReaderPalette palette) {
    Widget shortcut(String label, IconData icon, _SettingsPage page) {
      return Expanded(
        child: ReaderSettingsCapsule(
          palette: palette,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          onTap: () => _openPage(page),
          semanticLabel: label,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              children: [
                Icon(icon, size: 18, color: palette.secondaryText),
                const SizedBox(width: 6),
                Text(label),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      spacing: 8,
      children: [
        shortcut(
          ReaderStrings.spacingSettings,
          Icons.format_line_spacing_rounded,
          _SettingsPage.spacing,
        ),
        if (widget.commentsAvailable)
          shortcut(
            ReaderStrings.commentSettings,
            Icons.chat_bubble_outline_rounded,
            _SettingsPage.comments,
          ),
        shortcut(
          ReaderStrings.moreSettings,
          Icons.more_horiz_rounded,
          _SettingsPage.more,
        ),
      ],
    );
  }
}
