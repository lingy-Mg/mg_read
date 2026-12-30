/// 小说阅读器作品库弹层入口和路由生命周期。
///
/// 职责：创建详情、目录和书签标签页，并在会话变化时隔离异步更新。
/// 注意：具体内容由同一 library 的详情、目录和书签 part 负责。
part of 'text_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

extension _TextReaderLibrarySheet on _TextReaderViewState {
  Future<void> _showLibrarySheet({
    int initialIndex = 1,
    bool search = false,
  }) async {
    if (_readerLibraryVisible) return;
    _stopAutoReading();
    final routeSession = _sessionGeneration;
    final routeBookId = widget.bookId;
    final routeStore = widget.stateStore;
    bool current() =>
        _isRouteSessionCurrent(routeSession, routeBookId, store: routeStore);
    _catalogCenterRetryCount = 0;
    // A sheet keeps its own transient search and undo state. Neither belongs
    // to the next book or to the persisted last full-catalog scroll offset.
    final catalog = _CatalogView(search);
    final bookmarks = _BookmarkActions();
    // Keep controls in the bundled UI font without changing the book's font.
    final base = readerThemeData(_palette);
    final text = base.textTheme;
    final theme = base.copyWith(
      textTheme: text.copyWith(
        bodyMedium: text.bodyMedium?.copyWith(
          fontWeight: ReaderSettingsTokens.regular,
        ),
        bodyLarge: text.bodyLarge?.copyWith(
          fontWeight: ReaderSettingsTokens.regular,
        ),
        labelLarge: text.labelLarge?.copyWith(
          fontWeight: ReaderSettingsTokens.medium,
        ),
      ),
    );
    bool refreshStarted = false;
    setState(() => _readerLibraryVisible = true);
    try {
      await showModalBottomSheet<void>(
        context: context,
        sheetAnimationStyle: motionDisabled(context)
            ? AnimationStyle.noAnimation
            : null,
        isScrollControlled: true,
        enableDrag: !motionDisabled(context),
        backgroundColor: Colors.transparent,
        constraints: const BoxConstraints(maxWidth: 640),
        barrierColor: ReaderSettingsTokens.sheetBarrier(_palette),
        builder: motionOverlayBuilder(context, (sheetContext) {
          return MotionTheme(
            data: theme,
            child: StatefulBuilder(
              builder: (context, setSheetState) {
                if (!refreshStarted) {
                  refreshStarted = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) async {
                    if (!context.mounted || !current()) return;
                    await _refreshCommentSummaries();
                    if (context.mounted && current()) setSheetState(() {});
                  });
                }
                final media = MediaQuery.of(context);
                final screen = media.size.height;
                final keyboard = min(
                  media.viewInsets.bottom,
                  max(0.0, screen - 168),
                );
                final height = min(
                  screen - keyboard,
                  min(600.0, screen * (screen < 440 ? .9 : .72)),
                );
                void changeSearch(String? value) =>
                    setSheetState(() => catalog.query = value);
                return MediaQuery(
                  data: media.copyWith(
                    textScaler: media.textScaler.clamp(maxScaleFactor: 1.3),
                  ),
                  child: Padding(
                    padding: EdgeInsets.only(bottom: keyboard),
                    child: SizedBox(
                      height: height,
                      child: MotionMaterial(
                        color: _palette.panel,
                        clipBehavior: Clip.antiAlias,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(
                            ReaderSettingsTokens.sheetRadius,
                          ),
                        ),
                        child: SafeArea(
                          top: false,
                          child: DefaultTabController(
                            length: 3,
                            animationDuration: Duration.zero,
                            initialIndex: initialIndex,
                            child: PopScope(
                              canPop: catalog.query == null,
                              onPopInvokedWithResult: (didPop, _) {
                                if (!didPop && context.mounted && current()) {
                                  changeSearch(null);
                                }
                              },
                              child: Column(
                                children: [
                                  _libraryHeader(
                                    context,
                                    onDone: () {
                                      if (!current() ||
                                          !sheetContext.mounted ||
                                          ModalRoute.of(
                                                sheetContext,
                                              )?.isCurrent !=
                                              true) {
                                        return;
                                      }
                                      Navigator.of(sheetContext).pop();
                                      _setControlsVisible(false);
                                    },
                                    onTab: (index) {
                                      if (index != 1 && catalog.query != null) {
                                        changeSearch(null);
                                      }
                                    },
                                  ),
                                  Divider(
                                    color: _palette.divider,
                                    height: 1,
                                    thickness: .5,
                                  ),
                                  Expanded(
                                    child: PageStorage(
                                      bucket: _catalogPageStorageBucket,
                                      child: TabBarView(
                                        physics:
                                            const NeverScrollableScrollPhysics(),
                                        children: [
                                          _buildBookDetailTab(
                                            routeSession,
                                            routeBookId,
                                          ),
                                          _buildCatalogList(
                                            sheetContext,
                                            routeSession,
                                            routeBookId,
                                            routeStore,
                                            catalog,
                                            changeSearch,
                                          ),
                                          _buildBookmarkList(
                                            sheetContext,
                                            routeSession,
                                            routeBookId,
                                            routeStore,
                                            bookmarks,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        }),
      );
    } finally {
      if (current()) setState(() => _readerLibraryVisible = false);
    }
  }

  Widget _libraryHeader(
    BuildContext context, {
    required VoidCallback onDone,
    required ValueChanged<int> onTab,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
      child: Row(
        children: [
          Expanded(
            child: TabBar(
              onTap: onTab,
              dividerHeight: 0,
              indicatorSize: TabBarIndicatorSize.label,
              indicatorColor: _detailAccent,
              indicatorWeight: 2,
              labelPadding: const EdgeInsets.symmetric(horizontal: 2),
              labelColor: _detailAccent,
              unselectedLabelColor: _palette.secondaryText,
              labelStyle: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: ReaderSettingsTokens.medium,
                fontSize: 15,
              ),
              unselectedLabelStyle: ReaderSettingsTokens.labelStyle.copyWith(
                fontSize: 15,
              ),
              tabs: [
                for (final label in [
                  ReaderStrings.bookDetails,
                  ReaderStrings.catalog,
                  ReaderStrings.bookmarks,
                ])
                  Tab(height: 40, text: label),
              ],
            ),
          ),
          TextButton(
            key: const ValueKey('reader-library-done'),
            style: TextButton.styleFrom(
              foregroundColor: _detailAccent,
              minimumSize: const Size(54, 44),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: onDone,
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }
}
