/// Source-detail catalog presentation.
///
/// Responsibilities:
/// - Preserve source-owned neutral media groups instead of flattening them.
/// - Present grouped video episodes with a group switcher and bounded grid.
/// - Retain the existing row catalog for content without groups.
///
/// Notes:
/// - Group titles are source data and must not be rewritten as seasons or lines.
/// - Selecting an episode forwards the complete catalog so the player receives
///   the same group identities shown on the detail page.
part of 'source_content_detail_sheet.dart';

extension _SourceDetailScreenRefresh on _SourceDetailScreenState {
  Future<void> _handleShelfAction(SourceShelfAction action) async {
    final actionHandler = widget.onShelfAction;
    if (actionHandler == null) return;
    await actionHandler(action);
    if (action == SourceShelfAction.refresh && mounted) {
      _retryDetail();
    }
  }
}

class _DetailCatalogSection extends StatelessWidget {
  const _DetailCatalogSection({
    required this.catalog,
    required this.gateway,
    required this.contentId,
    required this.contentKind,
    required this.isRefreshing,
    required this.chapterTotal,
    required this.visibleChapterCount,
    required this.onLoadMore,
    required this.onChapterSelected,
    required this.onOpenUrl,
    this.tvVideoTitle,
  });

  final PluginChaptersResult catalog;
  final SourceContentGateway gateway;
  final String contentId;
  final PluginContentKind contentKind;
  final bool isRefreshing;
  final int? chapterTotal;
  final int visibleChapterCount;
  final VoidCallback? onLoadMore;
  final void Function(PluginChapterSummary, PluginChaptersResult) onChapterSelected;
  final Future<void> Function(BuildContext context, Uri? url) onOpenUrl;
  final String? tvVideoTitle;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    final hasGroups = catalog.groups.isNotEmpty;
    final isVideo = contentKind == PluginContentKind.video;
    final tv = TvModeScope.isEnabled(context);
    if (isVideo && catalog.isTorrentCatalog) {
      final releases = catalog.groups.single.episodes;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: AppSpacing.section),
          Text('选择磁力资源（${releases.length}）', style: theme.textTheme.titleLarge),
          Text('选定资源后解析种子，再选择要播放的文件。', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
          for (final entry in releases.take(visibleChapterCount))
            if (tv)
              TvFocusable(
                key: ValueKey('source-chapter-${entry.id}'),
                autofocus: entry == releases.first,
                onPressed: entry.isLocked == true ? null : () => onChapterSelected(entry, catalog),
                child: _TorrentReleaseSummary(entry),
              )
            else
              MotionListTile(
                key: ValueKey('source-chapter-${entry.id}'),
                contentPadding: EdgeInsets.zero,
                title: _TorrentReleaseSummary(entry),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: entry.isLocked == true ? null : () => onChapterSelected(entry, catalog),
              ),
          if (onLoadMore != null)
            if (tv)
              TvFocusable(onPressed: onLoadMore, child: const Text('加载更多磁力资源'))
            else
              OutlinedButton(onPressed: onLoadMore, child: const Text('加载更多磁力资源')),
        ],
      );
    }
    final loading = isRefreshing && catalog.items.isEmpty;
    final title = Text(isVideo ? '选集播放' : '目录', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700));
    final summary = Text(
      hasGroups
          ? catalog.groups.any((group) => group.deferred)
                ? '共 ${catalog.groups.length} 个分组'
                : '共 ${catalog.items.length} 集 · ${catalog.groups.length} 个分组'
          : chapterTotal == null
          ? '暂无章节'
          : '共 $chapterTotal ${isVideo ? '集' : '章'}',
      key: const Key('source-detail-catalog-summary'),
      style: (tv && !isVideo ? theme.textTheme.bodyMedium : theme.textTheme.bodySmall)?.copyWith(color: tokens.mutedText),
    );
    if (tv && hasGroups && !loading) {
      return Padding(
        padding: EdgeInsets.only(top: isVideo ? 0 : AppSpacing.compactPagePadding),
        child: _GroupedDetailCatalog(
          key: ValueKey(contentId),
          catalog: catalog,
          gateway: gateway,
          contentId: contentId,
          onEpisodeSelected: onChapterSelected,
          tvVideoTitle: tvVideoTitle,
          tvHeading: isVideo
              ? title
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title,
                    const SizedBox(height: AppSpacing.unit),
                    summary,
                  ],
                ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (tvVideoTitle == null) const SizedBox(height: AppSpacing.section),
        if (!tv && !loading)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.compact,
            runSpacing: AppSpacing.unit,
            children: [title, summary],
          )
        else
          title,
        if (loading) ...<Widget>[
          const SizedBox(height: AppSpacing.compact),
          const _DetailShimmerBlock(height: 12, widthFactor: .22),
          const SizedBox(height: AppSpacing.comfortable),
          const _DetailLoadingChapterRows(),
        ] else ...<Widget>[
          const SizedBox(height: AppSpacing.unit),
          if (tv) summary,
          if (hasGroups)
            _GroupedDetailCatalog(
              key: ValueKey(contentId),
              catalog: catalog,
              gateway: gateway,
              contentId: contentId,
              onEpisodeSelected: onChapterSelected,
            )
          else ...<Widget>[
            if (tv)
              _TvUngroupedCatalog(
                key: ValueKey(contentId),
                episodes: catalog.items,
                videoTitle: tvVideoTitle,
                onSelected: (chapter) => onChapterSelected(chapter, catalog),
              )
            else
              for (final chapter in catalog.items.take(visibleChapterCount))
                _ChapterRow(chapter: chapter, onRead: () => onChapterSelected(chapter, catalog), onOpenUrl: onOpenUrl),
            if (onLoadMore != null && !tv)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.regular),
                child: OutlinedButton(
                  key: const Key('source-detail-load-more-chapters'),
                  onPressed: onLoadMore,
                  child: const Text('加载更多章节'),
                ),
              ),
          ],
        ],
      ],
    );
  }
}

/// Website figures describe a release at the time of listing. They are
/// independent of the peers in the session opened after a user selects it.
class _TorrentReleaseSummary extends StatelessWidget {
  const _TorrentReleaseSummary(this.entry);

  final PluginChapterSummary entry;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context).textTheme;
    final facts = <Widget>[];
    final stats = <Widget>[];
    for (final attribute in entry.attributes) {
      final value = attribute.value.trim();
      if (value.isEmpty) continue;
      final key = attribute.key;
      final highlight = key == 'resolution' || key == 'size';
      final seed = key == 'seeds';
      final line = highlight || key == 'published' ? facts : stats;
      line.add(
        Text(
          highlight ? value : '${attribute.label} $value',
          style: theme.bodySmall?.copyWith(
            color: seed
                ? tokens.success
                : highlight
                ? tokens.accent
                : tokens.mutedText,
            fontWeight: highlight || seed ? FontWeight.w600 : null,
          ),
        ),
      );
    }
    if (facts.isEmpty && stats.isEmpty) return Text(entry.title);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.unit,
        children: [
          if (facts.isNotEmpty) Wrap(spacing: AppSpacing.regular, runSpacing: AppSpacing.unit, children: facts),
          Text(entry.title, style: theme.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
          if (stats.isNotEmpty) Wrap(spacing: AppSpacing.regular, runSpacing: AppSpacing.unit, children: stats),
        ],
      ),
    );
  }
}

class _GroupedDetailCatalog extends StatefulWidget {
  const _GroupedDetailCatalog({
    super.key,
    required this.catalog,
    required this.gateway,
    required this.contentId,
    required this.onEpisodeSelected,
    this.tvVideoTitle,
    this.tvHeading,
  });

  final PluginChaptersResult catalog;
  List<PluginMediaGroup> get groups => catalog.groups;
  final SourceContentGateway gateway;
  final String contentId;
  final String? tvVideoTitle;
  final Widget? tvHeading;
  final void Function(PluginChapterSummary, PluginChaptersResult) onEpisodeSelected;

  @override
  State<_GroupedDetailCatalog> createState() => _GroupedDetailCatalogState();
}

class _GroupedDetailCatalogState extends State<_GroupedDetailCatalog> {
  static const _pageSize = 24;

  late String? _selectedGroupId = widget.groups.firstOrNull?.id;
  var _visibleEpisodeCount = _pageSize;
  final _expandedEpisodeFocus = FocusNode();
  String? _expandedEpisodeId;

  @override
  void dispose() {
    _expandedEpisodeFocus.dispose();
    super.dispose();
  }

  final _loaded = <String, PluginMediaGroup>{};
  final _loading = <String>{};
  final _failed = <String>{};
  int _generation = 0;
  PluginChaptersResult get _catalog {
    final groups = [for (final group in widget.groups) _loaded[group.id] ?? group];
    return PluginChaptersResult(
      pluginId: widget.catalog.pluginId,
      sourceName: widget.catalog.sourceName,
      groups: groups,
      items: groups.expand((group) => group.episodes).toList(),
    );
  }

  Future<void> _loadGroup(String id) async {
    if (_selectedGroup?.deferred != true || !_loading.add(id)) return;
    setState(() => _failed.remove(id));
    final generation = _generation;
    try {
      final gateway = widget.gateway;
      if (gateway is! SourceChapterGroupGateway) throw StateError('Group loader unavailable.');
      final result = await (gateway as SourceChapterGroupGateway).getChapterGroup(
        pluginId: widget.catalog.pluginId,
        id: widget.contentId,
        groupId: id,
      );
      final group = result.groups.firstWhere((group) => group.id == id && !group.deferred);
      if (mounted && generation == _generation) {
        setState(() {
          _loaded[id] = group;
          while (_loaded.length > 3) {
            _loaded.remove(_loaded.keys.first);
          }
        });
      }
    } on Object {
      if (mounted && generation == _generation) setState(() => _failed.add(id));
    } finally {
      if (mounted && generation == _generation) setState(() => _loading.remove(id));
    }
  }

  @override
  void didUpdateWidget(covariant _GroupedDetailCatalog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.groups.length != widget.groups.length ||
        List.generate(widget.groups.length, (index) => index).any((index) => !identical(widget.groups[index], oldWidget.groups[index]))) {
      _generation++;
      _loaded.clear();
      _loading.clear();
      _failed.clear();
    }
    if (widget.groups.any((group) => group.id == _selectedGroupId)) return;
    _selectedGroupId = widget.groups.firstOrNull?.id;
    _visibleEpisodeCount = _pageSize;
  }

  PluginMediaGroup? get _selectedGroup {
    for (final group in widget.groups) {
      if (group.id == _selectedGroupId) return _loaded[group.id] ?? group;
    }
    return null;
  }

  void _selectGroup(String groupId) {
    if (groupId == _selectedGroupId) {
      unawaited(_loadGroup(groupId));
      return;
    }
    setState(() {
      _selectedGroupId = groupId;
      _visibleEpisodeCount = _pageSize;
    });
    unawaited(_loadGroup(groupId));
  }

  @override
  Widget build(BuildContext context) {
    final group = _selectedGroup;
    final episodes = group?.episodes ?? const <PluginChapterSummary>[];
    final visibleEpisodes = episodes.take(_visibleEpisodeCount).toList(growable: false);
    final tabs = SingleChildScrollView(
      key: const Key('source-detail-group-tabs'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final item in widget.groups)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.compact),
              child: _DetailGroupTab(
                group: _loaded[item.id] ?? item,
                selected: item.id == _selectedGroupId,
                onTap: () => _selectGroup(item.id),
                videoTab: widget.tvVideoTitle != null,
              ),
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (widget.tvHeading case final heading?)
          LayoutBuilder(
            builder: (context, bounds) {
              if (widget.tvVideoTitle == null && bounds.maxWidth < 480 * MediaQuery.textScalerOf(context).scale(1)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    heading,
                    const SizedBox(height: AppSpacing.regular),
                    tabs,
                  ],
                );
              }
              return Row(
                children: [
                  heading,
                  const SizedBox(width: 20),
                  Expanded(child: tabs),
                ],
              );
            },
          )
        else ...[
          const SizedBox(height: AppSpacing.regular),
          tabs,
          const SizedBox(height: AppSpacing.regular),
        ],
        if (group?.deferred == true)
          Padding(
            padding: const EdgeInsets.all(AppSpacing.regular),
            child: _loading.contains(group!.id)
                ? const Center(child: MotionCircularProgressIndicator())
                : TextButton(onPressed: () => _loadGroup(group.id), child: Text(_failed.contains(group.id) ? '加载失败，点击重试' : '加载该线路')),
          )
        else if (group == null || episodes.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.section),
            child: Text(
              '该分组暂无可播放选集',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText),
            ),
          )
        else if (TvModeScope.isEnabled(context))
          _TvDetailEpisodes(
            episodes: visibleEpisodes,
            groupId: group.id,
            videoTitle: widget.tvVideoTitle,
            focusedEpisodeId: _expandedEpisodeId,
            episodeFocusNode: _expandedEpisodeFocus,
            onSelected: (episode) => widget.onEpisodeSelected(episode, _catalog),
          )
        else
          ListView.separated(
            key: ValueKey<String>('source-detail-episode-list-${group.id}'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: visibleEpisodes.length,
            separatorBuilder: (context, index) =>
                Divider(height: 1, indent: AppSpacing.minimumTouchTarget, color: AppThemeTokens.of(context).divider),
            itemBuilder: (context, index) {
              final episode = visibleEpisodes[index];
              final tokens = AppThemeTokens.of(context);
              final theme = Theme.of(context);
              return MotionListTile(
                key: ValueKey<String>('source-detail-episode-${group.id}-${episode.id}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.unit),
                minLeadingWidth: 34,
                minVerticalPadding: AppSpacing.unit,
                leading: Text(
                  '${index + 1}'.padLeft(2, '0'),
                  style: theme.textTheme.labelMedium?.copyWith(color: tokens.mutedText, fontWeight: FontWeight.w600),
                ),
                title: Text(episode.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                titleTextStyle: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                trailing: Icon(Icons.play_circle_outline_rounded, color: tokens.accent),
                onTap: () => widget.onEpisodeSelected(episode, _catalog),
              );
            },
          ),
        if (episodes.length > visibleEpisodes.length)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.regular),
            child: OutlinedButton(
              key: const Key('source-detail-load-more-group-episodes'),
              onPressed: () {
                final nextId = episodes[_visibleEpisodeCount].id;
                setState(() {
                  _expandedEpisodeId = nextId;
                  _visibleEpisodeCount = math.min(_visibleEpisodeCount + _pageSize, episodes.length);
                });
                if (TvModeScope.isEnabled(context)) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _selectedGroupId == group?.id && _expandedEpisodeId == nextId) requestTvFocus(_expandedEpisodeFocus);
                  });
                }
              },
              child: const Text('显示更多选集'),
            ),
          ),
      ],
    );
  }
}

class _DetailGroupTab extends StatelessWidget {
  const _DetailGroupTab({required this.group, required this.selected, required this.onTap, this.videoTab = false});

  final PluginMediaGroup group;
  final bool selected;
  final VoidCallback onTap;
  final bool videoTab;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    if (TvModeScope.isEnabled(context)) {
      final count = group.deferred ? '待加载' : '${group.episodes.length}${videoTab ? '集' : ''}';
      final label = Text('${group.title} · $count', style: theme.textTheme.titleSmall);
      return TvFocusable(
        key: ValueKey('source-detail-group-${group.id}'),
        selected: selected,
        onPressed: onTap,
        backgroundColor: videoTab ? Colors.transparent : null,
        child: videoTab
            ? DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: selected ? tokens.accent : Colors.transparent, width: 3)),
                ),
                child: Padding(padding: const EdgeInsets.only(bottom: 4), child: label),
              )
            : label,
      );
    }
    return Semantics(
      button: true,
      selected: selected,
      label: '${group.title}，${group.episodes.length} 集',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
        child: MotionMaterial(
          key: ValueKey<String>('source-detail-group-${group.id}'),
          color: selected ? tokens.accentSoft : tokens.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: selected ? tokens.accent : tokens.divider),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    group.title,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: selected ? tokens.accent : theme.colorScheme.onSurface,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.compact),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: selected ? tokens.accent.withValues(alpha: .14) : tokens.mutedSurface,
                      borderRadius: AppRadii.pill,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      child: Text(
                        group.deferred ? '待加载' : '${group.episodes.length}',
                        style: theme.textTheme.labelSmall?.copyWith(color: selected ? tokens.accent : tokens.mutedText),
                      ),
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
