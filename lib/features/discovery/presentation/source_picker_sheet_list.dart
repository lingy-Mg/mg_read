/// Grouped source list and source-card interactions for the discovery picker.
///
/// Rows project app-owned source descriptors only. Runtime transport state and
/// installation details must not enter this presentation library.
/// TV focus follows source identity across lazy reordering; offscreen kept-alive
/// rows must be laid out before asking the viewport to reveal their focus.
part of 'source_picker_sheet.dart';

class _SourcePickerList extends StatefulWidget {
  const _SourcePickerList({
    required this.sources,
    required this.selectedSourceId,
    required this.pinnedSourceIds,
    required this.query,
    required this.hasAnySources,
    required this.onClearQuery,
    required this.onSourcePressed,
    required this.onPinPressed,
    required this.onWebViewAction,
    this.asSliver = false,
  });

  final List<PluginSourceDescriptor> sources;
  final String? selectedSourceId;
  final List<String> pinnedSourceIds;
  final String query;
  final bool hasAnySources;
  final VoidCallback onClearQuery;
  final ValueChanged<String> onSourcePressed;
  final Future<void> Function(String sourceId) onPinPressed;
  final void Function(String sourceId, DiscoverySourceWebViewAction action) onWebViewAction;
  final bool asSliver;

  @override
  State<_SourcePickerList> createState() => _SourcePickerListState();
}

class _SourcePickerListState extends State<_SourcePickerList> {
  String? _revealSource;
  FocusNode? _revealFocus;
  bool _revealScheduled = false;
  int _revealAttempts = 0;
  List<_SourceListEntry> _entries = const [];

  Future<void> _pin(String id) async {
    if (!mounted) return;
    final current = FocusManager.instance.primaryFocus;
    final focus = TvModeScope.isEnabled(context) && current?.context?.findAncestorWidgetOfExactType<_SourcePickerRow>()?.source.id == id
        ? current
        : null;
    void reveal() {
      if (!mounted || focus == null || !focus.hasFocus || !widget.asSliver) return;
      setState(() {
        _revealSource = id;
        _revealFocus = focus;
        _revealAttempts = 0;
      });
    }

    reveal();
    await widget.onPinPressed(id);
    // The host may have rolled back an unsuccessful persistence write.
    reveal();
  }

  void _scheduleReveal() {
    if (_revealSource == null || _revealScheduled) return;
    _revealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealScheduled = false;
      if (!mounted) return;
      final focus = _revealFocus;
      if (focus == null || !focus.hasFocus || focus.context == null) {
        _revealSource = null;
        return;
      }
      final padding = context.findRenderObject();
      final sliver = padding is RenderSliverPadding ? padding.child : null;
      if (sliver is! RenderSliverList) return;
      RenderObject? child = focus.context!.findRenderObject();
      while (child != null && child.parent != sliver) {
        child = child.parent;
      }
      final data = child?.parentData;
      if (data is SliverMultiBoxAdaptorParentData && !data.keptAlive && data.layoutOffset != null) {
        _revealSource = null;
        requestTvFocus(focus, alignmentPolicy: ScrollPositionAlignmentPolicy.explicit, alignment: .5);
        return;
      }
      // A reordered kept-alive row has no layout offset. Move the viewport near
      // its new index first; ensureVisible only works once it is laid out again.
      final first = sliver.firstChild;
      final last = sliver.lastChild;
      final position = Scrollable.maybeOf(context)?.position;
      final index = _entries.indexWhere((entry) => entry is _SourceItemEntry && entry.source.id == _revealSource);
      if (first == null || last == null || position == null || index < 0 || _revealAttempts++ >= 8) {
        _revealSource = null;
        return;
      }
      final firstData = first.parentData! as SliverMultiBoxAdaptorParentData;
      final lastData = last.parentData! as SliverMultiBoxAdaptorParentData;
      final start = firstData.layoutOffset ?? 0;
      final extent = ((lastData.layoutOffset ?? start) + last.size.height - start) / (lastData.index! - firstData.index! + 1);
      final target = sliver.constraints.precedingScrollExtent + start + extent * (index - firstData.index!);
      position.jumpTo(target.clamp(position.minScrollExtent, position.maxScrollExtent));
      _scheduleReveal();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final sources = widget.sources;
    final selectedSourceId = widget.selectedSourceId;
    final pinnedSourceIds = widget.pinnedSourceIds;
    final query = widget.query;
    final hasAnySources = widget.hasAnySources;
    final onClearQuery = widget.onClearQuery;
    final onSourcePressed = widget.onSourcePressed;
    final onWebViewAction = widget.onWebViewAction;
    final asSliver = widget.asSliver;
    if (sources.isEmpty) {
      final empty = _SourcePickerEmptyState(query: query, hasAnySources: hasAnySources, onClearQuery: onClearQuery);
      return asSliver ? SliverToBoxAdapter(child: empty) : SingleChildScrollView(child: empty);
    }
    final pinned = sources.where((source) => pinnedSourceIds.contains(source.id)).toList(growable: false);
    final others = sources.where((source) => !pinnedSourceIds.contains(source.id)).toList(growable: false);
    final entries = <_SourceListEntry>[];
    if (pinned.isNotEmpty) {
      entries.add(_SourceSectionEntry('已置顶', pinned.length));
      entries.addAll(pinned.map(_SourceItemEntry.new));
      if (others.isNotEmpty) entries.add(_SourceSectionEntry('其他数据源', others.length));
    }
    entries.addAll(others.map(_SourceItemEntry.new));
    _entries = entries;
    _scheduleReveal();

    Key entryKey(_SourceListEntry entry) => switch (entry) {
      _SourceSectionEntry(:final label) => ValueKey('section-$label'),
      _SourceItemEntry(:final source) => ValueKey('source-${source.id}'),
    };
    int? findEntry(Key key) {
      final index = entries.indexWhere((entry) => entryKey(entry) == key);
      return index < 0 ? null : index;
    }

    Widget buildEntry(BuildContext context, int index) {
      final entry = entries[index];
      return switch (entry) {
        _SourceSectionEntry(:final label, :final count) => KeyedSubtree(
          key: entryKey(entry),
          child: _SourcePickerSectionLabel(label: label, count: count),
        ),
        _SourceItemEntry(:final source) => Padding(
          key: entryKey(entry),
          padding: EdgeInsets.only(bottom: asSliver ? AppSpacing.compact : 4),
          child: _SourcePickerRow(
            source: source,
            selected: source.id == selectedSourceId,
            pinned: pinnedSourceIds.contains(source.id),
            onPressed: () => onSourcePressed(source.id),
            onPinPressed: () => _pin(source.id),
            onWebViewAction: (action) => onWebViewAction(source.id, action),
          ),
        ),
      };
    }

    const padding = EdgeInsets.fromLTRB(AppSpacing.comfortable, AppSpacing.compact, AppSpacing.comfortable, AppSpacing.regular);
    if (asSliver) {
      return SliverPadding(
        padding: padding,
        sliver: SliverList.builder(
          key: const Key('discovery-source-picker-list'),
          itemCount: entries.length,
          itemBuilder: buildEntry,
          findChildIndexCallback: findEntry,
        ),
      );
    }
    return ListView.builder(
      key: const Key('discovery-source-picker-list'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      itemCount: entries.length,
      itemBuilder: buildEntry,
      findChildIndexCallback: findEntry,
    );
  }
}

sealed class _SourceListEntry {
  const _SourceListEntry();
}

final class _SourceSectionEntry extends _SourceListEntry {
  const _SourceSectionEntry(this.label, this.count);

  final String label;
  final int count;
}

final class _SourceItemEntry extends _SourceListEntry {
  const _SourceItemEntry(this.source);

  final PluginSourceDescriptor source;
}

class _SourcePickerSectionLabel extends StatelessWidget {
  const _SourcePickerSectionLabel({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.unit),
      child: Row(
        children: <Widget>[
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: AppSpacing.unit),
          Text('$count', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText.withValues(alpha: 0.72))),
        ],
      ),
    );
  }
}

class _SourcePickerEmptyState extends StatelessWidget {
  const _SourcePickerEmptyState({required this.query, required this.hasAnySources, required this.onClearQuery});

  final String query;
  final bool hasAnySources;
  final VoidCallback onClearQuery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final hasQuery = query.trim().isNotEmpty;
    final icon = hasQuery ? Icons.search_off_rounded : Icons.extension_off_outlined;
    final title = hasQuery ? '没有找到“${query.trim()}”' : '还没有数据源';
    final description = hasQuery
        ? '可以尝试名称、类型或数据源功能关键词'
        : hasAnySources
        ? '当前没有可显示的数据源'
        : '添加并启用数据源后即可开始浏览内容';
    return Center(
      key: const Key('discovery-source-picker-empty'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.page),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(color: tokens.mutedSurface, shape: BoxShape.circle),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.regular),
                child: Icon(icon, size: 28, color: tokens.mutedText),
              ),
            ),
            const SizedBox(height: AppSpacing.regular),
            Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpacing.unit),
            Text(
              description,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
            ),
            if (hasQuery) ...<Widget>[
              const SizedBox(height: AppSpacing.regular),
              TextButton.icon(onPressed: onClearQuery, icon: const Icon(Icons.close_rounded, size: 18), label: const Text('清除搜索')),
            ],
          ],
        ),
      ),
    );
  }
}

class _AllSourcesPickerRow extends StatelessWidget {
  const _AllSourcesPickerRow({required this.selected, required this.onPressed});

  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final selectedColor = Color.alphaBlend(
      tokens.accent.withValues(alpha: theme.brightness == Brightness.dark ? 0.14 : 0.07),
      tokens.surface,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: MotionMaterial(
        color: selected ? selectedColor : theme.colorScheme.surface,
        borderRadius: AppRadii.control,
        child: InkWell(
          key: const Key('discovery-source-picker-all'),
          onTap: onPressed,
          borderRadius: AppRadii.control,
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: AppRadii.control,
              border: Border.all(color: selected ? tokens.accent.withValues(alpha: 0.58) : tokens.divider),
            ),
            child: Row(
              children: <Widget>[
                DecoratedBox(
                  decoration: BoxDecoration(color: selected ? tokens.accentSoft : tokens.mutedSurface, shape: BoxShape.circle),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.compact),
                    child: Icon(Icons.all_inclusive_rounded, color: selected ? tokens.accent : tokens.mutedText, size: 22),
                  ),
                ),
                const SizedBox(width: AppSpacing.regular),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text('全部数据源', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text('并行搜索并合并重复结果', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
                    ],
                  ),
                ),
                if (selected) _SourceStatusBadge(label: '当前', icon: Icons.check_rounded),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SourcePickerRow extends StatelessWidget {
  const _SourcePickerRow({
    required this.source,
    required this.selected,
    required this.pinned,
    required this.onPressed,
    required this.onPinPressed,
    required this.onWebViewAction,
  });

  final PluginSourceDescriptor source;
  final bool selected;
  final bool pinned;
  final VoidCallback onPressed;
  final Future<void> Function() onPinPressed;
  final ValueChanged<DiscoverySourceWebViewAction> onWebViewAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final selectedColor = Color.alphaBlend(
      tokens.accent.withValues(alpha: theme.brightness == Brightness.dark ? 0.14 : 0.065),
      tokens.surface,
    );
    if (TvModeScope.isEnabled(context)) return _TvSourcePickerRow(owner: this);
    FocusNode? menuFocus;
    return Semantics(
      button: true,
      selected: selected,
      label: '${selected ? '当前数据源' : '选择数据源'}，${pinned ? '已置顶' : '未置顶'}，${source.displayName}',
      child: GestureDetector(
        onLongPressStart: (details) => _showSourcePickerActions(context, details.globalPosition, pinned, onPinPressed, onWebViewAction),
        onSecondaryTapUp: (details) => _showSourcePickerActions(context, details.globalPosition, pinned, onPinPressed, onWebViewAction),
        child: MotionMaterial(
          color: selected ? selectedColor : theme.colorScheme.surface,
          borderRadius: AppRadii.control,
          child: InkWell(
            key: ValueKey<String>('discovery-source-picker-${source.id}'),
            onTap: onPressed,
            borderRadius: AppRadii.control,
            child: Container(
              constraints: const BoxConstraints(minHeight: 50),
              padding: const EdgeInsets.only(left: 9),
              decoration: BoxDecoration(
                borderRadius: AppRadii.control,
                border: Border.all(color: selected ? tokens.accent.withValues(alpha: 0.62) : tokens.divider),
              ),
              child: Row(
                children: <Widget>[
                  SourceIcon(sourceId: source.id, displayName: source.displayName, iconUrl: source.iconUrl, size: 34, borderRadius: 8),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                source.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600, height: 1.2),
                              ),
                            ),
                            if (selected) ...[const SizedBox(width: 3), Icon(Icons.check_rounded, color: tokens.accent, size: 16)],
                            if (source.r18) ...[const SizedBox(width: 5), const SourceRatingBadge()],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _sourceSummary(source),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText, height: 1.2),
                        ),
                      ],
                    ),
                  ),
                  if (source.contentKinds.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: SizedBox(
                        width: source.contentKinds.length > 2 ? 32 : 15,
                        child: Wrap(
                          spacing: 2,
                          runSpacing: 2,
                          children: [
                            for (final kind in source.contentKinds.toSet())
                              Icon(
                                kind.icon,
                                semanticLabel: kind.label,
                                size: 15,
                                color: switch (kind) {
                                  PluginContentKind.novel => tokens.accent,
                                  PluginContentKind.manga => tokens.dataSourceAccent,
                                  PluginContentKind.video => tokens.warning,
                                  PluginContentKind.audio => tokens.success,
                                },
                              ),
                          ],
                        ),
                      ),
                    ),
                  MotionIconButtonSurface(
                    child: IconButton(
                      key: ValueKey<String>('discovery-source-picker-pin-${source.id}'),
                      tooltip: pinned ? '取消置顶' : '置顶',
                      onPressed: () => unawaited(onPinPressed()),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                        size: 19,
                        color: pinned ? tokens.accent : tokens.mutedText,
                      ),
                    ),
                  ),
                  MotionPopupMenuSurface(
                    child: PopupMenuButton<_SourcePickerAction>(
                      popUpAnimationStyle: motionDisabled(context) ? AnimationStyle.noAnimation : null,
                      key: ValueKey<String>('discovery-source-picker-actions-${source.id}'),
                      tooltip: '更多操作',
                      style: IconButton.styleFrom(visualDensity: VisualDensity.compact),
                      onOpened: () => menuFocus = FocusManager.instance.primaryFocus,
                      onSelected: (action) => _handleSourcePickerAction(action, onPinPressed, onWebViewAction, returnFocus: menuFocus),
                      icon: Icon(Icons.more_vert_rounded, size: 20, color: tokens.mutedText),
                      itemBuilder: (context) => _sourcePickerActionItems(pinned),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceStatusBadge extends StatelessWidget {
  const _SourceStatusBadge({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: tokens.accentSoft, borderRadius: AppRadii.pill),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 12, color: tokens.accent),
            const SizedBox(width: 3),
            Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.accent, fontWeight: FontWeight.w700, height: 1),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _showSourcePickerActions(
  BuildContext context,
  Offset globalPosition,
  bool pinned,
  Future<void> Function() onPinPressed,
  ValueChanged<DiscoverySourceWebViewAction> onAction,
) async {
  final overlay = Overlay.of(context).context.findRenderObject();
  if (overlay is! RenderBox) return;
  final returnFocus = FocusManager.instance.primaryFocus;
  final action = await showMenu<_SourcePickerAction>(
    context: context,
    popUpAnimationStyle: AppMotion.overlayStyle(context),
    position: RelativeRect.fromRect(Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1), Offset.zero & overlay.size),
    items: _sourcePickerActionItems(pinned),
  );
  if (action != null) _handleSourcePickerAction(action, onPinPressed, onAction, returnFocus: returnFocus);
}

List<PopupMenuEntry<_SourcePickerAction>> _sourcePickerActionItems(bool pinned) {
  return <PopupMenuEntry<_SourcePickerAction>>[
    PopupMenuItem<_SourcePickerAction>(
      value: _SourcePickerAction.togglePin,
      child: MotionListTile(leading: Icon(pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined), title: Text(pinned ? '取消置顶' : '置顶')),
    ),
    const PopupMenuItem<_SourcePickerAction>(
      value: _SourcePickerAction.enterDebug,
      child: MotionListTile(leading: Icon(Icons.open_in_browser_rounded), title: Text('进入 WebView 调试')),
    ),
    const PopupMenuItem<_SourcePickerAction>(
      value: _SourcePickerAction.exitDebug,
      child: MotionListTile(leading: Icon(Icons.close_rounded), title: Text('退出 WebView 调试')),
    ),
    const PopupMenuItem<_SourcePickerAction>(
      value: _SourcePickerAction.show,
      child: MotionListTile(leading: Icon(Icons.visibility_rounded), title: Text('显示 WebView')),
    ),
  ];
}

void _handleSourcePickerAction(
  _SourcePickerAction action,
  Future<void> Function() onPinPressed,
  ValueChanged<DiscoverySourceWebViewAction> onAction, {
  FocusNode? returnFocus,
}) {
  switch (action) {
    case _SourcePickerAction.togglePin:
      // Restore the launching row before reordering, while it still has a
      // layout position. The popup's temporary focus must not become the owner.
      if (returnFocus?.context != null) returnFocus!.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(onPinPressed()));
      WidgetsBinding.instance.ensureVisualUpdate();
    case _SourcePickerAction.enterDebug:
      onAction(DiscoverySourceWebViewAction.enterDebug);
    case _SourcePickerAction.exitDebug:
      onAction(DiscoverySourceWebViewAction.exitDebug);
    case _SourcePickerAction.show:
      onAction(DiscoverySourceWebViewAction.show);
  }
}

enum _SourcePickerAction { togglePin, enterDebug, exitDebug, show }
