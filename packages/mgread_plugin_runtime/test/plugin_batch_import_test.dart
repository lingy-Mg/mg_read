/// Real desktop Node imports verify one restart, >32 sources and activation failures.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'test_paths.dart';

void main() {
  test(
    'idle upgrades activate together and reject stale or missing sources',
    () async {
      final original = await _batch(2);
      final update = await _batch(2, version: '1.1.0');
      final runtime = original.runtime;
      await runtime.importPluginArtifacts(original.artifacts);
      final starts = runtime.debugDesktopProcessStartCount;
      var checks = 0;
      final results = await runtime.installPluginUpdates(
        update.artifacts,
        canActivate: () {
          checks++;
          return true;
        },
      );
      expect(checks, 1);
      expect(results, hasLength(2));
      expect(
        results!.map((item) => (item.version, item.status)),
        everyElement(('1.1.0', PluginTransferImportStatus.installed)),
      );
      expect(runtime.debugDesktopProcessStartCount, starts + 1);
      final missing = await _batch(3, version: '1.2.0');
      for (final artifacts in [
        original.artifacts,
        update.artifacts,
        missing.artifacts,
      ]) {
        await expectLater(
          runtime.installPluginUpdates([
            for (final input in artifacts)
              (
                artifact: input.artifact,
                bytes: const Stream<List<int>>.empty(),
              ),
          ], canActivate: () => fail('A rejected plan must never activate')),
          throwsA(
            isA<PluginRuntimeException>().having(
              (e) => e.code,
              'code',
              'invalid_request',
            ),
          ),
        );
      }
      expect(runtime.debugDesktopProcessStartCount, starts + 1);
    },
  );

  test(
    'losing idle admission during download defers until the next host',
    () async {
      final original = await _batch(1);
      final update = await _batch(1, version: '1.1.0');
      await original.runtime.importPluginArtifacts(original.artifacts);
      var idle = true;
      Stream<List<int>> interrupted() async* {
        yield* update.artifacts.single.bytes;
        idle = false;
      }

      final results = await original.runtime.installPluginUpdates([
        (artifact: update.artifacts.single.artifact, bytes: interrupted()),
      ], canActivate: () => idle);
      expect(results, isNull);
      expect(original.runtime.debugDesktopProcessStartCount, 2);
      await original.runtime.debugDispose();
      final relaunched = PluginRuntime.desktopForTesting(
        runtimeRepositoryRoot: nodeRuntimeRepositoryRoot,
        runtimeDataRoot: original.dataRoot,
      );
      addTearDown(relaunched.debugDispose);
      expect(
        (await relaunched.invoke(
          const InstalledPluginsInvocation(),
        )).single.activeVersion,
        '1.1.0',
      );
    },
  );

  test(
    'silent upgrades survive Core restarts and activate only on a new application host',
    () async {
      final original = await _batch(1);
      final update = await _batch(1, version: '1.1.0');
      await original.runtime.importPluginArtifacts(original.artifacts);
      await original.runtime.stagePluginUpdates(update.artifacts);
      expect(original.runtime.debugDesktopProcessStartCount, 2);
      expect(
        (await original.runtime.invoke(
          const InstalledPluginsInvocation(),
        )).single.activeVersion,
        '1.0.0',
      );
      await original.runtime.configureNodeEnvironmentProxy(true);
      expect(
        (await original.runtime.invoke(
          const InstalledPluginsInvocation(),
        )).single.activeVersion,
        '1.0.0',
      );
      expect(original.runtime.debugDesktopProcessStartCount, 3);
      await original.runtime.debugDispose();
      final relaunched = PluginRuntime.desktopForTesting(
        runtimeRepositoryRoot: nodeRuntimeRepositoryRoot,
        runtimeDataRoot: original.dataRoot,
      );
      addTearDown(relaunched.debugDispose);
      final installed = (await relaunched.invoke(
        const InstalledPluginsInvocation(),
      )).single;
      expect(installed.activeVersion, '1.1.0');
      expect(installed.pendingVersion, isNull);
      expect(installed.status, 'active');
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'silent staging rejects new sources without downloading or restarting',
    () async {
      final fixture = await _batch(1);
      await expectLater(
        fixture.runtime.stagePluginUpdates(fixture.artifacts),
        throwsA(isA<PluginRuntimeException>()),
      );
      expect(fixture.runtime.debugDesktopProcessStartCount, 1);
      expect(
        await fixture.runtime.invoke(const InstalledPluginsInvocation()),
        isEmpty,
      );
    },
  );
  test('40 streamed sources activate in one desktop restart', () async {
    final fixture = await _batch(40);
    final runtime = fixture.runtime;
    final started = Stopwatch()..start();
    final result = await runtime.importPluginArtifacts(fixture.artifacts);
    expect(result, hasLength(40));
    expect(
      result.every(
        (item) => item.status == PluginTransferImportStatus.installed,
      ),
      isTrue,
    );
    expect(runtime.debugDesktopProcessStartCount, 2);
    final installed = await runtime.invoke(const InstalledPluginsInvocation());
    expect(installed, hasLength(40));
    expect(
      installed.every(
        (item) => item.status == 'active' && item.pendingVersion == null,
      ),
      isTrue,
    );
    final search = await runtime.invoke(
      SourceSearchInvocation(pluginId: installed.first.id, query: 'ready'),
    );
    expect(search.items, isEmpty);
    // This is a fixture measurement, not a LAN/device throughput benchmark.
    // ignore: avoid_print
    print(
      '40-source desktop Facade transfer + restart: ${started.elapsedMilliseconds} ms',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'desktop imports serialize planning and reject a stale equal version',
    () async {
      final first = await _batch(1);
      final second = await _batch(1);
      final copying = Completer<void>();
      final release = Completer<void>();
      Stream<List<int>> delayed() async* {
        copying.complete();
        await release.future;
        yield* first.artifacts.single.bytes;
      }

      final one = first.runtime.importPluginArtifacts([
        (artifact: first.artifacts.single.artifact, bytes: delayed()),
      ]);
      await copying.future;
      final two = first.runtime.importPluginArtifacts(second.artifacts);
      final rejected = expectLater(
        two,
        throwsA(
          isA<PluginRuntimeException>().having(
            (e) => e.code,
            'code',
            'invalid_request',
          ),
        ),
      );
      release.complete();
      expect((await one).single.status, PluginTransferImportStatus.installed);
      await rejected;
      expect(first.runtime.debugDesktopProcessStartCount, 2);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'identity mismatch cannot install another plugin or restart desktop',
    () async {
      final fixture = await _batch(1);
      final actual = fixture.artifacts.single.artifact;
      await expectLater(
        fixture.runtime.importPluginArtifacts([
          (
            artifact: PluginTransferArtifact(
              bytes: actual.bytes,
              checksum: actual.checksum,
              pluginId: 'org.test.advertised',
              version: '9.0.0',
              format: actual.format,
              provenance: actual.provenance,
              developmentFingerprint: null,
              developmentRevision: null,
            ),
            bytes: fixture.artifacts.single.bytes,
          ),
        ]),
        throwsA(
          isA<PluginRuntimeException>().having(
            (e) => e.code,
            'code',
            'plugin_transfer_checksum_mismatch',
          ),
        ),
      );
      expect(
        await fixture.runtime.invoke(const InstalledPluginsInvocation()),
        isEmpty,
      );
      expect(fixture.runtime.debugDesktopProcessStartCount, 1);
    },
  );

  test(
    'a quarantined candidate is returned as failed after the restart',
    () async {
      final fixture = await _batch(
        1,
        activation: 'throw new Error("activation failed");',
      );
      final result = await fixture.runtime.importPluginArtifacts(
        fixture.artifacts,
      );
      expect(result.single.status, PluginTransferImportStatus.failed);
      final installed = await fixture.runtime.invoke(
        const InstalledPluginsInvocation(),
      );
      expect(installed.single.status, 'quarantined');
      expect(fixture.runtime.debugDesktopProcessStartCount, 2);
    },
  );

  test(
    'failed forced replacement cannot masquerade as the same active version',
    () async {
      final original = await _batch(1);
      expect(
        (await original.runtime.importPluginArtifacts(
          original.artifacts,
        )).single.status,
        PluginTransferImportStatus.installed,
      );
      final replacement = await _batch(
        1,
        activation: 'throw new Error("replacement failed");',
      );
      final result = await original.runtime.importPluginArtifacts(
        replacement.artifacts,
        forceUpgradePluginIds: {replacement.artifacts.single.artifact.pluginId},
      );
      expect(result.single.status, PluginTransferImportStatus.failed);
      expect(
        (await original.runtime.invoke(
          const InstalledPluginsInvocation(),
        )).single.status,
        'quarantined',
      );
    },
  );
}

typedef _Artifact = ({
  PluginTransferArtifact artifact,
  Stream<List<int>> bytes,
});

Future<({PluginRuntime runtime, List<_Artifact> artifacts, Directory dataRoot})>
_batch(int count, {String activation = '', String version = '1.0.0'}) async {
  final root = await Directory.systemTemp.createTemp('mgread-facade-batch-');
  final repository = nodeRuntimeRepositoryRoot;
  final node = File.fromUri(
    repository.uri.resolve(
      Platform.isMacOS
          ? 'tools/node-v26.10.0-darwin-arm64/bin/node'
          : 'tools/node-v26.10.0-win-x64/node.exe',
    ),
  );
  final runtime = PluginRuntime.desktopForTesting(
    runtimeRepositoryRoot: repository,
    runtimeDataRoot: Directory.fromUri(root.uri.resolve('runtime-data/')),
  );
  addTearDown(() async {
    await runtime.debugDispose();
    // Runtime versions are read-only; Node's force removal handles Windows
    // attributes for this test-owned temporary directory.
    final removed = await Process.run(node.path, <String>[
      '--input-type=module',
      '--eval',
      'import { rm } from "node:fs/promises"; await rm(process.argv[1], {recursive:true, force:true});',
      root.path,
    ]);
    expect(removed.exitCode, 0, reason: '${removed.stderr}');
  });
  final generated = await Process.run(node.path, <String>[
    File.fromUri(
      repository.uri.resolve('test/fixtures/transfer-batch.mjs'),
    ).path,
    root.path,
    '$count',
    activation,
    version,
  ]);
  expect(generated.exitCode, 0, reason: '${generated.stderr}');
  final records = jsonDecode(generated.stdout as String) as List<dynamic>;
  final artifacts = <_Artifact>[];
  for (final value in records) {
    final record = value as Map<String, dynamic>;
    final artifact = record['artifact'] as Map<String, dynamic>;
    artifacts.add((
      artifact: PluginTransferArtifact(
        bytes: artifact['bytes'] as int,
        checksum: artifact['checksum'] as String,
        pluginId: artifact['id'] as String,
        version: artifact['version'] as String,
        format: PluginArtifactFormat.singleFile,
        provenance: PluginArtifactProvenance.installed,
        developmentFingerprint: null,
        developmentRevision: null,
      ),
      bytes: File(record['path'] as String).openRead(),
    ));
  }
  return (
    runtime: runtime,
    artifacts: artifacts,
    dataRoot: Directory.fromUri(root.uri.resolve('runtime-data/')),
  );
}
