/// 发现与搜索结果的书架写入适配器。
///
/// 职责：
/// - 将数据源摘要完整转换为应用自有的书架展示缓存。
/// - 保持入架乐观投影、幂等写入和后台预取语义。
///
/// 注意：
/// - 书架提交成功不等待详情、目录或正文预取。
/// - 结构化属性必须保留键名，避免热度等字段在书架详情中丢失。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/discovery/application/bookshelf_membership.dart';
import 'package:mg_read/features/discovery/application/persisted_source_detail.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/application/content_library_source_prefetcher.dart';

/// Application port for saving one typed discovery result to the local shelf.
abstract interface class DiscoveryBookshelfSaver {
  /// Saves a full detail from the detail page, or a bounded summary from a
  /// non-detail host. New UI entrypoints should always provide [detail].
  Future<void> save({
    required PluginSourceDescriptor source,
    PluginContentSummary? content,
    PluginContentDetail? detail,
    PluginChaptersResult? catalog,
  });
}

/// One source-detail shelf request as observed by app composition.
///
/// The identifier only uses stable source identity, so no source payload or
/// user-visible data is needed to reconcile an optimistic local projection.
final class DiscoveryBookshelfMutation {
  const DiscoveryBookshelfMutation(this.request);

  final BookshelfAddRequest request;

  String get id => '${request.pluginId}:${request.remoteContentId}';
}

/// Main-app adapter that writes only through the public Content Library API.
final class ContentLibraryDiscoveryBookshelfSaver implements DiscoveryBookshelfSaver {
  ContentLibraryDiscoveryBookshelfSaver(
    this._library, {
    this.onMutationStarted,
    this.onMutationCommitted,
    this.onMutationFailed,
    this.prefetcher,
    this.membership,
  });

  final ContentLibrary _library;
  final void Function(DiscoveryBookshelfMutation mutation)? onMutationStarted;
  final void Function(DiscoveryBookshelfMutation mutation, LibraryItem item)? onMutationCommitted;
  final void Function(DiscoveryBookshelfMutation mutation)? onMutationFailed;
  final ContentLibrarySourcePrefetcher? prefetcher;
  final BookshelfMembershipController? membership;

  final Map<String, Future<void>> _saves = {};

  @override
  Future<void> save({
    required PluginSourceDescriptor source,
    PluginContentSummary? content,
    PluginContentDetail? detail,
    PluginChaptersResult? catalog,
  }) {
    final resolved = detail ?? _detailFromSummary(source, content);
    final key = bookshelfMembershipKey(pluginId: source.id, title: resolved.summary.title, remoteContentId: resolved.summary.id);
    final active = _saves[key];
    if (active != null) return active;
    Future<void> work() => _save(source: source, detail: resolved, catalog: catalog);
    final task = (membership?.mutate(key, work) ?? work()).whenComplete(() {
      _saves.remove(key);
    });
    _saves[key] = task;
    return task;
  }

  Future<void> _save({required PluginSourceDescriptor source, required PluginContentDetail detail, PluginChaptersResult? catalog}) async {
    final mutation = DiscoveryBookshelfMutation(sourceBookRequest(source, detail));
    final candidate = await membership?.entryWhenReady(
      pluginId: source.id,
      title: detail.summary.title,
      remoteContentId: detail.summary.id,
    );
    if (candidate != null) {
      // A display index may be stale after deletion elsewhere. A private book
      // is already on the shelf and must never be re-added as a public one.
      final current = await _library.getLibraryItem(LibraryItemId(candidate.itemId));
      if (current != null &&
          current.isOnShelf &&
          current.source.pluginId == source.id &&
          current.source.remoteContentId == detail.summary.id) {
        return;
      }
    }
    onMutationStarted?.call(mutation);
    try {
      final item = await _library.addLibraryItem(mutation.request);
      onMutationCommitted?.call(mutation, item);
      // A discovery reader has already populated the catalog and warmed its
      // current position. Adding that book must not restart at chapter one.
      if (item.catalogCount > 0) return;
      try {
        prefetcher?.start(item, initialDetail: detail, initialCatalog: catalog);
      } on Object {
        /* A committed shelf save is independent of speculative warming. */
      }
    } on Object {
      onMutationFailed?.call(mutation);
      rethrow;
    }
  }
}

/// Reading and adding use one source identity and the same persisted detail.
BookshelfAddRequest sourceBookRequest(PluginSourceDescriptor source, PluginContentDetail detail) {
  final summary = detail.summary;
  return BookshelfAddRequest(
    title: summary.title,
    author: summary.author,
    kind: switch (summary.contentKind) {
      PluginContentKind.novel => ContentKind.novel,
      PluginContentKind.manga => ContentKind.manga,
      PluginContentKind.audio => ContentKind.audio,
      PluginContentKind.video => ContentKind.video,
    },
    pluginId: source.id,
    pluginVersion: source.pluginVersion,
    remoteContentId: summary.id,
    coverUrl: summary.coverUrl,
    coverOrientation: _libraryCoverOrientation(summary.coverOrientation),
    sourceName: detail.sourceName.isEmpty ? source.displayName : detail.sourceName,
    sourceUrl: detail.catalogUrl ?? summary.url,
    description: summary.description,
    language: summary.language,
    accessCode: summary.access.code,
    wordCount: summary.wordCount,
    chapterCount: summary.chapterCount,
    publishedAt: summary.publishedAt,
    updatedAt: summary.updatedAt,
    statusLabel: _statusLabel(summary.status),
    latestChapterId: summary.latestChapter?.id,
    latestChapterTitle: summary.latestChapter?.title,
    latestChapterUrl: summary.latestChapter?.url,
    latestChapterUpdatedAt: summary.latestChapter?.updatedAt,
    categories: summary.categories,
    tags: summary.tags,
    attributes: <LibraryItemAttribute>[
      for (final attribute in summary.attributes) LibraryItemAttribute(key: attribute.key, label: attribute.label, value: attribute.value),
    ],
    sourceDetail: encodePersistedSourceDetail(detail),
    labels: <String>[...summary.categories, ...summary.tags, for (final attribute in summary.attributes) attribute.value],
  );
}

CoverOrientation _libraryCoverOrientation(PluginCoverOrientation orientation) => switch (orientation) {
  PluginCoverOrientation.landscape => CoverOrientation.landscape,
  PluginCoverOrientation.portrait => CoverOrientation.portrait,
  PluginCoverOrientation.square => CoverOrientation.square,
};

String? _statusLabel(PluginContentStatus status) => switch (status) {
  PluginContentStatus.ongoing => '连载',
  PluginContentStatus.completed => '已完结',
  PluginContentStatus.hiatus => '暂停更新',
  PluginContentStatus.unknown => null,
};

/// Test-only default: real app composition overrides this with Content Library.
final discoveryBookshelfSaverProvider = Provider<DiscoveryBookshelfSaver>((Ref ref) => const _UnavailableDiscoveryBookshelfSaver());

PluginContentDetail _detailFromSummary(PluginSourceDescriptor source, PluginContentSummary? content) {
  if (content == null) throw ArgumentError('Either detail or content must be provided.');
  return PluginContentDetail(
    pluginId: source.id,
    sourceName: source.displayName,
    summary: content,
    aliases: const <String>[],
    catalogUrl: content.url,
  );
}

final class _UnavailableDiscoveryBookshelfSaver implements DiscoveryBookshelfSaver {
  const _UnavailableDiscoveryBookshelfSaver();

  @override
  Future<void> save({
    required PluginSourceDescriptor source,
    PluginContentSummary? content,
    PluginContentDetail? detail,
    PluginChaptersResult? catalog,
  }) => Future<void>.error(StateError('Local bookshelf is unavailable.'));
}
