/// 阅读器章节缓存入口。
///
/// 职责：
/// - 在正文顶栏更多菜单中通过滑动条收集章节数，并横向组合并发数与请求延迟。
/// - 只将经过边界校验的意图交给宿主 capability。
///
/// 注意：
/// - 不访问网络、文件或持久化，也不拥有全局任务进度与取消状态。
part of 'text_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

enum _ReaderOverflowAction { cacheChapters, refreshBook, refreshChapter }

extension _TextReaderCacheDialog on _TextReaderViewState {
  Widget _buildReaderOverflowMenu({required bool includeChapterRefresh}) {
    return ReaderAccessibleTooltip(
      key: const ValueKey<String>('reader-top-overflow'),
      label: ReaderStrings.more,
      expanded: _readerOverflowMenuExpanded,
      onTap: _showReaderOverflowMenu,
      child: MotionPopupMenuSurface(
        child: PopupMenuButton<_ReaderOverflowAction>(
          elevation: 0,
          popUpAnimationStyle: motionDisabled(context)
              ? AnimationStyle.noAnimation
              : null,
          key: _readerOverflowMenuKey,
          // The outer stable tooltip owns hover and accessibility. Keeping this
          // empty prevents PopupMenuButton from adding a second OverlayPortal.
          tooltip: '',
          icon: const ExcludeSemantics(child: Icon(Icons.more_vert_rounded)),
          onOpened: () => _setReaderOverflowMenuExpanded(true),
          onCanceled: () => _setReaderOverflowMenuExpanded(false),
          onSelected: (_ReaderOverflowAction action) {
            _setReaderOverflowMenuExpanded(false);
            switch (action) {
              case _ReaderOverflowAction.cacheChapters:
                unawaited(_showCacheChaptersDialog());
              case _ReaderOverflowAction.refreshBook:
                unawaited(_refreshBookFromHost());
              case _ReaderOverflowAction.refreshChapter:
                _refreshFromToolbar();
            }
          },
          constraints: const BoxConstraints(minWidth: 192, maxWidth: 280),
          itemBuilder: (BuildContext context) => [
            if (includeChapterRefresh)
              PopupMenuItem(
                value: _ReaderOverflowAction.refreshChapter,
                child: ReaderMenuEntry(
                  palette: _palette,
                  icon: const Icon(Icons.refresh_rounded),
                  label: ReaderStrings.refreshChapter,
                ),
              ),
            if (widget.extensions.bookRefreshCapability != null)
              PopupMenuItem(
                value: _ReaderOverflowAction.refreshBook,
                enabled: !_bookRefreshLoading,
                child: ReaderMenuEntry(
                  palette: _palette,
                  icon: _bookRefreshLoading
                      ? const SizedBox.square(
                          dimension: 20,
                          child: MotionCircularProgressIndicator(
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.sync_rounded),
                  label: ReaderStrings.refreshBook,
                ),
              ),
            if (widget.extensions.chapterCacheCapability != null)
              PopupMenuItem(
                value: _ReaderOverflowAction.cacheChapters,
                child: ReaderMenuEntry(
                  palette: _palette,
                  icon: const Icon(Icons.download_for_offline_outlined),
                  label: ReaderStrings.cacheChapters,
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showReaderOverflowMenu() {
    _readerOverflowMenuKey.currentState?.showButtonMenu();
  }

  void _setReaderOverflowMenuExpanded(bool expanded) {
    if (!mounted || _readerOverflowMenuExpanded == expanded) return;
    setState(() => _readerOverflowMenuExpanded = expanded);
  }

  Future<void> _showCacheChaptersDialog() async {
    final ReaderChapterCacheCapability? capability =
        widget.extensions.chapterCacheCapability;
    if (capability == null) return;
    final int reportedTotal = _catalogTotal > 0
        ? _catalogTotal
        : (_book?.chapterCount ?? _catalog.length);
    final int total = reportedTotal < 0 ? 0 : reportedTotal;
    final int session = _sessionGeneration;
    final String bookId = widget.bookId;
    final GlobalKey<FormState> formKey = GlobalKey<FormState>();
    int chapterCount = 0;
    int concurrency = 1;
    int delaySeconds = 3;
    final palette = _palette;
    final theme = readerThemeData(palette);
    final label = ReaderSettingsTokens.labelStyle.copyWith(
      color: palette.text,
      fontFamily: readerPackageFontFamily,
    );
    final note = label.copyWith(fontSize: 13, color: palette.secondaryText);
    final accent = ReaderSettingsTokens.accentText(palette);
    final readerTheme = theme.copyWith(
      textTheme: theme.textTheme.copyWith(
        bodyLarge: label.copyWith(fontSize: 16),
      ),
    );

    Widget numberField({
      required Key key,
      required String title,
      required int initial,
      required int min,
      required int max,
      required ValueChanged<int> onChanged,
      String? suffix,
    }) {
      final range = '$min–$max';
      return MotionTextFormField(
        key: key,
        initialValue: '$initial',
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: title,
          labelStyle: label,
          floatingLabelStyle: label.copyWith(color: accent),
          helperText: range,
          helperStyle: note,
          suffixText: suffix,
          suffixStyle: label,
          filled: true,
          fillColor: ReaderSettingsTokens.mutedControl(palette),
          border: OutlineInputBorder(
            borderSide: BorderSide.none,
            borderRadius: BorderRadius.circular(
              ReaderSettingsTokens.controlRadius,
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: accent),
            borderRadius: BorderRadius.circular(
              ReaderSettingsTokens.controlRadius,
            ),
          ),
        ),
        validator: (value) {
          final parsed = int.tryParse(value ?? '');
          return parsed == null || parsed < min || parsed > max ? range : null;
        },
        onChanged: (value) => onChanged(int.tryParse(value) ?? -1),
      );
    }

    final ReaderChapterCacheRequest?
    request = await showDialog<ReaderChapterCacheRequest>(
      context: context,
      barrierColor: ReaderSettingsTokens.sheetBarrier(_palette),
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: motionOverlayBuilder(
        context,
        (BuildContext dialogContext) => MotionTheme(
          data: readerTheme,
          child: StatefulBuilder(
            builder: (BuildContext dialogContext, StateSetter setDialogState) =>
                MotionAlertDialog(
                  insetPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  constraints: const BoxConstraints(maxWidth: 560),
                  title: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    children: [
                      const Text(ReaderStrings.cacheChapters),
                      Text(
                        '$chapterCount / $total',
                        key: const ValueKey<String>(
                          'reader-cache-chapter-value',
                        ),
                        semanticsLabel:
                            '${ReaderStrings.cacheChapterCount} $chapterCount，共 $total 章',
                        style: label.copyWith(
                          color: accent,
                          fontWeight: ReaderSettingsTokens.medium,
                        ),
                      ),
                    ],
                  ),
                  titleTextStyle: ReaderSettingsTokens.titleStyle.copyWith(
                    color: palette.text,
                    fontFamily: readerPackageFontFamily,
                  ),
                  titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                  contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
                  actionsPadding: const EdgeInsets.fromLTRB(12, 6, 16, 14),
                  scrollable: true,
                  content: SizedBox(
                    width: double.maxFinite,
                    child: Form(
                      key: formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MotionSlider(
                            key: const ValueKey<String>(
                              'reader-cache-chapter-slider',
                            ),
                            value: chapterCount.toDouble(),
                            min: 0,
                            max: total == 0 ? 1 : total.toDouble(),
                            divisions: total == 0 ? null : total,
                            label: '$chapterCount',
                            semanticFormatterCallback: (double value) =>
                                '缓存 ${value.round()} 章，共 $total 章',
                            onChanged: total == 0
                                ? null
                                : (value) {
                                    setDialogState(() {
                                      chapterCount = value.round().clamp(
                                        0,
                                        total,
                                      );
                                    });
                                  },
                          ),
                          Text(
                            '${ReaderStrings.chapterCountRange}：${ReaderStrings.chapterCountRangeLabel(total)}',
                            style: note,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            ReaderStrings.cacheChapterRangeHint,
                            style: note,
                          ),
                          const SizedBox(height: 16),
                          Builder(
                            builder: (context) {
                              // AlertDialog 会预先测量内容高度，表单内不能使用 LayoutBuilder。
                              // 保持 Flex 和两个表单域的层级稳定，横竖屏切换时保留已输入值。
                              final stacked =
                                  MediaQuery.sizeOf(context).width <
                                  MediaQuery.textScalerOf(context).scale(14) *
                                          8 +
                                      128;
                              return Flex(
                                direction: stacked
                                    ? Axis.vertical
                                    : Axis.horizontal,
                                crossAxisAlignment: stacked
                                    ? CrossAxisAlignment.stretch
                                    : CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                spacing: 12,
                                children: [
                                  Expanded(
                                    flex: stacked ? 0 : 1,
                                    child: numberField(
                                      key: const ValueKey<String>(
                                        'reader-cache-concurrency',
                                      ),
                                      title: ReaderStrings.cacheConcurrency,
                                      initial: 1,
                                      min: 1,
                                      max: 8,
                                      onChanged: (value) => concurrency = value,
                                    ),
                                  ),
                                  Expanded(
                                    flex: stacked ? 0 : 1,
                                    child: numberField(
                                      key: const ValueKey<String>(
                                        'reader-cache-delay',
                                      ),
                                      title: ReaderStrings.cacheDelay,
                                      suffix: ReaderStrings.cacheDelaySeconds,
                                      initial: 3,
                                      min: 0,
                                      max: 60,
                                      onChanged: (value) =>
                                          delaySeconds = value,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  actions: <Widget>[
                    TextButton(
                      style: TextButton.styleFrom(
                        textStyle: label,
                        foregroundColor: palette.secondaryText,
                      ),
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      child: const Text(ReaderStrings.close),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        textStyle: label.copyWith(
                          fontWeight: ReaderSettingsTokens.medium,
                        ),
                        backgroundColor: accent,
                        foregroundColor: theme.colorScheme.onPrimary,
                      ),
                      key: const ValueKey<String>('reader-cache-start'),
                      onPressed: () {
                        if (formKey.currentState?.validate() != true) return;
                        Navigator.of(dialogContext).pop(
                          ReaderChapterCacheRequest(
                            chapterCount: chapterCount,
                            concurrency: concurrency,
                            delay: Duration(seconds: delaySeconds),
                          ),
                        );
                      },
                      child: const Text(ReaderStrings.startCaching),
                    ),
                  ],
                ),
          ),
        ),
      ),
    );
    if (request == null || !_isRouteSessionCurrent(session, bookId)) return;
    try {
      await capability.startCaching(bookId, request);
    } catch (error) {
      if (_isRouteSessionCurrent(session, bookId)) {
        await _reportFailure(_asFailure(error, ReaderFailureKind.persistence));
      }
    }
  }
}
