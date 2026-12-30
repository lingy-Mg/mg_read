/// 字体、间距、评论与更多设置子页区块及共享控件组合。
part of 'reader_settings_sheet.dart';

extension _ReaderSettingsSubpageSections on _ReaderSettingsSheetState {
  Widget _buildFontPage(ReaderPalette palette) {
    return _subpage(
      header: ReaderSettingsSubpageHeader(
        title: ReaderStrings.typography,
        onBack: () => _openPage(_SettingsPage.main),
        palette: palette,
      ),
      // The catalog owns external font samples. The sheet's theme can
      // preview built-in fonts without invoking the font repository.
      preview: _preferences.customFontId == null
          ? _buildTypePreview(palette)
          : null,
      children: <Widget>[
        ReaderSettingsSegmentedControl<ReaderFontPreset>(
          values: ReaderFontPreset.values,
          selected: _preferences.customFontId == null
              ? _preferences.font
              : null,
          labelFor: (ReaderFontPreset value) => switch (value) {
            ReaderFontPreset.system => ReaderStrings.miSans,
            ReaderFontPreset.sansSerif => ReaderStrings.sansSerif,
            ReaderFontPreset.serif => ReaderStrings.serif,
          },
          onSelected: (ReaderFontPreset value) => _commit(
            _preferences.copyWith(font: value, clearCustomFontId: true),
          ),
          palette: palette,
        ),
        _subpageDivider(palette),
        _buildFontSizeControl(palette, showProgress: true),
        _labeledChoice<int>(
          ReaderStrings.fontWeight,
          const <int>[400, 500, 600],
          _preferences.fontWeight,
          (int value) => value == 400
              ? ReaderStrings.regular
              : value == 500
              ? ReaderStrings.medium
              : ReaderStrings.bold,
          (int value) => _commit(_preferences.copyWith(fontWeight: value)),
          palette,
        ),
        _labeledChoice<double>(
          ReaderStrings.letterSpacing,
          const <double>[0, .2, .8],
          _preferences.letterSpacing,
          (double value) => value == 0
              ? ReaderStrings.compact
              : value == .2
              ? ReaderStrings.standard
              : ReaderStrings.relaxed,
          (double value) =>
              _commit(_preferences.copyWith(letterSpacing: value)),
          palette,
        ),
        if (widget.fontRepository != null) ...<Widget>[
          _subpageDivider(palette),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _fieldLabel(ReaderStrings.externalFonts, palette),
          ),
          SizedBox(
            height: 248,
            child: ReaderFontCatalog(
              repository: widget.fontRepository!,
              palette: palette,
              selectedFontId: _preferences.customFontId,
              onSelected: _handleCustomFontSelected,
              onError: widget.onFontError,
            ),
          ),
        ],
      ],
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

  Widget _buildSpacingPage(ReaderPalette palette) {
    return _subpage(
      header: ReaderSettingsSubpageHeader(
        title: ReaderStrings.spacingSettings,
        onBack: () => _openPage(_SettingsPage.main),
        palette: palette,
      ),
      preview: _buildLayoutPreview(palette),
      children: <Widget>[
        _labeledChoice<double>(
          ReaderStrings.lineHeight,
          const <double>[1.5, 1.8, 2.1],
          _preferences.lineHeight,
          _threeLevelLabel,
          (double value) => _commit(_preferences.copyWith(lineHeight: value)),
          palette,
        ),
        _labeledChoice<double>(
          ReaderStrings.paragraphSpacing,
          const <double>[0, 8, 14, 22],
          _preferences.paragraphSpacing,
          (double value) =>
              value == 0 ? ReaderStrings.none : _threeLevelLabel(value),
          (double value) =>
              _commit(_preferences.copyWith(paragraphSpacing: value)),
          palette,
        ),
        _labeledChoice<int>(
          ReaderStrings.firstLineIndent,
          const <int>[0, 1, 2],
          _preferences.firstLineIndent,
          (int value) => value == 0
              ? ReaderStrings.none
              : value == 1
              ? ReaderStrings.oneCharacter
              : ReaderStrings.twoCharacters,
          (int value) => _commit(_preferences.copyWith(firstLineIndent: value)),
          palette,
        ),
        _subpageDivider(palette),
        _labeledChoice<double>(
          ReaderStrings.pageMargin,
          const <double>[0, 16, 24, 40],
          _preferences.horizontalPadding,
          (double value) => value == 16
              ? ReaderStrings.narrow
              : value == 24
              ? ReaderStrings.standard
              : value == 40
              ? ReaderStrings.wide
              : ReaderStrings.none,
          (double value) =>
              _commit(_preferences.copyWith(horizontalPadding: value)),
          palette,
        ),
        _labeledChoice<double>(
          ReaderStrings.topMargin,
          const <double>[0, 8, 24, 40, 64],
          _preferences.topPadding,
          (double value) =>
              value == 0 ? ReaderStrings.none : value.round().toString(),
          (double value) => _commit(_preferences.copyWith(topPadding: value)),
          palette,
        ),
        _labeledChoice<double>(
          ReaderStrings.bottomMargin,
          const <double>[0, 8, 24, 32, 40, 64],
          _preferences.bottomPadding,
          (double value) =>
              value == 0 ? ReaderStrings.none : value.round().toString(),
          (double value) =>
              _commit(_preferences.copyWith(bottomPadding: value)),
          palette,
        ),
      ],
    );
  }

  Widget _buildCommentsPage(ReaderPalette palette) {
    return _subpage(
      header: ReaderSettingsSubpageHeader(
        title: ReaderStrings.commentSettings,
        subtitle: widget.commentsAvailable
            ? ReaderStrings.readOnlyCommentsHint
            : null,
        onBack: () => _openPage(_SettingsPage.main),
        palette: palette,
      ),
      children: widget.commentsAvailable
          ? <Widget>[
              _settingsSwitch(
                title: ReaderStrings.displayBookComments,
                icon: Icons.menu_book_rounded,
                value: _preferences.showBookComments,
                onChanged: (bool value) =>
                    _commit(_preferences.copyWith(showBookComments: value)),
              ),
              _settingsSwitch(
                title: ReaderStrings.displayChapterComments,
                icon: Icons.format_list_bulleted_rounded,
                value: _preferences.showChapterComments,
                onChanged: (bool value) =>
                    _commit(_preferences.copyWith(showChapterComments: value)),
              ),
              _settingsSwitch(
                title: ReaderStrings.displayParagraphComments,
                icon: Icons.chat_bubble_outline_rounded,
                value: _preferences.showParagraphComments,
                onChanged: (bool value) => _commit(
                  _preferences.copyWith(showParagraphComments: value),
                ),
              ),
            ]
          : <Widget>[
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  ReaderStrings.commentsUnavailable,
                  style: TextStyle(color: palette.secondaryText),
                ),
              ),
            ],
    );
  }

  Widget _buildMorePage(ReaderPalette palette) {
    return _subpage(
      header: ReaderSettingsSubpageHeader(
        title: ReaderStrings.moreSettings,
        onBack: () => _openPage(_SettingsPage.main),
        palette: palette,
      ),
      children: <Widget>[
        _settingsSwitch(
          title: ReaderStrings.autoReading,
          icon: Icons.play_circle_outline_rounded,
          value: _autoReading,
          onChanged: (bool value) {
            _updateState(() => _autoReading = value);
            widget.onAutoReadingChanged(value);
          },
        ),
        _labeledChoice<ReaderAutoReadingPace>(
          ReaderStrings.autoReadingSpeed,
          ReaderAutoReadingPace.values,
          _autoReadingPace,
          (ReaderAutoReadingPace value) => switch (value) {
            ReaderAutoReadingPace.slow => ReaderStrings.slow,
            ReaderAutoReadingPace.normal => ReaderStrings.standard,
            ReaderAutoReadingPace.fast => ReaderStrings.fast,
          },
          (ReaderAutoReadingPace value) {
            _updateState(() => _autoReadingPace = value);
            widget.onAutoReadingPaceChanged(value);
          },
          palette,
        ),
        _subpageDivider(palette),
        _settingsSwitch(
          title: ReaderStrings.singleHandMode,
          icon: Icons.touch_app_outlined,
          value: _preferences.singleHandMode,
          onChanged: (bool value) =>
              _commit(_preferences.copyWith(singleHandMode: value)),
        ),
        _settingsSwitch(
          title: ReaderStrings.pageTurnShortcuts,
          icon: Icons.keyboard_outlined,
          value: _preferences.pageTurnShortcuts,
          onChanged: (bool value) =>
              _commit(_preferences.copyWith(pageTurnShortcuts: value)),
        ),
        if (widget.platformCapabilities.keepScreenOn)
          _settingsSwitch(
            title: ReaderStrings.keepScreenOn,
            icon: Icons.light_mode_outlined,
            value: _preferences.keepScreenOn,
            onChanged: (bool value) =>
                _commit(_preferences.copyWith(keepScreenOn: value)),
          ),
        if (widget.platformCapabilities.immersiveMode)
          _settingsSwitch(
            title: ReaderStrings.immersiveReading,
            icon: Icons.fullscreen_rounded,
            value: _preferences.immersiveMode,
            onChanged: (bool value) =>
                _commit(_preferences.copyWith(immersiveMode: value)),
          ),
        _subpageDivider(palette),
        _settingsSwitch(
          title: ReaderStrings.layoutDebugMode,
          icon: Icons.grid_view_rounded,
          value: _layoutDebugMode,
          onChanged: (bool value) {
            _updateState(() => _layoutDebugMode = value);
            widget.onLayoutDebugModeChanged(value);
          },
        ),
      ],
    );
  }

  Widget _subpage({
    required ReaderSettingsSubpageHeader header,
    Widget? preview,
    required List<Widget> children,
  }) {
    // Keep Back available even when the sample or font catalog needs scrolling.
    const inset = ReaderSettingsTokens.contentHorizontalPadding;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: ReaderSettingsTokens.maxContentWidth + 2 * inset,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(inset - 10, 6, inset - 8, 0),
              child: header,
            ),
            Divider(height: 4, thickness: 1, color: header.palette.divider),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final fields = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  );
                  final wide =
                      constraints.maxWidth >= 500 &&
                      constraints.maxHeight < 310;
                  return MotionScrollbar(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(inset, 0, inset, 16),
                      child: preview == null
                          ? fields
                          : wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(flex: 4, child: preview),
                                const SizedBox(width: 18),
                                Expanded(flex: 6, child: fields),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [preview, fields],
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

  Widget _subpageDivider(ReaderPalette palette) =>
      Divider(height: 16, thickness: 1, color: palette.divider);

  Widget _fieldLabel(String title, ReaderPalette palette) => Text(
    title,
    style: TextStyle(
      color: palette.text,
      fontSize: ReaderSettingsTokens.subpageLabelFontSize,
      fontWeight: FontWeight.w500,
    ),
  );

  Widget _subpageField({
    required String title,
    required ReaderPalette palette,
    required double minControlWidth,
    required Widget control,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final label = _fieldLabel(title, palette);
      final em = MediaQuery.textScalerOf(
        context,
      ).scale(ReaderSettingsTokens.subpageLabelFontSize);
      final labelWidth = (title.length < 4 ? 4 : title.length) * em + 14;
      // Keep the entire control reachable when the label and choices cannot
      // share a line (notably the six bottom-margin presets on smaller phones).
      if (constraints.maxWidth < labelWidth + minControlWidth) {
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [label, const SizedBox(height: 2), control],
          ),
        );
      }
      return Row(
        children: [
          SizedBox(width: labelWidth, child: label),
          Expanded(child: control),
        ],
      );
    },
  );

  Widget _labeledChoice<T>(
    String title,
    List<T> values,
    T selected,
    String Function(T) labelFor,
    ValueChanged<T> onSelected,
    ReaderPalette palette,
  ) => _subpageField(
    title: title,
    palette: palette,
    // Use the same alignment for the top and bottom margin presets.
    minControlWidth: values.length >= 5
        ? 258
        : values.length * ReaderSettingsTokens.touchTarget + 6,
    control: ReaderSettingsSegmentedControl<T>(
      values: values,
      selected: selected,
      labelFor: labelFor,
      onSelected: onSelected,
      palette: palette,
    ),
  );

  Widget _buildFontSizeControl(
    ReaderPalette palette, {
    required bool showProgress,
    bool showLabel = true,
  }) {
    final control = ReaderSettingsFontSizeControl(
      value: _preferences.fontSize,
      min: _fontSizeMin,
      max: _fontSizeMax,
      palette: palette,
      showProgress: showProgress,
      onDecrease: () => _adjustFontSize(-1),
      onIncrease: () => _adjustFontSize(1),
      onProgressChanged: showProgress
          ? (double value) => _preview(_preferences.copyWith(fontSize: value))
          : null,
      onProgressChangeEnd: showProgress
          ? (double value) => _commit(_preferences.copyWith(fontSize: value))
          : null,
    );
    if (!showLabel) return control;
    return _subpageField(
      title: ReaderStrings.fontSize,
      palette: palette,
      minControlWidth: 194,
      control: SliderTheme(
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
        child: control,
      ),
    );
  }

  Widget _settingsSwitch({
    required String title,
    required IconData icon,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final palette = _palette;
    return MotionMaterial(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(ReaderSettingsTokens.smallRadius),
      clipBehavior: Clip.antiAlias,
      child: MotionSwitchListTile(
        dense: false,
        minTileHeight: ReaderSettingsTokens.touchTarget,
        visualDensity: VisualDensity.standard,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        contentPadding: EdgeInsets.zero,
        title: Row(
          children: [
            Icon(
              icon,
              size: 19,
              color: value ? palette.accent : palette.secondaryText,
            ),
            const SizedBox(width: 10),
            Expanded(child: _fieldLabel(title, palette)),
          ],
        ),
        value: value,
        onChanged: onChanged,
        activeThumbColor: palette.panel,
        activeTrackColor: palette.accent,
        inactiveThumbColor: Color.lerp(palette.panel, palette.text, .65),
        inactiveTrackColor: ReaderSettingsTokens.mutedControl(palette),
        trackOutlineColor: WidgetStatePropertyAll<Color?>(palette.divider),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ReaderSettingsTokens.smallRadius),
        ),
      ),
    );
  }
}
