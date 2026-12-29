/// MgRead 局域网同步应用网关。
///
/// 职责：
/// - 组合应用书架快照与 Runtime path-free artifact Facade。
/// - 编排插件计划、原样流式导入和书架事务应用。
///
/// 注意：
/// - 不读取 Runtime 数据根，也不转换 single-file 与 archive 格式。
/// - 批量导入流在完成、失败或取消时必须关闭。
/// - 取消和资源清理失败不得泄漏到应用级未处理异常边界。
/// - Runtime 可能在订阅流前拒绝批次，关闭流不能等待订阅者确认。
///
library;

import 'dart:async';

import 'package:crypto/crypto.dart' as crypto;

import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/lan_sync/application/lan_sync_gateway.dart';
import 'package:mg_read/features/lan_sync/domain/lan_sync_models.dart';

/// Bridges the app-owned library and the path-free Runtime transfer facade.
final class MgReadLanSyncGateway implements LanSyncGateway, LanSyncPairedGateway, LanSyncLocalDocumentGateway {
  MgReadLanSyncGateway(this._library, this._runtime);

  final ContentLibrary _library;
  final PluginRuntime _runtime;

  LanSyncManifest? _pendingManifest;
  LibrarySyncSnapshot? _pendingSnapshot;
  LibrarySyncPreview? _pendingPreview;
  int _installed = 0;
  int _skipped = 0;
  int _failed = 0;
  int _preparedCount = 0;
  final Map<String, StreamController<List<int>>> _importControllers = <String, StreamController<List<int>>>{};
  Future<List<PluginTransferImportResult>>? _batchImport;
  String? _batchFailureCode;

  @override
  Future<LanSyncManifest> createManifest() => createPairedManifest();

  @override
  Future<LanSyncManifest> createPairedManifest({
    bool includePlugins = true,
    bool includeShelf = true,
    bool deferPluginArtifacts = false,
  }) async {
    final snapshot = includeShelf
        ? await _library.createSyncSnapshot()
        : const LibrarySyncSnapshot(items: <LibrarySyncItem>[], skippedSourceLessItems: 0);
    final shelf = _projectShelfItems(snapshot);
    if (!includePlugins) {
      return _validatedManifest(plugins: const <LanSyncPluginDescriptor>[], shelfItems: shelf.items, skippedShelfItems: shelf.skipped);
    }
    final installed = await _runtime.invoke(const InstalledPluginsInvocation());
    final artifacts = deferPluginArtifacts ? const <PluginTransferArtifact>[] : await _runtime.invoke(const PluginTransferListInvocation());
    final offers = deferPluginArtifacts ? await _runtime.invoke(const PluginTransferOfferListInvocation()) : const <PluginTransferOffer>[];
    final installedById = <String, InstalledPlugin>{for (final plugin in installed) plugin.id: plugin};
    final artifactsById = <String, PluginTransferArtifact>{for (final artifact in artifacts) artifact.pluginId: artifact};
    final offersById = <String, PluginTransferOffer>{for (final offer in offers) offer.pluginId: offer};
    final requestedVersions = <String, String>{
      for (final item in shelf.items) item.pluginId: item.pluginVersion,
      for (final plugin in installed)
        if (plugin.activeVersion != null)
          plugin.id: plugin.status == 'development'
              ? artifactsById[plugin.id]?.version ?? offersById[plugin.id]?.version ?? plugin.activeVersion!
              : plugin.activeVersion!,
    };
    final plugins = <LanSyncPluginDescriptor>[];
    for (final entry in requestedVersions.entries) {
      final artifact = _findArtifact(artifacts, entry.key, entry.value);
      final offer = _findOffer(offers, entry.key, entry.value);
      final installedPlugin = installedById[entry.key];
      plugins.add(
        LanSyncPluginDescriptor(
          id: entry.key,
          version: entry.value,
          bytes: artifact?.bytes ?? 0,
          artifactFormat: _toLanArtifactFormat(artifact?.format ?? offer?.format ?? PluginArtifactFormat.archive),
          engine: (artifact?.engine ?? offer?.engine ?? installedPlugin?.engine ?? PluginEngine.node) == PluginEngine.native
              ? LanSyncPluginEngine.native
              : LanSyncPluginEngine.node,
          developmentFingerprint: artifact?.developmentFingerprint ?? offer?.developmentFingerprint,
          developmentRevision: artifact?.developmentRevision ?? offer?.developmentRevision,
          checksum: artifact?.checksum ?? ''.padLeft(8, '0'),
          transferable: artifact != null || offer != null,
          deferred: offer != null,
          displayName: installedPlugin?.displayName,
          provenance: _toLanProvenance(artifact?.provenance ?? offer?.provenance ?? PluginArtifactProvenance.installed),
          reason: artifact == null && offer == null ? 'artifact_unavailable' : null,
        ),
      );
    }
    return _validatedManifest(
      plugins: List<LanSyncPluginDescriptor>.unmodifiable(plugins),
      shelfItems: shelf.items,
      skippedShelfItems: shelf.skipped,
    );
  }

  @override
  Future<List<LanSyncLocalDocumentDescriptor>> listLocalDocumentDescriptors({int maximumItems = lanSyncMaxLocalDocumentCount}) async {
    final items = await _library.listLocalDocuments(includeRetained: false, limit: maximumItems);
    final documents = <LanSyncLocalDocumentDescriptor>[];
    for (final candidate in items) {
      final session = await _library.openLocalDocumentSession(candidate.id);
      if (session == null) continue;
      try {
        final item = session.item;
        final originalBytes = await session.originalLength();
        if (originalBytes <= 0 || originalBytes > lanSyncMaxLocalDocumentBytes) continue;
        final readingKind = switch (session.readingKind?.name) {
          'text' => LanSyncLocalReadingKind.text,
          'comic' => LanSyncLocalReadingKind.comic,
          _ => item.kind == ContentKind.manga ? LanSyncLocalReadingKind.comic : null,
        };
        final contentKind = readingKind == LanSyncLocalReadingKind.comic ? ContentKind.manga : ContentKind.novel;
        final progress = await _library.loadProgress(item.id);
        final bookmarks = await _library.loadBookmarks(item.id, contentKind);
        final coverBytes = item.source.coverHash == null ? null : await session.readCover();
        if (item.source.coverHash != null && coverBytes == null) throw const LanSyncGatewayException('lan_sync_local_cover_missing');
        if (coverBytes != null && coverBytes.length > lanSyncMaxLocalCoverBytes) {
          throw const LanSyncGatewayException('lan_sync_local_cover_too_large');
        }
        final coverMimeType = coverBytes == null ? null : _localCoverMimeType(coverBytes);
        final textProgress = readingKind != LanSyncLocalReadingKind.comic && progress is LibraryReadingProgress ? progress : null;
        final mangaProgress = readingKind == LanSyncLocalReadingKind.comic && progress is LibraryMangaReadingProgress ? progress : null;
        documents.add(
          LanSyncLocalDocumentDescriptor(
            documentId: item.source.documentId!,
            rawSha256: session.rawSha256,
            originalBytes: originalBytes,
            format: session.format.name,
            title: item.title,
            author: item.author,
            options: session.options.toJson(),
            readingKind: readingKind,
            coverSha256: coverBytes == null ? null : crypto.sha256.convert(coverBytes).toString(),
            coverBytes: coverBytes?.length,
            coverMimeType: coverMimeType,
            progress: textProgress == null ? null : _toLanReadingProgress(textProgress),
            bookmarks: <LanSyncLocalBookmark>[
              for (final bookmark in bookmarks.whereType<LibraryBookmark>())
                LanSyncLocalBookmark(
                  id: bookmark.id,
                  chapterId: bookmark.chapterId,
                  paragraphId: bookmark.paragraphId,
                  characterOffset: bookmark.characterOffset,
                  chapterTitle: bookmark.chapterTitle,
                  excerpt: bookmark.excerpt,
                  createdAtUtc: bookmark.createdAtUtc,
                ),
            ],
            mangaProgress: mangaProgress == null ? null : _toLanLocalMangaProgress(mangaProgress),
            mangaBookmarks: <LanSyncLocalMangaBookmark>[
              for (final bookmark in bookmarks.whereType<LibraryMangaBookmark>())
                LanSyncLocalMangaBookmark(
                  id: bookmark.id,
                  chapterId: bookmark.chapterId,
                  imageId: bookmark.imageId,
                  imageFraction: bookmark.imageFraction,
                  createdAtUtc: bookmark.createdAtUtc,
                ),
            ],
          ),
        );
      } finally {
        await session.close();
      }
    }
    return List<LanSyncLocalDocumentDescriptor>.unmodifiable(documents);
  }

  @override
  Future<Stream<List<int>>> openLocalDocumentOriginal(LanSyncLocalDocumentDescriptor document) async {
    final item = await _library.activeLocalDocument(document.documentId);
    if (item != null && item.source.rawSha256 == document.rawSha256) {
      final details = await _library.localDocumentDetails(item.id);
      if (details?.documentId == document.documentId &&
          details!.rawSha256 == document.rawSha256 &&
          details.originalBytes == document.originalBytes) {
        return _library.openLocalDocumentOriginal(item.id);
      }
    }
    throw const LanSyncGatewayException('lan_sync_local_document_unavailable');
  }

  @override
  Future<Stream<List<int>>?> openLocalDocumentCover(LanSyncLocalDocumentDescriptor document) async {
    if (document.coverSha256 == null || document.coverBytes == null) return null;
    final item = await _library.activeLocalDocument(document.documentId);
    if (item != null && item.source.coverHash != null) {
      final bytes = await _library.readLocalDocumentCover(item.id);
      if (bytes == null || bytes.length != document.coverBytes || crypto.sha256.convert(bytes).toString() != document.coverSha256) {
        throw const LanSyncGatewayException('lan_sync_local_cover_changed');
      }
      return Stream<List<int>>.value(bytes);
    }
    throw const LanSyncGatewayException('lan_sync_local_cover_unavailable');
  }

  @override
  Future<void> importLocalDocument(
    LanSyncLocalDocumentDescriptor document,
    Stream<List<int>> bytes, {
    required bool useSenderMetadata,
    Stream<List<int>>? coverBytes,
    String? coverMimeType,
  }) async {
    if (!useSenderMetadata) {
      for (final item in await _library.listLocalDocuments()) {
        if (item.source.matchesLocalDocument(document.documentId) || item.source.rawSha256 == document.rawSha256) return;
      }
    }
    List<int>? validatedCover;
    if (document.coverSha256 != null) {
      if (coverBytes == null || document.coverBytes == null || coverMimeType != document.coverMimeType) {
        throw const LanSyncGatewayException('lan_sync_local_cover_missing');
      }
      validatedCover = <int>[];
      await for (final chunk in coverBytes) {
        validatedCover.addAll(chunk);
        if (validatedCover.length > lanSyncMaxLocalCoverBytes || validatedCover.length > document.coverBytes!) {
          throw const LanSyncGatewayException('lan_sync_local_cover_size_mismatch');
        }
      }
      if (validatedCover.length != document.coverBytes || crypto.sha256.convert(validatedCover).toString() != document.coverSha256) {
        throw const LanSyncGatewayException('lan_sync_local_cover_hash_mismatch');
      }
    }
    LibraryItemId? replaceItemId;
    if (useSenderMetadata) {
      for (final item in await _library.listLocalDocuments()) {
        if (item.source.matchesLocalDocument(document.documentId)) {
          if (item.source.rawSha256 != document.rawSha256) replaceItemId = item.id;
          break;
        }
      }
    }
    final snapshot = await _library.prepareLocalImport(
      LocalImportInput(
        fileName: 'transfer.${document.format}',
        bytes: document.originalBytes,
        expectedSha256: document.rawSha256,
        openRead: () => bytes,
      ),
      options: LocalDocumentParseOptions.fromJson(document.options),
      replaceItemId: replaceItemId,
    );
    if (snapshot.status != LocalImportStatus.awaitingConfirmation) {
      throw LanSyncGatewayException(snapshot.errorCode ?? 'lan_sync_local_document_invalid');
    }
    final progress = document.readingKind == LanSyncLocalReadingKind.comic
        ? document.mangaProgress == null
              ? null
              : _toLibraryMangaProgress(document.mangaProgress!, const LibraryItemId('transfer'))
        : document.progress == null
        ? null
        : _toLibraryReadingProgress(document.progress!, const LibraryItemId('transfer'));
    final bookmarks = <LibraryBookmarkEntry>[
      if (document.readingKind == LanSyncLocalReadingKind.comic)
        for (final bookmark in document.mangaBookmarks)
          LibraryMangaBookmark(
            id: bookmark.id,
            itemId: const LibraryItemId('transfer'),
            chapterId: bookmark.chapterId,
            imageId: bookmark.imageId,
            imageFraction: bookmark.imageFraction,
            createdAtUtc: bookmark.createdAtUtc,
          )
      else
        for (final bookmark in document.bookmarks)
          LibraryBookmark(
            id: bookmark.id,
            itemId: const LibraryItemId('transfer'),
            chapterId: bookmark.chapterId,
            paragraphId: bookmark.paragraphId,
            characterOffset: bookmark.characterOffset,
            chapterTitle: bookmark.chapterTitle,
            excerpt: bookmark.excerpt,
            createdAtUtc: bookmark.createdAtUtc,
          ),
    ];
    final committed = await _library.commitLocalImport(
      snapshot.id,
      title: document.title,
      author: document.author,
      documentId: document.documentId,
      progress: progress,
      bookmarks: bookmarks,
      useSenderMetadata: useSenderMetadata,
      coverBytes: validatedCover,
      coverMimeType: document.coverMimeType ?? 'image/png',
    );
    if (committed.status != LocalImportStatus.succeeded) {
      throw LanSyncGatewayException(committed.errorCode ?? 'lan_sync_local_document_commit_failed');
    }
  }

  @override
  Future<Stream<List<int>>> openPluginArchive(LanSyncPluginDescriptor plugin) {
    if (!plugin.transferable || plugin.deferred) {
      throw StateError('lan_sync_plugin_archive_unavailable');
    }
    return _runtime.exportPluginArtifact(_toRuntimeArtifact(plugin));
  }

  @override
  Future<LanSyncMaterializedPlugin> materializePluginArchive(LanSyncPluginDescriptor plugin) async {
    if (!plugin.transferable) {
      throw StateError('lan_sync_plugin_archive_unavailable');
    }
    if (!plugin.deferred) {
      return LanSyncMaterializedPlugin(descriptor: plugin, bytes: await openPluginArchive(plugin));
    }
    final MaterializedPluginArtifact materialized;
    try {
      materialized = await _runtime.materializePluginArtifact(_toRuntimeOffer(plugin));
    } on PluginRuntimeException catch (error, stackTrace) {
      Error.throwWithStackTrace(
        LanSyncGatewayException(_runtimeFailureCode(error), reason: 'runtimeCode=${error.code} ${error.message}'),
        stackTrace,
      );
    }
    return LanSyncMaterializedPlugin(
      descriptor: LanSyncPluginDescriptor(
        id: plugin.id,
        version: plugin.version,
        bytes: materialized.artifact.bytes,
        artifactFormat: _toLanArtifactFormat(materialized.artifact.format),
        engine: materialized.artifact.engine == PluginEngine.native ? LanSyncPluginEngine.native : LanSyncPluginEngine.node,
        developmentFingerprint: materialized.artifact.developmentFingerprint,
        developmentRevision: materialized.artifact.developmentRevision,
        checksum: materialized.artifact.checksum,
        transferable: true,
        displayName: plugin.displayName,
        provenance: _toLanProvenance(materialized.artifact.provenance),
      ),
      bytes: materialized.bytes,
    );
  }

  @override
  Future<LanSyncImportPreview> previewImport(LanSyncManifest manifest, {bool force = false}) async {
    _installed = 0;
    _skipped = 0;
    _failed = 0;
    final installed = await _runtime.invoke(const InstalledPluginsInvocation());
    final installedIds = installed.map((plugin) => plugin.id).toSet();
    final installedById = <String, InstalledPlugin>{for (final plugin in installed) plugin.id: plugin};
    final transferable = manifest.plugins
        .where(
          (plugin) =>
              plugin.transferable && !plugin.deferred && (_runtime.supportsNativeSources || plugin.engine == LanSyncPluginEngine.node),
        )
        .map(_toRuntimeArtifact)
        .toList(growable: false);
    final deferred = manifest.plugins
        .where(
          (plugin) =>
              plugin.transferable && plugin.deferred && (_runtime.supportsNativeSources || plugin.engine == LanSyncPluginEngine.node),
        )
        .map(_toRuntimeOffer)
        .toList(growable: false);
    final forceUpgradePluginIds = force
        ? manifest.plugins.where((plugin) => plugin.transferable).map((plugin) => plugin.id).toSet()
        : const <String>{};
    final artifactPlans = transferable.isEmpty
        ? const <PluginTransferPlanItem>[]
        : await _runtime.invoke(PluginTransferPlanInvocation(artifacts: transferable, forceUpgradePluginIds: forceUpgradePluginIds));
    final offerPlans = deferred.isEmpty
        ? const <PluginTransferPlanItem>[]
        : await _runtime.invoke(PluginTransferOfferPlanInvocation(offers: deferred, forceUpgradePluginIds: forceUpgradePluginIds));
    final plans = <PluginTransferPlanItem>[...artifactPlans, ...offerPlans];
    final planById = <String, PluginTransferPlanItem>{for (final plan in plans) plan.pluginId: plan};
    final featurePlans = <String, LanSyncPluginPlanState>{};
    final availableAfterTransfer = <String>{...installedIds};
    for (final plugin in manifest.plugins) {
      final plan = planById[plugin.id];
      final receiver = installedById[plugin.id];
      final matchingReceiver = receiver?.engine.name == plugin.engine.name ? receiver : null;
      final state = plan == null ? _planUnavailableArchive(plugin, matchingReceiver) : _toFeaturePlan(plan.action);
      featurePlans[plugin.id] = state;
      if (state == LanSyncPluginPlanState.missing || state == LanSyncPluginPlanState.upgrade) {
        availableAfterTransfer.add(plugin.id);
      }
      if (state == LanSyncPluginPlanState.sameVersion || state == LanSyncPluginPlanState.receiverNewer) {
        _skipped++;
      }
    }
    final snapshot = _toLibrarySnapshot(manifest);
    final preview = await _library.previewSyncSnapshot(snapshot, availablePluginIds: availableAfterTransfer);
    final localDocumentConflicts = manifest.localDocuments.isEmpty
        ? const <LanSyncLocalDocumentConflict>[]
        : _localConflicts(manifest.localDocuments, await _library.listLocalDocuments());
    _pendingManifest = manifest;
    _pendingSnapshot = snapshot;
    _pendingPreview = preview;
    return LanSyncImportPreview(
      newItemCount: preview.newItems.length,
      conflicts: List<LanSyncBookConflict>.unmodifiable(
        preview.conflicts.map(
          (conflict) => LanSyncBookConflict(
            identity: _identityText(conflict.identity),
            senderTitle: conflict.sender.title,
            localTitle: conflict.local.title,
          ),
        ),
      ),
      blockedItemCount: preview.blocked.length,
      pluginPlans: Map<String, LanSyncPluginPlanState>.unmodifiable(featurePlans),
      localDocumentConflicts: List<LanSyncLocalDocumentConflict>.unmodifiable(localDocumentConflicts),
      selectedPluginIds: <String>{
        for (final entry in featurePlans.entries)
          if (entry.value == LanSyncPluginPlanState.missing || entry.value == LanSyncPluginPlanState.upgrade) entry.key,
      },
      selectedShelfItemIds: <String>{for (final item in manifest.shelfItems) item.identity},
      selectedLocalDocumentIds: <String>{for (final item in manifest.localDocuments) item.documentId},
      forceUpgradePluginIds: forceUpgradePluginIds,
    );
  }

  // Preserve the most recently updated match when an alias and an original
  // hash point to different items. No content files are needed for preview.
  List<LanSyncLocalDocumentConflict> _localConflicts(List<LanSyncLocalDocumentDescriptor> documents, List<LibraryItem> localItems) {
    final byHash = <String, int>{};
    final byId = <String, int>{};
    for (final (index, item) in localItems.indexed) {
      final source = item.source;
      if (source.rawSha256 case final hash?) byHash[hash] ??= index;
      byId[source.documentId!] ??= index;
      for (final alias in source.documentAliases) {
        byId[alias] ??= index;
      }
    }
    final conflicts = <LanSyncLocalDocumentConflict>[];
    for (final document in documents) {
      final identity = byId[document.documentId] ?? localItems.length;
      final hash = byHash[document.rawSha256] ?? localItems.length;
      final index = identity < hash ? identity : hash;
      if (index == localItems.length) continue;
      final item = localItems[index];
      conflicts.add(
        LanSyncLocalDocumentConflict(
          documentId: document.documentId,
          senderTitle: document.title,
          localTitle: item.state == 'active' ? item.title : '${item.title}（内容保留中）',
        ),
      );
    }
    return conflicts;
  }

  @override
  Future<void> preparePluginImports(List<LanSyncPluginDescriptor> plugins, {Set<String> forceUpgradePluginIds = const <String>{}}) async {
    await cancelPluginImports();
    _preparedCount = plugins.length;
    _batchFailureCode = null;
    if (plugins.isEmpty) return;
    final installed = await _runtime.invoke(const InstalledPluginsInvocation());
    for (final plugin in plugins) {
      if (installed.any((candidate) => candidate.id == plugin.id && candidate.status == 'development') &&
          !forceUpgradePluginIds.contains(plugin.id)) {
        throw StateError('lan_sync_plugin_development_priority');
      }
      if (!plugin.transferable || plugin.deferred || _importControllers.containsKey(plugin.id)) {
        throw StateError('lan_sync_plugin_selection_invalid');
      }
      _importControllers[plugin.id] = StreamController<List<int>>();
    }
    final batch = _runtime.importPluginArtifacts(<({PluginTransferArtifact artifact, Stream<List<int>> bytes})>[
      for (final plugin in plugins) (artifact: _toRuntimeArtifact(plugin), bytes: _importControllers[plugin.id]!.stream),
    ], forceUpgradePluginIds: forceUpgradePluginIds);
    _batchImport = batch;
    // The Runtime validates the batch before the peer starts sending bytes. A
    // failure can therefore arrive before finishPluginImports awaits it. Keep a
    // permanent observer attached so this expected failure stays in the sync
    // transaction instead of reaching the process-level error boundary.
    unawaited(_observeBatchImport(batch));
  }

  @override
  Future<void> importPluginArchive(LanSyncPluginDescriptor plugin, Stream<List<int>> bytes) async {
    final controller = _importControllers[plugin.id];
    if (controller == null) {
      throw StateError('lan_sync_plugin_not_prepared');
    }
    try {
      if (_batchFailureCode != null) throw LanSyncGatewayException(_batchFailureCode!);
      await controller.addStream(bytes);
    } finally {
      _importControllers.remove(plugin.id);
      unawaited(controller.close());
    }
  }

  @override
  Future<LanSyncPluginImportResult> finishPluginImports() async {
    if (_importControllers.isNotEmpty) {
      await cancelPluginImports();
      throw StateError('lan_sync_plugin_batch_incomplete');
    }
    final batch = _batchImport;
    _batchImport = null;
    if (batch != null) {
      try {
        final results = await batch;
        _installed += results.where((result) => result.status == PluginTransferImportStatus.installed).length;
        _failed += results.where((result) => result.status == PluginTransferImportStatus.failed).length;
      } on Object catch (error) {
        _failed += _preparedCount;
        _batchFailureCode ??= _runtimeFailureCode(error);
      }
    }
    _preparedCount = 0;
    final installed = await _runtime.invoke(const InstalledPluginsInvocation());
    return LanSyncPluginImportResult(
      availablePluginIds: Set<String>.unmodifiable(installed.map((plugin) => plugin.id)),
      installed: _installed,
      skipped: _skipped,
      failed: _failed,
      failureCode: _batchFailureCode,
    );
  }

  @override
  Future<void> cancelPluginImports() async {
    final controllers = _importControllers.values.toList(growable: false);
    _importControllers.clear();
    for (final controller in controllers) {
      if (!controller.isClosed) {
        try {
          unawaited(controller.close());
        } on Object {
          // 取消阶段继续清理其他插件流。
        }
      }
    }
    final batch = _batchImport;
    _batchImport = null;
    _preparedCount = 0;
    if (batch != null) {
      try {
        await batch;
      } on Object {
        // Closed staged streams leave the previous Runtime installation live.
      }
    }
    _batchFailureCode = null;
  }

  Future<void> _observeBatchImport(Future<List<PluginTransferImportResult>> batch) async {
    try {
      await batch;
    } on Object catch (error) {
      _batchFailureCode ??= _runtimeFailureCode(error);
    }
  }

  @override
  Future<LanSyncApplyResult> applyImport({
    required LanSyncManifest manifest,
    required Map<String, LanSyncConflictChoice> conflictChoices,
    required Set<String> availablePluginIds,
    required LanSyncPluginImportResult pluginResult,
    bool force = false,
  }) async {
    var snapshot = _pendingSnapshot;
    var preview = _pendingPreview;
    if (!identical(_pendingManifest, manifest) || snapshot == null || preview == null) {
      snapshot = _toLibrarySnapshot(manifest);
      preview = await _library.previewSyncSnapshot(snapshot, availablePluginIds: availablePluginIds);
    } else if (pluginResult.failed > 0) {
      preview = await _library.previewSyncSnapshot(snapshot, availablePluginIds: availablePluginIds);
    }
    final choices = <LibrarySyncIdentity, LibrarySyncConflictChoice>{};
    var keptLocal = 0;
    for (final conflict in preview.conflicts) {
      final choice = force
          ? LanSyncConflictChoice.useSender
          : conflictChoices[_identityText(conflict.identity)] ?? LanSyncConflictChoice.smartMerge;
      choices[conflict.identity] = _toLibraryChoice(choice);
      if (!force && choice == LanSyncConflictChoice.keepLocal) keptLocal++;
    }
    final LibrarySyncApplyResult result;
    try {
      result = await _library.applySyncSnapshot(snapshot, preview: preview, choices: choices);
    } on BookshelfCapacityExceededException {
      throw const LanSyncGatewayException(bookshelfCapacityExceededCode);
    }
    if (result.code != LibrarySyncResultCode.applied) {
      throw StateError('lan_sync_library_${result.code.name}');
    }
    _pendingManifest = null;
    _pendingSnapshot = null;
    _pendingPreview = null;
    return LanSyncApplyResult(
      added: result.addedItems,
      updated: result.updatedItems,
      keptLocal: keptLocal,
      blocked: result.blockedItems,
      pluginInstalled: pluginResult.installed,
      pluginSkipped: pluginResult.skipped,
      pluginFailed: pluginResult.failed,
    );
  }
}

PluginTransferArtifact? _findArtifact(List<PluginTransferArtifact> artifacts, String pluginId, String version) {
  for (final artifact in artifacts) {
    if (artifact.pluginId == pluginId && artifact.version == version) {
      return artifact;
    }
  }
  return null;
}

PluginTransferOffer? _findOffer(List<PluginTransferOffer> offers, String pluginId, String version) {
  for (final offer in offers) {
    if (offer.pluginId == pluginId && offer.version == version) return offer;
  }
  return null;
}

PluginTransferArtifact _toRuntimeArtifact(LanSyncPluginDescriptor plugin) => PluginTransferArtifact(
  engine: plugin.engine == LanSyncPluginEngine.native ? PluginEngine.native : PluginEngine.node,
  bytes: plugin.bytes,
  developmentFingerprint: plugin.developmentFingerprint,
  developmentRevision: plugin.developmentRevision,
  format: switch (plugin.artifactFormat) {
    LanSyncPluginArtifactFormat.singleFile => PluginArtifactFormat.singleFile,
    LanSyncPluginArtifactFormat.archive => PluginArtifactFormat.archive,
  },
  pluginId: plugin.id,
  provenance: _toRuntimeProvenance(plugin.provenance),
  checksum: plugin.checksum,
  version: plugin.version,
);

PluginTransferOffer _toRuntimeOffer(LanSyncPluginDescriptor plugin) => PluginTransferOffer(
  engine: plugin.engine == LanSyncPluginEngine.native ? PluginEngine.native : PluginEngine.node,
  developmentFingerprint: plugin.developmentFingerprint,
  developmentRevision: plugin.developmentRevision,
  format: switch (plugin.artifactFormat) {
    LanSyncPluginArtifactFormat.singleFile => PluginArtifactFormat.singleFile,
    LanSyncPluginArtifactFormat.archive => PluginArtifactFormat.archive,
  },
  pluginId: plugin.id,
  provenance: _toRuntimeProvenance(plugin.provenance),
  version: plugin.version,
);

LanSyncPluginArtifactFormat _toLanArtifactFormat(PluginArtifactFormat format) => switch (format) {
  PluginArtifactFormat.singleFile => LanSyncPluginArtifactFormat.singleFile,
  PluginArtifactFormat.archive => LanSyncPluginArtifactFormat.archive,
};

LanSyncPluginProvenance _toLanProvenance(PluginArtifactProvenance provenance) => switch (provenance) {
  PluginArtifactProvenance.installed => LanSyncPluginProvenance.installed,
  PluginArtifactProvenance.development => LanSyncPluginProvenance.development,
  PluginArtifactProvenance.developmentReplica => LanSyncPluginProvenance.developmentReplica,
};

PluginArtifactProvenance _toRuntimeProvenance(LanSyncPluginProvenance provenance) => switch (provenance) {
  LanSyncPluginProvenance.installed => PluginArtifactProvenance.installed,
  LanSyncPluginProvenance.development => PluginArtifactProvenance.development,
  LanSyncPluginProvenance.developmentReplica => PluginArtifactProvenance.developmentReplica,
};

LanSyncPluginPlanState _toFeaturePlan(PluginTransferPlanAction action) => switch (action) {
  PluginTransferPlanAction.developmentConflict => LanSyncPluginPlanState.developmentConflict,
  PluginTransferPlanAction.missing => LanSyncPluginPlanState.missing,
  PluginTransferPlanAction.upgrade => LanSyncPluginPlanState.upgrade,
  PluginTransferPlanAction.same => LanSyncPluginPlanState.sameVersion,
  PluginTransferPlanAction.receiverNewer => LanSyncPluginPlanState.receiverNewer,
  PluginTransferPlanAction.unavailable => LanSyncPluginPlanState.unavailable,
};

LanSyncPluginPlanState _planUnavailableArchive(LanSyncPluginDescriptor sender, InstalledPlugin? receiver) {
  final receiverVersion = receiver?.activeVersion ?? receiver?.pendingVersion;
  if (receiverVersion == null) return LanSyncPluginPlanState.unavailable;
  final comparison = _compareSemver(receiverVersion, sender.version);
  if (comparison == 0) return LanSyncPluginPlanState.sameVersion;
  if (comparison > 0) return LanSyncPluginPlanState.receiverNewer;
  return LanSyncPluginPlanState.unavailable;
}

int _compareSemver(String left, String right) {
  final pattern = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$');
  final leftMatch = pattern.firstMatch(left);
  final rightMatch = pattern.firstMatch(right);
  if (leftMatch == null || rightMatch == null) return -1;
  final leftParts = <int>[int.parse(leftMatch.group(1)!), int.parse(leftMatch.group(2)!), int.parse(leftMatch.group(3)!)];
  final rightParts = <int>[int.parse(rightMatch.group(1)!), int.parse(rightMatch.group(2)!), int.parse(rightMatch.group(3)!)];
  for (var index = 0; index < leftParts.length; index++) {
    if (leftParts[index] != rightParts[index]) {
      return leftParts[index].compareTo(rightParts[index]);
    }
  }
  final leftPrerelease = leftMatch.group(4);
  final rightPrerelease = rightMatch.group(4);
  if (leftPrerelease == null && rightPrerelease == null) return 0;
  if (leftPrerelease == null) return 1;
  if (rightPrerelease == null) return -1;
  final leftIdentifiers = leftPrerelease.split('.');
  final rightIdentifiers = rightPrerelease.split('.');
  final sharedLength = leftIdentifiers.length < rightIdentifiers.length ? leftIdentifiers.length : rightIdentifiers.length;
  for (var index = 0; index < sharedLength; index++) {
    final leftNumber = int.tryParse(leftIdentifiers[index]);
    final rightNumber = int.tryParse(rightIdentifiers[index]);
    if (leftNumber != null && rightNumber != null && leftNumber != rightNumber) {
      return leftNumber.compareTo(rightNumber);
    }
    if (leftNumber != null && rightNumber == null) return -1;
    if (leftNumber == null && rightNumber != null) return 1;
    final textComparison = leftIdentifiers[index].compareTo(rightIdentifiers[index]);
    if (textComparison != 0) return textComparison;
  }
  return leftIdentifiers.length.compareTo(rightIdentifiers.length);
}

final class _LanSyncShelfProjection {
  const _LanSyncShelfProjection({required this.items, required this.skipped});

  final List<LanSyncShelfItem> items;
  final int skipped;
}

_LanSyncShelfProjection _projectShelfItems(LibrarySyncSnapshot snapshot) {
  final items = <LanSyncShelfItem>[];
  var skipped = snapshot.skippedSourceLessItems;
  for (final item in snapshot.items) {
    final projected = _toLanShelfItem(item);
    if (_isValidShelfItem(projected)) {
      items.add(projected);
      continue;
    }
    final withoutProgress = projected.progress == null ? null : _withoutProgress(projected);
    if (withoutProgress != null && _isValidShelfItem(withoutProgress)) {
      items.add(withoutProgress);
      continue;
    }
    skipped++;
  }
  return _LanSyncShelfProjection(items: List<LanSyncShelfItem>.unmodifiable(items), skipped: skipped);
}

bool _isValidShelfItem(LanSyncShelfItem item) {
  try {
    LanSyncShelfItem.fromJson(item.toJson());
    return true;
  } on FormatException {
    return false;
  }
}

LanSyncShelfItem _withoutProgress(LanSyncShelfItem item) => LanSyncShelfItem(
  pluginId: item.pluginId,
  pluginVersion: item.pluginVersion,
  remoteContentId: item.remoteContentId,
  contentKind: item.contentKind,
  title: item.title,
  author: item.author,
  coverUrl: item.coverUrl,
  coverOrientation: item.coverOrientation,
  sourceName: item.sourceName,
);

LanSyncManifest _validatedManifest({
  required List<LanSyncPluginDescriptor> plugins,
  required List<LanSyncShelfItem> shelfItems,
  required int skippedShelfItems,
}) {
  final manifest = LanSyncManifest(plugins: plugins, shelfItems: shelfItems, skippedShelfItems: skippedShelfItems);
  try {
    return LanSyncManifest.fromJson(manifest.toJson());
  } on FormatException catch (error, stackTrace) {
    Error.throwWithStackTrace(LanSyncGatewayException('manifest_invalid', reason: _safeManifestReason(error)), stackTrace);
  }
}

String _safeManifestReason(FormatException error) {
  final reason = error.message.toString();
  return RegExp(r'^[a-z0-9_]{3,96}$').hasMatch(reason) ? reason : 'invalid_manifest';
}

LanSyncShelfItem _toLanShelfItem(LibrarySyncItem item) => LanSyncShelfItem(
  pluginId: item.pluginId,
  pluginVersion: item.producerPluginVersion,
  remoteContentId: item.remoteContentId,
  contentKind: item.kind.code,
  title: item.title,
  author: item.author,
  coverUrl: item.coverUrl?.toString(),
  coverOrientation: item.coverOrientation.code,
  sourceName: item.sourceName,
  progress: item.progress == null ? null : _toLanProgress(item.progress!),
);

LanSyncReadingProgress _toLanProgress(LibrarySyncReadingProgress progress) => LanSyncReadingProgress(
  chapterId: progress.chapterId,
  paragraphId: progress.paragraphId,
  characterOffset: progress.characterOffset,
  chapterIndex: progress.chapterIndex,
  chapterFraction: progress.chapterFraction,
  bookFraction: progress.bookFraction,
  updatedAtUtc: progress.updatedAtUtc,
  totalReadingSeconds: progress.totalReadingSeconds,
);

LanSyncReadingProgress _toLanReadingProgress(LibraryReadingProgress progress) => LanSyncReadingProgress(
  chapterId: progress.chapterId,
  paragraphId: progress.paragraphId,
  characterOffset: progress.characterOffset,
  chapterIndex: progress.chapterIndex,
  chapterFraction: progress.chapterFraction,
  bookFraction: progress.bookFraction,
  updatedAtUtc: progress.updatedAtUtc,
  totalReadingSeconds: progress.totalReadingSeconds,
);

LibraryReadingProgress _toLibraryReadingProgress(LanSyncReadingProgress value, LibraryItemId itemId) => LibraryReadingProgress(
  itemId: itemId,
  chapterId: value.chapterId,
  paragraphId: value.paragraphId,
  characterOffset: value.characterOffset,
  chapterIndex: value.chapterIndex,
  chapterFraction: value.chapterFraction,
  bookFraction: value.bookFraction,
  updatedAtUtc: value.updatedAtUtc,
  totalReadingSeconds: value.totalReadingSeconds,
);

LanSyncLocalMangaProgress _toLanLocalMangaProgress(LibraryMangaReadingProgress progress) => LanSyncLocalMangaProgress(
  chapterId: progress.chapterId,
  imageId: progress.imageId,
  imageFraction: progress.imageFraction,
  chapterIndex: progress.chapterIndex,
  bookFraction: progress.bookFraction,
  updatedAtUtc: progress.updatedAtUtc,
  readingSeconds: progress.readingSeconds,
);

LibraryMangaReadingProgress _toLibraryMangaProgress(LanSyncLocalMangaProgress value, LibraryItemId itemId) => LibraryMangaReadingProgress(
  itemId: itemId,
  chapterId: value.chapterId,
  imageId: value.imageId,
  imageFraction: value.imageFraction,
  chapterIndex: value.chapterIndex,
  bookFraction: value.bookFraction,
  updatedAtUtc: value.updatedAtUtc,
  readingSeconds: value.readingSeconds,
);

String _localCoverMimeType(List<int> bytes) {
  if (bytes.length >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4e && bytes[3] == 0x47) return 'image/png';
  if (bytes.length >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) return 'image/jpeg';
  if (bytes.length >= 12 && String.fromCharCodes(bytes.take(4)) == 'RIFF' && String.fromCharCodes(bytes.skip(8).take(4)) == 'WEBP') {
    return 'image/webp';
  }
  if (bytes.length >= 6 && (String.fromCharCodes(bytes.take(6)) == 'GIF87a' || String.fromCharCodes(bytes.take(6)) == 'GIF89a')) {
    return 'image/gif';
  }
  throw const LanSyncGatewayException('lan_sync_local_cover_invalid');
}

LibrarySyncSnapshot _toLibrarySnapshot(LanSyncManifest manifest) => LibrarySyncSnapshot(
  items: List<LibrarySyncItem>.unmodifiable(
    manifest.shelfItems.map(
      (item) => LibrarySyncItem(
        pluginId: item.pluginId,
        producerPluginVersion: item.pluginVersion,
        remoteContentId: item.remoteContentId,
        kind: ContentKind.fromCode(item.contentKind)!,
        title: item.title,
        author: item.author,
        coverUrl: item.coverUrl == null ? null : Uri.tryParse(item.coverUrl!),
        coverOrientation: CoverOrientation.fromCode(item.coverOrientation, legacyKind: ContentKind.fromCode(item.contentKind)!),
        sourceName: item.sourceName,
        progress: item.progress == null ? null : _toLibraryProgress(item.progress!),
      ),
    ),
  ),
  skippedSourceLessItems: manifest.skippedShelfItems,
);

LibrarySyncReadingProgress _toLibraryProgress(LanSyncReadingProgress value) => LibrarySyncReadingProgress(
  chapterId: value.chapterId,
  paragraphId: value.paragraphId,
  characterOffset: value.characterOffset,
  chapterIndex: value.chapterIndex,
  chapterFraction: value.chapterFraction,
  bookFraction: value.bookFraction,
  updatedAtUtc: value.updatedAtUtc,
  totalReadingSeconds: value.totalReadingSeconds,
);

String _identityText(LibrarySyncIdentity identity) => '${identity.pluginId}\u001f${identity.remoteContentId}';

LibrarySyncConflictChoice _toLibraryChoice(LanSyncConflictChoice choice) => switch (choice) {
  LanSyncConflictChoice.smartMerge => LibrarySyncConflictChoice.smartMerge,
  LanSyncConflictChoice.useSender => LibrarySyncConflictChoice.useSender,
  LanSyncConflictChoice.keepLocal => LibrarySyncConflictChoice.keepLocal,
};

String _runtimeFailureCode(Object error) {
  if (error is PluginRuntimeException) {
    final normalized = error.code.replaceAll(RegExp(r'[^a-z0-9_]'), '_');
    if (normalized.isNotEmpty && normalized.length <= 64) {
      return 'runtime_$normalized';
    }
  }
  return 'runtime_transfer_failed';
}
