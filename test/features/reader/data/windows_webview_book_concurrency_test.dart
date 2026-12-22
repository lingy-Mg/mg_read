// Opt in with MGREAD_LIVE_WEBVIEW_BOOK=1 (Standard Ebooks) or aisishuwu (live plugin).
// Compile mgread_browser_thread_test (Windows x64 Release) beforehand.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/discovery/application/content_library_source_prefetcher.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/application/chapter_cache_task_controller.dart';
import 'package:mg_read/features/reader/data/content_library_source_text_reader.dart';
import 'package:mg_read/features/reader/data/novel_chapter_reads.dart';
import '../../../core/settings/settings_testkit.dart';
import 'windows_webview_book_pipe.dart';

void main() {
  final source = Platform.environment['MGREAD_LIVE_WEBVIEW_BOOK'];
  final alice = source == 'aisishuwu';
  final enabled = Platform.isWindows && (alice || source == '1');
  if (enabled) _BookBinding();
  test(
    'live WebView2 shelf prefetch and whole-book download share a chapter and persist the book',
    () async {
      final root = await Directory.systemTemp.createTemp('mgread-webview2-book-');
      addTearDown(() async {
        // The WebView2 subprocess can keep its user-data folder open briefly.
        for (var i = 0; i < 20; i++) {
          try {
            await root.delete(recursive: true);
            return;
          } on FileSystemException {
            if (!await root.exists()) return;
            if (i == 19) rethrow;
            await Future<void>.delayed(const Duration(milliseconds: 250));
          }
        }
      });
      final pluginId = alice ? alicePlugin : bookPlugin;
      final bookId = alice ? 'novel:book:981440' : 'alice';
      final count = alice ? 8 : 12;
      final (plugins, version) = alice ? await _stageAlice(root) : (Directory('test/features/reader/data/fixtures').absolute, '1.0.0');
      final pipe = await BookWebViewPipe.start(root, pluginId: pluginId);
      addTearDown(pipe.close);
      final runtime = PluginRuntime.desktopForTesting(
        runtimeRepositoryRoot: Directory('packages/mg_read_node_runtime').absolute,
        runtimeDataRoot: Directory.fromUri(root.uri.resolve('runtime/')),
        developmentPluginRoot: plugins,
      );
      addTearDown(runtime.debugDispose);
      // desktopForTesting defaults to direct connections. Match Windows startup
      // for the real plugin's HTTP calls without changing any system settings.
      if (alice) await runtime.configureNodeEnvironmentProxy(true);
      final diagnostics = DiagnosticsManager(
        sink: const NoopDiagnosticEventSink(),
        registry: AppDiagnosticEvents.registry,
        source: DiagnosticSource.app,
      );
      final gateway = MgReadSourceContentGateway(runtime, diagnostics, () => throw StateError('Only the isolated source is available'));
      final data = Directory.fromUri(root.uri.resolve('library/'));
      await data.create();
      final library = await ContentLibrary.open(dataRoot: data);
      var closed = false;
      addTearDown(() async {
        if (!closed) await library.close();
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
      addTearDown(settings.close);
      await settings.initialize();
      await settings.set(AppSettingKeys.novelPreloadChapterCount, 3);
      final detail = await gateway.getDetail(pluginId: pluginId, id: bookId);
      final catalog = await gateway.getChapters(pluginId: pluginId, id: bookId);
      expect(catalog.items.length, count);
      if (alice) {
        expect(detail.summary.access, PluginAccessKind.free);
        expect(catalog.items.every((chapter) => chapter.isLocked == false), isTrue);
      }
      final ids = catalog.items.map((chapter) => chapter.id).toList();
      pipe.configureChapters(ids);
      stdout.writeln('Catalog $bookId: $count chapters');
      final item = await library.addLibraryItem(
        BookshelfAddRequest(
          title: detail.summary.title,
          author: detail.summary.author,
          kind: ContentKind.novel,
          pluginId: pluginId,
          pluginVersion: version,
          remoteContentId: bookId,
        ),
      );
      final id = item.id.value;
      final prefetch = ContentLibrarySourcePrefetcher(library, gateway, settings: settings);
      final tasks = container.read(chapterCacheTaskControllerProvider.notifier);
      final reader = ContentLibrarySourceTextReader(library, gateway, prefetch, settings, tasks);
      prefetch.start(item, initialDetail: detail, initialCatalog: catalog);
      await pipe.secondStarted.future.timeout(const Duration(seconds: 40));
      final reads = NovelChapterReads.forLibrary(library, gateway);
      expect(reads.isLoading(item, ids[1]), isTrue);
      final launch = await reader.launch(id);
      final done = Completer<ChapterCacheTaskState>();
      container.listen(chapterCacheTaskControllerProvider, (_, state) {
        if (state == null || done.isCompleted) return;
        if (state.status == ChapterCacheTaskStatus.waitingForInteraction ||
            state.failed > 0 ||
            state.status == ChapterCacheTaskStatus.completed) {
          done.complete(state);
        }
      });
      final before = await library.listAllCatalog(item.id);
      await launch.extensions.chapterCacheCapability!.startCaching(
        id,
        ReaderChapterCacheRequest(chapterCount: count, concurrency: 3, delay: const Duration(milliseconds: 300)),
      );
      try {
        for (var i = 0; i < 150 && !reads.isLoading(item, ids[2]); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(prefetch.hasInFlight(id), isTrue);
        expect(reads.isLoading(item, ids[1]), isTrue);
        expect(reads.isLoading(item, ids[2]), isTrue);
        stdout.writeln('Overlap confirmed: warm chapter 2, download chapter 3, three download workers');
      } finally {
        pipe.resumeSecond.complete();
      }
      final state = await done.future.timeout(const Duration(minutes: 3));
      stdout.writeln('Task ${state.status}: ${state.cached}/${state.total} cached, ${state.failed} failed');
      expect(state.status, ChapterCacheTaskStatus.completed);
      expect(state.cached, count);
      expect(state.failed, 0);
      await prefetch.waitFor(id);
      expect(pipe.created, 1);
      expect(pipe.visibilityChecks, greaterThan(0));
      expect(pipe.visits, unorderedEquals([if (!alice) 'text', ...ids]));
      expect(pipe.chapters, hasLength(count));
      await runtime.debugDispose();
      // Closing the wire schedules browser disposal without blocking the
      // transport. Keep pumping the native pipe until WebView2 acknowledges.
      await pipe.disposalAcknowledged.future.timeout(const Duration(seconds: 10));
      expect(pipe.disposed, 1);
      await pipe.close();
      await library.close();
      closed = true;
      final reopened = await ContentLibrary.open(dataRoot: data);
      addTearDown(reopened.close);
      final session = (await reopened.openNovelReaderSession(item.id))!;
      final offline = (await ContentLibrarySourceTextReader(reopened, gateway).warmLocal(id))!;
      final entries = await reopened.listAllCatalog(item.id);
      expect(entries.length, count);
      final evidence = <Map<String, Object?>>[];
      for (final entry in entries) {
        final chapter = entry.remoteIdentity;
        expect(entry.contentStatus, 'ready');
        expect(chapter, ids[entry.index]);
        if (entry.index > 0) expect(entry.contentVersion, before[entry.index].contentVersion + 1, reason: chapter);
        final stored = await session.readContent(entry) as NovelChapterContent;
        final hash = sha256.convert(utf8.encode(stored.text)).toString();
        expect(hash, pipe.chapters[chapter], reason: chapter);
        final reading = await offline.dataSource.loadChapterContent(id, chapter);
        expect(reading.paragraphs, isNotEmpty);
        final expected = stored.text.split(RegExp(r'\r?\n\s*\r?\n')).map((line) => line.trim()).where((line) => line.isNotEmpty);
        expect(reading.paragraphs.map((p) => p.text).join('\n\n') == expected.join('\n\n'), isTrue, reason: chapter);
        evidence.add({'id': chapter, 'chars': stored.text.length, 'version': entry.contentVersion, 'sha256': hash});
      }
      stdout.writeln('Verified offline ${jsonEncode(evidence)}');
      stdout.writeln('Native WebView2 created=${pipe.created} disposed=${pipe.disposed} hiddenChecks=${pipe.visibilityChecks}');
    },
    skip: !enabled,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

// Only expose the existing single-file plugin to the isolated development runtime.
Future<(Directory, String)> _stageAlice(Directory root) async {
  final plugins = Directory.fromUri(root.uri.resolve('plugins/'));
  final project = Directory('plugins/sources/aisishuwu').absolute;
  for (final path in ['package.json', 'assets/icon.png', 'dist/index.mjs']) {
    final source = File.fromUri(project.uri.resolve(path));
    final target = File.fromUri(plugins.uri.resolve('aisishuwu/$path'));
    await target.parent.create(recursive: true);
    await source.copy(target.path);
    if (path == 'dist/index.mjs') {
      final hash = sha256.convert(await target.readAsBytes()).toString();
      expect(hash, sha256.convert(await source.readAsBytes()).toString());
      stdout.writeln('Plugin entry SHA-256 $hash');
    }
  }
  final manifest = File.fromUri(plugins.uri.resolve('aisishuwu/package.json'));
  final version = jsonDecode(await manifest.readAsString())['version'] as String;
  stdout.writeln('Source $alicePlugin $version');
  return (plugins, version);
}

class _BookBinding extends LiveTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}
