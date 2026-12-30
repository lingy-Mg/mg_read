/// Discovery comics use the persistent reader even before shelf membership.
/// Legacy preview bytes remain readable for matching images and versions.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/cache/data/content_library_manga_image_cache_gateway.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/data/content_library_source_comic_reader.dart';

void main() {
  const book = BookshelfAddRequest(
    kind: ContentKind.manga,
    title: '示例漫画',
    author: '示例作者',
    pluginId: 'org.example.manga',
    pluginVersion: '1.0.0',
    remoteContentId: 'manga-1',
  );
  late ContentLibrary library;
  late LibraryItem item;
  late _Gateway gateway;
  late String id;
  setUp(() async {
    final root = await Directory.systemTemp.createTemp('mg-read-discovery-comic-');
    library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    gateway = _Gateway();
    item = await library.ensureReadingItem(book);
    id = item.id.value;
    await library.syncMangaCatalog(
      itemId: item.id,
      chapters: const [MangaChapterDescriptor(remoteIdentity: 'chapter-1', title: '第一章', index: 0, pages: [])],
    );
  });

  ContentLibraryComicReaderDataSource open(LibraryItem current, ComicImageFetcher fetch) {
    final reader = ContentLibraryComicReaderDataSource(library: library, item: current, gateway: gateway, fetcher: fetch);
    addTearDown(reader.dispose);
    return reader;
  }

  test('discovery and shelf reuse legacy preview images and store new images under the book ID', () async {
    final legacy = sourceMangaPreviewCacheId(pluginId: book.pluginId, remoteContentId: book.remoteContentId);
    await library.saveMangaImage(
      itemId: legacy,
      chapterId: 'chapter-1',
      pageId: 'image-1',
      contentVersion: 1,
      bytes: [1, 2, 3],
      mimeType: 'image/png',
    );
    final downloads = <String>[];
    final discovery = open(item, (uri) async {
      downloads.add(uri.pathSegments.last);
      return Uint8List.fromList([4, 5, 6]);
    });
    expect(await discovery.loadImageBytes(id, 'chapter-1', 'image-1'), [1, 2, 3]);
    expect(await discovery.loadImageBytes(id, 'chapter-1', 'image-2'), [4, 5, 6]);
    expect(downloads, ['image-2.png']);
    expect(await library.readMangaImage(itemId: item.id, chapterId: 'chapter-1', pageId: 'image-2', contentVersion: 1), [4, 5, 6]);
    final management = ContentLibraryMangaImageCacheGateway(() async => library);
    final offShelf = await management.loadUsage();
    expect(offShelf.entries.map((entry) => entry.title), everyElement('未入架的漫画'));
    expect(offShelf.totalBytes, 6);
    await discovery.dispose();

    final saved = await library.addLibraryItem(book);
    final shelf = open(saved, (_) async => throw StateError('Missing cached image'));
    expect(await shelf.loadImageBytes(id, 'chapter-1', 'image-1'), [1, 2, 3]);
    expect(await shelf.loadImageBytes(id, 'chapter-1', 'image-2'), [4, 5, 6]);
    expect(gateway.contentCalls, 1);
    final usage = await management.loadUsage();
    expect(usage.entries.single.title, book.title);
    expect(usage.entries.single.bytes, 6);
    await shelf.reloadChapterContent(id, 'chapter-1');
    expect(await shelf.isImagePersistentlyCached(id, 'chapter-1', 'image-1'), isFalse);
    expect(await shelf.isImagePersistentlyCached(id, 'chapter-1', 'image-2'), isFalse);
  });

  test('ordered page identities survive promotion without persisting session-only URLs', () async {
    final reader = open(item, (_) async => throw StateError('Unexpected image download'));
    final manifests = await Future.wait([reader.loadChapterContent(id, 'chapter-1'), reader.loadChapterContent(id, 'chapter-1')]);
    expect(gateway.contentCalls, 1);
    expect(manifests.first.images.map((image) => (image.id, image.index)), [('image-2', 0), ('image-3', 1), ('image-1', 2)]);
    await reader.dispose();
    final saved = await library.addLibraryItem(book);
    final session = (await library.openMangaReaderSession(saved.id))!;
    final stored = await session.readContent(session.initialChapter) as MangaChapterContent;
    expect(stored.pages.map((page) => page.resource.url), everyElement(isNull));
    final shelf = open(saved, (_) async => throw StateError('Unexpected image download'));
    expect((await shelf.loadChapterContent(id, 'chapter-1')).images, manifests.first.images);
    expect(gateway.contentCalls, 1);
  });

  test('an outdated preview image is ignored and a failed download does not expose its URL', () async {
    await library.saveMangaImage(
      itemId: sourceMangaPreviewCacheId(pluginId: book.pluginId, remoteContentId: book.remoteContentId),
      chapterId: 'chapter-1',
      pageId: 'image-1',
      contentVersion: 2,
      bytes: [7],
      mimeType: 'image/png',
    );
    final reader = open(item, (uri) async => throw StateError('failed to download $uri'));
    await expectLater(
      reader.loadImageBytes(id, 'chapter-1', 'image-1'),
      throwsA(
        isA<ReaderFailure>()
            .having((failure) => failure.location, 'location', '下载漫画图片')
            .having((failure) => failure.message, 'message', isNot(contains('example.com'))),
      ),
    );
  });
}

final class _Gateway implements SourceContentGateway {
  int contentCalls = 0;

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    contentCalls++;
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: '示例漫画源',
      contentKind: PluginContentKind.manga,
      chapterId: chapterId,
      title: '第一章',
      updatedAt: null,
      text: null,
      pages: [
        for (final (index, order) in [30, 10, 20].indexed)
          PluginMangaPage(
            id: 'image-${index + 1}',
            index: order,
            url: Uri.parse('https://example.com/$chapterId/image-${index + 1}.png'),
            mimeType: 'image/png',
            width: 100,
            height: 200,
            resourcePolicy: PluginMangaPageResourcePolicy.sessionOnly,
            expiresAt: null,
          ),
      ],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
