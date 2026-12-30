/// 漫画阅读器的评论、书签和设置模态面板。
///
/// 职责：渲染会话内弹层，并用会话世代隔离异步回调。
/// 注意：不持有独立持久状态；会话关闭时由视图关闭活动弹层。
part of 'comic_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

extension _ComicReaderSheets on _ComicReaderViewState {
  void _showImageComments(ReaderCommentTarget target, ReaderPalette palette) {
    final ReaderCommentFeed? feed = widget.commentFeed;
    if (feed == null ||
        target.bookId != widget.bookId ||
        target.chapterId == null ||
        target.chapterId!.trim().isEmpty ||
        target.imageId == null ||
        target.imageId!.trim().isEmpty ||
        target.paragraphId != null) {
      return;
    }
    final int session = _sessionGeneration;
    final String bookId = widget.bookId;
    final ComicReaderDataSource source = widget.dataSource;
    final ComicReaderStateStore store = widget.stateStore;
    final int sheetGeneration = _beginSheet();
    final Future<void> sheet = showReaderCommentsSheet(
      context: context,
      feed: feed,
      target: target,
      palette: palette,
      title: ReaderCommentStrings.title,
      onLoadError: (Object error) {
        if (_isSession(session, bookId, source, store) &&
            identical(feed, widget.commentFeed)) {
          unawaited(_reportFailure(_asFailure(error, ReaderFailureKind.data)));
        }
      },
      onSheetBuilt: (BuildContext context) =>
          _captureSheetContext(context, sheetGeneration),
    );
    unawaited(sheet.whenComplete(() => _finishSheet(sheetGeneration)));
  }

  int _beginSheet() {
    _dismissSessionSheet();
    return ++_sheetGeneration;
  }

  void _captureSheetContext(BuildContext context, int generation) {
    if (generation == _sheetGeneration && !_disposed) {
      _activeSheetContext = context;
      return;
    }
    _popSheetAfterFrame(context);
  }

  void _finishSheet(int generation) {
    if (generation == _sheetGeneration) _activeSheetContext = null;
  }

  void _dismissSessionSheet() {
    _sheetGeneration++;
    final BuildContext? context = _activeSheetContext;
    _activeSheetContext = null;
    if (context != null) _popSheetAfterFrame(context);
  }

  void _popSheetAfterFrame(BuildContext sheetContext) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _closeSheet(sheetContext);
    });
  }

  // A sheet stays mounted while it animates out. A second callback must
  // never close the book or a different sheet that has taken its place.
  bool _closeSheet(BuildContext sheetContext) {
    if (!sheetContext.mounted ||
        ModalRoute.of(sheetContext)?.isCurrent != true) {
      return false;
    }
    Navigator.of(sheetContext).pop();
    return true;
  }

  void _showBookmarks() {
    final int session = _sessionGeneration;
    final String bookId = widget.bookId;
    final ComicReaderDataSource source = widget.dataSource;
    final ComicReaderStateStore store = widget.stateStore;
    bool isCurrent() => _isSession(session, bookId, source, store);
    final int sheetGeneration = _beginSheet();
    _setControlsVisible(false);
    const palette = _comicPalette;
    final Future<void> sheet = showModalBottomSheet<void>(
      enableDrag: !motionDisabled(context),
      context: context,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 640),
      backgroundColor: palette.panel,
      barrierColor: ReaderSettingsTokens.sheetBarrier(palette),
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(ReaderSettingsTokens.sheetRadius),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      builder: motionOverlayBuilder(context, (BuildContext context) {
        _captureSheetContext(context, sheetGeneration);
        return _darkSheet(
          SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * .7,
              child: Column(
                children: <Widget>[
                  _sheetHeader(
                    ComicReaderStrings.bookmarks,
                    onClose: () => _closeSheet(context),
                  ),
                  Divider(height: 1, color: palette.divider),
                  Expanded(
                    child: _bookmarks.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              child: ReaderPanelMessage(
                                palette: palette,
                                icon: Icons.bookmark_outline_rounded,
                                title: ComicReaderStrings.noBookmarks,
                                detail: '阅读时点顶部的书签图标，保存当前画面',
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemCount: _bookmarks.length,
                            itemBuilder: (BuildContext context, int index) {
                              final ComicReaderBookmark bookmark =
                                  _bookmarks[index];
                              return MotionListTile(
                                minTileHeight: 56,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                contentPadding: const EdgeInsets.fromLTRB(
                                  12,
                                  4,
                                  0,
                                  4,
                                ),
                                minLeadingWidth: 18,
                                horizontalTitleGap: 8,
                                leading: Icon(
                                  Icons.bookmark_rounded,
                                  size: 18,
                                  color: palette.accent,
                                ),
                                title: Text(
                                  bookmark.chapterTitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: ReaderSettingsTokens.labelStyle,
                                ),
                                subtitle: Text(
                                  ComicReaderStrings.imageProgress(
                                    bookmark.imageId,
                                    (bookmark.imageFraction * 100).round(),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: palette.secondaryText,
                                    fontSize: 12,
                                    fontWeight: ReaderSettingsTokens.regular,
                                  ),
                                ),
                                trailing: MotionIconButtonSurface(
                                  child: IconButton(
                                    tooltip: ComicReaderStrings.removeBookmark,
                                    color: palette.secondaryText,
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                    ),
                                    onPressed: () {
                                      if (!_closeSheet(context) ||
                                          !isCurrent()) {
                                        return;
                                      }
                                      unawaited(_removeBookmark(bookmark));
                                    },
                                  ),
                                ),
                                onTap: () {
                                  if (!_closeSheet(context) || !isCurrent()) {
                                    return;
                                  }
                                  unawaited(_openBookmark(bookmark));
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      }),
    );
    unawaited(sheet.whenComplete(() => _finishSheet(sheetGeneration)));
  }

  Future<void> _openBookmark(ComicReaderBookmark bookmark) async {
    await _openChapterById(
      bookmark.chapterId,
      restore: ComicReaderProgress(
        chapterId: bookmark.chapterId,
        imageId: bookmark.imageId,
        imageFraction: bookmark.imageFraction,
      ),
    );
  }

  Future<void> _showSettings() async {
    if (_settingsVisible) return;
    final int session = _sessionGeneration;
    final String bookId = widget.bookId;
    final ComicReaderDataSource source = widget.dataSource;
    final ComicReaderStateStore store = widget.stateStore;
    bool isCurrent() => _isSession(session, bookId, source, store);
    final int sheetGeneration = _beginSheet();
    final readerRoute = ModalRoute.of(context);
    // The sheet needs the normal system-bar geometry. This is a session-only
    // override; the persisted immersive preference is restored on dismissal.
    await _setSettingsVisible(true);
    if (!mounted ||
        _disposed ||
        !isCurrent() ||
        sheetGeneration != _sheetGeneration ||
        readerRoute?.isCurrent == false) {
      await _setSettingsVisible(false);
      return;
    }
    _setControlsVisible(false);
    var showTurns = false;
    var done = false;
    final Future<void> sheet = showModalBottomSheet<void>(
      enableDrag: !motionDisabled(context),
      context: context,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      isScrollControlled: true,
      // The real page above the small sheet is the brightness and width preview.
      barrierColor: const Color(0x14000000),
      backgroundColor: _comicReaderChromeColor,
      elevation: 0,
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(ReaderSettingsTokens.sheetRadius),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      builder: motionOverlayBuilder(context, (BuildContext context) {
        _captureSheetContext(context, sheetGeneration);
        return StatefulBuilder(
          builder:
              (
                BuildContext context,
                void Function(VoidCallback) sheetSetState,
              ) {
                void update(
                  ComicReaderPreferences value, {
                  bool persist = true,
                }) {
                  if (!isCurrent()) {
                    _closeSheet(context);
                    return;
                  }
                  final ComicReaderPreferences normalized = value.normalized();
                  final bool layoutChanged =
                      normalized.imageSpacing != _preferences.imageSpacing ||
                      normalized.contentWidthFraction !=
                          _preferences.contentWidthFraction;
                  // Scroll notifications may precede image layout. Capture the
                  // currently rendered anchor before changing image extents.
                  if (layoutChanged) _updateProgressFromScroll();
                  final ComicReaderProgress? anchor = _progress;
                  setState(() {
                    _preferences = normalized;
                    _preferencesAuthoritative = true;
                  });
                  _preferencesDirty = !persist;
                  sheetSetState(() {});
                  if (layoutChanged) {
                    _restoring = true;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_disposed) return;
                      _restorePosition(anchor);
                      _restoring = false;
                    });
                  }
                  unawaited(_syncAwake());
                  if (persist) {
                    unawaited(_savePreferences(normalized, store: store));
                  }
                }

                void commit() {
                  if (!isCurrent()) return;
                  _preferencesDirty = false;
                  unawaited(_savePreferences(_preferences, store: store));
                }

                return _darkSheet(
                  _ComicSettingsPanel(
                    readPreferences: () => _preferences,
                    capabilities: _platformCapabilities,
                    update: update,
                    commit: commit,
                    showTurns: showTurns,
                    onPageChanged: (value) =>
                        sheetSetState(() => showTurns = value),
                    onDone: () {
                      if (_closeSheet(context)) done = true;
                    },
                  ),
                );
              },
        );
      }),
    );
    unawaited(
      sheet.whenComplete(() {
        _finishSheet(sheetGeneration);
        if (!done &&
            mounted &&
            isCurrent() &&
            sheetGeneration == _sheetGeneration &&
            (ModalRoute.of(context)?.isCurrent ?? true)) {
          _setControlsVisible(true);
        }
        if (_settingsVisible) unawaited(_setSettingsVisible(false));
        if (isCurrent()) {
          _preferencesDirty = false;
          unawaited(_savePreferences(_preferences, store: store));
        }
      }),
    );
  }

  Widget _darkSheet(Widget child) {
    return MotionTheme(
      data: _comicTheme,
      child: DefaultTextStyle.merge(
        style: _comicTheme.textTheme.bodyMedium,
        child: child,
      ),
    );
  }

  Widget _sheetHeader(String title, {required VoidCallback onClose}) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(
        children: <Widget>[
          const SizedBox(width: 20),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: ReaderSettingsTokens.titleStyle),
            ),
          ),
          MotionIconButtonSurface(
            child: IconButton(
              tooltip: '关闭书签',
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded, size: 20),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}
