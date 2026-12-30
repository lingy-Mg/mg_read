/// TV 设置的分类和选项独立滚动，模式切换位于分类列表末尾。
/// 分类只在获得焦点时切换，设置必须确认后才执行。面板完整挂载，
/// 让短屏上的遥控器能找到屏幕外的下一项，返回子页时仍保留原焦点。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/features/profile/presentation/profile_general_setting_page.dart';
import 'package:mg_read/features/profile/presentation/profile_settings_catalog.dart';
import 'package:mg_read/features/profile/presentation/profile_video_settings.dart';
import 'package:mg_read/features/profile/presentation/profile_view_data.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_settings_list.dart';
import 'package:mg_read/features/profile/presentation/widgets/tv_setting_tile.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/motion/app_content_transition.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

class TvProfilePage extends StatefulWidget {
  const TvProfilePage({
    required this.appVersion,
    required this.data,
    required this.onDestinationRequested,
    required this.onSettingRequested,
    required this.onEditRequested,
    this.accountHeader,
    required this.showDownloads,
    super.key,
  });

  final String appVersion;
  final ProfileViewData data;
  final ValueChanged<AppNavigationDestination> onDestinationRequested;
  final ValueChanged<ProfileSettingsItemViewData> onSettingRequested;
  final VoidCallback? onEditRequested;
  final Widget? accountHeader;
  final bool showDownloads;

  @override
  State<TvProfilePage> createState() => _TvProfilePageState();
}

class _TvProfilePageState extends State<TvProfilePage> {
  static const _sections = [
    ...ProfileSettingsCatalog.categories,
    ProfileSettingsItemViewData(id: 'support', title: '资料与帮助', description: '个人资料、版本与反馈', icon: ProfileSettingsIcon.profile),
  ];

  int _section = 0;
  final _rail = List.generate(_sections.length + 1, (_) => FocusNode());
  final _panelFocus = FocusNode(skipTraversal: true, canRequestFocus: false);

  @override
  void dispose() {
    for (final node in _rail) {
      node.dispose();
    }
    _panelFocus.dispose();
    super.dispose();
  }

  Iterable<FocusNode> get _controls => _panelFocus.traversalDescendants.where((node) => node is! FocusScopeNode);

  void _enterPanel() {
    // LayoutBuilder may mount its row after the controls below it. Match the
    // visible reading order even if the focus nodes attached out of order.
    final first = ReadingOrderTraversalPolicy.sort(_controls).firstOrNull;
    if (first == null) return;
    final scrollable = Scrollable.maybeOf(first.context!);
    if (scrollable != null && scrollable.position.pixels > 0) {
      scrollable.position.jumpTo(0);
    }
    requestTvFocus(first);
  }

  // Page within the active pane. Moving focus keeps the next OK on a visible
  // control, whereas scrolling the viewport alone leaves it on the old row.
  bool _jump(KeyEvent event, Iterable<FocusNode> nodes) {
    final key = event.logicalKey;
    final page = key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.pageDown;
    if (!page && key != LogicalKeyboardKey.home && key != LogicalKeyboardKey.end) return false;
    final current = FocusManager.instance.primaryFocus;
    final context = current?.context;
    if (context == null || context.findAncestorWidgetOfExactType<EditableText>() != null) return false;
    final up = key == LogicalKeyboardKey.home || key == LogicalKeyboardKey.pageUp;
    final ordered = ReadingOrderTraversalPolicy.sort(nodes).toList();
    if (ordered.isEmpty) return false;
    var target = up ? ordered.first : ordered.last;
    if (page) {
      final viewport = Scrollable.maybeOf(context)?.position.viewportDimension;
      if (viewport == null) return false;
      final y = current!.rect.center.dy + viewport * (up ? -.8 : .8);
      final beyond = (up ? ordered.reversed : ordered).where((node) => up ? node.rect.center.dy <= y : node.rect.center.dy >= y);
      target = beyond.firstOrNull ?? target;
    }
    requestTvFocus(
      target,
      alignmentPolicy: up ? ScrollPositionAlignmentPolicy.keepVisibleAtStart : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    return true;
  }

  // Follow list order even when the next category or mode switch is offscreen.
  KeyEventResult _moveRail(FocusNode _, KeyEvent event) {
    final index = _rail.indexWhere((node) => node.hasFocus);
    if (index < 0 || event is KeyUpEvent) return KeyEventResult.ignored;
    if (_jump(event, _rail)) return KeyEventResult.handled;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowRight:
        _enterPanel();
      case LogicalKeyboardKey.arrowDown:
        if (index < _rail.length - 1) requestTvFocus(_rail[index + 1]);
      case LogicalKeyboardKey.arrowUp:
        if (index == 0) return KeyEventResult.ignored;
        requestTvFocus(_rail[index - 1], alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // Wide links and compact choice rows have very different centres. On a row
  // change prefer its saved choice, so a vertical move never proposes a change.
  KeyEventResult _movePanel(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (_jump(event, _controls)) return KeyEventResult.handled;
    final current = FocusManager.instance.primaryFocus;
    if (current == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      final up = key == LogicalKeyboardKey.arrowUp;
      final ordered = ReadingOrderTraversalPolicy.sort(_controls).toList();
      final remaining = (up ? ordered.reversed : ordered)
          .skipWhile((node) => node != current)
          .skip(1)
          .skipWhile((node) => node.rect.overlapsVertically(current.rect));
      final next = remaining.firstOrNull;
      if (next == null) return up ? KeyEventResult.ignored : KeyEventResult.handled;
      final row = remaining.takeWhile((node) => node.rect.overlapsVertically(next.rect));
      // A saved toggle in the settings grid must not pull focus sideways.
      // Only the option groups prefer the selected choice over the same column.
      final sameColumn = row.where((node) {
        return node.context?.findAncestorWidgetOfExactType<TvSettingTile>() != null &&
            node.rect.left <= current.rect.center.dx &&
            node.rect.right >= current.rect.center.dx;
      }).firstOrNull;
      final selected = row.where((node) => node.context?.findAncestorWidgetOfExactType<TvFocusable>()?.selected ?? false).firstOrNull;
      requestTvFocus(
        sameColumn ?? selected ?? (up ? row.last : next),
        alignmentPolicy: up ? ScrollPositionAlignmentPolicy.keepVisibleAtStart : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.arrowLeft) return KeyEventResult.ignored;
    final rect = current.rect;
    if (_controls.any((node) => node.rect.right <= rect.left && node.rect.top < rect.bottom && node.rect.bottom > rect.top)) {
      return KeyEventResult.ignored;
    }
    requestTvFocus(_rail[_section], alignment: .5, alignmentPolicy: ScrollPositionAlignmentPolicy.explicit);
    return KeyEventResult.handled;
  }

  Widget _link(ProfileSettingsItemViewData item) =>
      ProfileSettingsRow(item: item, tvActionKey: Key('tv-setting-${item.id}'), onPressed: () => widget.onSettingRequested(item));

  // Reflow the existing tiles so a rotation keeps the current remote target.
  // A second column can use shorter lines. Reserve the third for wide desktops.
  Widget _links(List<Widget> links, {bool reading = false}) => LayoutBuilder(
    builder: (context, bounds) {
      final fontSize = Theme.of(context).textTheme.bodyMedium?.fontSize ?? AppTypography.secondary;
      final scaledSize = MediaQuery.textScalerOf(context).scale(fontSize);
      final gap = reading ? 0.0 : AppSpacing.compact * TvLayout.of(context).insetFactor;
      final columns = links.length >= 3 && bounds.maxWidth >= 3 * 33 * scaledSize + 2 * gap
          ? 3
          : links.length >= 2 && bounds.maxWidth >= 2 * 24 * scaledSize + gap
          ? 2
          : 1;
      final width = (bounds.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        crossAxisAlignment: reading ? WrapCrossAlignment.center : WrapCrossAlignment.start,
        children: [for (final link in links) SizedBox(width: width, child: link)],
      );
    },
  );

  List<Widget> _panel(ProfileSettingsItemViewData category) {
    final items = ProfileSettingsCatalog.children(category.id) ?? ProfileSettingsCatalog.support(widget.appVersion);
    if (category.id == 'reading-settings') {
      final links = items.where((item) => item.id != 'video-settings').map(_link).toList();
      return [_links(links, reading: true), const ProfileVideoSettings()];
    }
    return [
      if (category.id == 'support' && widget.accountHeader != null)
        widget.accountHeader!
      else if (category.id == 'support' && widget.onEditRequested != null)
        TvSettingTile(
          key: const Key('tv-setting-edit-profile'),
          title: '编辑资料 · ${widget.data.displayName}',
          description: widget.data.stats.map((stat) => '${stat.label} ${stat.value}').join('   '),
          icon: Icons.person_outline_rounded,
          onPressed: widget.onEditRequested,
        ),
      _links([
        for (final item in items)
          if (item.id == 'source-updates') const ProfileSourceUpdates(key: Key('tv-setting-source-updates')) else _link(item),
        if (category.id == 'data-storage' && widget.showDownloads) _link(ProfileSettingsCatalog.downloads),
      ]),
    ];
  }

  Widget _category(BuildContext context, int index, {required bool compact, required bool narrow}) {
    final section = _sections[index];
    final selected = index == _section;
    final tokens = AppThemeTokens.of(context);
    final label = compact
        ? switch (section.id) {
            'reading-settings' => '播放',
            'theme-appearance' => '外观',
            'data-storage' => '数据',
            'connection-devices' => '设备',
            'advanced-settings' => '高级',
            _ => '帮助',
          }
        : section.title;
    return TvFocusable(
      key: Key('tv-settings-section-$index'),
      focusNode: _rail[index],
      label: compact ? section.title : null,
      selected: selected,
      activateOnFocus: true,
      onPressed: () {
        if (_section != index) setState(() => _section = index);
      },
      onConfirmed: () {
        if (selected && _rail[index].hasFocus) _enterPanel();
      },
      backgroundColor: selected ? tokens.accentSoft : Colors.transparent,
      child: narrow
          ? Icon(profileSettingsIcon(section.icon))
          : Row(
              children: [
                Icon(profileSettingsIcon(section.icon), color: selected ? tokens.accent : tokens.mutedText),
                const SizedBox(width: AppSpacing.compact),
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: selected ? tokens.accent : tokens.mutedText,
                      fontWeight: selected ? AppTypography.heading : AppTypography.regular,
                    ),
                  ),
                ),
                if (selected && !compact) Icon(Icons.chevron_right_rounded, color: tokens.accent),
              ],
            ),
    );
  }

  Widget _categoryRail({required bool compact, required bool narrow}) {
    return LayoutBuilder(
      builder: (context, space) {
        final layout = TvLayout.of(context);
        final gap = AppSpacing.compact - AppSpacing.unit * layout.compactness;
        final theme = Theme.of(context).textTheme.titleMedium;
        final muted = AppThemeTokens.of(context).mutedText;
        final line = MediaQuery.textScalerOf(context).scale(theme?.fontSize ?? 16);
        final rowHeight = compact
            ? (line * (theme?.height ?? 1.3) + 24 * layout.insetFactor).ceilToDouble().clamp(layout.controlHeight, double.infinity)
            : null;
        // Keep an integral number of rows in view on short displays, without reserving
        // space for the infrequently used mode switch.
        final height = rowHeight == null || space.maxHeight < rowHeight
            ? space.maxHeight
            : ((space.maxHeight + gap) / (rowHeight + gap)).floor() * (rowHeight + gap) - gap;
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            height: height,
            child: SingleChildScrollView(
              primary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: gap,
                children: [
                  for (var i = 0; i < _sections.length; i++)
                    SizedBox(
                      height: rowHeight,
                      child: _category(context, i, compact: compact, narrow: narrow),
                    ),
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: rowHeight ?? 0),
                    child: TvFocusable(
                      key: const Key('tv-settings-exit-mode'),
                      focusNode: _rail.last,
                      label: compact ? '切换到普通模式' : null,
                      backgroundColor: Colors.transparent,
                      onPressed: () => TvModeScope.maybeOf(context)?.onChanged(false),
                      child: Row(
                        mainAxisAlignment: narrow ? MainAxisAlignment.center : MainAxisAlignment.start,
                        children: [
                          Icon(Icons.exit_to_app_rounded, color: muted),
                          if (!narrow) ...[
                            SizedBox(width: gap),
                            Expanded(
                              child: Text(compact ? '普通模式' : '切换到普通模式', style: theme?.copyWith(color: muted)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = TvLayout.of(context);
    final category = _sections[_section];
    final panel = _panel(category);
    final navigation = AppBottomNavigation(
      selected: AppNavigationDestination.profile,
      onSelected: widget.onDestinationRequested,
      height: layout.navigationHeight,
    );
    return TvFocusRegion(
      child: MotionScaffold(
        key: const Key('tv-settings-page'),
        appBar: PreferredSize(
          preferredSize: navigation.preferredSize,
          child: Focus(
            canRequestFocus: false,
            // Source tabs, font metrics and resizing can move the active tab
            // above the right panel. Down should still enter the category rail.
            onKeyEvent: (_, event) {
              if (event.logicalKey != LogicalKeyboardKey.arrowDown || event is KeyUpEvent) return KeyEventResult.ignored;
              requestTvFocus(_rail[_section], alignment: .5, alignmentPolicy: ScrollPositionAlignmentPolicy.explicit);
              return KeyEventResult.handled;
            },
            child: navigation,
          ),
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final scale = (constraints.maxWidth / 1440).clamp(1.0, 1.25);
              final theme = Theme.of(context);
              final text = scale == 1 ? theme.textTheme : theme.textTheme.apply(fontSizeFactor: scale);
              final labelSize = MediaQuery.textScalerOf(context).scale(text.titleMedium?.fontSize ?? AppTypography.itemTitle);
              final fullRail = (constraints.maxWidth * .2).clamp(204.0, 240.0) * scale;
              final compact = constraints.maxWidth < 860 || layout.compactness >= .75 || 6 * labelSize + 80 > fullRail;
              final railWidth = compact ? (4 * labelSize + 52).clamp(144 - 24 * layout.compactness, 168.0) : fullRail;
              final gap = compact
                  ? AppSpacing.compact
                  : ((constraints.maxWidth - 512) / 32).clamp(AppSpacing.comfortable, AppSpacing.section);
              final inset = layout.insetFactor;
              final narrow = constraints.maxWidth < 520;
              return Theme(
                data: scale == 1 ? theme : theme.copyWith(textTheme: text),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: gap, vertical: scale > 1 ? AppSpacing.comfortable : AppSpacing.compact * inset),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: narrow ? 68 : railWidth,
                        child: Focus(
                          canRequestFocus: false,
                          onKeyEvent: _moveRail,
                          child: _categoryRail(compact: compact, narrow: narrow),
                        ),
                      ),
                      SizedBox(width: gap),
                      Expanded(
                        child: Focus(
                          focusNode: _panelFocus,
                          canRequestFocus: false,
                          onKeyEvent: _movePanel,
                          child: AppContentTransition(
                            child: SingleChildScrollView(
                              key: ValueKey('tv-settings-panel-$_section'),
                              primary: false,
                              padding: EdgeInsets.fromLTRB(4, 4, 4, AppSpacing.section * inset),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Padding(
                                    padding: EdgeInsets.only(left: AppSpacing.regular * inset, bottom: AppSpacing.regular * inset),
                                    child: Semantics(header: true, child: Text(category.title, style: text.titleLarge)),
                                  ),
                                  for (final item in panel) ...[item, SizedBox(height: AppSpacing.compact * inset)],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

extension on Rect {
  bool overlapsVertically(Rect other) => top < other.bottom && bottom > other.top;
}
