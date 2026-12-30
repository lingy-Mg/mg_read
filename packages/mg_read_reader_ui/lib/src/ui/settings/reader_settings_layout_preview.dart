/// 排版预设联动行距与段距；微调、重置只修改本页负责的间距和边距。
/// 样张与正文共用 ReaderBodyText。不读取书籍内容，不触发额外持久化。
part of 'reader_settings_sheet.dart';

enum _SpacingPreset {
  compact(1.5, 8),
  standard(1.8, 14),
  relaxed(2.1, 22);

  const _SpacingPreset(this.lineHeight, this.paragraphSpacing);

  final double lineHeight;
  final double paragraphSpacing;
}

extension _ReaderSettingsLayoutPreview on _ReaderSettingsSheetState {
  Widget _buildLayoutPreview(ReaderPalette palette) {
    final preferences = _preferences;
    final selected = _SpacingPreset.values
        .where(
          (preset) =>
              preset.lineHeight == preferences.lineHeight &&
              preset.paragraphSpacing == preferences.paragraphSpacing,
        )
        .firstOrNull;
    final style = TextStyle(
      fontFamily: preferences.font == ReaderFontPreset.system
          ? readerPackageFontFamily
          : readerFontFamily(preferences.font),
      fontFamilyFallback: readerFontFallback(preferences.font),
      fontSize: preferences.fontSize,
      height: preferences.lineHeight,
      letterSpacing: preferences.letterSpacing,
      fontWeight: FontWeight.values[preferences.fontWeight ~/ 100 - 1],
      color: palette.text,
    );
    Widget sample(String text) => ReaderBodyText(
      text: text,
      style: style,
      firstLineIndent: preferences.firstLineIndent,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: ReaderSettingsSegmentedControl<_SpacingPreset>(
                values: _SpacingPreset.values,
                selected: selected,
                labelFor: (preset) => _threeLevelLabel(preset.lineHeight),
                onSelected: (preset) => _commit(
                  _preferences.copyWith(
                    lineHeight: preset.lineHeight,
                    paragraphSpacing: preset.paragraphSpacing,
                  ),
                ),
                palette: palette,
              ),
            ),
            MotionIconButtonSurface(
              child: IconButton(
                key: const ValueKey('reader-reset-layout'),
                tooltip: '恢复默认排版',
                onPressed: _resetLayout,
                color: palette.secondaryText,
                icon: const Icon(Icons.restart_alt_rounded, size: 21),
              ),
            ),
          ],
        ),
        Container(
          key: const ValueKey('reader-layout-preview'),
          decoration: BoxDecoration(
            color: palette.background,
            borderRadius: BorderRadius.circular(
              ReaderSettingsTokens.controlRadius,
            ),
            border: Border.all(color: palette.divider),
          ),
          margin: const EdgeInsets.symmetric(vertical: 6),
          // The sample represents a short page. Scale only the page margins
          // so the selected type size and paragraph rhythm remain readable.
          padding: EdgeInsets.fromLTRB(
            preferences.horizontalPadding * .6,
            4 + preferences.topPadding * .20,
            preferences.horizontalPadding * .6,
            4 + preferences.bottomPadding * .20,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final em = MediaQuery.textScalerOf(
                context,
              ).scale(preferences.fontSize);
              final compact = constraints.maxWidth < em * 12.5;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  sample(compact ? '风起。' : '窗外起风，书页翻动。'),
                  SizedBox(height: preferences.paragraphSpacing),
                  sample(compact ? '雨歇。' : '雨声渐远。'),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildLayoutAdjustments(ReaderPalette palette) {
    final prefs = _preferences;
    String amount(double value) =>
        value == 0 ? ReaderStrings.none : value.round().toString();
    return _LayoutAdjustments(
      palette: palette,
      paragraphSummary: '${prefs.lineHeight} 倍行距',
      marginSummary: '左右 ${amount(prefs.horizontalPadding)}',
      paragraphs: [
        _typeChoice<double>(
          palette,
          ReaderStrings.lineHeight,
          const [1.5, 1.8, 2.1],
          prefs.lineHeight,
          (value) => value.toStringAsFixed(1),
          (value) => _commit(_preferences.copyWith(lineHeight: value)),
        ),
        _typeChoice<double>(
          palette,
          ReaderStrings.paragraphSpacing,
          const [0, 8, 14, 22],
          prefs.paragraphSpacing,
          amount,
          (value) => _commit(_preferences.copyWith(paragraphSpacing: value)),
        ),
        _typeChoice<int>(
          palette,
          ReaderStrings.firstLineIndent,
          const [0, 1, 2],
          prefs.firstLineIndent,
          (value) => switch (value) {
            0 => ReaderStrings.none,
            1 => ReaderStrings.oneCharacter,
            _ => ReaderStrings.twoCharacters,
          },
          (value) => _commit(_preferences.copyWith(firstLineIndent: value)),
        ),
      ],
      margins: [
        _typeChoice<double>(
          palette,
          '左右边距',
          const [0, 16, 24, 40],
          prefs.horizontalPadding,
          amount,
          (value) => _commit(_preferences.copyWith(horizontalPadding: value)),
        ),
        _typeChoice<double>(
          palette,
          ReaderStrings.topMargin,
          const [0, 8, 24, 40, 64],
          prefs.topPadding,
          amount,
          (value) => _commit(_preferences.copyWith(topPadding: value)),
        ),
        _typeChoice<double>(
          palette,
          ReaderStrings.bottomMargin,
          const [0, 8, 24, 32, 40, 64],
          prefs.bottomPadding,
          amount,
          (value) => _commit(_preferences.copyWith(bottomPadding: value)),
        ),
      ],
    );
  }

  void _resetLayout() {
    const defaults = TextReaderPreferences.defaults;
    _commit(
      _preferences.copyWith(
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

enum _LayoutGroup { paragraphs, margins }

class _LayoutAdjustments extends StatefulWidget {
  const _LayoutAdjustments({
    required this.palette,
    required this.paragraphSummary,
    required this.marginSummary,
    required this.paragraphs,
    required this.margins,
  });

  final ReaderPalette palette;
  final String paragraphSummary;
  final String marginSummary;
  final List<Widget> paragraphs;
  final List<Widget> margins;

  @override
  State<_LayoutAdjustments> createState() => _LayoutAdjustmentsState();
}

class _LayoutAdjustmentsState extends State<_LayoutAdjustments> {
  _LayoutGroup? _expanded;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _group(
        _LayoutGroup.paragraphs,
        '段落细调',
        widget.paragraphSummary,
        widget.paragraphs,
      ),
      Divider(color: widget.palette.divider, height: 1, thickness: .5),
      _group(
        _LayoutGroup.margins,
        ReaderStrings.pageMargin,
        widget.marginSummary,
        widget.margins,
      ),
    ],
  );

  Widget _group(
    _LayoutGroup group,
    String title,
    String summary,
    List<Widget> fields,
  ) {
    final expanded = _expanded == group;
    final palette = widget.palette;
    return Builder(
      builder: (context) => Column(
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            child: InkWell(
              key: ValueKey('reader-layout-${group.name}'),
              borderRadius: BorderRadius.circular(
                ReaderSettingsTokens.smallRadius,
              ),
              onTap: () {
                setState(() => _expanded = expanded ? null : group);
                if (expanded) return;
                // The new options may otherwise be entirely below the fold.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!context.mounted || _expanded != group) return;
                  unawaited(
                    Scrollable.ensureVisible(
                      context,
                      duration: ReaderSettingsTokens.effectiveDuration(context),
                      alignmentPolicy:
                          ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                    ),
                  );
                });
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: ReaderSettingsTokens.touchTarget,
                ),
                child: Row(
                  children: [
                    Text(title, style: ReaderSettingsTokens.labelStyle),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        summary,
                        textAlign: TextAlign.end,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.secondaryText,
                          fontSize: ReaderSettingsTokens.controlTextSize,
                          fontWeight: ReaderSettingsTokens.regular,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 20,
                      color: palette.secondaryText,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded) ...fields,
        ],
      ),
    );
  }
}
