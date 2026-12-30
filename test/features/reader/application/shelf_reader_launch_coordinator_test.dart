import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/features/reader/application/library_reader_launcher.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/application/shelf_reader_launch_coordinator.dart';

import '../../../core/diagnostics/diagnostics_testkit.dart';

void main() {
  test('a discovery exit discards both ready and in-flight prewarms with the old reading position', () async {
    final launcher = _WarmLauncher();
    final container = ProviderContainer(overrides: [libraryReaderLauncherProvider.overrideWithValue(launcher)]);
    addTearDown(container.dispose);
    final coordinator = container.read(shelfReaderLaunchCoordinatorProvider.notifier);
    final warming = coordinator.warm(['first', 'second']);
    await launcher.secondStarted.future;
    coordinator.evictWarm('first');
    coordinator.evictWarm('second');
    launcher.second.complete(_request('second'));
    await warming;
    for (final id in ['first', 'second']) {
      expect(await coordinator.prepare(id), isTrue);
      expect(coordinator.takePrepared(id), isNotNull);
    }
    expect(launcher.launched, ['first', 'second']);
  });

  test('latest book wins even when the older request fails late', () async {
    final launcher = _PerBookLauncher();
    final container = ProviderContainer(overrides: [libraryReaderLauncherProvider.overrideWithValue(launcher)]);
    addTearDown(container.dispose);
    final coordinator = container.read(shelfReaderLaunchCoordinatorProvider.notifier);
    final a = coordinator.prepare('a');
    final b = coordinator.prepare('b');
    launcher.pending['b']!.complete(_request('b'));
    expect(await b, isTrue);
    launcher.pending['a']!.completeError(StateError('old failure'));
    expect(await a, isFalse);
    expect(container.read(shelfReaderLaunchCoordinatorProvider).bookId, 'b');
    expect(coordinator.claimNavigation('a'), isFalse);
    expect(coordinator.claimNavigation('b'), isTrue);
  });

  test('deduplicates repeated taps and permits one navigation', () async {
    final launcher = _ControlledLauncher();
    final container = ProviderContainer(overrides: [libraryReaderLauncherProvider.overrideWithValue(launcher)]);
    addTearDown(container.dispose);
    final coordinator = container.read(shelfReaderLaunchCoordinatorProvider.notifier);

    final first = coordinator.prepare('book-1');
    final second = coordinator.prepare('book-1');
    expect(launcher.launchCount, 1);
    expect(container.read(shelfReaderLaunchCoordinatorProvider).isPreparing('book-1'), isTrue);

    launcher.complete(_request('book-1'));
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(coordinator.claimNavigation('book-1'), isTrue);
    expect(coordinator.claimNavigation('book-1'), isFalse);
    expect(coordinator.takePrepared('book-1'), isNotNull);
    expect(coordinator.takePrepared('book-1'), isNull);
  });

  test('a failed preparation remains retryable', () async {
    final launcher = _ControlledLauncher();
    final container = ProviderContainer(overrides: [libraryReaderLauncherProvider.overrideWithValue(launcher)]);
    addTearDown(container.dispose);
    final coordinator = container.read(shelfReaderLaunchCoordinatorProvider.notifier);

    final first = coordinator.prepare('book-2');
    launcher.fail(StateError('content unavailable'));
    expect(await first, isFalse);
    expect(container.read(shelfReaderLaunchCoordinatorProvider).status, ShelfReaderPreparationStatus.failed);

    launcher.reset();
    final retry = coordinator.prepare('book-2');
    launcher.complete(_request('book-2'));
    expect(await retry, isTrue);
    expect(launcher.launchCount, 2);
  });

  test('disposing the shelf prevents later navigation readiness', () async {
    final launcher = _ControlledLauncher();
    final container = ProviderContainer(overrides: [libraryReaderLauncherProvider.overrideWithValue(launcher)]);
    final coordinator = container.read(shelfReaderLaunchCoordinatorProvider.notifier);
    final pending = coordinator.prepare('book-3');

    container.dispose();
    launcher.complete(_request('book-3'));

    expect(await pending, isFalse);
  });

  test('closed diagnostics never prevents a valid reader launch', () async {
    final diagnostics = DiagnosticsManager(
      sink: const NoopDiagnosticEventSink(),
      registry: AppDiagnosticEvents.registry,
      source: DiagnosticSource.app,
    );
    await diagnostics.close();
    final launcher = _ControlledLauncher();
    final container = ProviderContainer(
      overrides: [libraryReaderLauncherProvider.overrideWithValue(launcher), diagnosticsManagerProvider.overrideWithValue(diagnostics)],
    );
    addTearDown(container.dispose);
    final coordinator = container.read(shelfReaderLaunchCoordinatorProvider.notifier);

    final pending = coordinator.prepare('book-4');
    launcher.complete(_request('book-4'));

    expect(await pending, isTrue);
    expect(coordinator.claimNavigation('book-4'), isTrue);
    expect(coordinator.takePrepared('book-4'), isNotNull);
  });

  test('launch diagnostics have one terminal', () async {
    const bookId = 'BOOK_CANARY_READER_LAUNCH';
    final kit = DiagnosticsTestkit();
    final launcher = _ControlledLauncher();
    final container = ProviderContainer(
      overrides: [libraryReaderLauncherProvider.overrideWithValue(launcher), diagnosticsManagerProvider.overrideWithValue(kit.manager)],
    );
    addTearDown(kit.dispose);
    addTearDown(container.dispose);
    expect(container.read(diagnosticsManagerProvider), same(kit.manager));
    expect(kit.manager.isEnabled(AppDiagnosticEvents.readerLaunch), isTrue);
    final coordinator = container.read(shelfReaderLaunchCoordinatorProvider.notifier);

    final pending = coordinator.prepare(bookId);
    launcher.complete(_request(bookId));
    expect(await pending, isTrue);
    expect(coordinator.claimNavigation(bookId), isTrue);
    expect(coordinator.takePrepared(bookId), isNotNull);
    coordinator.completeFirstContent(
      bookId,
      preparationKind: ReaderPaginationPreparation.firstPage.name,
      firstPageLayout: const Duration(milliseconds: 2),
      windowClass: 'compact',
    );

    final launchEvents = kit.sink.events
        .where((event) => event.eventName.startsWith('${AppDiagnosticEvents.readerLaunch.name}.') && event.parentSpanId == null)
        .toList();
    expect(launchEvents.where((event) => event.phase == DiagnosticPhase.start), hasLength(1));
    expect(launchEvents.where((event) => event.phase == DiagnosticPhase.terminal), hasLength(1));
  });

  test('comic first content completes the owner span as comic', () async {
    final kit = DiagnosticsTestkit();
    final launcher = _ControlledLauncher();
    final container = ProviderContainer(
      overrides: [libraryReaderLauncherProvider.overrideWithValue(launcher), diagnosticsManagerProvider.overrideWithValue(kit.manager)],
    );
    addTearDown(kit.dispose);
    addTearDown(container.dispose);
    final coordinator = container.read(shelfReaderLaunchCoordinatorProvider.notifier);

    final pending = coordinator.prepare('comic-1');
    launcher.complete(_comicRequest('comic-1'));
    expect(await pending, isTrue);
    expect(coordinator.takePrepared('comic-1'), isA<ComicReaderLaunchRequest>());
    coordinator.completeFirstContent('comic-1', preparationKind: 'progressive', firstPageLayout: Duration.zero);

    final terminal = kit.sink.events.lastWhere(
      (event) =>
          event.eventName.startsWith('${AppDiagnosticEvents.readerLaunch.name}.') &&
          event.parentSpanId == null &&
          event.phase == DiagnosticPhase.terminal,
    );
    expect(terminal.attributes.values['readerMode'], DiagnosticStringValue('comic'));
  });
}

ReaderLaunchRequest _request(String bookId) =>
    NovelReaderLaunchRequest(bookId: bookId, dataSource: _UnusedDataSource(), stateStore: _UnusedStateStore());

ReaderLaunchRequest _comicRequest(String bookId) =>
    ComicReaderLaunchRequest(bookId: bookId, dataSource: _UnusedComicDataSource(), stateStore: _UnusedComicStateStore());

final class _WarmLauncher implements LibraryReaderLauncher, LocalShelfReaderPrewarmer {
  final second = Completer<ReaderLaunchRequest>();
  final secondStarted = Completer<void>();
  final launched = <String>[];

  @override
  Future<ReaderLaunchRequest> launch(String libraryItemId) async {
    launched.add(libraryItemId);
    return _request(libraryItemId);
  }

  @override
  Future<ReaderLaunchRequest?> warmLocal(String libraryItemId) async {
    if (libraryItemId == 'first') return _request(libraryItemId);
    secondStarted.complete();
    return second.future;
  }
}

final class _ControlledLauncher implements LibraryReaderLauncher {
  Completer<ReaderLaunchRequest> _completer = Completer<ReaderLaunchRequest>();
  int launchCount = 0;

  @override
  Future<ReaderLaunchRequest> launch(String libraryItemId) {
    launchCount += 1;
    return _completer.future;
  }

  void complete(ReaderLaunchRequest request) => _completer.complete(request);

  void fail(Object error) => _completer.completeError(error);

  void reset() {
    _completer = Completer<ReaderLaunchRequest>();
  }
}

final class _UnusedDataSource implements TextReaderDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _UnusedStateStore implements TextReaderStateStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _UnusedComicDataSource implements ComicReaderDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _UnusedComicStateStore implements ComicReaderStateStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _PerBookLauncher implements LibraryReaderLauncher {
  final pending = <String, Completer<ReaderLaunchRequest>>{};
  @override
  Future<ReaderLaunchRequest> launch(String libraryItemId) => (pending[libraryItemId] = Completer<ReaderLaunchRequest>()).future;
}
