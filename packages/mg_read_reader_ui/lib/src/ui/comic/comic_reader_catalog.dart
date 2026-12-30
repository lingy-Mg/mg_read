/// 漫画目录面板。
///
/// 职责：
/// - 补齐分页目录并将当前章节定位到可视区域中部。
/// - 展示章节序号、图片数、阅读状态、缓存状态和当前章节层级。
/// - 保持大目录的渐进加载、显式重试与会话世代隔离。
///
/// 注意：目录只消费会话已有的公开元数据，不自行访问网络或持久层。
part of 'comic_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

// A fixed extent keeps jumps cheap even for paginated catalogs. Both the
// visible list and the current-chapter offset use the scaled text geometry.
({double extent, int lines}) _comicCatalogLayout(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  final lines = MediaQuery.sizeOf(context).width < scaler.scale(12) * 17
      ? 2
      : 1;
  final textHeight = scaler.scale(14) * 1.4 + scaler.scale(12) * 1.4 * lines;
  return (extent: math.max(64, textHeight + 14), lines: lines);
}

const double _comicCatalogTopPadding = 8;
const double _comicCatalogScrollbarThickness = 16;

extension _ComicReaderCatalog on _ComicReaderViewState {
  void _showCatalog() {
    final int session = _sessionGeneration;
    final String bookId = widget.bookId;
    final ComicReaderDataSource source = widget.dataSource;
    final ComicReaderStateStore store = widget.stateStore;
    bool isCurrent() => _isSession(session, bookId, source, store);
    final int sheetGeneration = _beginSheet();
    final ScrollController catalogScrollController = ScrollController();
    final ValueNotifier<int> catalogRevision = ValueNotifier<int>(0);
    _activeCatalogRevision = catalogRevision;
    var catalogCompletionStarted = false;
    _setControlsVisible(false);
    final Future<void> sheet = showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      isScrollControlled: true,
      isDismissible: true,
      enableDrag: !motionDisabled(context),
      backgroundColor: Colors.transparent,
      barrierColor: ReaderSettingsTokens.sheetBarrier(_comicPalette),
      elevation: 0,
      builder: motionOverlayBuilder(context, (BuildContext sheetContext) {
        _captureSheetContext(sheetContext, sheetGeneration);
        return StatefulBuilder(
          builder: (BuildContext context, void Function(VoidCallback) _) {
            if (!catalogCompletionStarted) {
              catalogCompletionStarted = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                unawaited(
                  _completeCatalogForSheet(
                    sheetContext: sheetContext,
                    sheetGeneration: sheetGeneration,
                    isCurrent: isCurrent,
                    catalogRevision: catalogRevision,
                    catalogScrollController: catalogScrollController,
                  ),
                );
              });
            }
            const palette = _comicPalette;
            final MediaQueryData mediaQuery = MediaQuery.of(context);
            final double sheetHeight = (mediaQuery.size.height * .76)
                .clamp(0, 640)
                .toDouble();
            return SizedBox(
              width: double.infinity,
              height: sheetHeight,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: SizedBox(
                    height: sheetHeight,
                    child: ClipRRect(
                      key: const ValueKey<String>('comic-reader-catalog-sheet'),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(ReaderSettingsTokens.sheetRadius),
                      ),
                      child: MotionMaterial(
                        color: palette.panel,
                        child: _darkSheet(
                          SafeArea(
                            top: false,
                            child: ValueListenableBuilder<int>(
                              valueListenable: catalogRevision,
                              builder:
                                  (
                                    BuildContext context,
                                    int revision,
                                    Widget? child,
                                  ) {
                                    return Column(
                                      children: <Widget>[
                                        const SizedBox(height: 9),
                                        Container(
                                          width: 36,
                                          height: 4,
                                          decoration: BoxDecoration(
                                            color: palette.divider,
                                            borderRadius: BorderRadius.circular(
                                              2,
                                            ),
                                          ),
                                        ),
                                        _comicCatalogHeader(
                                          palette,
                                          sheetContext,
                                        ),
                                        Divider(
                                          height: 1,
                                          color: palette.divider,
                                        ),
                                        Expanded(
                                          child: _buildComicCatalogList(
                                            sheetContext: sheetContext,
                                            palette: palette,
                                            isCurrent: isCurrent,
                                            catalogRevision: catalogRevision,
                                            sheetGeneration: sheetGeneration,
                                            catalogScrollController:
                                                catalogScrollController,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      }),
    );
    unawaited(
      sheet.whenComplete(() {
        _finishSheet(sheetGeneration);
        catalogScrollController.dispose();
        if (identical(_activeCatalogRevision, catalogRevision)) {
          _activeCatalogRevision = null;
        }
        catalogRevision.dispose();
      }),
    );
  }

  Widget _comicCatalogHeader(ReaderPalette palette, BuildContext sheetContext) {
    final int total = _catalogTotal > 0 ? _catalogTotal : _catalog.length;
    final String? bookTitle = _book?.title.trim();
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 70),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Semantics(
                        header: true,
                        child: const Text(
                          ComicReaderStrings.catalog,
                          style: ReaderSettingsTokens.titleStyle,
                        ),
                      ),
                      Text(
                        ComicReaderStrings.chapterCount(total),
                        style: TextStyle(
                          color: palette.secondaryText,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  if (bookTitle != null && bookTitle.isNotEmpty)
                    Text(
                      bookTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.secondaryText,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                ],
              ),
            ),
            if (widget.bookRefreshCapability != null)
              MotionIconButtonSurface(
                child: IconButton(
                  key: const ValueKey<String>('comic-reader-refresh-book'),
                  tooltip: ComicReaderStrings.refreshBook,
                  onPressed: _bookRefreshLoading
                      ? null
                      : () => unawaited(_refreshBookFromHost()),
                  icon: _bookRefreshLoading
                      ? const SizedBox.square(
                          dimension: 18,
                          child: MotionCircularProgressIndicator(
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.sync_rounded),
                ),
              ),
            MotionIconButtonSurface(
              child: IconButton(
                tooltip: '关闭目录',
                onPressed: () => _closeSheet(sheetContext),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildComicCatalogList({
    required BuildContext sheetContext,
    required ReaderPalette palette,
    required bool Function() isCurrent,
    required ValueNotifier<int> catalogRevision,
    required int sheetGeneration,
    required ScrollController catalogScrollController,
  }) {
    final directional =
        MediaQuery.navigationModeOf(context) == NavigationMode.directional;
    final layout = _comicCatalogLayout(sheetContext);
    if (_catalog.isEmpty && !_catalogHasMore && !_catalogLoading) {
      return Center(
        child: SingleChildScrollView(
          child: ReaderPanelMessage(
            palette: palette,
            title: ComicReaderStrings.noChapters,
            icon: Icons.menu_book_outlined,
          ),
        ),
      );
    }
    return RawScrollbar(
      fadeDuration: motionDisabled(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      timeToFade: motionDisabled(context)
          ? Duration.zero
          : const Duration(milliseconds: 600),
      key: const ValueKey<String>('comic-reader-catalog-scrollbar'),
      controller: catalogScrollController,
      thumbVisibility: true,
      interactive: true,
      thickness: _comicCatalogScrollbarThickness,
      shape: const ReaderCatalogThumb(),
      minThumbLength: 52,
      minOverscrollLength: 52,
      mainAxisMargin: 8,
      crossAxisMargin: 2,
      thumbColor: palette.secondaryText.withValues(alpha: .5),
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(
          sheetContext,
        ).copyWith(scrollbars: false),
        child: ListView.builder(
          key: ValueKey<String>(
            'comic-reader-catalog-scroll-${widget.bookId}-${_catalog.length}',
          ),
          controller: catalogScrollController,
          padding: const EdgeInsets.fromLTRB(12, 8, 32, 20),
          itemExtent: layout.extent,
          itemCount:
              _catalog.length + (_catalogHasMore || _catalogLoading ? 1 : 0),
          itemBuilder: (BuildContext context, int index) {
            if (index == _catalog.length) {
              return Center(
                child: _catalogLoading
                    ? SizedBox(
                        key: const ValueKey<String>(
                          'comic-reader-catalog-loading',
                        ),
                        width: 20,
                        height: 20,
                        child: MotionCircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.accent,
                        ),
                      )
                    : TextButton.icon(
                        key: const ValueKey<String>(
                          'comic-reader-catalog-load-more',
                        ),
                        onPressed: () async {
                          if (!isCurrent()) {
                            _closeSheet(sheetContext);
                            return;
                          }
                          await _completeCatalogForSheet(
                            sheetContext: sheetContext,
                            sheetGeneration: sheetGeneration,
                            isCurrent: isCurrent,
                            catalogRevision: catalogRevision,
                            catalogScrollController: catalogScrollController,
                          );
                        },
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text(ComicReaderStrings.loadMore),
                      ),
              );
            }
            final ComicChapterInfo chapter = _catalog[index];
            final bool isCurrentChapter = chapter.id == _currentChapter?.id;
            final Color textColor = isCurrentChapter
                ? palette.accent
                : chapter.hasBeenRead
                ? palette.secondaryText
                : palette.text;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: MotionListTile(
                  key: ValueKey<String>(
                    'comic-reader-catalog-chapter-${chapter.id}',
                  ),
                  autofocus: directional && isCurrentChapter,
                  focusColor: directional
                      ? palette.accent.withValues(alpha: .25)
                      : null,
                  dense: true,
                  visualDensity: const VisualDensity(vertical: -1),
                  minVerticalPadding: 0,
                  titleAlignment: ListTileTitleAlignment.center,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 2,
                  ),
                  hoverColor: motionDisabled(context)
                      ? Colors.transparent
                      : palette.accent.withValues(alpha: .08),
                  selected: isCurrentChapter,
                  selectedColor: palette.accent,
                  selectedTileColor: palette.accent.withValues(alpha: .09),
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                  minLeadingWidth: 32,
                  horizontalTitleGap: 9,
                  leading: ReaderChapterIndex(
                    number: chapter.index + 1,
                    current: isCurrentChapter,
                    palette: palette,
                  ),
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        chapter.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textColor,
                          fontSize: 14,
                          height: 1.4,
                          fontWeight: isCurrentChapter
                              ? ReaderSettingsTokens.medium
                              : ReaderSettingsTokens.regular,
                        ),
                      ),
                      Text(
                        _chapterStatus(chapter, splitCache: layout.lines > 1),
                        maxLines: layout.lines,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.secondaryText,
                          fontSize: 12,
                          height: 1.4,
                          fontWeight: ReaderSettingsTokens.regular,
                        ),
                      ),
                    ],
                  ),
                  minTileHeight: layout.extent - 4,
                  trailing: isCurrentChapter
                      ? Icon(
                          Icons.play_arrow_rounded,
                          size: 18,
                          color: palette.accent,
                        )
                      : null,
                  onTap: () {
                    if (!_closeSheet(context) || !isCurrent()) return;
                    unawaited(_openChapter((_) => chapter));
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _completeCatalogForSheet({
    required BuildContext sheetContext,
    required int sheetGeneration,
    required bool Function() isCurrent,
    required ValueNotifier<int> catalogRevision,
    required ScrollController catalogScrollController,
  }) async {
    while (isCurrent() &&
        sheetGeneration == _sheetGeneration &&
        sheetContext.mounted &&
        _catalogHasMore) {
      final bool loaded = await _loadNextCatalogPage();
      if (!isCurrent() ||
          sheetGeneration != _sheetGeneration ||
          !sheetContext.mounted) {
        return;
      }
      catalogRevision.value++;
      _scheduleComicCatalogCenter(
        sheetContext: sheetContext,
        sheetGeneration: sheetGeneration,
        isCurrent: isCurrent,
        catalogScrollController: catalogScrollController,
      );
      if (!loaded) return;
      await Future<void>.delayed(Duration.zero);
    }
    if (!isCurrent() ||
        sheetGeneration != _sheetGeneration ||
        !sheetContext.mounted) {
      return;
    }
    _scheduleComicCatalogCenter(
      sheetContext: sheetContext,
      sheetGeneration: sheetGeneration,
      isCurrent: isCurrent,
      catalogScrollController: catalogScrollController,
    );
  }

  void _scheduleComicCatalogCenter({
    required BuildContext sheetContext,
    required int sheetGeneration,
    required bool Function() isCurrent,
    required ScrollController catalogScrollController,
    int attempt = 0,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!sheetContext.mounted ||
          !isCurrent() ||
          sheetGeneration != _sheetGeneration) {
        return;
      }
      final String? currentChapterId = _currentChapter?.id;
      final int chapterIndex = _catalog.indexWhere(
        (ComicChapterInfo chapter) => chapter.id == currentChapterId,
      );
      if (chapterIndex < 0 || !catalogScrollController.hasClients) return;
      final ScrollPosition position = catalogScrollController.position;
      final extent = _comicCatalogLayout(sheetContext).extent;
      final double minimumVisibleOffset =
          (_comicCatalogTopPadding +
                  (chapterIndex + 1) * extent -
                  position.viewportDimension)
              .clamp(0, double.infinity);
      if (position.maxScrollExtent + 1 < minimumVisibleOffset) {
        if (attempt >= 4) return;
        _scheduleComicCatalogCenter(
          sheetContext: sheetContext,
          sheetGeneration: sheetGeneration,
          isCurrent: isCurrent,
          catalogScrollController: catalogScrollController,
          attempt: attempt + 1,
        );
        WidgetsBinding.instance.scheduleFrame();
        return;
      }
      final double centeredOffset =
          _comicCatalogTopPadding +
          chapterIndex * extent -
          (position.viewportDimension - extent) / 2;
      catalogScrollController.jumpTo(
        centeredOffset.clamp(0, position.maxScrollExtent),
      );
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  String _chapterStatus(ComicChapterInfo chapter, {required bool splitCache}) {
    final String count = chapter.imageCount == null
        ? ''
        : ComicReaderStrings.imageCount(chapter.imageCount!);
    final String read = chapter.hasBeenRead
        ? ComicReaderStrings.read
        : ComicReaderStrings.unread;
    final int? cachedImageCount = chapter.cachedImageCount;
    final int totalImageCount = chapter.imageCount ?? 0;
    final String progress =
        cachedImageCount == null || chapter.imageCount == null
        ? ''
        : '$cachedImageCount/$totalImageCount';
    final String availability = switch (chapter.availability) {
      ReaderChapterAvailability.downloaded =>
        progress.isEmpty
            ? ComicReaderStrings.cached
            : '${ComicReaderStrings.cached} $progress',
      ReaderChapterAvailability.downloading =>
        progress.isEmpty
            ? ComicReaderStrings.cachingStatus
            : '${ComicReaderStrings.cachingStatus} $progress',
      ReaderChapterAvailability.notDownloaded => ComicReaderStrings.notCached,
      ReaderChapterAvailability.failed =>
        progress.isEmpty
            ? ComicReaderStrings.cacheFailedStatus
            : '${ComicReaderStrings.cacheFailedStatus} $progress',
      ReaderChapterAvailability.unknown =>
        chapter.manifestCached ? ComicReaderStrings.manifestCached : '',
    };
    final String failures = chapter.failedImageCount > 0
        ? ComicReaderStrings.failedImageCount(chapter.failedImageCount)
        : '';
    final reading = [if (count.isNotEmpty) count, read].join(' · ');
    final cache = [
      availability,
      failures,
    ].where((value) => value.isNotEmpty).join(' · ');
    return [
      reading,
      if (cache.isNotEmpty) cache,
    ].join(splitCache ? '\n' : ' · ');
  }
}
