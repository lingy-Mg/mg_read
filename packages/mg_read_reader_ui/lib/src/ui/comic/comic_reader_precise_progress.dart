part of 'comic_reader_view.dart';

/// Opt-in exact image progress support for stable image catalogs.
extension _ComicReaderPreciseProgress on _ComicReaderViewState {
  bool get _supportsPreciseProgress =>
      widget.dataSource is ComicReaderPreciseProgressDataSource;

  ComicReaderProgressWriteQueue _progressQueueFor(ComicReaderStateStore store) {
    if (store is ComicReaderProgressQueueProvider) {
      return (store as ComicReaderProgressQueueProvider).progressWriteQueue;
    }
    return _ComicReaderViewState._progressQueues[store] ??=
        ComicReaderProgressWriteQueue();
  }

  Future<void> _flushProgress() {
    _saveTimer?.cancel();
    final ComicReaderProgress? progress = _progress;
    if (progress == null) return Future<void>.value();
    return _queueProgressSave(
      store: widget.stateStore,
      bookId: widget.bookId,
      progress: progress,
    );
  }

  Future<void> _queueProgressSave({
    required ComicReaderStateStore store,
    required String bookId,
    required ComicReaderProgress progress,
    bool? precisePosition,
  }) {
    final bool precise =
        precisePosition ??
        (identical(store, widget.stateStore) && _supportsPreciseProgress);
    final ComicReaderProgress durableProgress = precise
        ? progress
        : _chapterStartProgress(progress);
    final _BookStoreKey stateKey = _BookStoreKey(store, bookId);
    final queue = _progressQueueFor(store);
    final String writeKey =
        '${durableProgress.chapterId}\u0000'
        '${durableProgress.chapterIndex}'
        '${precise ? '\u0000${durableProgress.imageId}\u0000${durableProgress.imageFraction.toStringAsPrecision(8)}' : ''}';
    if (_lastProgressWriteKeys[stateKey] == writeKey) {
      return queue.waitFor(bookId);
    }
    _lastProgressWriteKeys[stateKey] = writeKey;
    return queue
        .enqueue(bookId, () => store.saveProgress(bookId, durableProgress))
        .catchError((Object error, StackTrace stackTrace) {
          if (_lastProgressWriteKeys[stateKey] == writeKey) {
            _lastProgressWriteKeys.remove(stateKey);
          }
          if (!_disposed &&
              identical(store, widget.stateStore) &&
              bookId == widget.bookId) {
            unawaited(_reportFailure(_stateFailure(error)));
          }
        });
  }

  ComicReaderProgress _chapterStartProgress(ComicReaderProgress progress) {
    String firstImageId = progress.imageId;
    for (final _LoadedComicChapter chapter in _window) {
      if (chapter.info.id == progress.chapterId &&
          chapter.content.images.isNotEmpty) {
        firstImageId = chapter.content.images.first.id;
        break;
      }
    }
    final int total = _catalogTotal > 0
        ? _catalogTotal
        : math.max(progress.chapterIndex + 1, 1);
    return ComicReaderProgress(
      chapterId: progress.chapterId,
      imageId: firstImageId,
      imageFraction: 0,
      chapterIndex: progress.chapterIndex,
      chapterFraction: 0,
      bookFraction: (progress.chapterIndex / total).clamp(0, 1).toDouble(),
    );
  }
}
