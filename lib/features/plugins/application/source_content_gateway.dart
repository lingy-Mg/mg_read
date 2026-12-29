/// 数据源内容网关。
///
/// 职责：
/// - 通过强类型 Runtime Facade 查询搜索、发现与详情内容。
/// - 透传数据源图标和 R18 标记，并返回不等待封面字节的内容投影，使页面可先显示主体。
///
/// 注意：
/// - 封面由共享展示组件异步解析，网关不得耦合持久化或网络读取。
/// - 仅在这里将 Runtime 失败归一化为应用错误。
///
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'source_chapter_group_cache.dart';

// The adapter keeps its implementation field private while exposing a named
// dependency for the composition root.
// ignore_for_file: prefer_initializing_formals

/// App-visible projection of one enabled source-capable plugin.
@immutable
final class PluginSourceDescriptor {
  PluginSourceDescriptor({
    required this.id,
    required this.displayName,
    required Iterable<PluginContentKind> contentKinds,
    this.description,
    this.iconUrl,
    this.r18 = false,
    this.account,
    this.pluginVersion = 'unknown',
  }) : contentKinds = List<PluginContentKind>.unmodifiable(contentKinds);

  final String id;
  final String displayName;
  final String? description;
  final String? iconUrl;
  final bool r18;
  final PluginWebsiteAccount? account;
  final String pluginVersion;
  final List<PluginContentKind> contentKinds;
}

/// Narrow application port over the versioned public Runtime Facade.
///
/// Every returned model is already strongly decoded. Widgets never receive a
/// raw protocol map, transport handle, path, port, or process identifier.
abstract interface class SourceContentGateway {
  Future<List<PluginSourceDescriptor>> listSources();

  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20});

  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20});

  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  });

  Future<PluginContentDetail> getDetail({required String pluginId, required String id});

  Future<PluginChaptersResult> getChapters({required String pluginId, required String id});

  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId});
}

/// Optional execution boundary for callers that own a request generation.
///
/// Test gateways can keep implementing only [SourceContentGateway]. The
/// production adapter binds the cancellation to every Runtime call started by
/// [request], including parallel detail and catalog requests.
abstract interface class CancellableSourceContentGateway {
  Future<T> runCancellable<T>(PluginInvocationCancellation cancellation, Future<T> Function() request);
}

/// Only the player can opt into session-bound listening and deliver usage.
abstract interface class SourceAudioUsageGateway {
  Future<PluginChapterContent> getContent({
    required String pluginId,
    required String id,
    required String chapterId,
    String? playbackSession,
  });
  Future<PluginAudioUsageReply> audioUsage(SourceAudioUsageInvocation invocation);
}

/// Optional opaque resource routing. Production resolves the current engine and
/// port immediately before a request; test gateways may keep direct URLs.
abstract interface class SourceResourceGateway {
  Future<Uri> resolveResource(Uri url, {bool? filterVideoAds});
}

/// The optional video preference belongs to the host, not the source author.
/// Omission preserves source policy for image/audio and other resource callers.
Future<Uri> resolveSourceResource(SourceContentGateway gateway, Uri url, {bool? filterVideoAds}) => gateway is SourceResourceGateway
    ? (gateway as SourceResourceGateway).resolveResource(url, filterVideoAds: filterVideoAds)
    : Future.value(url);

/// Optional whole-group loading; legacy gateways need no new implementation.
abstract interface class SourceChapterGroupGateway {
  Future<PluginChaptersResult> getChapterGroup({required String pluginId, required String id, required String groupId});
  void invalidateChapterGroups(String pluginId, String id);
}

Future<T> runCancellableSourceRequest<T>(
  SourceContentGateway gateway,
  PluginInvocationCancellation cancellation,
  Future<T> Function() request,
) {
  if (gateway is CancellableSourceContentGateway) {
    return (gateway as CancellableSourceContentGateway).runCancellable(cancellation, request);
  }
  return request();
}

final Object _sourceInvocationCancellationZoneKey = Object();

/// Production adapter. Runtime owns execution and transport; this adapter owns
/// only application error normalization and the main-app Facade span.
final class MgReadSourceContentGateway
    implements
        SourceContentGateway,
        CancellableSourceContentGateway,
        SourceChapterGroupGateway,
        SourceResourceGateway,
        SourceAudioUsageGateway {
  const MgReadSourceContentGateway(this._runtime, this._diagnostics, this._loadRuntimeConnection);

  final PluginRuntime _runtime;
  final DiagnosticsManager _diagnostics;
  final Future<PluginRuntimeConnection> Function() _loadRuntimeConnection;

  @override
  Future<Uri> resolveResource(Uri url, {bool? filterVideoAds}) async => Uri.parse(
    await _runtime.invoke(
      SourceResourceResolveInvocation(url: url.toString(), filterVideoAds: filterVideoAds),
      cancellation: _activeCancellation,
    ),
  );

  @override
  Future<T> runCancellable<T>(PluginInvocationCancellation cancellation, Future<T> Function() request) {
    cancellation._throwIfCancelledForSourceRequest();
    return runZoned(request, zoneValues: <Object, Object>{_sourceInvocationCancellationZoneKey: cancellation});
  }

  PluginInvocationCancellation? get _activeCancellation =>
      Zone.current[_sourceInvocationCancellationZoneKey] as PluginInvocationCancellation?;

  @override
  Future<List<PluginSourceDescriptor>> listSources() {
    return _invoke(
      capability: 'plugins.list.v1',
      countField: 'pluginCount',
      action: () async {
        final connection = await _loadRuntimeConnection();
        return List<PluginSourceDescriptor>.unmodifiable(
          connection.plugins
              .where(_isUsableSource)
              .map(
                (plugin) => PluginSourceDescriptor(
                  id: plugin.id,
                  displayName: plugin.displayName,
                  description: plugin.description,
                  iconUrl: plugin.iconUrl,
                  r18: plugin.r18,
                  account: plugin.account,
                  pluginVersion: plugin.activeVersion!,
                  contentKinds: plugin.contentKinds.map(_contentKind),
                ),
              ),
        );
      },
      resultCount: (sources) => sources.length,
    );
  }

  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) {
    return _invoke(
      capability: 'source.search.v1',
      pluginId: pluginId,
      action: () => _runtime.invoke(
        SourceSearchInvocation(pluginId: pluginId, query: query, cursor: cursor, pageSize: pageSize),
        cancellation: _activeCancellation,
      ),
      resultCount: (result) => result.items.length,
    );
  }

  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) {
    return _invoke(
      capability: 'source.searchSuggestions.v1',
      pluginId: pluginId,
      action: () => _runtime.invoke(
        SourceSearchSuggestionsInvocation(pluginId: pluginId, cursor: cursor, pageSize: pageSize),
        cancellation: _activeCancellation,
      ),
      resultCount: (result) => result.items.length,
    );
  }

  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) {
    return _invoke(
      capability: 'source.discover.v1',
      pluginId: pluginId,
      action: () => _runtime.invoke(
        SourceDiscoverInvocation(pluginId: pluginId, target: target, cursor: cursor, collectionId: collectionId, pageSize: pageSize),
        cancellation: _activeCancellation,
      ),
      resultCount: (result) => switch (result) {
        PluginDiscoveryDocumentResult(:final document) => _discoveryDocumentItemCount(document),
        PluginDiscoveryAppendResult(:final items) => items.length,
      },
    );
  }

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) {
    return _invoke(
      capability: 'source.getDetail.v1',
      pluginId: pluginId,
      action: () => _runtime.invoke(
        SourceDetailInvocation(pluginId: pluginId, id: id),
        cancellation: _activeCancellation,
      ),
      resultCount: (_) => 1,
    );
  }

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) {
    return _invoke(
      capability: 'source.getChapters.v1',
      pluginId: pluginId,
      action: () async {
        final result = await _runtime.invoke(
          SourceChaptersInvocation(pluginId: pluginId, id: id, refresh: _groupCache.takeRefresh(pluginId, id)),
          cancellation: _activeCancellation,
        );
        if (result.groups.any((group) => group.deferred)) _groupCache.remember(pluginId, id);
        return result;
      },
      resultCount: (result) => result.items.length,
    );
  }

  /// Form actions can change the access flags of every catalog under this source.
  void invalidateSourceGroups(String pluginId) => _groupCache.invalidateSource(pluginId);

  SourceChapterGroupCache get _groupCache => _sourceGroupCaches[this] ??= SourceChapterGroupCache();

  @override
  void invalidateChapterGroups(String pluginId, String id) => _groupCache.invalidate(pluginId, id);

  @override
  Future<PluginChaptersResult> getChapterGroup({required String pluginId, required String id, required String groupId}) => _groupCache.load(
    pluginId,
    id,
    groupId,
    () => _invoke(
      capability: 'source.getChapters.v1',
      pluginId: pluginId,
      action: () => _runtime.invoke(SourceChaptersInvocation(pluginId: pluginId, id: id, groupId: groupId)),
      resultCount: (result) => result.items.length,
    ),
  );

  @override
  Future<PluginAudioUsageReply> audioUsage(SourceAudioUsageInvocation invocation) => _runtime.invoke(invocation);

  @override
  Future<PluginChapterContent> getContent({
    required String pluginId,
    required String id,
    required String chapterId,
    String? playbackSession,
  }) {
    return _invoke(
      capability: 'source.getContent.v1',
      pluginId: pluginId,
      action: () => _runtime.invoke(
        SourceContentInvocation(pluginId: pluginId, id: id, chapterId: chapterId, playbackSession: playbackSession),
        cancellation: _activeCancellation,
      ),
      resultCount: (result) => switch (result.contentKind) {
        PluginContentKind.novel => 1,
        PluginContentKind.manga => result.pages.length,
        PluginContentKind.audio || PluginContentKind.video => result.media == null ? 0 : 1,
      },
    );
  }

  Future<T> _invoke<T>({
    required String capability,
    required Future<T> Function() action,
    required int Function(T result) resultCount,
    String? pluginId,
    String countField = 'resultCount',
  }) async {
    final definition = _diagnostics.registry.requireDefinition(AppDiagnosticEvents.runtimeFacadeCall);
    final span = _diagnostics.startSpan(
      definition,
      attributes: () => DiagnosticObjectValue(<String, DiagnosticValue>{
        'capability': DiagnosticValue.string(capability),
        if (pluginId != null && definition.fields.containsKey('pluginId')) 'pluginId': DiagnosticValue.string(pluginId),
        'attempt': DiagnosticValue.int64(1),
        'resultState': DiagnosticValue.string('loading'),
      }),
    );
    final stopwatch = Stopwatch()..start();
    try {
      final result = await action();
      final count = resultCount(result);
      _endSpanSafely(
        span,
        DiagnosticOutcome.success,
        DiagnosticObjectValue(<String, DiagnosticValue>{
          'capability': DiagnosticValue.string(capability),
          if (pluginId != null && span.definition.fields.containsKey('pluginId')) 'pluginId': DiagnosticValue.string(pluginId),
          'attempt': DiagnosticValue.int64(1),
          countField: DiagnosticValue.int64(count),
          'resultState': DiagnosticValue.string(count == 0 ? 'empty' : 'content'),
        }),
      );
      _reportSlow(capability, stopwatch, DiagnosticOutcome.success, span);
      return result;
    } on Object catch (error, stackTrace) {
      final operationLocation = pluginId == null ? 'capability=$capability' : 'pluginId=$pluginId / capability=$capability';
      final location =
          '$operationLocation / ${error is PluginRuntimeException && _isInvalidRuntimeResponse(error) ? 'runtime.response.validation' : 'runtime.invocation'}';
      final normalized = error is PluginRuntimeException
          ? normalizePluginRuntimeError(error, location: location)
          : AppError.fromUnknown(error);
      final appError = normalized.withContext(location: location);
      _endSpanSafely(
        span,
        DiagnosticOutcome.error,
        DiagnosticObjectValue(<String, DiagnosticValue>{
          'capability': DiagnosticValue.string(capability),
          if (pluginId != null && span.definition.fields.containsKey('pluginId')) 'pluginId': DiagnosticValue.string(pluginId),
          'attempt': DiagnosticValue.int64(1),
          'resultState': DiagnosticValue.string('failure'),
          'errorCode': DiagnosticValue.string(appError.code.wireValue),
          if (span.definition.fields.containsKey('errorLocation')) 'errorLocation': DiagnosticValue.string(location),
          if (appError.detail != null && span.definition.fields.containsKey('errorText'))
            'errorText': DiagnosticValue.string(appError.detail!),
          if (span.definition.fields.containsKey('stackTrace')) 'stackTrace': DiagnosticValue.string(stackTrace.toString()),
        }),
      );
      _reportSlow(capability, stopwatch, DiagnosticOutcome.error, span);
      Error.throwWithStackTrace(appError, stackTrace);
    }
  }

  void _endSpanSafely(DiagnosticSpanHandle span, DiagnosticOutcome outcome, DiagnosticObjectValue attributes) {
    if (span.isEnded) return;
    try {
      span.end(outcome, attributes: attributes);
    } on Object {
      // A stale hot-reload schema or diagnostics defect must never replace the
      // Runtime result or the original source failure.
    }
  }

  void _reportSlow(String capability, Stopwatch stopwatch, DiagnosticOutcome outcome, DiagnosticSpanHandle span) {
    stopwatch.stop();
    reportSlowDiagnostic(
      _diagnostics,
      subjectComponent: 'feature.discovery',
      operation: capability,
      elapsed: stopwatch.elapsed,
      threshold: AppDiagnosticThresholds.runtimeFacade,
      outcome: outcome,
      traceContext: span.traceContext,
    );
  }
}

extension on PluginInvocationCancellation {
  void _throwIfCancelledForSourceRequest() {
    if (isCancelled) {
      throw const PluginRuntimeException('cancelled', 'The source request was cancelled.');
    }
  }
}

bool _isInvalidRuntimeResponse(PluginRuntimeException error) => error.code == 'invalid_response' || error.code == 'plugin_invalid_response';

int _discoveryDocumentItemCount(PluginDiscoveryDocument document) =>
    document.components.fold<int>(0, (count, component) => count + _componentItemCount(component));

int _componentItemCount(PluginDiscoveryComponent component) => switch (component) {
  PluginDiscoveryContentCollectionComponent(:final items) => items.length,
  PluginDiscoveryCategoryCollectionComponent(:final categories) => categories.length,
  PluginDiscoverySectionComponent(:final children) ||
  PluginDiscoveryGroupComponent(:final children) => children.fold<int>(0, (count, child) => count + _componentItemCount(child)),
  _ => 0,
};

final sourceContentGatewayProvider = Provider<SourceContentGateway>((Ref ref) {
  ref.watch(pluginRuntimeCatalogChangeProvider);
  return MgReadSourceContentGateway(
    ref.watch(pluginRuntimeFacadeProvider),
    ref.watch(diagnosticsManagerProvider),
    () => ref.read(pluginRuntimeConnectionProvider.future),
  );
});

/// Process-scoped cache of all enabled, source-capable plugins.
///
/// Discovery and search share this projection so entering either page never
/// causes a second Runtime readiness/list request. The provider is deliberately
/// not auto-disposed: the source list is part of the app's warmed Runtime
/// session and uses the shared catalog revision as its cache generation.
final availablePluginSourcesProvider = FutureProvider<List<PluginSourceDescriptor>>((Ref ref) {
  ref.watch(pluginRuntimeCatalogChangeProvider);
  final gateway = ref.watch(sourceContentGatewayProvider);
  return gateway.listSources();
});

bool _isUsableSource(PluginRuntimePlugin plugin) {
  return plugin.enabled &&
      plugin.canDiscoverAndSearch &&
      plugin.activeVersion != null &&
      plugin.contentKinds.any((kind) => kind == 'novel' || kind == 'manga' || kind == 'audio' || kind == 'video');
}

PluginContentKind _contentKind(String value) => switch (value) {
  'novel' => PluginContentKind.novel,
  'manga' => PluginContentKind.manga,
  'audio' => PluginContentKind.audio,
  'video' => PluginContentKind.video,
  _ => throw StateError('Runtime returned a non-content plugin kind.'),
};

// Shared by detail and player for this gateway lifetime; at most four whole
// groups, five minutes each. Failures are never cached. Refresh fences pending
// requests; their callers cannot publish a stale result after invalidation.
final _sourceGroupCaches = Expando<SourceChapterGroupCache>();
