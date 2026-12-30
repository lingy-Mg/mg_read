part of 'text_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

extension _TextReaderChromeWidgets on _TextReaderViewState {
  Widget _buildChrome() {
    final visible = _controlsVisible && !_readerLibraryVisible;
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        child: Stack(
          children: <Widget>[
            // The existing interaction lock under the chrome still owns the
            // tap that dismisses the controls.
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: ReaderSettingsTokens.sheetBarrier(_palette),
                ),
              ),
            ),
            Align(alignment: Alignment.topCenter, child: _buildTopBar()),
            Align(alignment: Alignment.bottomCenter, child: _buildBottomBar()),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final extensions = widget.extensions;
    final hasRefresh = extensions.chapterRefreshCapability != null;
    final hasMore =
        extensions.chapterCacheCapability != null ||
        extensions.bookRefreshCapability != null;
    final bookmarked = _isCurrentBookmarked;
    return MotionMaterial(
      color: _palette.panel,
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LayoutBuilder(
                key: const ValueKey('reader-primary-top-bar'),
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 400;
                  return Row(
                    children: [
                      _topAction(
                        'reader-back-action',
                        ReaderStrings.back,
                        Icons.arrow_back_ios_new_rounded,
                        _requestExit,
                      ),
                      Expanded(child: _buildBookTitle()),
                      _topAction(
                        'reader-toolbar-bookmark',
                        bookmarked
                            ? ReaderStrings.removeBookmark
                            : ReaderStrings.addBookmark,
                        bookmarked
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_border_rounded,
                        _toggleBookmark,
                        active: bookmarked,
                      ),
                      if (hasRefresh && !(compact && hasMore))
                        _topAction(
                          'reader-toolbar-refresh-chapter',
                          ReaderStrings.refreshChapter,
                          Icons.refresh_rounded,
                          _refreshFromToolbar,
                        ),
                      if (hasMore)
                        _buildReaderOverflowMenu(
                          includeChapterRefresh: compact && hasRefresh,
                        ),
                    ],
                  );
                },
              ),
              ReaderSourceStrip(
                key: const ValueKey('reader-source-strip'),
                shelfAction: _buildBookshelfAction(),
                sourceName: _book?.sourceName,
                sourceUrl: _sourceDisplayUrl,
                sourceUri: _sourceDisplayUri,
                style: ReaderSourceStripStyle.text(_palette),
                onOpenSource: _sourceDisplayUri == null
                    ? null
                    : () => unawaited(_openSourceUrl(_sourceDisplayUri!)),
                sourceNameKey: const ValueKey('reader-source-name'),
                sourceUrlRegionKey: const ValueKey('reader-source-url-region'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBookTitle() {
    void showDetails() => _showLibrarySheet(initialIndex: 0);
    // InkWell remains focusable in directional mode even with
    // canRequestFocus disabled. Preserve back → bookmark on TV.
    return ExcludeFocus(
      excluding:
          MediaQuery.navigationModeOf(context) == NavigationMode.directional,
      child: ReaderAccessibleTooltip(
        label: '$_topBarTitle，${ReaderStrings.bookDetails}',
        tooltipMessage: ReaderStrings.bookDetails,
        onTap: showDetails,
        child: InkWell(
          key: const ValueKey('reader-open-details'),
          borderRadius: BorderRadius.circular(8),
          onTap: showDetails,
          child: SizedBox(
            height: 48,
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    _topBarTitle,
                    key: const ValueKey('reader-top-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ReaderSettingsTokens.titleStyle.copyWith(
                      fontFamily: readerPackageFontFamily,
                      fontSize: 16,
                      color: _palette.text,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: _palette.secondaryText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget? _buildBookshelfAction() => _bookshelfAction.button(
    bookId: widget.bookId,
    palette: _palette,
    onAdd: widget.extensions.onAddToBookshelf,
    onFailure: _reportFailure,
  );

  Widget _topAction(
    String key,
    String label,
    IconData icon,
    VoidCallback onTap, {
    bool active = false,
  }) {
    return ReaderAccessibleTooltip(
      label: label,
      onTap: onTap,
      child: MotionIconButtonSurface(
        child: IconButton(
          key: ValueKey(key),
          onPressed: onTap,
          icon: Icon(
            icon,
            color: active
                ? ReaderSettingsTokens.accentText(_palette)
                : _palette.secondaryText,
            size: 22,
          ),
        ),
      ),
    );
  }

  void _refreshFromToolbar() => unawaited(
    _refreshCurrentChapter(dismissControls: true, showLoadingOverlay: true),
  );

  String get _topBarTitle {
    final ReaderBookInfo? book = _book;
    if (book == null) return '';
    final bool chapterTitleIsOnPage =
        _preferences.navigationMode == ReaderNavigationMode.horizontalPages &&
        (_pages.isEmpty ||
            (_pageIndex >= 0 &&
                _pageIndex < _pages.length &&
                _pages[_pageIndex].showsTitle));
    return chapterTitleIsOnPage ? book.title : _content?.title ?? book.title;
  }

  Future<void> _openSourceUrl(Uri uri) async {
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw StateError(ReaderStrings.chapterUrlOpenFailed);
      }
    } catch (error) {
      await _reportFailure(_asFailure(error, ReaderFailureKind.platform));
    }
  }

  Future<void> _refreshCurrentChapter({
    bool dismissControls = false,
    bool showLoadingOverlay = false,
  }) async {
    final String? chapterId = _content?.chapterId;
    if (chapterId == null ||
        widget.extensions.chapterRefreshCapability == null) {
      return;
    }
    await _openChapter(
      chapterId,
      forceRefresh: true,
      dismissControls: dismissControls,
      showLoadingOverlay: showLoadingOverlay,
    );
  }

  String? get _sourceDisplayUrl =>
      _book?.sourceUrl?.toString() ?? _currentChapterUrl;

  Uri? get _sourceDisplayUri => _book?.sourceUrl ?? _currentChapterUri;

  String? get _currentChapterUrl {
    final String? chapterUrl = _content?.chapterUrl?.trim();
    return chapterUrl == null || chapterUrl.isEmpty ? null : chapterUrl;
  }

  Uri? get _currentChapterUri {
    final String? chapterUrl = _currentChapterUrl;
    final Uri? uri = chapterUrl == null ? null : Uri.tryParse(chapterUrl);
    if (uri == null || uri.host.isEmpty) return null;
    return switch (uri.scheme) {
      'http' || 'https' => uri,
      _ => null,
    };
  }

  int get _bookProgressTotal =>
      _catalogTotal > 0 ? _catalogTotal : _catalog.length;

  String _chapterLabel(double value) {
    final total = _bookProgressTotal;
    if (total <= 0) return '全书进度暂不可用';
    // Position zero only means the book preview when explicitly seeking there.
    // The first page of chapter one also has zero progress.
    if (_sliderPreview == null && value == (_progress?.bookFraction ?? 0)) {
      if (_chapterIndex < 0) return ReaderStrings.bookPreview;
      return '第 ${_chapterIndex + 1} / $total 章';
    }
    if (value <= 0) return ReaderStrings.bookPreview;
    final index = (value.clamp(0, 1) * total).floor().clamp(0, total - 1);
    return _catalogByIndex[index]?.title ?? '第 ${index + 1} 章';
  }

  String _bookProgressLabel(double value) =>
      '全书 ${(value * 100).toStringAsFixed(1)}% · ${_chapterLabel(value)}';

  Widget _buildBottomBar() {
    final progress = (_sliderPreview ?? _progress?.bookFraction ?? 0.0).clamp(
      0.0,
      1.0,
    );
    final night = _isNightTheme(_preferences.theme);
    final palette = _palette;
    final navigation = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth <
                160 + MediaQuery.textScalerOf(context).scale(13) * 10;
            final chapter = Text(
              _chapterLabel(progress),
              key: const ValueKey('reader-book-progress-label'),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontFamily: readerPackageFontFamily,
                fontWeight: ReaderSettingsTokens.medium,
                color: ReaderSettingsTokens.accentText(palette),
              ),
            );
            return Row(
              children: [
                _chapterAction(-1, compact),
                Expanded(
                  child: _sliderPreview == null
                      ? InkWell(
                          key: const ValueKey('reader-find-chapter'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _showLibrarySheet(search: true),
                          child: SizedBox(
                            height: 48,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accent.withValues(alpha: .10),
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      chapter,
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.search_rounded,
                                        size: 17,
                                        semanticLabel: '查找章节',
                                        color: ReaderSettingsTokens.accentText(
                                          palette,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : chapter,
                ),
                _chapterAction(1, compact),
              ],
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Expanded(
                child: SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 3,
                    activeTrackColor: palette.accent,
                    inactiveTrackColor: palette.divider,
                    thumbColor: palette.accent,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 7,
                      elevation: 0,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 20,
                    ),
                  ),
                  child: SizedBox(
                    height: 34,
                    child: MotionSlider(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      label: _bookProgressLabel(progress),
                      semanticFormatterCallback: _bookProgressLabel,
                      value: progress,
                      onChanged: (double value) =>
                          setState(() => _sliderPreview = value),
                      onChangeEnd: _jumpToBookFraction,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: MediaQuery.textScalerOf(context).scale(13) * 3.8,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    '${(progress * 100).toStringAsFixed(1)}%',
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      color: ReaderSettingsTokens.accentText(palette),
                      fontSize: 13,
                      fontFamily: readerPackageFontFamily,
                      fontWeight: ReaderSettingsTokens.regular,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final actions = Row(
      children: [
        _barAction(
          Icons.format_list_bulleted_rounded,
          ReaderStrings.catalog,
          () => _showLibrarySheet(initialIndex: 1),
        ),
        _barAction(
          night ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
          night ? ReaderStrings.day : ReaderStrings.night,
          _toggleNightTheme,
          key: const Key('reader-toolbar-night-theme'),
        ),
        _barAction(
          Icons.tune_rounded,
          ReaderStrings.settings,
          _showSettingsSheet,
          key: const Key('reader-toolbar-settings'),
        ),
        _barAction(
          Icons.bookmarks_outlined,
          ReaderStrings.bookmarks,
          () => _showLibrarySheet(initialIndex: 2),
        ),
      ],
    );
    return MotionMaterial(
      color: palette.panel,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // In landscape keep the chapter controls and tools side by side,
              // leaving a usable area in the middle to dismiss the overlay.
              if (constraints.maxHeight < 320 && constraints.maxWidth >= 440) {
                return Row(
                  children: [
                    Expanded(flex: 6, child: navigation),
                    Container(width: 1, height: 48, color: palette.divider),
                    Expanded(flex: 5, child: actions),
                  ],
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  navigation,
                  Divider(
                    height: 4,
                    thickness: .5,
                    indent: 10,
                    endIndent: 10,
                    color: palette.divider,
                  ),
                  actions,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _chapterAction(int direction, bool compact) {
    final previous = direction < 0;
    final key = previous
        ? 'reader-toolbar-previous-chapter'
        : 'reader-toolbar-next-chapter';
    final label = previous
        ? ReaderStrings.previousChapter
        : ReaderStrings.nextChapter;
    final icon = previous
        ? Icons.chevron_left_rounded
        : Icons.chevron_right_rounded;
    void navigate() => unawaited(
      _navigateLogicalChapter(
        direction,
        dismissControls: true,
        showLoadingOverlay: true,
      ),
    );
    if (compact) return _topAction(key, label, icon, navigate);
    return TextButton.icon(
      key: ValueKey(key),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        foregroundColor: _palette.text,
      ),
      onPressed: navigate,
      icon: Icon(icon, size: 20),
      iconAlignment: previous ? IconAlignment.start : IconAlignment.end,
      label: Text(
        label,
        style: const TextStyle(
          fontSize: 13,
          fontFamily: readerPackageFontFamily,
          fontWeight: ReaderSettingsTokens.regular,
        ),
      ),
    );
  }

  Widget _barAction(
    IconData icon,
    String label,
    VoidCallback action, {
    Key? key,
  }) {
    return Expanded(
      child: Semantics(
        key: key,
        button: true,
        label: label,
        onTap: action,
        excludeSemantics: true,
        // Visible labels keep these actions free of Tooltip overlay portals.
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: action,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 22, color: _palette.secondaryText),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: readerPackageFontFamily,
                    fontWeight: ReaderSettingsTokens.regular,
                    color: _palette.secondaryText,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String get _clockLabel {
    final String hour = _clock.hour.toString().padLeft(2, '0');
    final String minute = _clock.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  Future<void> _jumpToBookFraction(double value) async {
    setState(() => _sliderPreview = null);
    _setControlsVisible(false);
    final int navigation = ++_navigationGeneration;
    final int session = _sessionGeneration;
    if (value <= 0) {
      await _showBookPreview();
      return;
    }
    final int total = _catalogTotal > 0 ? _catalogTotal : _catalog.length;
    if (total <= 0) return;
    final double exact = (value.clamp(0, 1) * total)
        .clamp(0, total - 0.000001)
        .toDouble();
    final int index = exact.floor().clamp(0, total - 1);
    final double chapterFraction = exact - index;
    try {
      final ReaderChapterInfo chapter = await _chapterInfoAtIndex(index);
      if (!_isSessionCurrent(session) || navigation != _navigationGeneration) {
        return;
      }
      await _openChapter(
        chapter.id,
        targetChapterFraction: chapterFraction,
        showLoadingOverlay: true,
      );
    } catch (error) {
      if (!_isSessionCurrent(session) || navigation != _navigationGeneration) {
        return;
      }
      await _reportFailure(_asFailure(error, ReaderFailureKind.data));
    }
  }

  bool get _isCurrentBookmarked {
    final ReaderProgress? progress = _progress;
    if (progress == null) return false;
    return _bookmarks.any(
      (bookmark) =>
          bookmark.chapterId == progress.chapterId &&
          bookmark.paragraphId == progress.paragraphId,
    );
  }

  Future<void> _toggleBookmark() {
    _stopAutoReading();
    final int session = _sessionGeneration;
    return _queueBookmarkMutation(() async {
      if (!_isSessionCurrent(session)) return;
      await _performToggleBookmark(session);
    });
  }

  Future<void> _performToggleBookmark(int session) async {
    final ReaderProgress? progress = _progress;
    final TextChapterContent? content = _content;
    if (progress == null || content == null || content.paragraphs.isEmpty) {
      return;
    }
    final int existing = _bookmarks.indexWhere(
      (bookmark) =>
          bookmark.chapterId == progress.chapterId &&
          bookmark.paragraphId == progress.paragraphId,
    );
    final TextReaderStateStore store = widget.stateStore;
    final String bookId = widget.bookId;
    try {
      if (existing >= 0) {
        final ReaderBookmark bookmark = _bookmarks[existing];
        await store.removeBookmark(bookId, bookmark.id);
        if (!_isRouteSessionCurrent(session, bookId, store: store)) {
          return;
        }
        setState(() {
          _bookmarks = List.unmodifiable(
            _bookmarks.where((item) => item.id != bookmark.id),
          );
        });
      } else {
        final TextParagraph paragraph = content.paragraphs.firstWhere(
          (item) => item.id == progress.paragraphId,
          orElse: () => content.paragraphs.first,
        );
        final ReaderBookmark bookmark = ReaderBookmark(
          id: '${widget.bookId}-${DateTime.now().microsecondsSinceEpoch}',
          bookId: widget.bookId,
          chapterId: progress.chapterId,
          paragraphId: progress.paragraphId,
          characterOffset: progress.characterOffset,
          chapterTitle: content.title,
          excerpt: paragraph.text.length > 48
              ? '${paragraph.text.substring(0, 48)}…'
              : paragraph.text,
          createdAt: DateTime.now(),
        );
        await store.addBookmark(bookmark);
        if (!_isRouteSessionCurrent(session, bookId, store: store)) {
          return;
        }
        setState(
          () => _bookmarks = List.unmodifiable(<ReaderBookmark>[
            ..._bookmarks,
            bookmark,
          ]),
        );
      }
      _catalogRevision.value++;
    } catch (error) {
      if (_isSessionCurrent(session)) {
        await _reportFailure(_asFailure(error, ReaderFailureKind.persistence));
      }
    }
  }

  Future<void> _queueBookmarkMutation(Future<void> Function() mutation) {
    final Future<void> next = _bookmarkWrite.then(
      (_) => mutation(),
      onError: (_) => mutation(),
    );
    _bookmarkWrite = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  bool _isRouteSessionCurrent(
    int session,
    String bookId, {
    TextReaderStateStore? store,
  }) =>
      mounted &&
      !_disposed &&
      session == _sessionGeneration &&
      bookId == widget.bookId &&
      (store == null || identical(store, widget.stateStore));
}
