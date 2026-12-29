/// 发现页导航栈与请求世代测试。
///
/// 职责：
/// - 验证连续进入、逐级返回、失败重试和过期结果丢弃。
/// - 验证导航加载诊断记录请求生命周期。
/// - 验证分页并发、过期游标、返回取消和异常结果恢复。
///
/// 注意：
/// - 测试 gateway 仅产生受控不可变文档，不接入 Runtime。
///
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/discovery/application/discovery_page_controller.dart';
import 'package:mg_read/features/discovery/application/discovery_page_state.dart';
import 'package:mg_read/features/discovery/application/discovery_source_selection_store.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import '../../../core/diagnostics/diagnostics_testkit.dart';

void main() {
  test('restores a persisted discovery source when it remains available', () async {
    final gateway = _TreeGateway();
    final sourceSelection = _MemoryDiscoverySourceSelectionStore(_TreeGateway.alternatePluginId);
    final container = ProviderContainer(
      overrides: [
        sourceContentGatewayProvider.overrideWithValue(gateway),
        discoverySourceSelectionStoreProvider.overrideWithValue(sourceSelection),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);

    await _waitUntil(() => container.read(discoveryPageControllerProvider).status == DiscoveryPageStatus.loaded);

    final state = container.read(discoveryPageControllerProvider);
    expect(state.selectedSourceId, _TreeGateway.alternatePluginId);
    expect(gateway.documentPluginIds, <String>[_TreeGateway.alternatePluginId]);
  });

  test('stores a valid source selection before loading its document', () async {
    final sourceSelection = _MemoryDiscoverySourceSelectionStore(null);
    final container = ProviderContainer(
      overrides: [
        sourceContentGatewayProvider.overrideWithValue(_TreeGateway()),
        discoverySourceSelectionStoreProvider.overrideWithValue(sourceSelection),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => container.read(discoveryPageControllerProvider).status == DiscoveryPageStatus.loaded);

    await container.read(discoveryPageControllerProvider.notifier).selectSource(_TreeGateway.alternatePluginId);

    expect(sourceSelection.selectedSourceId, _TreeGateway.alternatePluginId);
  });

  test('retains the first loaded document after discovery stops listening', () async {
    final gateway = _TreeGateway();
    final container = ProviderContainer(
      overrides: [
        sourceContentGatewayProvider.overrideWithValue(gateway),
        discoverySourceSelectionStoreProvider.overrideWithValue(_MemoryDiscoverySourceSelectionStore(null)),
      ],
    );
    addTearDown(container.dispose);

    final firstListener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    await _waitUntil(() => container.read(discoveryPageControllerProvider).status == DiscoveryPageStatus.loaded);
    firstListener.close();
    await Future<void>.delayed(Duration.zero);

    final secondListener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(secondListener.close);

    final state = container.read(discoveryPageControllerProvider);
    expect(state.status, DiscoveryPageStatus.loaded);
    expect(_collection(state.result!).id, 'home-books');
    expect(gateway.documentRequestCount, 1);
  });

  test('keeps category documents on a stack and appends only its collection', () async {
    final container = ProviderContainer(
      overrides: [
        sourceContentGatewayProvider.overrideWithValue(_TreeGateway()),
        discoverySourceSelectionStoreProvider.overrideWithValue(_MemoryDiscoverySourceSelectionStore(null)),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);

    await _waitUntil(() => container.read(discoveryPageControllerProvider).status == DiscoveryPageStatus.loaded);
    final controller = container.read(discoveryPageControllerProvider.notifier);
    await controller.openCategory('category:fantasy');

    var state = container.read(discoveryPageControllerProvider);
    expect(state.canNavigateBack, isTrue);
    final collection = _collection(state.result!);
    expect(collection.items, hasLength(1));

    await controller.loadMore(collection);
    state = container.read(discoveryPageControllerProvider);
    expect(_collection(state.result!).items.map((item) => item.content.id), <String>['fantasy:1', 'fantasy:2']);

    controller.goBack();
    state = container.read(discoveryPageControllerProvider);
    expect(state.canNavigateBack, isFalse);
    expect(_collection(state.result!).id, 'home-books');
  });

  test('serializes pagination and ignores an already consumed cursor', () async {
    final gateway = _TreeGateway()..appendGate = Completer<void>();
    final container = _container(gateway);
    addTearDown(container.dispose);
    final listener = container.listen(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    final controller = container.read(discoveryPageControllerProvider.notifier);
    await controller.openCategory('category:fantasy');
    final collection = _collection(container.read(discoveryPageControllerProvider).result!);
    final pending = controller.loadMore(collection);
    await controller.loadMore(collection);
    expect(gateway.appendRequestCount, 1);
    expect(gateway.cancellations.last.isCancelled, isFalse);
    expect(container.read(discoveryPageControllerProvider).loadingCollectionId, 'fantasy-books');
    gateway.appendGate!.complete();
    await pending;
    await controller.loadMore(collection);
    expect(gateway.appendRequestCount, 1);
    expect(_collection(container.read(discoveryPageControllerProvider).result!).items, hasLength(2));
  });

  test('invalid append responses finish loading and permit explicit retry', () async {
    final gateway = _TreeGateway()..invalidAppend = true;
    final container = _container(gateway);
    addTearDown(container.dispose);
    final listener = container.listen(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    final controller = container.read(discoveryPageControllerProvider.notifier);
    await controller.openCategory('category:fantasy');
    final collection = _collection(container.read(discoveryPageControllerProvider).result!);
    await controller.loadMore(collection);
    final failed = container.read(discoveryPageControllerProvider);
    expect(failed.loadingCollectionId, isNull);
    expect(_collection(failed.result!).items, hasLength(1));
    gateway.invalidAppend = false;
    await controller.loadMore(collection);
    expect(gateway.appendRequestCount, 2);
    expect(_collection(container.read(discoveryPageControllerProvider).result!).items, hasLength(2));
  });

  test('returning during pagination discards the late page', () async {
    final gateway = _TreeGateway()..appendGate = Completer<void>();
    final container = _container(gateway);
    addTearDown(container.dispose);
    final listener = container.listen(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    final controller = container.read(discoveryPageControllerProvider.notifier);
    await controller.openCategory('category:fantasy');
    final pending = controller.loadMore(_collection(container.read(discoveryPageControllerProvider).result!));
    controller.goBack();
    expect(gateway.cancellations.last.isCancelled, isTrue);
    gateway.appendGate!.complete();
    await pending;
    final state = container.read(discoveryPageControllerProvider);
    expect(_collection(state.result!).id, 'home-books');
    expect(state.loadingCollectionId, isNull);
    expect(state.navigationDepth, 0);
  });

  test('pagination cannot cancel an in-flight category replacement', () async {
    final gateway = _TreeGateway();
    final container = _container(gateway);
    addTearDown(container.dispose);
    final listener = container.listen(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    final controller = container.read(discoveryPageControllerProvider.notifier);
    await controller.openCategory('category:fantasy');
    final stale = _collection(container.read(discoveryPageControllerProvider).result!);
    gateway.categoryGate = Completer<void>();
    final pending = controller.openCategory('category:fantasy-other');
    await controller.loadMore(stale);
    expect(gateway.appendRequestCount, 0);
    expect(gateway.cancellations.last.isCancelled, isFalse);
    gateway.categoryGate!.complete();
    await pending;
    expect(container.read(discoveryPageControllerProvider).target, 'category:fantasy-other');
  });

  test('automatic pagination waits for a cached category refresh', () async {
    final gateway = _TreeGateway();
    final container = _container(gateway);
    addTearDown(container.dispose);
    final listener = container.listen(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    final controller = container.read(discoveryPageControllerProvider.notifier);
    await controller.openCategory('category:fantasy');
    controller.goBack();
    gateway.categoryGate = Completer<void>();
    final refreshing = controller.openCategory('category:fantasy');
    final pending = controller.loadMore(_collection(container.read(discoveryPageControllerProvider).result!));
    expect(gateway.appendRequestCount, 0);
    expect(gateway.cancellations.last.isCancelled, isFalse);
    gateway.categoryGate!.complete();
    await refreshing;
    await pending;
    expect(gateway.appendRequestCount, 1);
    expect(_collection(container.read(discoveryPageControllerProvider).result!).items, hasLength(2));
  });

  test('returns to the parent while discarding a pending category request', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final gateway = _TreeGateway()..categoryGate = Completer<void>();
    final container = ProviderContainer(
      overrides: [
        sourceContentGatewayProvider.overrideWithValue(gateway),
        discoverySourceSelectionStoreProvider.overrideWithValue(_MemoryDiscoverySourceSelectionStore(null)),
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);

    await _waitUntil(() => container.read(discoveryPageControllerProvider).status == DiscoveryPageStatus.loaded);
    final controller = container.read(discoveryPageControllerProvider.notifier);
    final pending = controller.openCategory('category:fantasy');
    await _waitUntil(() => container.read(discoveryPageControllerProvider).status == DiscoveryPageStatus.loadingContent);

    var state = container.read(discoveryPageControllerProvider);
    expect(state.canNavigateBack, isTrue);
    expect(_collection(state.previousResult!).id, 'home-books');
    controller.goBack();
    state = container.read(discoveryPageControllerProvider);
    expect(state.status, DiscoveryPageStatus.loaded);
    expect(state.canNavigateBack, isFalse);
    expect(_collection(state.result!).id, 'home-books');
    expect(diagnostics.sink.events.map((event) => event.eventName), contains('discovery.navigation.cancelled'));
    expect(gateway.cancellations.last.isCancelled, isTrue);

    gateway.categoryGate!.complete();
    await pending;
    state = container.read(discoveryPageControllerProvider);
    expect(_collection(state.result!).id, 'home-books');
  });

  test('reopens a recent category immediately and refreshes it in the background', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final gateway = _TreeGateway();
    final container = ProviderContainer(
      overrides: [
        sourceContentGatewayProvider.overrideWithValue(gateway),
        discoverySourceSelectionStoreProvider.overrideWithValue(_MemoryDiscoverySourceSelectionStore(null)),
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);

    await _waitUntil(() => container.read(discoveryPageControllerProvider).status == DiscoveryPageStatus.loaded);
    final controller = container.read(discoveryPageControllerProvider.notifier);
    await controller.openCategory('category:fantasy');
    controller.goBack();
    gateway.categoryGate = Completer<void>();

    final refreshing = controller.openCategory('category:fantasy');
    await Future<void>.delayed(Duration.zero);

    final cached = container.read(discoveryPageControllerProvider);
    expect(cached.status, DiscoveryPageStatus.loaded);
    expect(_collection(cached.result!).id, 'fantasy-books');
    expect(gateway.documentRequestCount, 3);
    gateway.categoryGate!.complete();
    await refreshing;
  });

  test('换号后清掉当前页面和历史缓存，迟到的旧请求不会重新显示', () async {
    final gateway = _TreeGateway();
    final container = _container(gateway);
    addTearDown(container.dispose);
    final listener = container.listen(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    final controller = container.read(discoveryPageControllerProvider.notifier);
    await controller.openCategory('category:fantasy');
    gateway.categoryGate = Completer<void>();
    final old = controller.refresh();
    final reset = controller.reloadAfterAccountChange(_TreeGateway._pluginId);
    final waiting = container.read(discoveryPageControllerProvider);
    expect(waiting.result, isNull);
    expect(waiting.previousResult, isNull);
    expect(waiting.retainedParents, isEmpty);
    await reset;
    gateway.categoryGate!.complete();
    await old;
    expect(_collection(container.read(discoveryPageControllerProvider).result!).id, 'home-books');
    gateway.categoryGate = Completer<void>();
    final reopen = controller.openCategory('category:fantasy');
    expect(container.read(discoveryPageControllerProvider).result, isNull);
    gateway.categoryGate!.complete();
    await reopen;
  });

  test('supports two nested pages and returns one level at a time', () async {
    final container = _container(_TreeGateway());
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));

    final controller = container.read(discoveryPageControllerProvider.notifier);
    await controller.openCategory('category:fantasy');
    await controller.openCategory('category:fantasy');
    var state = container.read(discoveryPageControllerProvider);
    expect(state.navigationDepth, 2);
    expect(state.retainedParents.map(_collection).map((collection) => collection.id), <String>['home-books', 'fantasy-books']);

    controller.goBack();
    state = container.read(discoveryPageControllerProvider);
    expect(state.navigationDepth, 1);
    expect(state.canNavigateBack, isTrue);
    expect(state.retainedParents.map(_collection).map((collection) => collection.id), <String>['home-books']);
    controller.goBack();
    expect(container.read(discoveryPageControllerProvider).navigationDepth, 0);
    expect(container.read(discoveryPageControllerProvider).canNavigateBack, isFalse);
  });

  test('keeps the child page for failure retry and emits a safe terminal span', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final gateway = _TreeGateway()
      ..failFirstBrokenCategory = true
      ..brokenCategoryError = AppError.fromCode(
        AppErrorCode.invalidFormat,
        detail: 'Response validation failed at the inline payload budget: 64000 bytes exceeds the 57344-byte limit.',
        location: 'source.discover.v1 / runtime.response.validation',
      );
    final container = _container(gateway, diagnostics: diagnostics);
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));

    final controller = container.read(discoveryPageControllerProvider.notifier);
    await controller.openCategory('category:broken');
    var state = container.read(discoveryPageControllerProvider);
    expect(state.status, DiscoveryPageStatus.failure);
    expect(state.canNavigateBack, isTrue);
    expect(state.navigationDepth, 1);

    controller.goBack();
    state = container.read(discoveryPageControllerProvider);
    expect(state.status, DiscoveryPageStatus.loaded);
    expect(state.navigationDepth, 0);
    expect(_collection(state.result!).id, 'home-books');

    gateway.failFirstBrokenCategory = true;
    await controller.openCategory('category:broken');
    expect(container.read(discoveryPageControllerProvider).status, DiscoveryPageStatus.failure);
    await controller.retry();
    state = container.read(discoveryPageControllerProvider);
    expect(state.status, DiscoveryPageStatus.loaded);
    expect(state.navigationDepth, 1);

    final navigationEvents = diagnostics.sink.events
        .where((event) => event.eventName.startsWith('discovery.navigation'))
        .toList(growable: false);
    expect(
      navigationEvents.map((event) => event.eventName),
      containsAll(<String>['discovery.navigation.start', 'discovery.navigation.error', 'discovery.navigation.complete']),
    );
    for (final event in navigationEvents) {
      expect(event.attributes.values.keys, isNot(contains('target')));
      expect(event.attributes.values.keys, isNot(contains('sourceName')));
    }
    final failure = navigationEvents.firstWhere((event) => event.eventName == 'discovery.navigation.error');
    expect(failure.attributes.values['resultState'], DiagnosticStringValue('failure'));
    expect(failure.attributes.values['navigationDepth'], DiagnosticInt64Value('1'));
    expect(failure.attributes.values['capability'], DiagnosticStringValue('source.discover.v1'));
    expect(failure.attributes.values['pluginId'], DiagnosticStringValue(_TreeGateway._pluginId));
    expect(failure.attributes.values['errorLocation'], DiagnosticStringValue('source.discover.v1 / runtime.response.validation'));
    expect(
      failure.attributes.values['errorText'],
      DiagnosticStringValue('Response validation failed at the inline payload budget: 64000 bytes exceeds the 57344-byte limit.'),
    );
    expect(failure.attributes.values['stackTrace'], isA<DiagnosticStringValue>());
  });

  test('a stale diagnostic schema cannot replace the original source error', () async {
    const stringField = DiagnosticFieldDefinition(type: DiagnosticFieldType.string);
    const intField = DiagnosticFieldDefinition(type: DiagnosticFieldType.int64);
    final staleDefinition = DiagnosticEventDefinition.span(
      name: 'discovery.navigation',
      component: 'feature.discovery',
      summary: 'Stale hot-reload discovery schema.',
      schemaVersion: AppDiagnosticEvents.discoveryNavigation.schemaVersion,
      fields: <String, DiagnosticFieldDefinition>{
        'operation': stringField,
        'requestGeneration': intField,
        'navigationDepth': intField,
        'itemCount': intField,
        'resultState': stringField,
        'errorCode': stringField,
        'errorLocation': stringField,
        'errorText': stringField,
        'stackTrace': intField,
      },
      maxAttributeBytes: 64 * 1024,
    );
    final diagnostics = DiagnosticsTestkit(registry: DiagnosticEventRegistry(<DiagnosticEventDefinition>[staleDefinition]));
    addTearDown(diagnostics.dispose);
    final gateway = _TreeGateway()
      ..failFirstBrokenCategory = true
      ..brokenCategoryError = AppError.fromCode(
        AppErrorCode.invalidFormat,
        detail: 'Original Runtime validation detail.',
        location: 'pluginId=${_TreeGateway._pluginId} / capability=source.discover.v1 / runtime.response.validation',
      );
    final container = _container(gateway, diagnostics: diagnostics);
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));

    await expectLater(container.read(discoveryPageControllerProvider.notifier).openCategory('category:broken'), completes);

    final state = container.read(discoveryPageControllerProvider);
    expect(state.status, DiscoveryPageStatus.failure);
    expect(state.error?.code, AppErrorCode.invalidFormat);
    expect(state.error?.detail, 'Original Runtime validation detail.');
    expect(state.error?.location, contains('pluginId=${_TreeGateway._pluginId}'));
  });

  test('current source catalog update returns discovery to its root', () async {
    final gateway = _TreeGateway();
    final container = ProviderContainer(
      overrides: [
        sourceContentGatewayProvider.overrideWithValue(gateway),
        discoverySourceSelectionStoreProvider.overrideWithValue(_MemoryDiscoverySourceSelectionStore(null)),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    await container.read(discoveryPageControllerProvider.notifier).openCategory('category:fantasy');

    container.read(pluginRuntimeCatalogChangeProvider.notifier).publish(pluginIds: const <String>{_TreeGateway._pluginId});
    await _waitUntil(() => container.read(discoveryPageControllerProvider).navigationDepth == 0);

    expect(_collection(container.read(discoveryPageControllerProvider).result!).id, 'home-books');
    expect(gateway.documentRequestCount, 3);
  });

  test('unrelated source catalog update preserves the current document', () async {
    final gateway = _TreeGateway();
    final container = ProviderContainer(
      overrides: [
        sourceContentGatewayProvider.overrideWithValue(gateway),
        discoverySourceSelectionStoreProvider.overrideWithValue(_MemoryDiscoverySourceSelectionStore(null)),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    await container.read(discoveryPageControllerProvider.notifier).openCategory('category:fantasy');
    final requestCount = gateway.documentRequestCount;

    container.read(pluginRuntimeCatalogChangeProvider.notifier).publish(pluginIds: const <String>{_TreeGateway.alternatePluginId});
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final state = container.read(discoveryPageControllerProvider);
    expect(state.navigationDepth, 1);
    expect(_collection(state.result!).id, 'fantasy-books');
    expect(gateway.documentRequestCount, requestCount);
  });

  test('catalog failure after cancelling discovery leaves a retryable state', () async {
    final gateway = _TreeGateway();
    final container = _container(gateway);
    addTearDown(container.dispose);
    final listener = container.listen(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    gateway.categoryGate = Completer<void>();
    final controller = container.read(discoveryPageControllerProvider.notifier);
    final pending = controller.openCategory('category:fantasy');
    await _waitUntil(() => container.read(discoveryPageControllerProvider).status == DiscoveryPageStatus.loadingContent);
    gateway.failCatalog = true;

    container.read(pluginRuntimeCatalogChangeProvider.notifier).publish(pluginIds: {_TreeGateway._pluginId});
    await _waitUntil(() => container.read(discoveryPageControllerProvider).error != null);
    expect(container.read(discoveryPageControllerProvider).status, DiscoveryPageStatus.failure);
    gateway.categoryGate!.complete();
    await pending;
    expect(container.read(discoveryPageControllerProvider).status, DiscoveryPageStatus.failure);

    gateway.failCatalog = false;
    await controller.retry();
    expect(_isLoaded(container), isTrue);
  });

  test('a second catalog notification cannot lose the selected source reload', () async {
    final gateway = _TreeGateway();
    final container = _container(gateway);
    addTearDown(container.dispose);
    final listener = container.listen(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    gateway.categoryGate = Completer<void>();
    final pending = container.read(discoveryPageControllerProvider.notifier).openCategory('category:fantasy');
    await _waitUntil(() => container.read(discoveryPageControllerProvider).status == DiscoveryPageStatus.loadingContent);
    gateway.catalogGate = Completer<void>();
    container.read(pluginRuntimeCatalogChangeProvider.notifier).publish(pluginIds: {_TreeGateway._pluginId});
    await Future<void>.delayed(Duration.zero);
    container.read(pluginRuntimeCatalogChangeProvider.notifier).publish(pluginIds: {_TreeGateway.alternatePluginId});
    await Future<void>.delayed(Duration.zero);
    gateway.catalogGate!.complete();
    gateway.categoryGate!.complete();
    await pending;
    await _waitUntil(() => _isLoaded(container));
    expect(_collection(container.read(discoveryPageControllerProvider).result!).id, 'home-books');
  });

  test('removed current source falls back to an available source', () async {
    final gateway = _TreeGateway();
    final container = ProviderContainer(
      overrides: [
        sourceContentGatewayProvider.overrideWithValue(gateway),
        discoverySourceSelectionStoreProvider.overrideWithValue(_MemoryDiscoverySourceSelectionStore(null)),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen<DiscoveryPageState>(discoveryPageControllerProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    await _waitUntil(() => _isLoaded(container));
    gateway.includePrimary = false;

    container.read(pluginRuntimeCatalogChangeProvider.notifier).publish(pluginIds: const <String>{_TreeGateway._pluginId});
    await _waitUntil(() => container.read(discoveryPageControllerProvider).selectedSourceId == _TreeGateway.alternatePluginId);

    expect(container.read(discoveryPageControllerProvider).navigationDepth, 0);
    expect(gateway.documentPluginIds.last, _TreeGateway.alternatePluginId);
  });
}

ProviderContainer _container(_TreeGateway gateway, {DiagnosticsTestkit? diagnostics}) => ProviderContainer(
  retry: (_, _) => null,
  overrides: [
    sourceContentGatewayProvider.overrideWithValue(gateway),
    discoverySourceSelectionStoreProvider.overrideWithValue(_MemoryDiscoverySourceSelectionStore(null)),
    if (diagnostics != null) diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
  ],
);

bool _isLoaded(ProviderContainer container) => container.read(discoveryPageControllerProvider).status == DiscoveryPageStatus.loaded;

Future<void> _waitUntil(bool Function() predicate) async {
  for (var attempt = 0; attempt < 20; attempt += 1) {
    if (predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('Discovery page controller did not resolve.');
}

PluginDiscoveryContentCollectionComponent _collection(PluginDiscoveryDocumentResult result) =>
    result.document.components.single as PluginDiscoveryContentCollectionComponent;

final class _TreeGateway implements SourceContentGateway, CancellableSourceContentGateway {
  static const _pluginId = 'org.mgread.tree-test';
  static const alternatePluginId = 'org.mgread.alternate-tree-test';
  int documentRequestCount = 0;
  final List<String> documentPluginIds = <String>[];
  Completer<void>? categoryGate;
  Completer<void>? appendGate;
  int appendRequestCount = 0;
  bool invalidAppend = false;
  bool failFirstBrokenCategory = false;
  AppError? brokenCategoryError;
  bool includePrimary = true;
  bool failCatalog = false;
  Completer<void>? catalogGate;
  final List<PluginInvocationCancellation> cancellations = <PluginInvocationCancellation>[];

  @override
  Future<T> runCancellable<T>(PluginInvocationCancellation cancellation, Future<T> Function() request) {
    cancellations.add(cancellation);
    return request();
  }

  @override
  Future<List<PluginSourceDescriptor>> listSources() async {
    await catalogGate?.future;
    if (failCatalog) throw const PluginRuntimeException('runtime_start_failed', 'Controlled restart failure.');
    return <PluginSourceDescriptor>[
      if (includePrimary)
        PluginSourceDescriptor(id: _pluginId, displayName: '树测试数据源', contentKinds: const <PluginContentKind>[PluginContentKind.novel]),
      PluginSourceDescriptor(
        id: alternatePluginId,
        displayName: '备用树测试数据源',
        contentKinds: const <PluginContentKind>[PluginContentKind.novel],
      ),
    ];
  }

  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) async {
    if (collectionId != null) {
      appendRequestCount++;
      expect(collectionId, 'fantasy-books');
      expect(target, 'category:fantasy');
      expect(cursor, 'page:2');
      await appendGate?.future;
      if (invalidAppend) {
        return PluginDiscoveryDocumentResult(
          pluginId: pluginId,
          sourceName: '树测试数据源',
          document: PluginDiscoveryDocument(components: const []),
        );
      }
      return PluginDiscoveryAppendResult(
        pluginId: pluginId,
        sourceName: '树测试数据源',
        collectionId: collectionId,
        continuation: null,
        items: <PluginDiscoveryContentItem>[_item('fantasy:2')],
      );
    }
    documentRequestCount++;
    if (target == 'category:broken' && failFirstBrokenCategory) {
      failFirstBrokenCategory = false;
      if (brokenCategoryError case final error?) throw error;
      throw StateError('controlled discovery failure');
    }
    documentPluginIds.add(pluginId);
    final isCategory = target == 'category:fantasy';
    if (isCategory || target == 'category:fantasy-other') {
      await categoryGate?.future;
    }
    return PluginDiscoveryDocumentResult(
      pluginId: pluginId,
      sourceName: '树测试数据源',
      document: PluginDiscoveryDocument(
        components: <PluginDiscoveryComponent>[
          PluginDiscoveryContentCollectionComponent(
            id: isCategory ? 'fantasy-books' : 'home-books',
            layout: PluginDiscoveryContentLayout.list,
            items: <PluginDiscoveryContentItem>[_item(isCategory ? 'fantasy:1' : 'home:1')],
            continuation: isCategory ? const PluginDiscoveryContinuation(target: 'category:fantasy', cursor: 'page:2') : null,
          ),
        ],
      ),
    );
  }

  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) =>
      throw UnsupportedError('Not used by discovery tree test.');

  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) =>
      throw UnsupportedError('Not used by discovery tree test.');

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) =>
      throw UnsupportedError('Not used by discovery tree test.');

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) =>
      throw UnsupportedError('Not used by discovery tree test.');

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) =>
      throw UnsupportedError('Not used by discovery tree test.');
}

final class _MemoryDiscoverySourceSelectionStore implements DiscoverySourceSelectionStore {
  _MemoryDiscoverySourceSelectionStore(this.selectedSourceId);

  String? selectedSourceId;
  final List<String> pinnedSourceIds = <String>[];

  @override
  Future<String?> load() async => selectedSourceId;

  @override
  Future<void> save(String sourceId) async {
    selectedSourceId = sourceId;
  }

  @override
  Future<List<String>> loadPinned() async => List<String>.of(pinnedSourceIds);

  @override
  Future<void> setPinned(String sourceId, {required bool pinned}) async {
    pinnedSourceIds.remove(sourceId);
    if (pinned) pinnedSourceIds.insert(0, sourceId);
  }
}

PluginDiscoveryContentItem _item(String id) => PluginDiscoveryContentItem(
  content: PluginContentSummary(
    id: id,
    title: id,
    contentKind: PluginContentKind.novel,
    author: null,
    url: null,
    coverUrl: null,
    description: null,
    language: null,
    status: PluginContentStatus.unknown,
    access: PluginAccessKind.unknown,
    wordCount: null,
    chapterCount: null,
    publishedAt: null,
    updatedAt: null,
    latestChapter: null,
    categories: const <String>[],
    tags: const <String>[],
    attributes: const <PluginContentAttribute>[],
  ),
  rank: null,
  metric: null,
  recommendation: null,
);
