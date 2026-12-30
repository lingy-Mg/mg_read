import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/reader/data/app_text_reader_state_store.dart';

/// Text-reader state adapter backed by the app's shared persistence owners.
///
/// Preferences are shared via [AppTextReaderStateStore]. Progress and
/// bookmarks are book-scoped and owned by [ContentLibrary]. This adapter never
/// opens a database or creates a second persistence owner.
final class ContentLibraryTextReaderStateStore extends AppTextReaderStateStore {
  ContentLibraryTextReaderStateStore(
    this._library, {
    required this.itemId,
    super.settings,
    this.localGeneration,
    LibraryReadingProgress? initialProgress,
    ReaderChapterInfo? selectedChapter,
    bool progressAlreadyLoaded = false,
  }) {
    // A chapter tap chooses the opening anchor without overwriting durable
    // progress (or losing accumulated reading time) if preparation fails.
    if (selectedChapter != null) {
      _sessionProgress = ReaderProgress(chapterId: selectedChapter.id, paragraphId: '', chapterIndex: selectedChapter.index);
    }
    if (progressAlreadyLoaded) {
      _durableProgress = Future<LibraryReadingProgress?>.value(initialProgress);
      _initialReadingSeconds = initialProgress?.totalReadingSeconds ?? 0;
    }
  }

  final ContentLibrary _library;
  final LibraryItemId itemId;
  final String? localGeneration;
  final Map<String, ReaderBookmark> _bookmarks = <String, ReaderBookmark>{};
  Future<void>? _bookmarksLoaded;
  Future<LibraryReadingProgress?>? _durableProgress;
  ReaderProgress? _sessionProgress;
  final Stopwatch _foregroundReading = Stopwatch();
  var _initialReadingSeconds = 0;

  @override
  Future<ReaderProgress?> loadProgress(String bookId) async {
    _requireBook(bookId);
    if (_sessionProgress case final progress?) return progress;
    final progress = await _loadDurableProgress();
    if (progress == null) return null;
    return ReaderProgress(
      chapterId: progress.chapterId,
      paragraphId: progress.paragraphId,
      characterOffset: progress.characterOffset,
      chapterIndex: progress.chapterIndex,
      chapterFraction: progress.chapterFraction,
      bookFraction: progress.bookFraction,
    );
  }

  @override
  Future<void> saveProgress(String bookId, ReaderProgress progress) async {
    _requireBook(bookId);
    await _loadDurableProgress();
    final value = LibraryReadingProgress(
      itemId: itemId,
      chapterId: progress.chapterId,
      paragraphId: progress.paragraphId,
      characterOffset: progress.characterOffset,
      chapterIndex: progress.chapterIndex,
      chapterFraction: progress.chapterFraction,
      bookFraction: progress.bookFraction,
      updatedAtUtc: DateTime.now().toUtc(),
      totalReadingSeconds: _initialReadingSeconds + _foregroundReading.elapsed.inSeconds,
    );
    if (localGeneration case final String generation) {
      if (!await _library.saveLocalReadingProgress(value, generation)) return;
    } else {
      await _library.saveProgress(value);
    }
    _sessionProgress = progress;
  }

  /// Counts only time while the reader is in the foreground.
  void startSession() => _foregroundReading.start();

  void onLifecycleChanged(ReaderLifecycleState state) {
    if (state == ReaderLifecycleState.foreground) {
      _foregroundReading.start();
    } else {
      _foregroundReading.stop();
    }
  }

  void finishSession() => _foregroundReading.stop();

  @override
  Future<List<ReaderBookmark>> loadBookmarks(String bookId) async {
    _requireBook(bookId);
    await (_bookmarksLoaded ??= _loadBookmarks());
    return List<ReaderBookmark>.unmodifiable(_bookmarks.values);
  }

  @override
  Future<void> addBookmark(ReaderBookmark bookmark) async {
    _requireBook(bookmark.bookId);
    await (_bookmarksLoaded ??= _loadBookmarks());
    if (localGeneration case final String generation) {
      if (!await _library.saveLocalReadingBookmark(_toLibraryBookmark(bookmark), generation)) return;
    } else {
      await _library.saveBookmark(_toLibraryBookmark(bookmark));
    }
    _bookmarks[bookmark.id] = bookmark;
  }

  @override
  Future<void> removeBookmark(String bookId, String bookmarkId) async {
    _requireBook(bookId);
    await (_bookmarksLoaded ??= _loadBookmarks());
    if (localGeneration case final String generation) {
      if (!await _library.deleteLocalReadingBookmark(itemId, bookmarkId, generation)) return;
    } else {
      await _library.deleteBookmark(itemId, bookmarkId);
    }
    _bookmarks.remove(bookmarkId);
  }

  Future<void> _loadBookmarks() async {
    for (final bookmark in await _library.loadBookmarks(itemId, ContentKind.novel)) {
      if (bookmark case final LibraryBookmark value) {
        _bookmarks[value.id] = _toReaderBookmark(value);
      }
    }
  }

  void _requireBook(String bookId) {
    if (bookId != itemId.value) {
      throw ArgumentError.value(bookId, 'bookId', 'Unexpected reader book ID.');
    }
  }

  Future<LibraryReadingProgress?> _loadDurableProgress() {
    return _durableProgress ??= _library.loadProgress(itemId).then((progress) {
      final novelProgress = progress is LibraryReadingProgress ? progress : null;
      _initialReadingSeconds = novelProgress?.totalReadingSeconds ?? 0;
      return novelProgress;
    });
  }
}

LibraryBookmark _toLibraryBookmark(ReaderBookmark bookmark) => LibraryBookmark(
  id: bookmark.id,
  itemId: LibraryItemId(bookmark.bookId),
  chapterId: bookmark.chapterId,
  paragraphId: bookmark.paragraphId,
  characterOffset: bookmark.characterOffset,
  chapterTitle: bookmark.chapterTitle,
  excerpt: bookmark.excerpt,
  createdAtUtc: bookmark.createdAt.toUtc(),
);

ReaderBookmark _toReaderBookmark(LibraryBookmark bookmark) => ReaderBookmark(
  id: bookmark.id,
  bookId: bookmark.itemId.value,
  chapterId: bookmark.chapterId,
  paragraphId: bookmark.paragraphId,
  characterOffset: bookmark.characterOffset,
  chapterTitle: bookmark.chapterTitle,
  excerpt: bookmark.excerpt,
  createdAt: bookmark.createdAtUtc,
);
