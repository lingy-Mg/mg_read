/// Best-effort access to regenerable comic bytes. The owner can identify a
/// shelf item or a source preview, and cache IO never owns the reader session.
library;

import 'dart:typed_data';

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
}
