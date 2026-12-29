import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/features/lan_sync/domain/lan_sync_models.dart';

abstract interface class LanSyncGateway {
  Future<LanSyncManifest> createManifest();

  Future<Stream<List<int>>> openPluginArchive(LanSyncPluginDescriptor plugin);

  Future<LanSyncImportPreview> previewImport(LanSyncManifest manifest, {bool force = false});

  Future<void> preparePluginImports(List<LanSyncPluginDescriptor> plugins, {Set<String> forceUpgradePluginIds = const <String>{}});

  Future<void> importPluginArchive(LanSyncPluginDescriptor plugin, Stream<List<int>> bytes);

  Future<LanSyncPluginImportResult> finishPluginImports();

  Future<void> cancelPluginImports();

  Future<LanSyncApplyResult> applyImport({
    required LanSyncManifest manifest,
    required Map<String, LanSyncConflictChoice> conflictChoices,
    required Set<String> availablePluginIds,
    required LanSyncPluginImportResult pluginResult,
    bool force = false,
  });
}

/// Optional paired-sync capabilities for scoped manifests and lazy artifacts.
abstract interface class LanSyncPairedGateway {
  Future<LanSyncManifest> createPairedManifest({bool includePlugins = true, bool includeShelf = true, bool deferPluginArtifacts = false});

  Future<LanSyncMaterializedPlugin> materializePluginArchive(LanSyncPluginDescriptor plugin);
}

/// Optional transfer boundary for app-owned TXT/EPUB originals. Kept separate
/// from plugin artifacts because local books have larger, distinct limits.
abstract interface class LanSyncLocalDocumentGateway {
  /// LAN sessions offer one protocol batch. A backup can show the full shelf
  /// for selection and validate the chosen subset before publishing.
  Future<List<LanSyncLocalDocumentDescriptor>> listLocalDocumentDescriptors({int maximumItems = lanSyncMaxLocalDocumentCount});

  Future<Stream<List<int>>> openLocalDocumentOriginal(LanSyncLocalDocumentDescriptor document);

  Future<Stream<List<int>>?> openLocalDocumentCover(LanSyncLocalDocumentDescriptor document);

  Future<void> importLocalDocument(
    LanSyncLocalDocumentDescriptor document,
    Stream<List<int>> bytes, {
    required bool useSenderMetadata,
    Stream<List<int>>? coverBytes,
    String? coverMimeType,
  });
}

final class LanSyncMaterializedPlugin {
  const LanSyncMaterializedPlugin({required this.descriptor, required this.bytes});

  final LanSyncPluginDescriptor descriptor;
  final Stream<List<int>> bytes;
}

/// A stable failure surfaced by the LAN-sync data boundary.
final class LanSyncGatewayException implements Exception {
  const LanSyncGatewayException(this.code, {this.reason});

  final String code;
  final String? reason;

  @override
  String toString() => reason == null ? 'LanSyncGatewayException($code)' : 'LanSyncGatewayException($code, reason: $reason)';
}

final class LanSyncPluginImportResult {
  const LanSyncPluginImportResult({
    required this.availablePluginIds,
    required this.installed,
    required this.skipped,
    required this.failed,
    this.failureCode,
  });

  const LanSyncPluginImportResult.empty()
    : availablePluginIds = const <String>{},
      installed = 0,
      skipped = 0,
      failed = 0,
      failureCode = null;

  final Set<String> availablePluginIds;
  final int installed;
  final int skipped;
  final int failed;
  final String? failureCode;
}

final lanSyncGatewayProvider = Provider<LanSyncGateway>((Ref ref) {
  return const _UnavailableLanSyncGateway();
});

final class _UnavailableLanSyncGateway implements LanSyncGateway {
  const _UnavailableLanSyncGateway();

  Never _unavailable() => throw StateError('lan_sync_unavailable');

  @override
  Future<LanSyncApplyResult> applyImport({
    required LanSyncManifest manifest,
    required Map<String, LanSyncConflictChoice> conflictChoices,
    required Set<String> availablePluginIds,
    required LanSyncPluginImportResult pluginResult,
    bool force = false,
  }) async => _unavailable();

  @override
  Future<LanSyncManifest> createManifest() async => _unavailable();

  @override
  Future<LanSyncPluginImportResult> finishPluginImports() async => _unavailable();

  @override
  Future<void> cancelPluginImports() async {}

  @override
  Future<void> importPluginArchive(LanSyncPluginDescriptor plugin, Stream<List<int>> bytes) async => _unavailable();

  @override
  Future<void> preparePluginImports(List<LanSyncPluginDescriptor> plugins, {Set<String> forceUpgradePluginIds = const <String>{}}) async =>
      _unavailable();

  @override
  Future<Stream<List<int>>> openPluginArchive(LanSyncPluginDescriptor plugin) async => _unavailable();

  @override
  Future<LanSyncImportPreview> previewImport(LanSyncManifest manifest, {bool force = false}) async => _unavailable();
}
