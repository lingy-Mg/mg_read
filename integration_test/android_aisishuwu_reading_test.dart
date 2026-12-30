/// Opt-in Android acceptance with an isolated package and a guest catalog.
/// Keep the Flutter surface opaque and record only IDs, counts and error codes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/discovery/application/content_library_source_prefetcher.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_saver.dart';
import 'package:mg_read/features/discovery/presentation/source_content_detail_sheet.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/application/reader_launch_failure.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/data/content_library_source_text_reader.dart';
import 'package:mg_read/features/reader/data/novel_chapter_reads.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const plugin = 'org.mgread.aisishuwu';
  const book = 'novel:book:981440';
  const live = bool.fromEnvironment('MGREAD_LIVE_ALICE');
  const nodeProcess = bool.fromEnvironment('MGREAD_TEST_ANDROID_NODE_PROCESS');
  const peer = bool.fromEnvironment('MGREAD_TEST_ALICE_PEER');
  testWidgets(
    'Android Alice guest reading from discovery and catalog',
    (tester) async {
      expect(const String.fromEnvironment('MGREAD_APPLICATION_ID_SUFFIX'), 'alicereadqa');
      await tester.pump();
      await const MethodChannel('mgread_plugin_runtime/android_backend')
          .invokeMethod<void>('select', {'backend': nodeProcess ? 'nodeProcess' : 'javet'});
      await AndroidNodeRuntimeSettings.instance.initialize();
      final runtime = PluginRuntime();
      addTearDown(runtime.debugDispose);
      final proxy = File('/data/user/0/com.mgread.mg_read.alicereadqa/files/test-proxy');
      final route = await proxy.exists() ? Uri.parse((await proxy.readAsString()).trim()) : null;
      if (route != null) {
        expect(route.host, '127.0.0.1');
        await runtime.configurePluginHttpProxy(route);
      }
      final status = await runtime.invoke(const RuntimeStatusInvocation());
      expect(status.runtimeKind, nodeProcess ? 'android-node-process' : 'android-javet');
      final installed = await runtime.invoke(const InstalledPluginsInvocation());
      final version = installed.singleWhere((item) => item.id == plugin).activeVersion;
      expect(version, isNotNull);
      debugPrint('Alice installed $version');
      final results = <Map<String, Object?>>[];
      binding.reportData = {'backend': status.runtimeKind, 'version': version, 'reads': results};
      final gateway = MgReadSourceContentGateway(
        runtime,
        DiagnosticsManager(sink: const NoopDiagnosticEventSink(), registry: AppDiagnosticEvents.registry, source: DiagnosticSource.app),
        () => throw StateError('Isolated source only'),
      );
      final detail = await gateway.getDetail(pluginId: plugin, id: book);
      final catalog = await gateway.getChapters(pluginId: plugin, id: book);
      expect(detail.summary.access, PluginAccessKind.free);
      expect(catalog.items.length, 8);
      expect(catalog.items.every((c) => c.isLocked == false), isTrue);
      debugPrint('Alice guest catalog ready');
      const home = Key('alice-test');
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => Stack(
              fit: StackFit.expand,
              children: [
                child!,
                const IgnorePointer(child: ColoredBox(color: Colors.black)),
              ],
            ),
            home: const Scaffold(key: home),
          ),
        ),
      );
      late Completer<void> tapped;
      final firstReads = <String, String>{};
      final data = await Directory.systemTemp.createTemp('alice-reading-');
      addTearDown(() => data.delete(recursive: true));
      final library = await ContentLibrary.open(dataRoot: data);
      addTearDown(library.close);
      final reads = NovelChapterReads.forLibrary(library, gateway);
      final launcher = ContentLibrarySourceTextReader(library, gateway);
      Future<LibraryItem>? readingItem;

      Future<LibraryItem> prepare(PluginSourceDescriptor source, PluginContentDetail detail, PluginChaptersResult catalog) async {
        final item = await library.ensureReadingItem(sourceBookRequest(source, detail));
        await library.syncNovelCatalog(itemId: item.id, chapters: sourceNovelCatalog(catalog.items));
        return item;
      }

      Future<void> read(PluginChapterSummary chapter, {bool resume = false, List<int>? coverBytes}) async {
        final watch = Stopwatch()..start();
        final id = chapter.id;
        final result = <String, Object?>{'chapter': id};
        results.add(result);
        try {
          final item = await readingItem!;
          // Even repeat taps and the post-rebind batch must reach the source.
          final fresh = await reads.load(item, id, refresh: true);
          await fresh.persistence;
          expect(fresh.fromDisk, isFalse);
          final rawHash = sha256.convert(utf8.encode(fresh.content.text!)).toString();
          final reader = await launcher.launch(
            item.id.value,
            entry: SourceReaderEntry(chapterId: resume ? null : id, coverBytes: coverBytes),
          );
          expect(reader.seed!.initialChapter.id, id);
          final body = await reader.dataSource.loadChapterContent(reader.bookId, id);
          final text = body.paragraphs.map((p) => p.text).join('\n\n');
          expect(body.chapterId, id);
          expect(text.trim().isNotEmpty, isTrue);
          result['length'] = text.length;
          result['paragraphs'] = body.paragraphs.length;
          result['sha256'] = sha256.convert(utf8.encode(text)).toString();
          expect(result['sha256'], rawHash);
          expect(RegExp(r'\u2063{3}[\u200b\u200c]{256}\u2063{3}').hasMatch(text), isFalse);
          expect(firstReads.putIfAbsent(id, () => rawHash), rawHash);
        } on ReaderLaunchFailure catch (e) {
          result['error'] = e.error.code.name;
        } on AppError catch (e) {
          result['error'] = e.code.name;
        } on ReaderFailure catch (e) {
          final cause = e.cause;
          result['error'] = cause is AppError ? cause.code.name : e.code;
        } finally {
          result['elapsedMs'] = watch.elapsedMilliseconds;
          debugPrint('Alice read ${jsonEncode(result)}');
        }
      }

      unawaited(
        showSourceContentDetailSheet(
          tester.element(find.byKey(home)),
          gateway: gateway,
          pluginId: plugin,
          pluginVersion: version!,
          id: book,
          initialDetail: detail,
          initialCatalog: catalog,
          refreshInitialContent: false,
          onTextChapterRequested:
              ({
                required source,
                required resume,
                required detail,
                required firstCatalogPage,
                required chapter,
                required entryCoverBytes,
              }) async {
                readingItem ??= prepare(source, detail, firstCatalogPage);
                tapped.complete(read(chapter, resume: resume, coverBytes: entryCoverBytes ?? detail.summary.coverBytes));
              },
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      for (final i in [0, 1, 0, 2, 1, 2]) {
        tapped = Completer<void>();
        final target = find.byKey(i == 0 ? const Key('source-detail-start-reading') : ValueKey('source-chapter-${catalog.items[i].id}'));
        await tester.ensureVisible(target);
        await tester.pump(const Duration(milliseconds: 350));
        final list = Scrollable.of(tester.element(target)).position;
        await tester.tap(target);
        await tester.pump();
        await tapped.future.timeout(const Duration(seconds: 70));
        expect(results.last['chapter'], catalog.items[i].id);
        if (results.where((r) => r.containsKey('error')).length >= 2) break;
        // Return to the top before looking up the lazily built start button.
        list.jumpTo(list.minScrollExtent);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }
      expect(results.where((r) => r.containsKey('error')), isEmpty);
      expect(firstReads.values.toSet().length, 3);
      // Rebind between reads. An old release must not cancel the next grant.
      if (route != null) {
        await runtime.configurePluginHttpProxy(null);
        await runtime.configurePluginHttpProxy(route);
        binding.reportData!['rebound'] = true;
      }
      Future<void> ordinaryPage() async {
        final other = await runtime.invoke(
          const SourceSearchInvocation(pluginId: 'org.mgread.android-runtime-fixture', query: 'android-webview'),
        );
        expect(other.items.single.title, 'webview:2');
        binding.reportData!['ordinaryPage'] = true;
      }

      await Future.wait([for (final chapter in catalog.items.take(3)) read(chapter), if (peer) ordinaryPage()]);
      expect(results.length, 9);
      expect(results.where((r) => r.containsKey('error')), isEmpty);
    },
    skip: !live,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
