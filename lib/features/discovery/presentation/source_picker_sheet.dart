/// Discovery source selection sheet.
///
/// Owns source search, pinning, selection, and the management
/// hand-off. Runtime installation details remain outside this presentation
/// boundary; visual controls and list rows live in focused part files.
/// TV 使用全屏两栏，来源列表独立滚动并避让键盘；普通模式保持底部选择面板。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart' show PluginContentKind;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/shared/presentation/source_branding.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/app_action_row.dart';
import 'package:mg_read/shared/presentation/widgets/tv_text_input_navigation.dart';
import 'package:mg_read/shared/presentation/widgets/tv_search_shortcuts.dart';

import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';

import 'widgets/tv_discovery_workspace.dart';
import 'widgets/tv_source_filters.dart';
import 'widgets/tv_source_summary.dart';

part 'source_picker_tv.dart';
part 'source_picker_sheet_controls.dart';
part 'source_picker_sheet_list.dart';
part 'source_picker_mobile_list.dart';

/// Result returned by the discovery source picker.
sealed class DiscoverySourcePickerResult {
  const DiscoverySourcePickerResult();
}

/// The user selected an enabled source for the discovery page.
final class DiscoverySourceSelected extends DiscoverySourcePickerResult {
  const DiscoverySourceSelected(this.sourceId);

  final String sourceId;
}

/// The search page selected the application-owned all-source scope.
final class DiscoveryAllSourcesSelected extends DiscoverySourcePickerResult {
  const DiscoveryAllSourcesSelected();
}

/// The user requested the Runtime-owned source management surface.
final class DiscoverySourceManagementRequested extends DiscoverySourcePickerResult {
  const DiscoverySourceManagementRequested();
}

/// Requests one sequential inspection of every available source, ignoring search.
final class DiscoverySourceDebugRequested extends DiscoverySourcePickerResult {
  const DiscoverySourceDebugRequested();
}

enum DiscoverySourceWebViewAction { enterDebug, show, exitDebug }

final class DiscoverySourceWebViewActionRequested extends DiscoverySourcePickerResult {
  const DiscoverySourceWebViewActionRequested({required this.sourceId, required this.action});

  final String sourceId;
  final DiscoverySourceWebViewAction action;
}

/// Shows the discovery source picker without exposing Runtime installation data.
Future<DiscoverySourcePickerResult?> showDiscoverySourcePicker(
  BuildContext context, {
  required List<PluginSourceDescriptor> sources,
  required String? selectedSourceId,
  bool allowAllSources = false,
  Iterable<String> pinnedSourceIds = const <String>[],
  Future<void> Function(String sourceId, bool pinned)? onPinChanged,
}) {
  if (TvModeScope.isEnabled(context)) {
    return Navigator.of(context).push<DiscoverySourcePickerResult>(
      MaterialPageRoute(
        builder: (_) => _DiscoverySourcePickerSheet(
          sources: sources,
          selectedSourceId: selectedSourceId,
          allowAllSources: allowAllSources,
          pinnedSourceIds: pinnedSourceIds,
          onPinChanged: onPinChanged,
        ),
      ),
    );
  }
  return showModalBottomSheet<DiscoverySourcePickerResult>(
    context: context,
    sheetAnimationStyle: AppMotion.overlayStyle(context),
    isScrollControlled: true,
    isDismissible: true,
    enableDrag: !TvModeScope.isEnabled(context),
    constraints: TvModeScope.isEnabled(context) ? const BoxConstraints(maxWidth: 1000) : null,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.38),
    elevation: 0,
    builder: motionOverlayBuilder(
      context,
      (context) => _DiscoverySourcePickerSheet(
        sources: sources,
        selectedSourceId: selectedSourceId,
        allowAllSources: allowAllSources,
        pinnedSourceIds: pinnedSourceIds,
        onPinChanged: onPinChanged,
      ),
    ),
  );
}

class _DiscoverySourcePickerSheet extends StatefulWidget {
  _DiscoverySourcePickerSheet({
    required this.sources,
    required this.selectedSourceId,
    required this.allowAllSources,
    required Iterable<String> pinnedSourceIds,
    this.onPinChanged,
  }) : pinnedSourceIds = List<String>.unmodifiable(pinnedSourceIds);

  final List<PluginSourceDescriptor> sources;
  final String? selectedSourceId;
  final bool allowAllSources;
  final List<String> pinnedSourceIds;
  final Future<void> Function(String sourceId, bool pinned)? onPinChanged;

  @override
  State<_DiscoverySourcePickerSheet> createState() => _DiscoverySourcePickerSheetState();
}

class _DiscoverySourcePickerSheetState extends State<_DiscoverySourcePickerSheet> {
  PluginContentKind? _kind;
  bool _favoritesOnly = false;
  bool _searchExpanded = false;
  String _query = '';
  late final TextEditingController _searchController;
  final _tvSearchFocus = FocusNode();
  late List<String> _pinnedSourceIds;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _pinnedSourceIds = List<String>.of(widget.pinnedSourceIds);
  }

  @override
  void dispose() {
    _tvSearchFocus.dispose();
    _searchController.dispose();
    super.dispose();
  }

  List<PluginSourceDescriptor> _visibleSources({required bool tv}) {
    final query = _query.trim().toLowerCase();
    final visible = widget.sources.where((source) {
      if (query.isEmpty) return true;
      return source.displayName.toLowerCase().contains(query) ||
          _sourceSummary(source).toLowerCase().contains(query) ||
          source.contentKinds.any((kind) => kind.label.contains(query)) ||
          (source.r18 && query == 'r18');
    }).toList();
    // 手机端「全部」的顺序只取决于名称和标识。电视端保留置顶分组与当前项优先。
    final pinOrder = <String, int>{
      if (tv || (_favoritesOnly && !_searchExpanded))
        for (var index = 0; index < _pinnedSourceIds.length; index++) _pinnedSourceIds[index]: index,
    };
    return visible..sort((left, right) {
      final order = (pinOrder[left.id] ?? pinOrder.length).compareTo(pinOrder[right.id] ?? pinOrder.length);
      if (order != 0) return order;
      if (tv && !pinOrder.containsKey(left.id)) {
        final leftSelected = left.id == widget.selectedSourceId;
        final rightSelected = right.id == widget.selectedSourceId;
        if (leftSelected != rightSelected) return leftSelected ? -1 : 1;
      }
      final nameOrder = left.displayName.toLowerCase().compareTo(right.displayName.toLowerCase());
      return nameOrder == 0 ? left.id.compareTo(right.id) : nameOrder;
    });
  }

  bool _isPinned(String sourceId) => _pinnedSourceIds.contains(sourceId);

  String get _selectedSourceLabel {
    if (widget.allowAllSources && widget.selectedSourceId == null) return '全部数据源';
    for (final source in widget.sources) {
      if (source.id == widget.selectedSourceId) return source.displayName;
    }
    return '未选择';
  }

  void _setTvQuery(String value) => setState(() => _query = value);

  void _setKind(PluginContentKind? value, {bool favoritesOnly = false}) {
    setState(() {
      _kind = value;
      _favoritesOnly = favoritesOnly;
    });
  }

  void _locateCurrent() {
    _searchController.clear();
    setState(() {
      _searchExpanded = false;
      _query = '';
      _kind = null;
      _favoritesOnly = false;
    });
  }

  void _clearQuery() {
    _searchController.clear();
    setState(() => _query = '');
  }

  void _toggleSearch() {
    if (_searchExpanded) {
      _clearQuery();
    }
    setState(() => _searchExpanded = !_searchExpanded);
  }

  Future<void> _togglePinned(String sourceId) async {
    if (!mounted) return;
    final pinned = !_isPinned(sourceId);
    final previousIndex = _pinnedSourceIds.indexOf(sourceId);
    final tv = TvModeScope.isEnabled(context);
    setState(() {
      _pinnedSourceIds.remove(sourceId);
      if (pinned) _pinnedSourceIds.insert(0, sourceId);
    });
    try {
      await widget.onPinChanged?.call(sourceId, pinned);
      if (mounted && _favoritesOnly && !widget.sources.any((source) => _isPinned(source.id))) _setKind(null);
    } on Object {
      if (!mounted) return;
      setState(() {
        _pinnedSourceIds.remove(sourceId);
        if (!pinned) _pinnedSourceIds.insert(previousIndex.clamp(0, _pinnedSourceIds.length), sourceId);
      });
      ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(tv ? '置顶状态保存失败，请稍后重试。' : '常用数据源保存失败，请稍后重试。')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tv = TvModeScope.isEnabled(context);
    final visibleSources = _visibleSources(tv: tv);
    final savedIds = _pinnedSourceIds.toSet();
    final hasFavorites = !tv && widget.sources.any((source) => savedIds.contains(source.id));
    // 手机搜索临时覆盖分类，取消后恢复原分类。电视侧栏保留组合筛选。
    final searchAll = !tv && _searchExpanded;
    final favorites = _favoritesOnly && hasFavorites && !searchAll;
    final filtered = searchAll
        ? visibleSources
        : favorites
        ? visibleSources.where((source) => savedIds.contains(source.id)).toList()
        : _kind != null
        ? visibleSources.where((source) => source.contentKinds.contains(_kind)).toList()
        : visibleSources;
    final allSources = _AllSourcesPickerRow(
      selected: widget.selectedSourceId == null,
      onPressed: () => Navigator.of(context).pop(const DiscoveryAllSourcesSelected()),
    );
    final sourceList = _SourcePickerList(
      asSliver: tv,
      sources: filtered,
      selectedSourceId: widget.selectedSourceId,
      pinnedSourceIds: _pinnedSourceIds,
      query: _query,
      hasAnySources: widget.sources.isNotEmpty,
      onLocateCurrent: !tv && widget.sources.any((source) => source.id == widget.selectedSourceId) ? _locateCurrent : null,
      onAdd: tv || widget.sources.isNotEmpty ? null : () => Navigator.of(context).pop(const DiscoverySourceManagementRequested()),
      onClearQuery: _clearQuery,
      onSourcePressed: (sourceId) => Navigator.of(context).pop(DiscoverySourceSelected(sourceId)),
      onPinPressed: _togglePinned,
      onWebViewAction: (sourceId, action) =>
          Navigator.of(context).pop(DiscoverySourceWebViewActionRequested(sourceId: sourceId, action: action)),
    );
    if (tv) {
      return TvSearchShortcuts(
        onSearch: () {
          if (!_searchExpanded) _toggleSearch();
          _tvSearchFocus.requestFocus();
        },
        child: _buildTvPicker(sourceList, visibleSources, emptyCategory: filtered.isEmpty && visibleSources.isNotEmpty),
      );
    }
    final kinds = widget.sources.expand((source) => source.contentKinds).toSet();
    Widget header(double availableHeight) => _SourcePickerHeader(
      compact: availableHeight < 160,
      sourceCount: widget.sources.length,
      selectedSourceLabel: _selectedSourceLabel,
      filters: kinds.length > 1 || hasFavorites
          ? _PickerKinds(
              kinds: kinds,
              matches: visibleSources,
              selected: _kind,
              onChanged: _setKind,
              hasFavorites: hasFavorites,
              favoritesOnly: favorites,
              onFavorites: () => _setKind(null, favoritesOnly: true),
            )
          : null,
      searchExpanded: _searchExpanded,
      query: _query,
      searchController: _searchController,
      onToggleSearch: _toggleSearch,
      onMenuSelected: (result) => Navigator.of(context).pop(result),
      onQueryChanged: (value) => setState(() => _query = value),
      onClearQuery: _clearQuery,
      onClose: () => Navigator.of(context).pop(),
    );
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth > 560 ? 520.0 : constraints.maxWidth;
            return Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                key: const Key('discovery-source-picker-panel'),
                width: width,
                height: keyboard > 0 ? constraints.maxHeight : constraints.maxHeight * .9,
                child: MotionMaterial(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      header(constraints.maxHeight),
                      if (widget.allowAllSources && keyboard == 0) allSources,
                      Expanded(
                        child: KeyedSubtree(key: ValueKey((_kind, favorites, _query.trim(), searchAll)), child: sourceList),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

String _sourceSummary(PluginSourceDescriptor source) {
  final text = source.description?.trim();
  if (text != null && text.isNotEmpty) return text;
  return SourceBranding.fallbackDescription(source.id, displayName: source.displayName) ?? '--';
}
