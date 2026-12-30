/// 小说阅读器目录面板的列表和当前章节定位。
///
/// 职责：渐进显示目录、章节状态，并将当前章节移入可视区域。
/// 注意：目录与滚动状态由 _TextReaderViewState 持有，异步回调校验会话。
part of 'text_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

// The virtual list and the jump-to-current action must agree on row geometry.
({bool stacked, double extent}) _catalogLayout(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  final title = scaler.scale(14.5);
  final stacked = MediaQuery.sizeOf(context).width < title * 15;
  final metadata = stacked ? max(32.0, scaler.scale(11.5) * 1.5) : 0.0;
  return (stacked: stacked, extent: max(54.0, title * 1.5 + metadata + 12));
}

const double _catalogListTopPadding = 8;
const double _catalogScrollbarThickness = 18;
const double _catalogScrollbarMinThumbLength = 52;
const double _catalogListHorizontalPadding = 8;
const double _catalogScrollbarSafetyPadding = 20;
const double _catalogTileHorizontalPadding = 6;

class _CatalogView {
  _CatalogView(bool search) : query = search ? '' : null;
  String? query;
  bool completionStarted = false;
  bool get filtering => query?.trim().isNotEmpty == true;
}

extension _TextReaderLibraryCatalog on _TextReaderViewState {
  Widget _buildCatalogList(
    BuildContext sheetContext,
    int routeSession,
    String routeBookId,
    TextReaderStateStore routeStore,
    _CatalogView view,
    ValueChanged<String?> changeSearch,
  ) {
    bool current() =>
        sheetContext.mounted &&
        _isRouteSessionCurrent(routeSession, routeBookId, store: routeStore);
    void open(ReaderChapterInfo chapter) {
      if (!current() || ModalRoute.of(sheetContext)?.isCurrent != true) return;
      Navigator.of(sheetContext).pop();
      unawaited(
        _openChapter(
          chapter.id,
          dismissControls: true,
          showLoadingOverlay: true,
        ),
      );
    }

    void locate() {
      if (!current()) return;
      _centeredCatalogChapterId = null;
      _catalogCenterRetryCount = 0;
      _centerCurrentCatalogChapterInView(
        sheetContext: sheetContext,
        routeSession: routeSession,
        routeBookId: routeBookId,
        routeStore: routeStore,
      );
    }

    // The host applies directional navigation to the reader, not the sheet route.
    final directional =
        MediaQuery.navigationModeOf(context) == NavigationMode.directional;
    Widget buildList() => ValueListenableBuilder<int>(
      valueListenable: _catalogRevision,
      builder: (BuildContext context, int revision, Widget? child) {
        if (!current()) return const SizedBox.shrink();
        final currentChapterId = _content?.chapterId;
        final query = view.query?.trim().toLowerCase() ?? '';
        final number = int.tryParse(query);
        // Index before filtering, so a result keeps its logical chapter number
        // even if the host split a long chapter into continuation segments.
        final logical = _catalog
            .where((chapter) => !chapter.isContinuation)
            .indexed;
        final results = logical
            .where((entry) {
              if (query.isEmpty) return true;
              if (number != null) return entry.$1 + 1 == number;
              return entry.$2.title.toLowerCase().contains(query);
            })
            .toList(growable: false);
        final String? currentLogicalChapterId = _logicalCatalogChapterId(
          currentChapterId,
        );
        if (!view.completionStarted) {
          view.completionStarted = true;
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            if (!_isRouteSessionCurrent(
              routeSession,
              routeBookId,
              store: routeStore,
            )) {
              return;
            }
            final Future<void> catalogCompletion = _loadCompleteCatalog(
              notify: false,
            );
            await catalogCompletion;
            if (!context.mounted || !current() || view.filtering) return;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (view.filtering || !context.mounted) return;
              _centerCurrentCatalogChapterInView(
                sheetContext: sheetContext,
                routeSession: routeSession,
                routeBookId: routeBookId,
                routeStore: routeStore,
              );
            });
          });
        }
        final searchActive = view.query != null;
        final layout = _catalogLayout(context);
        final incomplete = _catalogHasMore || _catalogLoading;
        final toolbar = _catalogToolbar(
          compact: layout.stacked,
          searching: searchActive,
          changeSearch: changeSearch,
          locate: locate,
          onSubmit: () {
            if (view.filtering &&
                results.length == 1 &&
                (!incomplete || number != null)) {
              open(results.first.$2);
            }
          },
        );
        Widget panel(Widget list) => Column(
          children: [
            toolbar,
            if (searchActive && incomplete)
              Text(
                '仅搜索已加载章节',
                style: TextStyle(fontSize: 12, color: _palette.secondaryText),
              ),
            Expanded(child: list),
          ],
        );
        if (results.isEmpty && !incomplete && view.filtering) {
          return panel(
            Center(
              child: SingleChildScrollView(
                child: ReaderPanelMessage(
                  palette: _palette,
                  icon: Icons.search_rounded,
                  title: '没有匹配的章节',
                  detail: '试试输入章节序号或更短的章名',
                ),
              ),
            ),
          );
        }
        if (results.isEmpty && !incomplete) {
          return panel(
            Center(
              child: SingleChildScrollView(
                child: ReaderPanelMessage(
                  icon: Icons.menu_book_outlined,
                  title: ReaderStrings.noChapters,
                  palette: _palette,
                ),
              ),
            ),
          );
        }
        if (currentChapterId != null &&
            !view.filtering &&
            _centeredCatalogChapterId != currentChapterId) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (view.filtering || !context.mounted) return;
            _centerCurrentCatalogChapterInView(
              sheetContext: sheetContext,
              routeSession: routeSession,
              routeBookId: routeBookId,
              routeStore: routeStore,
            );
          });
        }
        final list = ScrollConfiguration(
          // Rebuild stale sliver geometry without changing book PageStorage.
          key: ValueKey<(int, bool)>((_catalog.length, _catalogHasMore)),
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: ListView.builder(
            key: view.filtering
                ? ValueKey('filtered-$query')
                : PageStorageKey<String>('reader-catalog-scroll-$routeBookId'),
            controller: view.filtering ? null : _catalogScrollController,
            primary: false,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(
              _catalogListHorizontalPadding,
              _catalogListTopPadding,
              _catalogScrollbarSafetyPadding,
              20,
            ),
            itemExtent: layout.extent,
            itemCount: results.length + (incomplete ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == results.length) {
                return Center(
                  child: TextButton(
                    onPressed: _catalogLoading
                        ? null
                        : () {
                            if (current()) {
                              unawaited(_loadCompleteCatalog(notify: false));
                            }
                          },
                    child: Text(
                      _catalogLoading
                          ? ReaderStrings.loading
                          : ReaderStrings.loadMoreChapters,
                    ),
                  ),
                );
              }
              final (logicalIndex, chapter) = results[index];
              final bool isCurrentChapter =
                  chapter.id == currentLogicalChapterId;
              final ReaderChapterState? refreshedState =
                  _chapterAccessCoordinator?.snapshot.states[chapter.id];
              final ReaderChapterAvailability availability =
                  refreshedState == null
                  ? chapter.availability
                  : refreshedState.availability;
              final int? wordCount = refreshedState == null
                  ? chapter.wordCount
                  : refreshedState.wordCount;
              final bool hasBeenRead = refreshedState == null
                  ? chapter.hasBeenRead
                  : refreshedState.hasBeenRead;
              final bool stateLoading =
                  _chapterAccessCoordinator?.snapshot.loading == true;
              final Color? chapterBackground = isCurrentChapter
                  ? _palette.accent.withValues(alpha: .07)
                  : null;
              final Color chapterTextColor = isCurrentChapter
                  ? ReaderSettingsTokens.accentText(_palette)
                  : hasBeenRead
                  ? _palette.secondaryText
                  : _palette.text;
              final title = Text(
                chapter.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: isCurrentChapter ? 14.5 : 14,
                  fontWeight: isCurrentChapter
                      ? ReaderSettingsTokens.titleStyle.fontWeight
                      : ReaderSettingsTokens.regular,
                  color: chapterTextColor,
                  height: 1.4,
                ),
              );
              final badge = ReaderChapterStateBadge(
                availability: availability,
                wordCount: wordCount,
                hasBeenRead: hasBeenRead,
                loading: stateLoading && refreshedState == null,
                palette: _palette,
                onRetry: availability == ReaderChapterAvailability.failed
                    ? () => unawaited(
                        _refreshLoadedChapterStates(
                          chapterId: chapter.id,
                          force: true,
                        ),
                      )
                    : null,
              );
              final count = wordCount == null || wordCount < 0
                  ? null
                  : Text(
                      ReaderChapterStateStrings.wordCount(wordCount),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        color: isCurrentChapter
                            ? chapterTextColor
                            : _palette.secondaryText,
                        fontSize: 11.5,
                        height: 1.4,
                        fontWeight: isCurrentChapter
                            ? ReaderSettingsTokens.medium
                            : ReaderSettingsTokens.regular,
                      ),
                    );
              return MotionMaterial(
                type: MaterialType.transparency,
                borderRadius: const BorderRadius.all(Radius.circular(14)),
                clipBehavior: Clip.antiAlias,
                child: MotionListTile(
                  key: ValueKey<String>('reader-catalog-chapter-${chapter.id}'),
                  autofocus: directional && isCurrentChapter,
                  focusColor: directional
                      ? _palette.accent.withValues(alpha: .25)
                      : null,
                  dense: true,
                  visualDensity: const VisualDensity(vertical: -2),
                  minTileHeight: layout.extent,
                  minLeadingWidth: 32,
                  horizontalTitleGap: 9,
                  minVerticalPadding: 0,
                  titleAlignment: ListTileTitleAlignment.center,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: _catalogTileHorizontalPadding,
                    vertical: 2,
                  ),
                  tileColor: chapterBackground,
                  hoverColor: motionDisabled(context)
                      ? Colors.transparent
                      : _palette.accent.withValues(alpha: .08),
                  selected: isCurrentChapter,
                  selectedColor: _palette.accent,
                  selectedTileColor: chapterBackground,
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(14)),
                  ),
                  leading: ReaderChapterIndex(
                    number: logicalIndex + 1,
                    current: isCurrentChapter,
                    palette: _palette,
                  ),
                  title: layout.stacked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            title,
                            Row(
                              children: [
                                badge,
                                if (count != null) ...[
                                  const SizedBox(width: 10),
                                  Flexible(child: count),
                                ],
                              ],
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(child: title),
                            const SizedBox(width: 8),
                            badge,
                          ],
                        ),
                  trailing: layout.stacked || count == null
                      ? null
                      : SizedBox(
                          width: max(
                            54,
                            MediaQuery.textScalerOf(context).scale(11.5) * 4,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: count,
                          ),
                        ),
                  onTap: () => open(chapter),
                ),
              );
            },
          ),
        );
        // Search gets a separate list. Its short-term offsets must never
        // overwrite the full directory's remembered page position.
        if (view.filtering) return panel(list);
        return panel(
          RawScrollbar(
            fadeDuration: motionDisabled(context)
                ? Duration.zero
                : const Duration(milliseconds: 300),
            timeToFade: motionDisabled(context)
                ? Duration.zero
                : const Duration(milliseconds: 600),
            key: const ValueKey('reader-catalog-scrollbar'),
            controller: _catalogScrollController,
            thumbVisibility: true,
            interactive: true,
            thickness: _catalogScrollbarThickness,
            shape: const ReaderCatalogThumb(),
            minThumbLength: _catalogScrollbarMinThumbLength,
            minOverscrollLength: _catalogScrollbarMinThumbLength,
            mainAxisMargin: 8,
            crossAxisMargin: 2,
            thumbColor: _palette.secondaryText.withValues(alpha: .5),
            child: list,
          ),
        );
      },
    );
    final ReaderChapterAccessCoordinator? coordinator =
        _chapterAccessCoordinator;
    if (coordinator == null) return buildList();
    return AnimatedBuilder(
      animation: coordinator,
      builder: (BuildContext context, Widget? child) => buildList(),
    );
  }

  Widget _catalogToolbar({
    required bool compact,
    required bool searching,
    required ValueChanged<String?> changeSearch,
    required VoidCallback locate,
    required VoidCallback onSubmit,
  }) {
    void refresh() => unawaited(_refreshBookFromHost());
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 10, 2),
      child: Row(
        children: [
          Expanded(
            child: searching
                ? TextField(
                    key: const ValueKey('reader-catalog-search'),
                    autofocus: true,
                    style: TextStyle(fontSize: 14, color: _palette.text),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: '输入章名或序号',
                      isDense: true,
                      filled: true,
                      fillColor: ReaderSettingsTokens.mutedControl(_palette),
                      border: OutlineInputBorder(
                        borderSide: BorderSide.none,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    onChanged: changeSearch,
                    onSubmitted: (_) => onSubmit(),
                  )
                : TextButton.icon(
                    key: const ValueKey('reader-catalog-search-open'),
                    onPressed: () => changeSearch(''),
                    style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      foregroundColor: _palette.secondaryText,
                      backgroundColor: ReaderSettingsTokens.mutedControl(
                        _palette,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    icon: const Icon(Icons.search_rounded, size: 19),
                    label: const Text('查找章节'),
                  ),
          ),
          const SizedBox(width: 6),
          if (searching)
            TextButton(
              onPressed: () => changeSearch(null),
              style: TextButton.styleFrom(foregroundColor: _detailAccent),
              child: const Text('取消'),
            )
          else ...[
            if (compact)
              _topAction(
                'reader-catalog-locate',
                '当前章',
                Icons.my_location_rounded,
                locate,
              )
            else
              TextButton.icon(
                key: const ValueKey('reader-catalog-locate'),
                icon: const Icon(Icons.my_location_rounded, size: 17),
                label: const Text('当前章'),
                onPressed: locate,
                style: TextButton.styleFrom(
                  foregroundColor: _detailAccent,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            if (widget.extensions.bookRefreshCapability != null)
              if (_bookRefreshLoading)
                const SizedBox.square(
                  dimension: 44,
                  child: Center(
                    child: SizedBox.square(
                      dimension: 18,
                      child: MotionCircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else
                _topAction(
                  'reader-refresh-book-目录',
                  ReaderStrings.refreshBook,
                  Icons.sync_rounded,
                  refresh,
                ),
          ],
        ],
      ),
    );
  }

  void _centerCurrentCatalogChapterInView({
    required BuildContext sheetContext,
    required int routeSession,
    required String routeBookId,
    required TextReaderStateStore routeStore,
  }) {
    if (!_isRouteSessionCurrent(routeSession, routeBookId, store: routeStore)) {
      return;
    }
    final String? currentChapterId = _content?.chapterId;
    final String? chapterId = _logicalCatalogChapterId(currentChapterId);
    if (chapterId == null || chapterId == _centeredCatalogChapterId) {
      return;
    }
    final int chapterIndex = _catalog
        .where((chapter) => !chapter.isContinuation)
        .toList(growable: false)
        .indexWhere((ReaderChapterInfo chapter) => chapter.id == chapterId);
    if (_catalogLoading ||
        chapterIndex < 0 ||
        !sheetContext.mounted ||
        _catalogScrollController.positions.length != 1) {
      return;
    }
    final ScrollPosition position = _catalogScrollController.position;
    final extent = _catalogLayout(sheetContext).extent;
    final double minimumVisibleOffset =
        (_catalogListTopPadding +
                (chapterIndex + 1) * extent -
                position.viewportDimension)
            .clamp(0, double.infinity);
    if (position.maxScrollExtent + 1 < minimumVisibleOffset) {
      // Retry after layout catches up with the completed catalog.
      if (_catalogCenterRetryCount >= 3) return;
      _catalogCenterRetryCount++;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _centerCurrentCatalogChapterInView(
          sheetContext: sheetContext,
          routeSession: routeSession,
          routeBookId: routeBookId,
          routeStore: routeStore,
        );
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    _catalogCenterRetryCount = 0;
    final double centeredOffset =
        _catalogListTopPadding +
        chapterIndex * extent -
        (position.viewportDimension - extent) / 2;
    _catalogScrollController.jumpTo(
      centeredOffset.clamp(0, position.maxScrollExtent),
    );
    _centeredCatalogChapterId = chapterId;
  }

  String? _logicalCatalogChapterId(String? currentChapterId) {
    if (currentChapterId == null) return null;
    final int physicalIndex = _catalog.indexWhere(
      (chapter) => chapter.id == currentChapterId,
    );
    if (physicalIndex < 0 || !_catalog[physicalIndex].isContinuation) {
      return currentChapterId;
    }
    for (var index = physicalIndex - 1; index >= 0; index--) {
      if (!_catalog[index].isContinuation) return _catalog[index].id;
    }
    return _catalog.where((chapter) => !chapter.isContinuation).firstOrNull?.id;
  }
}
