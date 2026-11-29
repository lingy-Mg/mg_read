/// Best-effort access to regenerable comic bytes. The owner can identify a
/// shelf item or a source preview, and cache IO never owns the reader session.
library;

import 'dart:typed_data';

import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/content_limits.dart';

final class ContentLibraryComicImageCache {
  const ContentLibraryComicImageCache(this._loadLibrary, this.ownerId);

  final Future<ContentLibrary> Function() _loadLibrary;
  final LibraryItemId ownerId;

  Future<Uint8List?> read({required String chapterId, required String pageId, required int version}) async {
    try {
      final library = await _loadLibrary();
      final bytes = await library.readMangaImage(itemId: ownerId, chapterId: chapterId, pageId: pageId, contentVersion: version);
      if (bytes == null || bytes.isEmpty || bytes.length > ContentLimits.imageBytes) return null;
      return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    } on Object {
      return null;
    }
  }

  Future<void> save({
    required String chapterId,
    required String pageId,
    required int version,
    required Uint8List bytes,
    String? mimeType,
  }) async {
    try {
      final library = await _loadLibrary();
      await library.saveMangaImage(
        itemId: ownerId,
        chapterId: chapterId,
        pageId: pageId,
        contentVersion: version,
        bytes: bytes,
        mimeType: mimeType ?? 'image/unknown',
      );
    } on Object {
      // A disk failure must not hide successfully downloaded bytes.
    }
  }

  Future<void> clearChapter(String chapterId, Iterable<({String pageId, int contentVersion})> pages) async {
    final library = await _loadLibrary();
    await library.clearMangaChapterImages(itemId: ownerId, chapterId: chapterId, pages: pages);
  }
}

/// Coordinates image requests and explicit reloads within one reader session.
final class ComicImageRequests {
  final _pending = <({String chapterId, String imageId}), ({bool reload, Future<Uint8List> bytes})>{};
  final _chapterReloads = <String, Future<ComicChapterContent>>{};
  final _freshImages = <String, Set<String>>{};

  Future<Uint8List> load(String chapterId, String imageId, {required bool reload, required Future<Uint8List> Function(bool) fetch}) {
    final chapterReload = _chapterReloads[chapterId];
    if (chapterReload != null) return chapterReload.then((_) => load(chapterId, imageId, reload: reload, fetch: fetch));

    final key = (chapterId: chapterId, imageId: imageId);
    final remaining = _freshImages[chapterId];
    final shouldReload = reload || (remaining?.contains(imageId) ?? false);
    final active = _pending[key];
    if (active != null && (!shouldReload || active.reload)) return active.bytes;
    final task = active == null
        ? fetch(shouldReload)
        : active.bytes.then((_) => fetch(shouldReload), onError: (Object _, StackTrace _) => fetch(shouldReload));

    late final Future<Uint8List> tracked;
    tracked = task
        .then((bytes) {
          if (remaining != null && identical(_freshImages[chapterId], remaining)) {
            remaining.remove(imageId);
            if (remaining.isEmpty) _freshImages.remove(chapterId);
          }
          return bytes;
        })
        .whenComplete(() {
          if (identical(_pending[key]?.bytes, tracked)) _pending.remove(key);
        });
    _pending[key] = (reload: shouldReload, bytes: tracked);
    return tracked;
  }

  Future<ComicChapterContent> reloadChapter(String chapterId, Future<ComicChapterContent> Function() reload) {
    final active = _chapterReloads[chapterId];
    if (active != null) return active;
    // Drain older writes before clearing disk. New requests for this chapter
    // wait, then fetch fresh bytes even if another route populated the cache.
    final previousWrites = [
      for (final entry in _pending.entries)
        if (entry.key.chapterId == chapterId) entry.value.bytes.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    ];
    late final Future<ComicChapterContent> tracked;
    tracked = Future.wait(previousWrites)
        .then((_) => reload())
        .then((content) {
          if (identical(_chapterReloads[chapterId], tracked)) {
            _freshImages[chapterId] = {for (final image in content.images) image.id};
          }
          return content;
        })
        .whenComplete(() {
          if (identical(_chapterReloads[chapterId], tracked)) _chapterReloads.remove(chapterId);
        });
    _chapterReloads[chapterId] = tracked;
    return tracked;
  }

  void clear() {
    _pending.clear();
    _chapterReloads.clear();
    _freshImages.clear();
  }
}
