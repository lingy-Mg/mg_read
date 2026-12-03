/// TV 搜索两栏组合。沿用页面控制器、搜索历史与手机输入会话，不创建第二套请求状态。
/// 输入区固定；来源和建议、搜索结果各自滚动，切换来源或重试仍由应用层管理。
part of 'search_page.dart';

extension _TvQueryKeyboard on _SearchTopBar {
  Future<void> _openTvKeyboard(BuildContext context) async {
    final action = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: motionOverlayBuilder(
        context,
        (dialog) => MotionDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('遥控键盘', style: Theme.of(dialog).textTheme.titleLarge),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: queryController,
                    builder: (context, value, _) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        value.text.isEmpty ? '输入影片、演员或关键词' : value.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final key in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'.split(''))
                        TvFocusable(
                          autofocus: key == 'A',
                          label: key,
                          onPressed: () => _editKeyword(key),
                          child: SizedBox(width: 22, child: Text(key, textAlign: TextAlign.center)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      TvFocusable(onPressed: () => Navigator.pop(dialog, 'ime'), child: const Text('系统输入法')),
                      TvFocusable(onPressed: () => _editKeyword(' '), child: const Text('空格')),
                      TvFocusable(onPressed: () => _editKeyword(''), child: const Text('退格')),
                      TvFocusable(onPressed: () => Navigator.pop(dialog, 'search'), child: const Text('搜索')),
                      TvFocusable(onPressed: () => Navigator.pop(dialog), child: const Text('返回')),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'ime') queryFocusNode.requestFocus();
    if (action == 'search' && queryController.text.trim().isNotEmpty) onSearch();
  }

  void _editKeyword(String insert) {
    final value = queryController.value;
    final selection = value.selection;
    var start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : start;
    if (insert.isEmpty && start == end && start > 0) {
      start -= value.text.substring(0, start).characters.last.length;
    }
    queryController.value = TextEditingValue(
      text: value.text.replaceRange(start, end, insert),
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
  }
}

extension _TvSearchLayout on _SearchPageState {
  Widget _buildTvSearch(SearchPageState state, SearchPageController controller, Widget results) => TvFocusRegion(
    child: MotionScaffold(
      appBar: SourcePreviewScope.active(context)
          ? null
          : AppBottomNavigation(selected: AppNavigationDestination.search, onSelected: widget.onDestinationRequested),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppSpacing.contentMaxWidth),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
                  child: _SearchTopBar(
                    queryController: _queryController,
                    queryFocusNode: _queryFocusNode,
                    submitFocusNode: _submitFocusNode,
                    isSearching: state.status == SearchPageStatus.searching,
                    onSearch: () => _search(controller),
                    onCancel: controller.cancelSearch,
                    onClear: _clearQuery,
                  ),
                ),
                AnimatedBuilder(
                  animation: _companionText,
                  builder: (context, _) => _companionText.active
                      ? Padding(
                          padding: EdgeInsets.all(8),
                          child: Semantics(liveRegion: true, child: Text('手机正在输入，提交后搜索。')),
                        )
                      : const SizedBox.shrink(),
                ),
                Expanded(
                  child: TvDiscoveryWorkspace(
                    key: const Key('tv-search-workspace'),
                    sidebarFraction: .27,
                    sidebar: SingleChildScrollView(
                      key: const Key('tv-search-sidebar'),
                      padding: const EdgeInsets.all(4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _SearchPageHeader(onSourceManagementRequested: widget.onSourceManagementRequested),
                          const SizedBox(height: 24),
                          Text('最近搜索', style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 12),
                          if (_history.isEmpty) const Text('暂无历史关键词'),
                          for (final value in _history)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: TvFocusable(
                                key: ValueKey('tv-search-history-$value'),
                                onPressed: () => _selectSuggestion(value, controller),
                                child: Text(value, maxLines: 2, overflow: TextOverflow.ellipsis),
                              ),
                            ),
                          if (_history.isNotEmpty)
                            TvFocusable(key: const Key('search-history-clear'), onPressed: _clearHistory, child: const Text('清空搜索历史')),
                          if (state.hotSearches.isNotEmpty) ...[
                            const SizedBox(height: 24),
                            Text('热门搜索', style: Theme.of(context).textTheme.titleMedium),
                            const SizedBox(height: 12),
                            for (var index = 0; index < state.hotSearches.length; index++)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: TvFocusable(
                                  key: ValueKey('search-hot-${index + 1}'),
                                  onPressed: () => _selectSuggestion(state.hotSearches[index].query, controller),
                                  child: Text(
                                    '${index + 1}  ${state.hotSearches[index].query}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            TvFocusable(
                              key: const Key('search-hot-refresh'),
                              onPressed: () => unawaited(controller.refreshSuggestions()),
                              child: const Text('换一换'),
                            ),
                          ],
                        ],
                      ),
                    ),
                    child: ListView(
                      key: const Key('search-page-scroll'),
                      controller: _scrollController,
                      padding: const EdgeInsets.all(20),
                      children: [results],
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
