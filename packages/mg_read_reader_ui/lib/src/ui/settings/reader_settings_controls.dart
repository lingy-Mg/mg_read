import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../api/models.dart';
import '../reader_control_ink.dart';
import '../reader_strings.dart';
import '../reader_theme.dart';
import 'reader_settings_tokens.dart';

/// A horizontal settings rail with complete desktop and touch navigation.
///
/// Windows precision wheels may report either vertical or horizontal deltas;
/// the dominant axis is used so the same control works with a mouse wheel and
/// a trackpad. Mouse is also added to the inherited drag devices so a desktop
/// user can hold and drag the rail without changing touch interaction.
class ReaderSettingsHorizontalList extends StatefulWidget {
  const ReaderSettingsHorizontalList({
    super.key,
    this.selectedIndex,
    this.paged = false,
    required this.itemCount,
    required this.itemBuilder,
    this.separatorBuilder,
  }) : assert(!paged || separatorBuilder == null);

  final int? selectedIndex;
  final bool paged;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final IndexedWidgetBuilder? separatorBuilder;

  @override
  State<ReaderSettingsHorizontalList> createState() =>
      _ReaderSettingsHorizontalListState();
}

class _ReaderSettingsHorizontalListState
    extends State<ReaderSettingsHorizontalList> {
  final GlobalKey _selection = GlobalKey();
  final ScrollController _controller = ScrollController();

  @override
  void initState() {
    super.initState();
    _revealSelection();
  }

  @override
  void didUpdateWidget(ReaderSettingsHorizontalList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedIndex != oldWidget.selectedIndex) _revealSelection();
  }

  void _revealSelection() {
    if (widget.selectedIndex == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      final target = _selection.currentContext?.findRenderObject();
      if (target == null) return;
      // Reveal a restored theme or a night-mode change without moving the
      // enclosing vertical settings page or recentering a visible swatch.
      for (final policy in [
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ]) {
        _controller.position.ensureVisible(target, alignmentPolicy: policy);
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final Offset delta = event.scrollDelta;
    final double amount = delta.dy.abs() >= delta.dx.abs()
        ? delta.dy
        : delta.dx;
    if (amount == 0) return;
    final ScrollPosition position = _controller.position;
    _controller.jumpTo(
      (_controller.offset + amount)
          .clamp(0, position.maxScrollExtent)
          .toDouble(),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.paged) return _buildRail(context);
    return Row(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Fit whole swatches even on small screens. A page turn advances
              // by exactly the width of the visible group.
              final count = (constraints.maxWidth ~/ 40).clamp(
                1,
                widget.itemCount,
              );
              return _buildRail(
                context,
                itemWidth: constraints.maxWidth / count,
              );
            },
          ),
        ),
        ListenableBuilder(
          listenable: _controller,
          builder: (context, _) {
            final atEnd =
                _controller.hasClients &&
                _controller.position.hasContentDimensions &&
                _controller.position.extentAfter < 1;
            return MotionIconButtonSurface(
              child: IconButton(
                tooltip: atEnd ? '返回首组配色' : '查看更多配色',
                icon: Icon(
                  atEnd
                      ? Icons.first_page_rounded
                      : Icons.chevron_right_rounded,
                ),
                onPressed: _turnPage,
              ),
            );
          },
        ),
      ],
    );
  }

  void _turnPage() {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    final target = position.extentAfter < 1
        ? 0.0
        : (position.pixels + position.viewportDimension)
              .clamp(0.0, position.maxScrollExtent)
              .toDouble();
    final duration = ReaderSettingsTokens.effectiveDuration(context);
    if (duration == Duration.zero) {
      _controller.jumpTo(target);
    } else {
      _controller.animateTo(target, duration: duration, curve: Curves.easeOut);
    }
  }

  Widget _buildRail(BuildContext context, {double? itemWidth}) {
    final ScrollBehavior inheritedBehavior = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: inheritedBehavior.copyWith(
        dragDevices: <PointerDeviceKind>{
          ...inheritedBehavior.dragDevices,
          PointerDeviceKind.mouse,
        },
      ),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerSignal: _handlePointerSignal,
        child: SingleChildScrollView(
          controller: _controller,
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (int i = 0; i < widget.itemCount; i++) ...[
                if (i > 0 && widget.separatorBuilder != null)
                  widget.separatorBuilder!(context, i - 1),
                SizedBox(
                  key: i == widget.selectedIndex ? _selection : null,
                  width: itemWidth,
                  child: widget.itemBuilder(context, i),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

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

class ReaderSettingsCloseButton extends StatelessWidget {
  const ReaderSettingsCloseButton({super.key, required this.palette});

  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    return MotionIconButtonSurface(
      child: IconButton(
        tooltip: ReaderStrings.close,
        onPressed: () => Navigator.maybePop(context),
        icon: DecoratedBox(
          decoration: BoxDecoration(
            color: ReaderSettingsTokens.mutedControl(palette),
            shape: BoxShape.circle,
          ),
          child: const Padding(
            padding: EdgeInsets.all(6),
            child: Icon(Icons.close_rounded, size: 20),
          ),
        ),
      ),
    );
  }
}

class ReaderSettingsSubpageHeader extends StatelessWidget {
  const ReaderSettingsSubpageHeader({
    super.key,
    required this.title,
    required this.onBack,
    required this.palette,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final VoidCallback onBack;
  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        MotionIconButtonSurface(
          child: IconButton(
            tooltip: ReaderStrings.back,
            onPressed: onBack,
            iconSize: 24,
            icon: const Icon(Icons.chevron_left_rounded),
          ),
        ),
        const SizedBox(width: 2),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  fontSize: ReaderSettingsTokens.subpageTitleFontSize,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: TextStyle(color: palette.secondaryText, fontSize: 11),
                ),
            ],
          ),
        ),
        ReaderSettingsCloseButton(palette: palette),
      ],
    );
  }
}

class ReaderSettingsBottomNavigation extends StatelessWidget {
  const ReaderSettingsBottomNavigation({
    super.key,
    required this.vertical,
    required this.palette,
    required this.nightSelected,
    required this.onCatalogPressed,
    required this.onNightPressed,
    required this.onSettingsPressed,
    required this.onBookmarksPressed,
  });

  final ReaderPalette palette;
  final bool vertical;
  final bool nightSelected;
  final VoidCallback onCatalogPressed;
  final VoidCallback onNightPressed;
  final VoidCallback onSettingsPressed;
  final VoidCallback onBookmarksPressed;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: vertical ? null : ReaderSettingsTokens.navHeight,
      width: vertical ? ReaderSettingsTokens.navHeight : null,
      padding: EdgeInsets.symmetric(horizontal: vertical ? 0 : 10),
      decoration: BoxDecoration(
        color: palette.panel,
        border: vertical
            ? Border(left: BorderSide(color: palette.divider))
            : Border(top: BorderSide(color: palette.divider)),
      ),
      child: Flex(
        direction: vertical ? Axis.vertical : Axis.horizontal,
        children: <Widget>[
          _NavigationItem(
            icon: Icons.format_list_bulleted_rounded,
            label: ReaderStrings.catalog,
            onTap: onCatalogPressed,
            palette: palette,
          ),
          _NavigationItem(
            icon: nightSelected
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined,
            label: nightSelected ? ReaderStrings.day : ReaderStrings.night,
            onTap: onNightPressed,
            palette: palette,
          ),
          _NavigationItem(
            icon: Icons.tune_rounded,
            label: ReaderStrings.settings,
            onTap: onSettingsPressed,
            selected: true,
            palette: palette,
          ),
          _NavigationItem(
            icon: Icons.bookmarks_outlined,
            label: ReaderStrings.bookmarks,
            onTap: onBookmarksPressed,
            palette: palette,
          ),
        ],
      ),
    );
  }
}

class _NavigationItem extends StatelessWidget {
  const _NavigationItem({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.palette,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final ReaderPalette palette;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? ReaderSettingsTokens.accentText(palette)
        : palette.text;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 23, color: color),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
