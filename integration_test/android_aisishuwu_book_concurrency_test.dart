/// Android live test. Stage the unmodified Alice package in alicereadqa.
/// Set MGREAD_LIVE_ALICE and optionally MGREAD_TEST_ALICE_PEER with the
/// Android runtime fixture. Only IDs, hashes and timing leave the device.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:integration_test/integration_test.dart';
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

import '../test/core/diagnostics/diagnostics_testkit.dart';
import '../test/core/settings/settings_testkit.dart';

String _hash(String value) => sha256.convert(utf8.encode(value)).toString();

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const plugin = 'org.mgread.aisishuwu';
  const book = 'novel:book:981440';
  const live = bool.fromEnvironment('MGREAD_LIVE_ALICE');
  const nodeProcess = bool.fromEnvironment('MGREAD_TEST_ANDROID_NODE_PROCESS');
  const peer = bool.fromEnvironment('MGREAD_TEST_ALICE_PEER');
  testWidgets(
    'Android Alice shelf prefetch, full download and offline replay',
    (tester) async {
      expect(const String.fromEnvironment('MGREAD_APPLICATION_ID_SUFFIX'), 'alicereadqa');
      await tester.pump();
      const files = '/data/user/0/com.mgread.mg_read.alicereadqa/files';
      const coldReplay = bool.fromEnvironment('MGREAD_ALICE_COLD_REPLAY');
      final retained = Directory('$files/alice-replay');
      final marker = File('${retained.path}/ready.json');
      // Android owns the native runtime. For a true cold read, stop this QA
      // package after the first pass and launch the same APK without the proxy.
      if (coldReplay && await retained.exists()) {
        final saved = jsonDecode(await marker.readAsString()) as Map<String, dynamic>;
        expect(saved['pid'], isNot(pid));
        final hashes = Map<String, String>.from(saved['hashes'] as Map);
        expect(hashes.length, 8);
        final chapters = await _verifyLocal(retained, saved['id'] as String, List<String>.from(saved['ids'] as List), hashes);
        binding.reportData = {'coldReplay': true, 'oldPid': saved['pid'], 'pid': pid, 'chapters': chapters};
        await retained.delete(recursive: true);
        return;
      }
      await const MethodChannel(
        'mgread_plugin_runtime/android_backend',
      ).invokeMethod<void>('select', {'backend': nodeProcess ? 'nodeProcess' : 'javet'});
      await AndroidNodeRuntimeSettings.instance.initialize();
      final runtime = PluginRuntime();
      addTearDown(runtime.debugDispose);
      final proxy = File('$files/test-proxy');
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
      const workers = int.fromEnvironment('MGREAD_ALICE_WORKERS', defaultValue: 3);
      expect(workers, greaterThanOrEqualTo(2));
      final report = <String, Object?>{'backend': status.runtimeKind, 'version': version, 'book': book, 'workers': workers};
      binding.reportData = report;

      final source = MgReadSourceContentGateway(
        runtime,
        DiagnosticsManager(sink: const NoopDiagnosticEventSink(), registry: AppDiagnosticEvents.registry, source: DiagnosticSource.app),
        () => throw StateError('Isolated source only'),
      );

      final detail = await source.getDetail(pluginId: plugin, id: book);
      final catalog = await source.getChapters(pluginId: plugin, id: book);
      expect(detail.summary.access, PluginAccessKind.free);
      const count = 8;
      expect(catalog.items.length, count);
      expect(catalog.items.every((c) => c.isLocked == false), isTrue);
      final ids = catalog.items.map((c) => c.id).toList();
      expect(ids.toSet().length, count);
      debugPrint('Alice guest catalog ready');

      final data = coldReplay ? await retained.create() : await Directory.systemTemp.createTemp('alice-book-');
      var keepForReplay = false;
      addTearDown(() async {
        if (!keepForReplay) await data.delete(recursive: true);
      });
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

      final gateway = _ObservedGateway(source, ids);
      report['calls'] = gateway.calls;
      final item = await library.addLibraryItem(
        BookshelfAddRequest(
          title: detail.summary.title,
          author: detail.summary.author,
          kind: ContentKind.novel,
          pluginId: plugin,
          pluginVersion: version!,
          remoteContentId: book,
        ),
      );
      final id = item.id.value;
      final sink = RecordingDiagnosticEventSink();
      final prefetch = ContentLibrarySourcePrefetcher(
        library,
        gateway,
        settings: settings,
        diagnostics: DiagnosticsManager(sink: sink, registry: AppDiagnosticEvents.registry, source: DiagnosticSource.app),
      );
      final tasks = container.read(chapterCacheTaskControllerProvider.notifier);
      final reader = ContentLibrarySourceTextReader(library, gateway, prefetch, settings, tasks);
      prefetch.start(item, initialDetail: detail, initialCatalog: catalog);

      await gateway.second.future.timeout(const Duration(seconds: 50));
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
      expect(before.first.contentStatus, 'ready');
      expect(before.skip(1).every((e) => e.contentReference == null), isTrue);
      await launch.extensions.chapterCacheCapability!.startCaching(
        id,
        ReaderChapterCacheRequest(chapterCount: count, concurrency: workers, delay: const Duration(milliseconds: 300)),
      );

      // Observe real overlap. No requests or WebView callbacks are held open.
      await gateway.third.future.timeout(const Duration(seconds: 10));
      expect(prefetch.hasInFlight(id), isTrue);
      expect(reads.isLoading(item, ids[1]), isTrue);
      expect(reads.isLoading(item, ids[2]), isTrue);
      expect(gateway.active, containsAll(ids.sublist(1, 3)));
      report['overlap'] = gateway.active.toList();
      debugPrint('Alice overlap $workers workers');
      if (peer) {
        final other = await runtime
            .invoke(const SourceSearchInvocation(pluginId: 'org.mgread.android-runtime-fixture', query: 'android-webview'))
            .timeout(const Duration(seconds: 40));
        expect(other.items.single.title, 'webview:2');
        report['ordinaryPage'] = true;
      }
      final state = await done.future.timeout(const Duration(minutes: 3));
      report['cached'] = state.cached;
      report['failed'] = state.failed;
      debugPrint('Alice task ${state.status} ${state.cached}/${state.total}, failed ${state.failed}');
      expect(state.status, ChapterCacheTaskStatus.completed);
      expect(state.cached, count);
      expect(state.failed, 0);
      await prefetch.waitFor(id).timeout(const Duration(seconds: 20));
      expect(prefetch.hasInFlight(id), isFalse);
      // Prefetch is best effort. Waiting for its future alone hides partial failures.
      final terminal = sink.events.singleWhere((e) => e.phase == DiagnosticPhase.terminal);
      expect(
        terminal.eventName,
        AppDiagnosticEvents.readerPrefetch.eventName(DiagnosticPhase.terminal, outcome: DiagnosticOutcome.success),
      );
      final summary = terminal.attributes.values;
      expect(summary['resultState'], DiagnosticValue.string('complete'));
      expect(summary['chapterCount'], DiagnosticValue.int64(count));
      expect(summary['cachedChapterCount'], DiagnosticValue.int64(4));
      report['prefetched'] = 4;
      expect(ids.any((chapter) => reads.isLoading(item, chapter)), isFalse);
      expect(gateway.active, isEmpty);
      report['elapsedMs'] = gateway.clock.elapsedMilliseconds;
      report['peak'] = gateway.peak;
      expect(gateway.calls.map((c) => c['chapter']), unorderedEquals(ids));
      expect(gateway.hashes.values.toSet(), hasLength(count));
      if (const bool.fromEnvironment('MGREAD_ALICE_REFERENCE')) {
        // Independent serial reads, no shelf or NovelChapterReads cache.
        final reference = <String, String>{};
        report['reference'] = reference;
        for (final chapter in ids) {
          final response = await source.getContent(pluginId: plugin, id: book, chapterId: chapter);
          expect(response.chapterId, chapter);
          reference[chapter] = _hash(response.text!);
          expect(reference[chapter], gateway.hashes[chapter], reason: chapter);
        }
        debugPrint('Alice serial reference matches');
      }
      await library.close();
      closed = true;
      report['chapters'] = await _verifyLocal(data, id, ids, gateway.hashes);
      if (coldReplay) {
        await marker.writeAsString(jsonEncode({'pid': pid, 'id': id, 'ids': ids, 'hashes': gateway.hashes}), flush: true);
        keepForReplay = true;
        report['pid'] = pid;
      }
    },
    skip: !live,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

Future<List<Map<String, Object?>>> _verifyLocal(Directory data, String id, List<String> ids, Map<String, String> hashes) async {
  final itemId = LibraryItemId(id);
  final gateway = _OfflineGateway();
  final reopened = await ContentLibrary.open(dataRoot: data);
  try {
    final session = (await reopened.openNovelReaderSession(itemId))!;
    final offline = (await ContentLibrarySourceTextReader(reopened, gateway).warmLocal(id))!;
    final entries = await reopened.listAllCatalog(itemId);
    expect(entries.length, ids.length);
    final evidence = <Map<String, Object?>>[];
    for (final entry in entries) {
      final chapter = entry.remoteIdentity;
      expect(entry.contentStatus, 'ready');
      expect(chapter, ids[entry.index]);
      expect(entry.contentVersion, 1, reason: chapter);
      final stored = await session.readContent(entry) as NovelChapterContent;
      final hash = _hash(stored.text);
      expect(hash, hashes[chapter], reason: chapter);
      final reading = await offline.dataSource.loadChapterContent(id, chapter);
      expect(reading.paragraphs, isNotEmpty);
      final expected = stored.text.split(RegExp(r'\r?\n\s*\r?\n')).map((line) => line.trim()).where((line) => line.isNotEmpty);
      expect(reading.paragraphs.map((p) => p.text).join('\n\n') == expected.join('\n\n'), isTrue, reason: chapter);
      evidence.add({'id': chapter, 'chars': stored.text.length, 'version': entry.contentVersion, 'sha256': hash});
    }

    expect(gateway.offlineRequests, 0);

    debugPrint('Alice offline verified ${evidence.length}');
    return evidence;
  } finally {
    await reopened.close();
  }
}

final class _OfflineGateway implements SourceContentGateway {
  int offlineRequests = 0;
  @override
  Never noSuchMethod(Invocation invocation) {
    offlineRequests++;
    throw StateError('Offline read attempted a gateway request');
  }
}

// Preserve the production cancellation/priority zone and count every attempt,
// including retries that would otherwise disappear behind a completed task.
final class _ObservedGateway implements SourceContentGateway, CancellableSourceContentGateway {
  _ObservedGateway(this.delegate, this.ids);
  final MgReadSourceContentGateway delegate;
  final List<String> ids;
  final clock = Stopwatch()..start();
  final second = Completer<void>();
  final third = Completer<void>();
  final calls = <Map<String, Object?>>[];
  final active = <String>{};
  final hashes = <String, String>{};
  int peak = 0;

  @override
  Future<T> runCancellable<T>(PluginInvocationCancellation cancellation, Future<T> Function() request) =>
      delegate.runCancellable(cancellation, request);

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    final call = <String, Object?>{'chapter': chapterId, 'startMs': clock.elapsedMilliseconds};
    calls.add(call);
    active.add(chapterId);
    if (active.length > peak) peak = active.length;
    try {
      final request = delegate.getContent(pluginId: pluginId, id: id, chapterId: chapterId);
      if (chapterId == ids[1] && !second.isCompleted) second.complete();
      if (chapterId == ids[2] && !third.isCompleted) third.complete();
      final content = await request;
      final text = content.text!;
      if (content.chapterId != chapterId || text.trim().isEmpty || RegExp(r'\u2063{3}[\u200b\u200c]{256}\u2063{3}').hasMatch(text)) {
        throw StateError('Invalid content for $chapterId');
      }
      hashes[chapterId] = _hash(text);
      return content;
    } finally {
      active.remove(chapterId);
      call['endMs'] = clock.elapsedMilliseconds;
      debugPrint('Alice request ${jsonEncode(call)}');
    }
  }

  // The catalog and detail are already supplied to the real prefetcher.
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('Unexpected shelf request: ${invocation.memberName}');
}
