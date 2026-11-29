import 'dart:async';
import 'dart:typed_data';

import 'comic_models.dart';
import 'models.dart';

export 'contracts.dart'
    show ReaderBookRefreshCapability, ReaderCatalogRefreshDataSource;

/// Supplies comic metadata and progressively loaded image bytes.
///
/// Implementations own all networking, authentication, files, retries, and
/// persistent caching. The reader prioritizes visible images and preloads the
/// current chapter in page order, then the host-configured following chapter
/// count, with bounded concurrent calls. It never constructs URLs or opens
/// host storage directly.
abstract interface class ComicReaderDataSource {
  /// Loads lightweight metadata for [bookId].
  Future<ComicBookInfo> loadBookInfo(String bookId);

  /// Loads one cursor-based page of ordered comic chapters.
  Future<ComicChapterCatalogPage> loadChapterCatalog(
    String bookId, {
    String? cursor,
    int pageSize = 50,
  });

  /// Resolves one chapter by its zero-based full-book [index].
  Future<ComicChapterInfo> loadChapterAtIndex(String bookId, int index);

  /// Loads ordered image metadata for [chapterId].
  ///
  /// This does not require all image bytes to be ready. A remote host may wait
  /// only for the metadata/cache manifest needed for progressive loading.
  Future<ComicChapterContent> loadChapterContent(
    String bookId,
    String chapterId,
  );

  /// Loads encoded bytes for one stable image.
  ///
  /// The host may download and cache the image before completing this future.
  /// Calls may overlap and may be abandoned by a newer reader generation, so
  /// implementations must tolerate duplicate requests and late completion.
  /// A failure applies only to this image; the remaining chapter images stay
  /// available for reading.
  Future<Uint8List> loadImageBytes(
    String bookId,
    String chapterId,
    String imageId,
  );
}

/// Opts a comic source into durable image-level progress restoration.
///
/// Sources should implement it when image IDs remain stable across sessions.
/// The reader can restore from placeholder geometry and reconcile each image's
/// height as its bytes arrive. Sources without this marker save chapter starts.
abstract interface class ComicReaderPreciseProgressDataSource {}

/// Optional host capability for distinguishing readable bytes from a durable
/// image-cache hit. A reader still displays valid bytes when persistence fails,
/// but does not report that image as cached.
abstract interface class ComicReaderImageCacheStateDataSource {
  /// Returns whether the exact image bytes loaded in this session are present
  /// in the host's persistent cache.
  Future<bool> isImagePersistentlyCached(
    String bookId,
    String chapterId,
    String imageId,
  );
}

/// Optional retry access for images that the host can fetch again.
abstract interface class ComicReaderImageReloadDataSource {
  /// Fetches fresh bytes for one image. The failed cached bytes may still be
  /// present in the host's persistent cache when the reader requests this.
  Future<Uint8List> reloadImageBytes(
    String bookId,
    String chapterId,
    String imageId,
  );
}

/// Optional host capability for reloading a chapter's image list and bytes.
abstract interface class ComicReaderChapterReloadDataSource {
  /// Returns the current image list after invalidating its persistent cache.
  /// The next load of each image in the returned chapter fetches fresh bytes.
  Future<ComicChapterContent> reloadChapterContent(
    String bookId,
    String chapterId,
  );
}

/// Persists comic-specific state without reusing text position models.
abstract interface class ComicReaderStateStore {
  /// Loads the latest semantic comic progress, or null when none exists.
  Future<ComicReaderProgress?> loadProgress(String bookId);

  /// Persists semantic comic [progress].
  Future<void> saveProgress(String bookId, ComicReaderProgress progress);

  /// Loads comic presentation preferences, or null when none exist.
  Future<ComicReaderPreferences?> loadPreferences();

  /// Persists normalized comic [preferences].
  Future<void> savePreferences(ComicReaderPreferences preferences);

  /// Loads comic bookmarks for [bookId].
  Future<List<ComicReaderBookmark>> loadBookmarks(String bookId);

  /// Persists a comic [bookmark].
  Future<void> addBookmark(ComicReaderBookmark bookmark);

  /// Removes [bookmarkId] when it exists.
  Future<void> removeBookmark(String bookId, String bookmarkId);
}

/// Shares pending progress writes between store instances for one library.
abstract interface class ComicReaderProgressQueueProvider {
  ComicReaderProgressWriteQueue get progressWriteQueue;
}

/// Orders progress writes for each book and lets a new session await them.
final class ComicReaderProgressWriteQueue {
  final _pending = <String, Future<void>>{};

  Future<void> waitFor(String bookId) async {
    var pending = _pending[bookId];
    while (pending != null) {
      await pending;
      pending = _pending[bookId];
    }
  }

  Future<void> enqueue(String bookId, Future<void> Function() save) {
    final previous = _pending[bookId] ?? Future<void>.value();
    final write = previous.then((_) => save());
    late final Future<void> settled;
    settled = write
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          if (identical(_pending[bookId], settled)) _pending.remove(bookId);
        });
    _pending[bookId] = settled;
    return write;
  }
}

/// Optional notifications emitted by a comic reader session.
///
/// Comic sessions reuse lifecycle and failure categories while keeping their
/// book, chapter, progress, and bookmark models independent from text readers.
class ComicReaderObserver {
  /// Creates an observer whose callbacks are no-ops by default.
  const ComicReaderObserver();

  /// Called after a comic session successfully starts.
  FutureOr<void> onSessionStarted(String bookId) {}

  /// Called exactly once after the first real image is presented.
  FutureOr<void> onFirstContentPresented(
    ComicFirstContentPresentation presentation,
  ) {}

  /// Called as the session ends with its latest semantic [progress].
  FutureOr<void> onSessionEnded(String bookId, ComicReaderProgress? progress) {}

  /// Called once for each normalized application lifecycle transition.
  FutureOr<void> onLifecycleChanged(
    ReaderLifecycleState state,
    ComicReaderProgress? progress,
  ) {}

  /// Called after the current comic [chapter] changes.
  FutureOr<void> onChapterChanged(ComicChapterInfo chapter) {}

  /// Called for a recoverable [failure].
  FutureOr<void> onFailure(ReaderFailure failure) {}

  /// Requests that the host close or otherwise leave the comic reader.
  FutureOr<void> onExitRequested(ComicReaderProgress? progress) {}
}
