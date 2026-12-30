/// Content Library 正文图片缓存网关。
///
/// 将存储归属映射成用户可读漫画名称，不泄漏路径或持久化实现。
library;

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/cache/application/cover_cache_manager.dart';

final class ContentLibraryMangaImageCacheGateway implements MangaImageCacheGateway {
  const ContentLibraryMangaImageCacheGateway(this._load);
  final Future<ContentLibrary> Function() _load;
  @override
  Future<MangaImageCacheUsage> loadUsage() async {
    final library = await _load();
    final storage = await library.inspectMangaImageCache();
    final bytesByItem = <String, int>{for (final item in storage.items) item.itemId.value: item.bytes};
    final entries = <MangaImageCacheEntry>[];
    // LibraryQuery covers the full shelf budget. Public cache management never
    // exposes the titles of private or off-shelf books.
    final shelf = await library.listLibrary(const LibraryQuery());
    for (final item in shelf.items) {
      if (item.kind != ContentKind.manga) continue;
      var bytes = bytesByItem.remove(item.id.value) ?? 0;
      if (!item.source.isLocal) {
        final preview = sourceMangaPreviewCacheId(pluginId: item.source.pluginId, remoteContentId: item.source.remoteContentId);
        bytes += bytesByItem.remove(preview.value) ?? 0;
      }
      final private = item.visibility == LibraryVisibility.private;
      if (private && bytes == 0) continue;
      entries.add(MangaImageCacheEntry(itemId: item.id.value, title: private ? '私密漫画' : item.title, bytes: bytes));
    }
    for (final item in bytesByItem.entries) {
      entries.add(MangaImageCacheEntry(itemId: item.key, title: '未入架的漫画', bytes: item.value));
    }
    entries.sort((a, b) {
      final byBytes = b.bytes.compareTo(a.bytes);
      return byBytes != 0 ? byBytes : a.title.compareTo(b.title);
    });
    return MangaImageCacheUsage(
      totalBytes: storage.totalBytes,
      unattributedBytes: storage.unattributedBytes,
      entries: List<MangaImageCacheEntry>.unmodifiable(entries),
    );
  }

  @override
  Future<int> clear() async => (await _load()).clearMangaImageCache();
}
