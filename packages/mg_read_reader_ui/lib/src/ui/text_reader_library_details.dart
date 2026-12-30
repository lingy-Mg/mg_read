/// 小说阅读器作品详情面板的布局。
///
/// 职责：组合宿主提供的作品元数据、封面和来源链接。
/// 注意：不拥有作品数据或封面缓存；数据由 _TextReaderViewState 持有。
part of 'text_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

extension _TextReaderLibraryDetails on _TextReaderViewState {
  // 弹层在独立路由上，宿主更新书籍后需要同时刷新元数据和操作状态。
  Widget _buildBookDetailTab(int routeSession, String routeBookId) =>
      ValueListenableBuilder<int>(
        valueListenable: _catalogRevision,
        builder: (context, revision, child) {
          if (!_isRouteSessionCurrent(routeSession, routeBookId)) {
            return const SizedBox.shrink();
          }
          return _buildBookDetails(routeSession, routeBookId);
        },
      );

  Widget _buildBookDetails(int routeSession, String routeBookId) {
    final ReaderBookInfo? book = _book;
    final String description = book?.description?.trim() ?? '';
    final String chapter = _content?.title.trim() ?? '';
    final ReaderProgress? progress = _progress;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
      children: <Widget>[
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _buildDetailHero(book),
                if (_buildBookshelfAction() case final add?) ...[
                  const SizedBox(height: 10),
                  add,
                ],
                if (progress != null &&
                    !progress.isBookPreview &&
                    progress.chapterId == _content?.chapterId &&
                    chapter.isNotEmpty)
                  LayoutBuilder(
                    builder: (context, constraints) => _buildDetailProgress(
                      chapter,
                      progress.bookFraction,
                      compact:
                          constraints.maxWidth <
                          MediaQuery.textScalerOf(context).scale(13) * 13,
                    ),
                  ),
                if (description.isNotEmpty)
                  _BookSynopsis(
                    key: ValueKey(description),
                    description: description,
                    palette: _palette,
                  ),
                _buildDetailLinks(book, routeSession, routeBookId),
                if (widget.extensions.commentFeed != null &&
                    _preferences.showBookComments) ...<Widget>[
                  const SizedBox(height: 16),
                  _buildBookCommentSummary(
                    target: ReaderCommentTarget.book(routeBookId),
                    onPressed: () {
                      if (!_isRouteSessionCurrent(routeSession, routeBookId)) {
                        return;
                      }
                      _showComments(
                        ReaderCommentTarget.book(routeBookId),
                        title: ReaderCommentStrings.bookTitle,
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDetailHero(ReaderBookInfo? book) => LayoutBuilder(
    key: const ValueKey<String>('reader-book-detail-hero'),
    builder: (context, constraints) {
      final double width = constraints.maxWidth;
      final Widget cover = _buildDetailCover(
        book,
        (width * .24).clamp(76, 104),
      );
      final Widget metadata = _buildDetailMetadata(book, compact: width < 380);
      if (width < 248) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Center(child: cover),
            const SizedBox(height: 16),
            metadata,
          ],
        );
      }
      return Row(
        children: <Widget>[
          cover,
          SizedBox(width: width < 320 ? 14 : 20),
          Expanded(child: metadata),
        ],
      );
    },
  );

  Widget _buildDetailMetadata(ReaderBookInfo? book, {required bool compact}) {
    final String author = book?.author?.trim() ?? '';
    final String status = book?.statusLabel?.trim() ?? '';
    final int chapterCount = switch (book?.chapterCount) {
      final int count when count > 0 => count,
      _ => _catalogTotal,
    };
    final int words = book?.wordCount ?? 0;
    final List<String> labels = (book?.labels ?? const <String>[])
        .map((label) => label.trim())
        .where((label) => label.isNotEmpty && label != status)
        .toSet()
        .take(8)
        .toList(growable: false);
    final TextStyle statStyle = TextStyle(
      color: _palette.secondaryText,
      fontSize: 13,
      fontWeight: ReaderSettingsTokens.regular,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          book?.title ?? ReaderStrings.bookPreview,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: ReaderSettingsTokens.titleStyle.copyWith(
            fontSize: compact ? 18 : 20,
          ),
        ),
        if (author.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            author,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: _palette.secondaryText, fontSize: 14),
          ),
        ],
        if (status.isNotEmpty || chapterCount > 0 || words > 0) ...<Widget>[
          const SizedBox(height: 14),
          Wrap(
            key: const ValueKey<String>('reader-book-detail-stats'),
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: <Widget>[
              if (status.isNotEmpty)
                Text(
                  status,
                  style: statStyle.copyWith(
                    color: _detailAccent,
                    fontWeight: ReaderSettingsTokens.medium,
                  ),
                ),
              if (chapterCount > 0) Text('$chapterCount 章', style: statStyle),
              if (words > 0)
                Text('${_formatDetailWordCount(words)}字', style: statStyle),
            ],
          ),
        ],
        if (labels.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: <Widget>[
              for (final label in labels)
                Text(
                  label,
                  style: TextStyle(color: _palette.secondaryText, fontSize: 12),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Color get _detailAccent => ReaderSettingsTokens.accentText(_palette);

  String _formatDetailWordCount(int count) {
    if (count < 10000) return '$count';
    final double value = count / 10000;
    return '${value.toStringAsFixed(count % 10000 == 0 ? 0 : 1)}万';
  }

  Widget _buildDetailCover(ReaderBookInfo? book, double width) => Semantics(
    image: true,
    excludeSemantics: true,
    label: '${book?.title ?? ReaderStrings.bookPreview}的封面',
    child: SizedBox(
      key: const ValueKey<String>('reader-book-detail-cover'),
      width: width,
      height: width * 1.5,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: _bookCoverImage == null
            ? _buildDetailCoverFallback()
            : Image(
                key: const ValueKey<String>('reader-book-detail-cover-image'),
                image: _bookCoverImage!,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder:
                    (BuildContext context, Object error, StackTrace? stack) =>
                        _buildDetailCoverFallback(),
              ),
      ),
    ),
  );

  Widget _buildDetailCoverFallback() => DecoratedBox(
    key: const ValueKey<String>('reader-book-detail-cover-placeholder'),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color.lerp(_palette.panel, _palette.accent, .10)!,
          Color.lerp(_palette.panel, _palette.accent, .24)!,
        ],
      ),
    ),
    child: Stack(
      alignment: Alignment.center,
      children: <Widget>[
        Positioned(
          left: 6,
          top: 0,
          bottom: 0,
          child: VerticalDivider(width: 1, color: _palette.divider),
        ),
        Positioned(
          right: 8,
          top: -4,
          child: Icon(
            Icons.bookmark,
            color: _palette.accent.withValues(alpha: .65),
            size: 20,
          ),
        ),
        Icon(Icons.auto_stories_outlined, size: 32, color: _detailAccent),
      ],
    ),
  );

  Widget _buildDetailProgress(
    String chapter,
    double fraction, {
    required bool compact,
  }) {
    final String percent = '${(fraction * 100).toStringAsFixed(1)}%';
    return Semantics(
      label: '正在读，$chapter，全书进度 $percent',
      excludeSemantics: true,
      child: Column(
        children: <Widget>[
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Icon(Icons.auto_stories_outlined, size: 17, color: _detailAccent),
              const SizedBox(width: 7),
              if (!compact) ...[
                Text(
                  '正在读',
                  style: TextStyle(
                    color: _detailAccent,
                    fontSize: 13,
                    fontWeight: ReaderSettingsTokens.medium,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  chapter,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _palette.secondaryText, fontSize: 13),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                percent,
                style: TextStyle(
                  color: _detailAccent,
                  fontSize: 13,
                  fontWeight: ReaderSettingsTokens.medium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          MotionLinearProgressIndicator(
            value: fraction,
            minHeight: 3,
            borderRadius: BorderRadius.circular(2),
            color: _palette.accent,
            backgroundColor: _palette.divider,
          ),
        ],
      ),
    );
  }

  Widget _buildDetailLinks(
    ReaderBookInfo? book,
    int routeSession,
    String routeBookId,
  ) {
    final String latest = book?.latestChapterTitle?.trim() ?? '';
    final String sourceName = book?.sourceName?.trim() ?? '';
    final Uri? url = _sourceDisplayUri;
    final String source = sourceName.isEmpty ? url?.host ?? '' : sourceName;
    final bool canRefresh = widget.extensions.bookRefreshCapability != null;
    if (latest.isEmpty && source.isEmpty && !canRefresh) {
      return const SizedBox.shrink();
    }

    void refresh() {
      if (_isRouteSessionCurrent(routeSession, routeBookId)) {
        unawaited(_refreshBookFromHost());
      }
    }

    return Column(
      children: <Widget>[
        const SizedBox(height: 20),
        Divider(height: 1, thickness: .5, color: _palette.divider),
        const SizedBox(height: 6),
        if (latest.isNotEmpty)
          _buildDetailLink(
            icon: Icons.history_rounded,
            title: '最新章节',
            label: latest,
            url: book?.latestChapterUrl,
          ),
        if (source.isNotEmpty || canRefresh)
          LayoutBuilder(
            builder: (context, constraints) => Row(
              children: <Widget>[
                if (source.isNotEmpty)
                  Expanded(
                    child: _buildDetailLink(
                      icon: Icons.language_rounded,
                      title: '内容来源',
                      label: source,
                      url: url,
                    ),
                  )
                else
                  const Spacer(),
                if (canRefresh)
                  _buildDetailRefreshButton(
                    refresh,
                    compact:
                        source.isNotEmpty &&
                        constraints.maxWidth <
                            130 +
                                MediaQuery.textScalerOf(context).scale(13) * 14,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildDetailLink({
    required IconData icon,
    required String title,
    required String label,
    required Uri? url,
  }) {
    final VoidCallback? open = url == null
        ? null
        : () => unawaited(_openSourceUrl(url));
    return InkWell(
      onTap: open,
      excludeFromSemantics: true,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 18, color: _palette.secondaryText),
            const SizedBox(width: 8),
            Flexible(
              child: Wrap(
                spacing: 12,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      color: _palette.secondaryText,
                    ),
                  ),
                  Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: ReaderSettingsTokens.medium,
                      color: open == null ? _palette.text : _detailAccent,
                    ),
                  ),
                ],
              ),
            ),
            if (open != null)
              ReaderAccessibleTooltip(
                label: ReaderStrings.openSourceUrl,
                link: true,
                onTap: open,
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: Icon(
                    Icons.open_in_new_rounded,
                    size: 15,
                    color: _detailAccent,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailRefreshButton(
    VoidCallback refresh, {
    required bool compact,
  }) {
    const key = ValueKey<String>('reader-refresh-book-detail');
    final icon = _bookRefreshLoading
        ? const SizedBox.square(
            dimension: 16,
            child: MotionCircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.sync_rounded, size: 18);
    final String label = _bookRefreshLoading
        ? '更新中'
        : ReaderStrings.refreshBook;
    if (compact) {
      return ReaderAccessibleTooltip(
        label: label,
        onTap: refresh,
        child: MotionIconButtonSurface(
          child: IconButton(
            key: key,
            onPressed: _bookRefreshLoading ? null : refresh,
            color: _detailAccent,
            icon: icon,
          ),
        ),
      );
    }
    return TextButton.icon(
      key: key,
      style: TextButton.styleFrom(
        foregroundColor: _detailAccent,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      onPressed: _bookRefreshLoading ? null : refresh,
      icon: icon,
      label: Text(
        label,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: ReaderSettingsTokens.medium,
        ),
      ),
    );
  }
}

class _BookSynopsis extends StatefulWidget {
  const _BookSynopsis({
    required this.description,
    required this.palette,
    super.key,
  });

  final String description;
  final ReaderPalette palette;

  @override
  State<_BookSynopsis> createState() => _BookSynopsisState();
}

class _BookSynopsisState extends State<_BookSynopsis> {
  static const int _previewLines = 5;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final style = DefaultTextStyle.of(context).style.copyWith(
      fontSize: 15,
      fontWeight: ReaderSettingsTokens.regular,
      height: 1.75,
      color: Color.lerp(palette.text, palette.secondaryText, .45),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.description, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: _previewLines,
        )..layout(maxWidth: constraints.maxWidth);
        final bool collapsible = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text('作品简介', style: ReaderSettingsTokens.titleStyle),
                ),
                if (collapsible)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor: palette.secondaryText,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    onPressed: () => setState(() => _expanded = !_expanded),
                    label: Text(_expanded ? '收起' : '展开'),
                    iconAlignment: IconAlignment.end,
                    icon: Icon(
                      _expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                    ),
                  )
                else
                  const SizedBox(height: 48),
              ],
            ),
            Text(
              widget.description,
              maxLines: collapsible && !_expanded ? _previewLines : null,
              overflow: collapsible && !_expanded
                  ? TextOverflow.ellipsis
                  : TextOverflow.clip,
              style: style,
            ),
          ],
        );
      },
    );
  }
}
