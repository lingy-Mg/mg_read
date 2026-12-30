/// Less frequent choices live behind one of the quick-panel actions.
part of 'reader_settings_sheet.dart';

extension _ReaderSettingsSubpageSections on _ReaderSettingsSheetState {
  Widget _detailList(List<Widget> children) => MotionScrollbar(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    ),
  );

  Widget _buildPaperPage(ReaderPalette palette) {
    Widget label(String name, [String? value]) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Text(name, style: ReaderSettingsTokens.labelStyle),
          if (value != null) ...[
            const SizedBox(width: 10),
            Text(
              value,
              style: TextStyle(
                color: palette.secondaryText,
                fontSize: 13,
                fontWeight: ReaderSettingsTokens.regular,
              ),
            ),
          ],
        ],
      ),
    );
    return _detailList([
      label(ReaderStrings.color, _themeLabel(_preferences.theme)),
      for (final dark in [false, true])
        Row(
          children: [
            for (final theme in _themeOrder)
              if (_isNightTheme(theme) == dark) Expanded(child: _swatch(theme)),
          ],
        ),
      Divider(height: 14, thickness: .5, color: palette.divider),
      label(ReaderStrings.background),
      for (
        var start = 0;
        start < ReaderBackgroundPreset.values.length;
        start += 3
      )
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _textureRow(
            palette,
            ReaderBackgroundPreset.values.skip(start).take(3),
          ),
        ),
    ]);
  }

  Widget _textureRow(
    ReaderPalette palette,
    Iterable<ReaderBackgroundPreset> presets,
  ) => Row(
    spacing: 8,
    children: [
      for (final preset in presets)
        Expanded(
          child: ReaderBackgroundChoice(
            preset: preset,
            palette: palette,
            selected: preset == _preferences.background,
            label: _backgroundLabel(preset),
            onTap: () => _commit(_preferences.copyWith(background: preset)),
          ),
        ),
    ],
  );

  Widget _buildCommentsPage(ReaderPalette palette) => _detailList([
    _settingsSwitch(
      title: ReaderStrings.displayBookComments,
      icon: Icons.menu_book_rounded,
      value: _preferences.showBookComments,
      onChanged: (value) =>
          _commit(_preferences.copyWith(showBookComments: value)),
    ),
    _settingsSwitch(
      title: ReaderStrings.displayChapterComments,
      icon: Icons.format_list_bulleted_rounded,
      value: _preferences.showChapterComments,
      onChanged: (value) =>
          _commit(_preferences.copyWith(showChapterComments: value)),
    ),
    _settingsSwitch(
      title: ReaderStrings.displayParagraphComments,
      icon: Icons.chat_bubble_outline_rounded,
      value: _preferences.showParagraphComments,
      onChanged: (value) =>
          _commit(_preferences.copyWith(showParagraphComments: value)),
    ),
  ]);

  Widget _buildMorePage(ReaderPalette palette) {
    return _detailList([
      _settingsSwitch(
        title: ReaderStrings.singleHandMode,
        icon: Icons.touch_app_outlined,
        value: _preferences.singleHandMode,
        onChanged: (value) =>
            _commit(_preferences.copyWith(singleHandMode: value)),
      ),
      _settingsSwitch(
        title: ReaderStrings.pageTurnShortcuts,
        icon: Icons.keyboard_outlined,
        value: _preferences.pageTurnShortcuts,
        onChanged: (value) =>
            _commit(_preferences.copyWith(pageTurnShortcuts: value)),
      ),
      if (widget.platformCapabilities.keepScreenOn)
        _settingsSwitch(
          title: ReaderStrings.keepScreenOn,
          icon: Icons.light_mode_outlined,
          value: _preferences.keepScreenOn,
          onChanged: (value) =>
              _commit(_preferences.copyWith(keepScreenOn: value)),
        ),
      if (widget.platformCapabilities.immersiveMode)
        _settingsSwitch(
          title: ReaderStrings.immersiveReading,
          icon: Icons.fullscreen_rounded,
          value: _preferences.immersiveMode,
          onChanged: (value) =>
              _commit(_preferences.copyWith(immersiveMode: value)),
        ),
      Divider(height: 12, thickness: .5, color: palette.divider),
      LayoutBuilder(
        builder: (context, constraints) {
          final label = _fieldLabel(ReaderStrings.autoReadingSpeed, palette);
          final control = ReaderSettingsSegmentedControl<ReaderAutoReadingPace>(
            selected: _autoReadingPace,
            values: ReaderAutoReadingPace.values,
            labelFor: (pace) => switch (pace) {
              ReaderAutoReadingPace.slow => ReaderStrings.slow,
              ReaderAutoReadingPace.normal => ReaderStrings.standard,
              ReaderAutoReadingPace.fast => ReaderStrings.fast,
            },
            onSelected: _setPace,
            palette: palette,
          );
          final scaler = MediaQuery.textScalerOf(context);
          // Keep the longest pace option at the same size as its neighbors.
          final labelWidth =
              scaler.scale(14) * ReaderStrings.autoReadingSpeed.length;
          final choiceWidth =
              scaler.scale(ReaderSettingsTokens.controlTextSize) * 2 + 10;
          if (constraints.maxWidth <
              labelWidth +
                  12 +
                  choiceWidth * ReaderAutoReadingPace.values.length) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [label, control],
            );
          }
          return Row(
            children: [
              label,
              const SizedBox(width: 12),
              Expanded(child: control),
            ],
          );
        },
      ),
      if (widget.commentsAvailable)
        _link(
          ReaderStrings.commentSettings,
          Icons.chat_bubble_outline_rounded,
          () => _openPage(_SettingsPage.comments),
        ),
      Builder(
        builder: (group) => Column(
          children: [
            _link(
              '高级选项',
              Icons.settings_outlined,
              () => _toggleAdvanced(group),
              expanded: _advanced,
            ),
            if (_advanced)
              _settingsSwitch(
                title: ReaderStrings.layoutDebugMode,
                icon: Icons.grid_view_rounded,
                value: _layoutDebugMode,
                onChanged: _setDebugMode,
              ),
          ],
        ),
      ),
    ]);
  }

  Widget _link(
    String title,
    IconData icon,
    VoidCallback onTap, {
    bool? expanded,
  }) => Semantics(
    button: true,
    expanded: expanded,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: ReaderSettingsTokens.touchTarget,
        ),
        child: Row(
          children: [
            Icon(icon, size: 19, color: _palette.secondaryText),
            const SizedBox(width: 10),
            Expanded(child: _fieldLabel(title, _palette)),
            Icon(
              expanded == null
                  ? Icons.chevron_right_rounded
                  : expanded
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              color: _palette.secondaryText,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _fieldLabel(String title, ReaderPalette palette) => Text(
    title,
    style: TextStyle(
      color: palette.text,
      fontSize: 14,
      fontWeight: ReaderSettingsTokens.regular,
    ),
  );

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
