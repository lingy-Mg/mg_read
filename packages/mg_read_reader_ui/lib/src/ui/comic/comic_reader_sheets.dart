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
      if (!sheetContext.mounted) return;
      final ModalRoute<Object?>? route = ModalRoute.of(sheetContext);
      if (route?.isCurrent ?? false) Navigator.of(sheetContext).pop();
    });
  }

  void _showBookmarks() {
    final int session = _sessionGeneration;
    final String bookId = widget.bookId;
    final ComicReaderDataSource source = widget.dataSource;
    final ComicReaderStateStore store = widget.stateStore;
    bool isCurrent() => _isSession(session, bookId, source, store);
    final int sheetGeneration = _beginSheet();
    _setControlsVisible(false);
    final Future<void> sheet = showModalBottomSheet<void>(
      enableDrag: !motionDisabled(context),
      context: context,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF202326),
      builder: motionOverlayBuilder(context, (BuildContext context) {
        _captureSheetContext(context, sheetGeneration);
        return _darkSheet(
          SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * .7,
              child: Column(
                children: <Widget>[
                  _sheetHeader(ComicReaderStrings.bookmarks),
                  Expanded(
                    child: _bookmarks.isEmpty
                        ? const Center(
                            child: Text(ComicReaderStrings.noBookmarks),
                          )
                        : ListView.builder(
                            itemCount: _bookmarks.length,
                            itemBuilder: (BuildContext context, int index) {
                              final ComicReaderBookmark bookmark =
                                  _bookmarks[index];
                              return MotionListTile(
                                minTileHeight: 56,
                                title: Text(bookmark.chapterTitle),
                                subtitle: Text(
                                  ComicReaderStrings.imageProgress(
                                    bookmark.imageId,
                                    (bookmark.imageFraction * 100).round(),
                                  ),
                                ),
                                trailing: MotionIconButtonSurface(
                                  child: IconButton(
                                    tooltip: ComicReaderStrings.removeBookmark,
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                    ),
                                    onPressed: () {
                                      if (!isCurrent()) {
                                        Navigator.of(context).pop();
                                        return;
                                      }
                                      Navigator.of(context).pop();
                                      unawaited(_removeBookmark(bookmark));
                                    },
                                  ),
                                ),
                                onTap: () {
                                  if (!isCurrent()) {
                                    Navigator.of(context).pop();
                                    return;
                                  }
                                  Navigator.of(context).pop();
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
    // The sheet needs the normal system-bar geometry. This is a session-only
    // override; the persisted immersive preference is restored on dismissal.
    await _setSettingsVisible(true);
    if (!mounted || _disposed || !isCurrent()) {
      await _setSettingsVisible(false);
      return;
    }
    _setControlsVisible(false);
    final Future<void> sheet = showModalBottomSheet<void>(
      enableDrag: !motionDisabled(context),
      context: context,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      isScrollControlled: true,
      backgroundColor: _comicReaderChromeColor,
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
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
                    Navigator.of(context).pop();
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
                    preferences: _preferences,
                    capabilities: _platformCapabilities,
                    update: update,
                    commit: commit,
                  ),
                );
              },
        );
      }),
    );
    unawaited(
      sheet.whenComplete(() {
        _finishSheet(sheetGeneration);
        if (_settingsVisible) unawaited(_setSettingsVisible(false));
        if (isCurrent()) {
          _preferencesDirty = false;
          unawaited(_savePreferences(_preferences, store: store));
        }
      }),
    );
  }

  Widget _darkSheet(Widget child) {
    final ReaderPalette palette = ReaderPalette.fromPreset(
      ReaderThemePreset.deepNight,
    );
    return MotionTheme(
      data: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: palette.accent,
          brightness: Brightness.dark,
          surface: const Color(0xFF202326),
        ),
        scaffoldBackgroundColor: const Color(0xFF202326),
        fontFamily: readerDefaultFontFamily,
        fontFamilyFallback: const <String>[
          'PingFang SC',
          'Microsoft YaHei',
          'Noto Sans CJK SC',
          'sans-serif',
        ],
        textTheme: ThemeData.dark().textTheme.apply(
          bodyColor: palette.text,
          displayColor: palette.text,
        ),
        iconTheme: IconThemeData(color: palette.text),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: palette.text),
        child: child,
      ),
    );
  }

  Widget _sheetHeader(String title) {
    return SizedBox(
      height: 52,
      child: Row(
        children: <Widget>[
          const SizedBox(width: 20),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 20),
        ],
      ),
    );
  }
}

/// The sheet is a projection of the active session. Slider changes preview
/// immediately and only commit through the session's existing write queue.
class _ComicSettingsPanel extends StatelessWidget {
  const _ComicSettingsPanel({
    required this.preferences,
    required this.capabilities,
    required this.update,
    required this.commit,
  });

  final ComicReaderPreferences preferences;
  final ReaderPlatformCapabilities capabilities;
  final void Function(ComicReaderPreferences, {bool persist}) update;
  final VoidCallback commit;

  static const _label = TextStyle(
    color: Color(0xFFE8ECF0),
    fontFamily: readerPackageFontFamily,
    fontSize: 14,
    fontWeight: FontWeight.w500,
  );
  static const _control = Color(0xFF32373C);

  @override
  Widget build(BuildContext context) {
    final accent = ReaderPalette.fromPreset(ReaderThemePreset.deepNight).accent;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 10, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        '漫画设置',
                        style: _label.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  MotionIconButtonSurface(
                    child: IconButton(
                      tooltip: ReaderStrings.close,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const CircleAvatar(
                        radius: 16,
                        backgroundColor: _control,
                        child: Icon(
                          Icons.close_rounded,
                          size: 19,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 16),
                child: Column(
                  children: [
                    _group([
                      const SizedBox(height: 8),
                      _slider(
                        key: const ValueKey('comic-reader-content-width'),
                        label: ComicReaderStrings.contentWidth,
                        value: preferences.contentWidthFraction,
                        min: .1,
                        divisions: 90,
                        suffix: preferences.contentWidthFraction == 1
                            ? '（不限制）'
                            : '',
                        accent: accent,
                        onChanged: (value) => update(
                          preferences.copyWith(contentWidthFraction: value),
                          persist: false,
                        ),
                      ),
                      _slider(
                        key: const ValueKey('comic-reader-brightness'),
                        label: ComicReaderStrings.brightness,
                        value: preferences.brightness,
                        min: .25,
                        accent: accent,
                        onChanged: (value) => update(
                          preferences.copyWith(brightness: value),
                          persist: false,
                        ),
                      ),
                      if (capabilities.keepScreenOn)
                        _toggle(
                          ComicReaderStrings.keepAwake,
                          preferences.keepScreenOn,
                          (value) =>
                              update(preferences.copyWith(keepScreenOn: value)),
                        ),
                      if (capabilities.immersiveMode)
                        _toggle(
                          ComicReaderStrings.immersive,
                          preferences.immersiveMode,
                          (value) => update(
                            preferences.copyWith(immersiveMode: value),
                          ),
                        ),
                    ]),
                    const SizedBox(height: 12),
                    _group([
                      _toggle(
                        ComicReaderStrings.pageTurnShortcuts,
                        preferences.pageTurnShortcuts,
                        (value) => update(
                          preferences.copyWith(pageTurnShortcuts: value),
                        ),
                      ),
                      _choice<double>(
                        context,
                        key: const ValueKey('comic-reader-page-turn-fraction'),
                        label: ComicReaderStrings.pageTurnFraction,
                        value: preferences.pageTurnFraction,
                        choices: {
                          for (final ratio
                              in ComicReaderPreferences.pageTurnFractions)
                            ratio: _percent(ratio),
                        },
                        onChanged: (value) => update(
                          preferences.copyWith(pageTurnFraction: value),
                        ),
                      ),
                      _choice<ComicPageTurnLayout>(
                        context,
                        key: const ValueKey('comic-reader-page-turn-layout'),
                        label: ComicReaderStrings.pageTurnLayout,
                        value: preferences.pageTurnLayout,
                        choices: const {
                          ComicPageTurnLayout.vertical:
                              ComicReaderStrings.pageTurnVertical,
                          ComicPageTurnLayout.horizontal:
                              ComicReaderStrings.pageTurnHorizontal,
                        },
                        onChanged: (value) =>
                            update(preferences.copyWith(pageTurnLayout: value)),
                      ),
                      _toggle(
                        ComicReaderStrings.singleHandMode,
                        preferences.singleHandMode,
                        (value) =>
                            update(preferences.copyWith(singleHandMode: value)),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _percent(double value) => '${(value * 100).round()}%';

  Widget _group(List<Widget> children) => MotionMaterial(
    color: const Color(0xFF222528),
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );

  Widget _slider({
    required Key key,
    required String label,
    required double value,
    required double min,
    required Color accent,
    required ValueChanged<double> onChanged,
    int? divisions,
    String suffix = '',
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 10,
          children: [
            Text(label, style: _label),
            Text(
              '${_percent(value)}$suffix',
              style: _label.copyWith(
                color: accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      Semantics(
        label: label,
        child: SliderTheme(
          data: SliderThemeData(
            trackHeight: 4,
            activeTrackColor: accent,
            inactiveTrackColor: const Color(0xFF42484E),
            thumbColor: accent,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            tickMarkShape: SliderTickMarkShape.noTickMark,
          ),
          child: SizedBox(
            height: 48,
            child: MotionSlider(
              key: key,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              value: value,
              min: min,
              max: 1,
              divisions: divisions,
              semanticFormatterCallback: _percent,
              onChanged: onChanged,
              onChangeEnd: (_) => commit(),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _toggle(String label, bool value, ValueChanged<bool> onChanged) =>
      MotionSwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        minTileHeight: 48,
        title: Text(label, style: _label),
        value: value,
        onChanged: onChanged,
      );

  Widget _choice<T>(
    BuildContext context, {
    required Key key,
    required String label,
    required T value,
    required Map<T, String> choices,
    required ValueChanged<T> onChanged,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        ExcludeSemantics(child: Text(label, style: _label)),
        Semantics(
          label: label,
          child: Container(
            width: MediaQuery.textScalerOf(context).scale(14) * 4 + 60,
            padding: const EdgeInsets.only(left: 12, right: 8),
            decoration: BoxDecoration(
              color: _control,
              borderRadius: BorderRadius.circular(12),
            ),
            child: DropdownButtonHideUnderline(
              child: MotionDropdownButton<T>(
                key: key,
                value: value,
                isExpanded: true,
                style: _label,
                dropdownColor: _control,
                items: [
                  for (final choice in choices.entries)
                    DropdownMenuItem<T>(
                      value: choice.key,
                      child: Text(choice.value),
                    ),
                ],
                onChanged: (next) {
                  if (next != null) onChanged(next);
                },
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
