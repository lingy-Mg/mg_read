/// App-side download isolation, verified input lifetime and catalog result mapping.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_models.dart';
import 'package:mg_read/features/plugins/application/source_collection_import.dart';
import 'package:mg_read/features/plugins/application/source_install_progress.dart';
import 'package:mg_read/features/plugins/application/source_plugin_transfer_gateway.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

void main() {
  test('collects only verified files in a single batch and reconciles mismatched, missing and pending versions', () async {
    final progress = SourceInstallProgress();
    addTearDown(progress.dispose);
    final gateway = _Transfers();
    final candidates = [
      _item('download-error', fail: true),
      _item('installed'),
      _item('pending'),
      _item('wrong'),
      _item('rollback'),
      _item('missing'),
      _item('large', size: 8 * 1024 * 1024 + 1),
    ];
    await progress.install(candidates, gateway, updating: true, forceUpgradePluginIds: {'download-error', 'installed'});
    progress.finish(
      installed: const [
        PluginRuntimePlugin(
          activeVersion: '1.0.0',
          contentKinds: ['novel'],
          displayName: 'pending',
          enabled: false,
          id: 'pending',
          name: 'pending',
          pendingVersion: '2.0.0',
          status: 'disabled',
        ),
      ],
    );
    expect(gateway.batches, 1);
    expect(gateway.force, {'installed'});
    expect(gateway.sizes.keys, ['installed', 'pending', 'wrong', 'rollback', 'missing', 'large']);
    expect(gateway.sizes['large'], 8 * 1024 * 1024 + 1);
    expect(progress.failed, 4);
    expect(progress.pending, 1);
    expect(progress.items.map((item) => item.phase), [
      SourceInstallPhase.failed,
      SourceInstallPhase.installed,
      SourceInstallPhase.pending,
      SourceInstallPhase.failed,
      SourceInstallPhase.failed,
      SourceInstallPhase.failed,
      SourceInstallPhase.installed,
    ]);
    expect(progress.items.first.error, '校验失败');
    expect(progress.visible, isTrue);
    progress.dismiss();
    expect(progress.visible, isFalse);
  });

  test('never starts Runtime for an empty successful subset and resets errors for the next batch', () async {
    final progress = SourceInstallProgress();
    addTearDown(progress.dispose);
    final gateway = _Transfers();
    await progress.install([_item('bad', fail: true)], gateway, updating: false);
    progress.finish();
    expect(gateway.batches, 0);
    expect(progress.failed, 1);
    expect(progress.submitted, isFalse);
    await progress.install([_item('valid')], gateway, updating: false);
    progress.finish();
    expect(progress.failed, 0);
    expect(progress.receivedBytes, 1);
    expect(progress.items.single.phase, SourceInstallPhase.installed);
  });
}

SourceCollectionCandidate _item(String id, {int size = 1, bool fail = false}) => SourceCollectionCandidate(
  plugin: SourceCollectionPlugin(
    id: id,
    name: id,
    version: '2.0.0',
    format: 'singleFile',
    byteLength: size,
    checksum: '00000000',
    openBytes: () => fail ? Stream.error(const SourceCollectionImportException('校验失败')) : Stream.value(Uint8List(size)),
  ),
  plan: PluginTransferPlanItem(action: PluginTransferPlanAction.upgrade, pluginId: id, receiverVersion: '1.0.0', version: '2.0.0'),
);

class _Transfers implements SourcePluginTransferGateway {
  int batches = 0;
  final sizes = <String, int>{};
  Set<String> force = const {};

  @override
  Future<List<PluginTransferImportResult>> importArtifacts(
    List<({PluginTransferArtifact artifact, Stream<List<int>> bytes})> artifacts, {
    Set<String> forceUpgradePluginIds = const {},
  }) async {
    batches++;
    force = forceUpgradePluginIds;
    for (final input in artifacts) {
      sizes[input.artifact.pluginId] = await input.bytes.fold<int>(0, (sum, chunk) => sum + chunk.length);
    }
    return [
      for (final id in sizes.keys.toList().reversed)
        if (id != 'missing')
          PluginTransferImportResult(
            pluginId: id,
            status: id == 'rollback' ? PluginTransferImportStatus.failed : PluginTransferImportStatus.installed,
            version: id == 'wrong' ? '1.0.0' : '2.0.0',
          ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
