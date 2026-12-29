/// TV discovery is a source chooser. Selecting a source updates the outer
/// navigation while keeping this chooser mounted and its remote focus stable.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';
import 'package:mg_read/shared/presentation/widgets/tv_search_shortcuts.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

import '../application/discovery_page_state.dart';
import 'widgets/tv_source_filters.dart';
import 'widgets/tv_source_summary.dart';

class TvDiscoverySourcesPage extends StatefulWidget {
  const TvDiscoverySourcesPage({
    required this.state,
    required this.onSelected,
    required this.onDestinationRequested,
    required this.onRefresh,
    this.onSearch,
    this.onManage,
    super.key,
  });
  final DiscoveryPageState state;
  final ValueChanged<String> onSelected;
  final ValueChanged<AppNavigationDestination> onDestinationRequested;
  final VoidCallback onRefresh;
  final VoidCallback? onSearch;
  final VoidCallback? onManage;

  @override
  State<TvDiscoverySourcesPage> createState() => _TvDiscoverySourcesPageState();
}

class _TvDiscoverySourcesPageState extends State<TvDiscoverySourcesPage> {
  PluginContentKind? _kind;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final kind = _kind;
    final visible = kind == null
        ? state.sources
        : state.sources.where((source) => source.contentKinds.contains(kind)).toList(growable: false);
    final loading = state.status == DiscoveryPageStatus.loadingSources || state.status == DiscoveryPageStatus.loadingContent;
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final scaler = MediaQuery.textScalerOf(context);
    final singleRow = width >= scaler.scale(1140);
    final title = Text('选择数据源', style: theme.textTheme.titleLarge);
    final filters = TvSourceFilters(sources: state.sources, selected: kind, onChanged: (value) => setState(() => _kind = value));
    final page = TvFocusRegion(
      child: MotionScaffold(
        key: const Key('tv-discovery-sources'),
        appBar: AppBottomNavigation(selected: AppNavigationDestination.discover, onSelected: widget.onDestinationRequested),
        body: SafeArea(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 24 * TvLayout.of(context).insetFactor),
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          if (singleRow) ...[title, const SizedBox(width: 24), Expanded(child: filters)] else Expanded(child: title),
                          if (widget.onManage != null) ...[
                            TvFocusable(
                              onPressed: widget.onManage,
                              child: width >= 800
                                  ? const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [Icon(Icons.tune_rounded), SizedBox(width: 8), Text('管理数据源')],
                                    )
                                  : const Icon(Icons.tune_rounded, semanticLabel: '管理数据源'),
                            ),
                            const SizedBox(width: 12),
                          ],
                          if (widget.onSearch != null)
                            TvDiscoverySearchAction(onPressed: widget.onSearch!, compact: width < scaler.scale(400)),
                        ],
                      ),
                      if (!singleRow) ...[const SizedBox(height: 6), filters],
                      const SizedBox(height: 6),
                      if (loading) const MotionLinearProgressIndicator() else Divider(height: 4, color: tokens.divider),
                      const SizedBox(height: 8),
                      if (state.error != null) ...[
                        const Text('数据源加载失败，请重试。'),
                        TvFocusable(onPressed: widget.onRefresh, child: const Text('重试')),
                      ],
                      if (visible.isEmpty && !loading && state.error == null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 40),
                          child: Text(
                            '暂无${kind?.label ?? ''}数据源',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(color: tokens.mutedText),
                          ),
                        ),
                    ],
                  ),
                ),
                // 只为视口附近的行加载图标。每行按实际内容增高，留出大字号和多类型标签的空间。
                SliverLayoutBuilder(
                  builder: (context, constraints) {
                    const gap = 8.0;
                    final columnWidth = 120 + MediaQuery.textScalerOf(context).scale(160);
                    final columns = ((constraints.crossAxisExtent + gap) / columnWidth).floor().clamp(1, 8);
                    final width = (constraints.crossAxisExtent - (columns - 1) * gap) / columns;
                    return SliverList.builder(
                      itemCount: (visible.length / columns).ceil(),
                      itemBuilder: (context, index) => Padding(
                        padding: const EdgeInsets.only(bottom: gap),
                        child: Row(
                          spacing: gap,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final source in visible.skip(index * columns).take(columns))
                              SizedBox(
                                key: ValueKey(source.id),
                                width: width,
                                child: TvFocusable(
                                  key: ValueKey('tv-source-choice-${source.id}'),
                                  selected: source.id == state.selectedSourceId,
                                  padding: EdgeInsets.zero,
                                  onPressed: () => widget.onSelected(source.id),
                                  child: TvSourceSummary(source: source, selected: source.id == state.selectedSourceId),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return TvSearchShortcuts(onSearch: widget.onSearch, onRefresh: loading ? null : widget.onRefresh, child: page);
  }
}

/// Search remains available even while the TV source list is empty or loading.
class TvDiscoverySearchAction extends StatelessWidget {
  const TvDiscoverySearchAction({required this.onPressed, this.compact = false, super.key});

  final VoidCallback onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) => TvFocusable(
    key: const Key('discovery-search-action'),
    onPressed: onPressed,
    child: compact
        ? const Icon(Icons.search_rounded, semanticLabel: '全局搜索')
        : const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.search_rounded), SizedBox(width: 8), Text('全局搜索')]),
  );
}
