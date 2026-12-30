/// 小说阅读器书签列表。
///
/// 职责：展示书签、请求删除或恢复章节位置。
/// 注意：持久化经宿主 TextReaderStateStore 完成，回调校验路由会话。
part of 'text_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

class _BookmarkActions {
  ReaderBookmark? removed;
  bool busy = false;
}

extension _TextReaderLibraryBookmarks on _TextReaderViewState {
  Widget _buildBookmarkList(
    BuildContext sheetContext,
    int routeSession,
    String routeBookId,
    TextReaderStateStore routeStore,
    _BookmarkActions actions,
  ) {
    bool current() =>
        _isRouteSessionCurrent(routeSession, routeBookId, store: routeStore);
    Future<void> change({ReaderBookmark? bookmark, bool undo = false}) async {
      if (actions.busy || !current()) return;
      actions.busy = true;
      _catalogRevision.value++;
      try {
        await _queueBookmarkMutation(() async {
          if (!current()) return;
          if (bookmark == null) {
            if (!_isCurrentBookmarked) {
              await _performToggleBookmark(routeSession);
            }
            return;
          }
          if (bookmark.bookId != routeBookId ||
              _bookmarks.any((b) => b.id == bookmark.id) == undo) {
            return;
          }
          try {
            if (undo) {
              await routeStore.addBookmark(bookmark);
            } else {
              await routeStore.removeBookmark(routeBookId, bookmark.id);
            }
          } catch (error) {
            if (current()) {
              await _reportFailure(
                _asFailure(error, ReaderFailureKind.persistence),
              );
            }
            return;
          }
          // Closing the sheet does not cancel a completed host write.
          if (!current()) return;
          actions.removed = undo ? null : bookmark;
          setState(() {
            _bookmarks = List.unmodifiable([
              for (final b in _bookmarks)
                if (b.id != bookmark.id) b,
              if (undo) bookmark,
            ]);
          });
        });
      } finally {
        actions.busy = false;
        if (current()) _catalogRevision.value++;
      }
    }

    return ValueListenableBuilder<int>(
      valueListenable: _catalogRevision,
      builder: (context, revision, child) {
        if (!current()) return const SizedBox.shrink();
        final removed = actions.removed;
        final marked = _isCurrentBookmarked;
        final items = _bookmarks.toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: removed == null
                          ? Text(
                              '共 ${items.length} 个书签',
                              style: TextStyle(
                                color: _palette.secondaryText,
                                fontSize: 13,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : TextButton.icon(
                              key: const ValueKey('reader-bookmark-undo'),
                              onPressed: actions.busy
                                  ? null
                                  : () => change(bookmark: removed, undo: true),
                              style: TextButton.styleFrom(
                                foregroundColor: _detailAccent,
                              ),
                              icon: const Icon(Icons.undo_rounded, size: 18),
                              label: const Text('撤销删除'),
                            ),
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey('reader-bookmark-add-current'),
                    onPressed:
                        actions.busy ||
                            marked ||
                            _progress == null ||
                            _content == null
                        ? null
                        : () => change(),
                    style: TextButton.styleFrom(
                      foregroundColor: _detailAccent,
                      disabledForegroundColor: _palette.secondaryText,
                    ),
                    icon: Icon(
                      marked
                          ? Icons.bookmark_added_outlined
                          : Icons.bookmark_add_outlined,
                      size: 18,
                    ),
                    label: Text(marked ? '此处已标记' : '标记此处'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: SingleChildScrollView(
                        child: _ReaderEmptyState(
                          icon: Icons.bookmark_border_rounded,
                          message: ReaderStrings.noBookmarks,
                          color: _palette.secondaryText,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                      itemCount: items.length,
                      itemBuilder: (BuildContext context, int index) {
                        final bookmark = items[index];
                        void remove() => unawaited(change(bookmark: bookmark));
                        return MotionListTile(
                          key: ValueKey('reader-bookmark-open-${bookmark.id}'),
                          contentPadding: const EdgeInsets.only(left: 6),
                          title: Text(
                            bookmark.chapterTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: ReaderSettingsTokens.medium,
                              fontSize: 15,
                              color: _palette.text,
                            ),
                          ),
                          subtitle: Text(
                            bookmark.excerpt,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: ReaderSettingsTokens.regular,
                              height: 1.6,
                              color: _palette.secondaryText,
                            ),
                          ),
                          trailing: ReaderAccessibleTooltip(
                            label: ReaderStrings.removeBookmark,
                            onTap: remove,
                            child: MotionIconButtonSurface(
                              child: IconButton(
                                key: ValueKey(
                                  'reader-bookmark-remove-${bookmark.id}',
                                ),
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 20,
                                  color: _palette.secondaryText,
                                ),
                                onPressed: actions.busy ? null : remove,
                              ),
                            ),
                          ),
                          onTap: () {
                            if (!current() ||
                                ModalRoute.of(sheetContext)?.isCurrent !=
                                    true ||
                                bookmark.bookId != routeBookId) {
                              return;
                            }
                            final ReaderProgress restoreProgress =
                                ReaderProgress(
                                  chapterId: bookmark.chapterId,
                                  paragraphId: bookmark.paragraphId,
                                  characterOffset: bookmark.characterOffset,
                                );
                            Navigator.of(sheetContext).pop();
                            unawaited(
                              _openChapter(
                                bookmark.chapterId,
                                dismissControls: true,
                                showLoadingOverlay: true,
                                restoreProgress: restoreProgress,
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}
