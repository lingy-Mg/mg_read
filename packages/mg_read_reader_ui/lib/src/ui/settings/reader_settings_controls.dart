import 'package:flutter/material.dart';

import '../../api/models.dart';
import '../reader_control_ink.dart';
import '../reader_theme.dart';
import 'reader_settings_tokens.dart';

class ReaderSettingsSectionRow extends StatelessWidget {
  const ReaderSettingsSectionRow({
    super.key,
    required this.label,
    required this.child,
    this.value,
  });

  final String label;
  final Widget child;
  final String? value;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: ReaderSettingsTokens.rowMinHeight,
      ),
      child: Row(
        children: [
          SizedBox(
            width: ReaderSettingsTokens.labelWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: ReaderSettingsTokens.labelStyle),
                if (value != null)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      value!,
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class ReaderSettingsCapsule extends StatelessWidget {
  const ReaderSettingsCapsule({
    super.key,
    required this.child,
    required this.palette,
    this.onTap,
    this.selected = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 12),
    this.semanticLabel,
  });

  final Widget child;
  final ReaderPalette palette;
  final VoidCallback? onTap;
  final bool selected;
  final EdgeInsetsGeometry padding;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(
        Radius.circular(ReaderSettingsTokens.controlRadius),
      ),
    );
    final Widget result = SizedBox(
      height: ReaderSettingsTokens.touchTarget,
      child: ReaderControlInk(
        visualHeight: ReaderSettingsTokens.controlHeight,
        shape: shape,
        onTap: onTap,
        background: DecoratedBox(
          decoration: ShapeDecoration(
            color: selected
                ? ReaderSettingsTokens.selectedControl(palette)
                : ReaderSettingsTokens.mutedControl(palette),
            shape: shape,
          ),
        ),
        child: Padding(
          padding: padding,
          child: Center(
            child: DefaultTextStyle.merge(
              style: const TextStyle(
                fontSize: ReaderSettingsTokens.controlTextSize,
                fontWeight: FontWeight.w500,
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
    return semanticLabel == null
        ? result
        : Semantics(
            label: semanticLabel,
            button: onTap != null,
            selected: selected,
            onTap: onTap,
            excludeSemantics: true,
            child: result,
          );
  }
}

class ReaderSettingsSegmentedControl<T> extends StatelessWidget {
  const ReaderSettingsSegmentedControl({
    super.key,
    required this.values,
    required this.selected,
    required this.labelFor,
    required this.onSelected,
    required this.palette,
  });

  final List<T> values;
  final T? selected;
  final String Function(T) labelFor;
  final ValueChanged<T> onSelected;
  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    const segmentShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(
        Radius.circular(ReaderSettingsTokens.controlRadius - 2),
      ),
    );
    return SizedBox(
      height: ReaderSettingsTokens.touchTarget,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: ReaderSettingsTokens.controlHeight,
            decoration: BoxDecoration(
              color: ReaderSettingsTokens.mutedControl(palette),
              borderRadius: BorderRadius.circular(
                ReaderSettingsTokens.controlRadius,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Row(
              children: [
                for (final value in values)
                  Expanded(child: _segment(context, value, segmentShape)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _segment(BuildContext context, T value, ShapeBorder shape) {
    final isSelected = value == selected;
    final label = labelFor(value);
    void select() => onSelected(value);
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      onTap: select,
      excludeSemantics: true,
      child: ReaderControlInk(
        visualHeight: ReaderSettingsTokens.controlHeight - 6,
        shape: shape,
        onTap: select,
        background: AnimatedContainer(
          duration: ReaderSettingsTokens.effectiveDuration(context),
          decoration: ShapeDecoration(
            color: isSelected ? palette.panel : Colors.transparent,
            shape: shape,
            shadows: isSelected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: .09),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: ReaderSettingsTokens.controlTextSize,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? ReaderSettingsTokens.accentText(palette)
                      : palette.secondaryText,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ReaderThemeSwatch extends StatelessWidget {
  const ReaderThemeSwatch({
    super.key,
    required this.preset,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final ReaderThemePreset preset;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = ReaderPalette.fromPreset(preset);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: ReaderSettingsTokens.touchTarget,
        child: ReaderControlInk(
          visualWidth: ReaderSettingsTokens.swatchSize,
          visualHeight: ReaderSettingsTokens.swatchSize,
          shape: const CircleBorder(),
          onTap: onTap,
          background: AnimatedContainer(
            duration: ReaderSettingsTokens.effectiveDuration(context),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: palette.background,
              border: Border.all(
                width: selected ? ReaderSettingsTokens.selectedBorderWidth : 1,
                color: selected ? palette.text : palette.divider,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: .06),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
          ),
          child: Center(
            child: selected
                ? Icon(Icons.check_rounded, size: 17, color: palette.text)
                : null,
          ),
        ),
      ),
    );
  }
}

class ReaderBackgroundChoice extends StatelessWidget {
  const ReaderBackgroundChoice({
    super.key,
    required this.preset,
    required this.palette,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final ReaderBackgroundPreset preset;
  final ReaderPalette palette;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = ReaderSettingsTokens.accentText(palette);
    const radius = BorderRadius.all(
      Radius.circular(ReaderSettingsTokens.smallRadius),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: SizedBox(
        height: ReaderSettingsTokens.touchTarget,
        child: ReaderControlInk(
          visualHeight: ReaderSettingsTokens.backgroundPreviewHeight,
          shape: const RoundedRectangleBorder(borderRadius: radius),
          onTap: onTap,
          background: AnimatedContainer(
            duration: ReaderSettingsTokens.effectiveDuration(context),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                width: selected ? ReaderSettingsTokens.selectedBorderWidth : 1,
                color: selected ? accent : palette.divider,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                ReaderSettingsTokens.smallRadius - 1,
              ),
              child: ReaderBackgroundSurface(preset: preset, palette: palette),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: ReaderSettingsTokens.controlTextSize,
                    color: selected ? accent : palette.text,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
