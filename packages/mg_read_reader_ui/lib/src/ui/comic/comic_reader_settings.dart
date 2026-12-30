/// 漫画设置由会话保存。主面板留出正文实时预览，翻页分区和距离在子页调整。
part of 'comic_reader_view.dart';

enum _ComicTurnMode {
  vertical(ComicReaderStrings.pageTurnVertical, '点上方后退，点下方前进'),
  horizontal(ComicReaderStrings.pageTurnHorizontal, '点左侧后退，点右侧前进'),
  single(ComicReaderStrings.singleHandMode, '点左右两侧都能前进');

  const _ComicTurnMode(this.label, this.hint);
  final String label;
  final String hint;
}

class _ComicSettingsPanel extends StatelessWidget {
  const _ComicSettingsPanel({
    required this.readPreferences,
    required this.capabilities,
    required this.update,
    required this.commit,
    required this.showTurns,
    required this.onPageChanged,
    required this.onDone,
  });

  // Two quick choices can arrive before the overlay's next frame. Start each
  // change from the current session so a distance tap cannot undo a mode tap.
  final ValueGetter<ComicReaderPreferences> readPreferences;
  ComicReaderPreferences get preferences => readPreferences();
  final ReaderPlatformCapabilities capabilities;
  final void Function(ComicReaderPreferences, {bool persist}) update;
  final VoidCallback commit;
  final bool showTurns;
  final ValueChanged<bool> onPageChanged;
  final VoidCallback onDone;

  static final _label = ReaderSettingsTokens.labelStyle.copyWith(
    color: _comicPalette.text,
    fontFamily: readerPackageFontFamily,
  );
  static final _accent = _comicPalette.accent;
  static final _selected = Color.lerp(_comicPalette.panel, _accent, .16)!;
  static final _muted = _comicPalette.secondaryText;
  static final _control = ReaderSettingsTokens.mutedControl(_comicPalette);
  static String _percent(double value) => '${(value * 100).round()}%';

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: !showTurns,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && showTurns) onPageChanged(false);
    },
    child: SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .84,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showTurns) _turnHeader(),
            Flexible(
              child: SingleChildScrollView(
                key: ValueKey(showTurns),
                padding: EdgeInsets.fromLTRB(18, showTurns ? 0 : 8, 18, 10),
                child: showTurns ? _turnSettings(context) : _main(context),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _main(BuildContext context) => Column(
    children: [
      _slider(
        context,
        key: const ValueKey('comic-reader-brightness'),
        label: ComicReaderStrings.brightness,
        value: preferences.brightness,
        min: .25,
        onChanged: (value) =>
            update(preferences.copyWith(brightness: value), persist: false),
      ),
      _slider(
        context,
        key: const ValueKey('comic-reader-content-width'),
        label: ComicReaderStrings.contentWidth,
        value: preferences.contentWidthFraction,
        min: .1,
        divisions: 90,
        onChanged: (value) => update(
          preferences.copyWith(contentWidthFraction: value),
          persist: false,
        ),
      ),
      Divider(height: 12, color: _comicPalette.divider),
      Row(
        children: [
          _action(
            key: const ValueKey('comic-settings-turns'),
            icon: Icons.touch_app_outlined,
            label: '翻页',
            onTap: () => onPageChanged(true),
          ),
          if (capabilities.keepScreenOn)
            _action(
              icon: Icons.light_mode_outlined,
              label: '常亮',
              selected: preferences.keepScreenOn,
              onTap: () => update(
                preferences.copyWith(keepScreenOn: !preferences.keepScreenOn),
              ),
            ),
          if (capabilities.immersiveMode)
            _action(
              icon: Icons.fullscreen_rounded,
              label: '沉浸',
              selected: preferences.immersiveMode,
              onTap: () => update(
                preferences.copyWith(immersiveMode: !preferences.immersiveMode),
              ),
            ),
          _done(),
        ],
      ),
    ],
  );

  Widget _slider(
    BuildContext context, {
    required Key key,
    required String label,
    required double value,
    required double min,
    required ValueChanged<double> onChanged,
    int? divisions,
  }) {
    final size = MediaQuery.textScalerOf(context).scale(14);
    final slider = Semantics(
      label: label,
      child: SliderTheme(
        data: SliderThemeData(
          trackHeight: 3,
          activeTrackColor: _accent,
          inactiveTrackColor: const Color(0xFF42484E),
          thumbColor: _accent,
          thumbShape: const RoundSliderThumbShape(
            enabledThumbRadius: 7,
            elevation: 0,
            pressedElevation: 1,
          ),
          tickMarkShape: SliderTickMarkShape.noTickMark,
        ),
        child: SizedBox(
          height: 48,
          child: MotionSlider(
            key: key,
            padding: const EdgeInsets.symmetric(horizontal: 15),
            value: value,
            min: min,
            max: 1,
            divisions: divisions,
            semanticFormatterCallback: _percent,
            onChanged: onChanged,
            onChangeEnd: (_) => commit(),
          ),
        ),
      ),
    );
    final title = ExcludeSemantics(child: Text(label, style: _label));
    final amount = ExcludeSemantics(
      child: Text(
        _percent(value),
        textAlign: TextAlign.end,
        style: _label.copyWith(
          color: _accent,
          fontWeight: ReaderSettingsTokens.medium,
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < size * 7.5 + 128) {
          return Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [title, amount],
              ),
              slider,
            ],
          );
        }
        return Row(
          children: [
            SizedBox(width: size * 4.2, child: title),
            Expanded(child: slider),
            SizedBox(width: size * 3.3, child: amount),
          ],
        );
      },
    );
  }

  Widget _action({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool? selected,
  }) {
    final color = selected == true ? _accent : _label.color;
    return Expanded(
      child: Semantics(
        toggled: selected,
        button: true,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                Icon(
                  icon,
                  size: 21,
                  color: selected == true ? _accent : _muted,
                ),
                const SizedBox(height: 3),
                Text(label, style: _label.copyWith(color: color, fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _done() => InkWell(
    key: const ValueKey('comic-settings-done'),
    borderRadius: BorderRadius.circular(14),
    onTap: onDone,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        constraints: const BoxConstraints(minWidth: 64, minHeight: 34),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _control,
          borderRadius: BorderRadius.circular(
            ReaderSettingsTokens.controlRadius,
          ),
        ),
        child: Text(
          '完成',
          style: _label.copyWith(
            color: _accent,
            fontWeight: ReaderSettingsTokens.medium,
          ),
        ),
      ),
    ),
  );

  Widget _turnHeader() => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 18, 0),
    child: Row(
      children: [
        MotionIconButtonSurface(
          child: IconButton(
            tooltip: ComicReaderStrings.back,
            onPressed: () => onPageChanged(false),
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          ),
        ),
        Expanded(
          child: Semantics(
            header: true,
            child: const Text('翻页设置', style: ReaderSettingsTokens.titleStyle),
          ),
        ),
        _done(),
      ],
    ),
  );

  _ComicTurnMode get _mode {
    if (preferences.singleHandMode) return _ComicTurnMode.single;
    return preferences.pageTurnLayout == ComicPageTurnLayout.horizontal
        ? _ComicTurnMode.horizontal
        : _ComicTurnMode.vertical;
  }

  Widget _turnSettings(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      MotionSwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        minTileHeight: 48,
        title: Text('点击与按键翻页', style: _label),
        value: preferences.pageTurnShortcuts,
        onChanged: (value) =>
            update(preferences.copyWith(pageTurnShortcuts: value)),
      ),
      if (preferences.pageTurnShortcuts) ...[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final mode in _ComicTurnMode.values)
              Expanded(child: _turnChoice(mode)),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '${_mode.hint}，中间打开菜单',
          textAlign: TextAlign.center,
          style: _label.copyWith(fontSize: 12, color: _muted),
        ),
        Divider(height: 24, color: _comicPalette.divider),
        Text('每次翻页距离', style: _label),
        const SizedBox(height: 6),
        _distances(context),
      ] else
        Text(
          '上下滑动阅读，轻点画面打开菜单',
          style: _label.copyWith(fontSize: 13, color: _muted),
        ),
    ],
  );

  Widget _turnChoice(_ComicTurnMode mode) {
    final selected = _mode == mode;
    final vertical = mode == _ComicTurnMode.vertical;
    final single = mode == _ComicTurnMode.single;
    final side =
        (100 *
                (single
                    ? _ComicReaderPageTurning._singleHandTurnZoneFraction
                    : _ComicReaderPageTurning._tapTurnZoneFraction))
            .round();
    final color = selected ? _accent : _muted;
    Widget zone(int flex, IconData icon, {bool center = false}) => Expanded(
      flex: flex,
      child: ColoredBox(
        color: center
            ? _control
            : selected
            ? _selected
            : ReaderSettingsTokens.selectedControl(_comicPalette),
        child: Icon(icon, size: center ? 16 : 14, color: color),
      ),
    );
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        key: ValueKey('comic-reader-turn-${mode.name}'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => update(
          preferences.copyWith(
            singleHandMode: single,
            pageTurnLayout: single
                ? preferences.pageTurnLayout
                : vertical
                ? ComicPageTurnLayout.vertical
                : ComicPageTurnLayout.horizontal,
          ),
        ),
        child: Column(
          children: [
            Container(
              width: 76,
              height: 82,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
              ),
              foregroundDecoration: selected
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _accent),
                    )
                  : null,
              child: ExcludeSemantics(
                child: Flex(
                  direction: vertical ? Axis.vertical : Axis.horizontal,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    zone(
                      side,
                      vertical
                          ? Icons.arrow_upward_rounded
                          : single
                          ? Icons.arrow_forward_rounded
                          : Icons.arrow_back_rounded,
                    ),
                    zone(100 - 2 * side, Icons.menu_rounded, center: true),
                    zone(
                      side,
                      vertical
                          ? Icons.arrow_downward_rounded
                          : Icons.arrow_forward_rounded,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              mode.label,
              textAlign: TextAlign.center,
              style: _label.copyWith(
                fontSize: 13,
                color: color,
                fontWeight: selected
                    ? ReaderSettingsTokens.medium
                    : ReaderSettingsTokens.regular,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _distances(BuildContext context) {
    final minimum = math.max(
      48.0,
      MediaQuery.textScalerOf(context).scale(13) * 3.4 + 8,
    );
    const fractions = ComicReaderPreferences.pageTurnFractions;
    return LayoutBuilder(
      builder: (context, box) {
        final count = (box.maxWidth / minimum).floor().clamp(
          1,
          fractions.length,
        );
        return MotionMaterial(
          color: _control,
          borderRadius: BorderRadius.circular(
            ReaderSettingsTokens.controlRadius,
          ),
          child: Wrap(
            children: [
              for (final fraction in fractions)
                SizedBox(
                  width: box.maxWidth / count,
                  child: _distance(fraction),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _distance(double fraction) {
    final selected = preferences.pageTurnFraction == fraction;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        key: ValueKey('comic-reader-page-turn-${(fraction * 100).round()}'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => update(preferences.copyWith(pageTurnFraction: fraction)),
        child: Container(
          margin: const EdgeInsets.all(4),
          padding: const EdgeInsets.symmetric(vertical: 8),
          constraints: const BoxConstraints(minHeight: 40),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? _selected : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            _percent(fraction),
            style: _label.copyWith(
              color: selected ? _accent : _muted,
              fontWeight: selected
                  ? ReaderSettingsTokens.medium
                  : ReaderSettingsTokens.regular,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }
}
