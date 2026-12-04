import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'test_paths.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mgread-native-catalog-');
    addTearDown(() => root.delete(recursive: true));
  });

  PluginRuntime createRuntime(String executable) {
    final runtime = PluginRuntime.nativeForTesting(
      executablePath: executable,
      dataRoot: root.path,
    );
    addTearDown(runtime.debugDispose);
    return runtime;
  }

  test('empty native catalogs leave the packaged worker stopped', () async {
    final runtime = createRuntime('unused-when-empty');
    final catalog = File.fromUri(root.uri.resolve('catalog.json'));
    for (final previouslyUsed in [false, true]) {
      if (previouslyUsed) await catalog.writeAsString('  {\n}\n');
      await runtime.configurePluginHttpProxy(
        Uri.parse('http://127.0.0.1:3128'),
      );
      final results = await Future.wait<Object>([
        runtime.invoke(const InstalledPluginsInvocation()),
        runtime.invoke(const PluginStartupRecoveryInvocation()),
        runtime.invoke(const RuntimeStatusInvocation()),
        runtime.invoke(const PluginTransferListInvocation()),
      ]);
      expect(results[0], isEmpty);
      expect((results[1] as PluginStartupRecovery).quarantinedCount, 0);
      expect((results[2] as RuntimeStatusResult).uptimeMs, 0);
      expect(results[3], isEmpty);
      expect(
        (await runtime.invoke(const PluginCacheUsageInvocation())),
        isEmpty,
      );
      await runtime.invoke(const UninstallAllPluginsInvocation());
      final plan = await runtime.invoke(
        PluginTransferOfferPlanInvocation(
          offers: [
            const PluginTransferOffer(
              developmentFingerprint: null,
              developmentRevision: null,
              engine: PluginEngine.native,
              format: PluginArtifactFormat.archive,
              pluginId: 'org.mgread.fixture.native',
              provenance: PluginArtifactProvenance.installed,
              version: '1.0.0-beta.1+build',
            ),
          ],
        ),
      );
      expect(plan.single.action, PluginTransferPlanAction.missing);
      expect(runtime.debugDesktopProcessStartCount, 0);
      expect(await catalog.exists(), previouslyUsed);
    }
  });

  const host = String.fromEnvironment('MGREAD_TEST_WINDOWS_NATIVE_HOST');
  const artifact = String.fromEnvironment(
    'MGREAD_TEST_WINDOWS_NATIVE_ARTIFACT',
  );
  const directImports = bool.fromEnvironment('MGREAD_TEST_DIRECT_IMPORTS');
  test(
    'real Windows pipe imports the first source and stops after the last uninstall',
    () async {
      final runtime = createRuntime(host);
      await runtime.configurePluginHttpProxy(
        Uri.parse('http://127.0.0.1:3128'),
      );
      expect(await runtime.invoke(const InstalledPluginsInvocation()), isEmpty);
      expect(runtime.debugDesktopProcessStartCount, 0);

      final hybrid = PluginRuntime.hybridForTesting(
        nodeRuntime: PluginRuntime.desktopForTesting(
          runtimeRepositoryRoot: nodeRuntimeRepositoryRoot,
          runtimeDataRoot: Directory.fromUri(root.uri.resolve('unused-node/')),
        ),
        nativeRuntime: runtime,
      );
      addTearDown(hybrid.debugDispose);
      expect(await hybrid.invoke(const InstalledPluginsInvocation()), isEmpty);
      expect(
        (await hybrid.invoke(const RuntimeStatusInvocation())).nativeStatus,
        isNull,
      );
      expect(runtime.debugDesktopProcessStartCount, 0);
      // Use the same artifact import entry point as Windows file selection.
      await hybrid.importLocalPluginForTesting(artifact);
      final snapshots = await Future.wait<Object>([
        runtime.invoke(const InstalledPluginsInvocation()),
        runtime.invoke(const RuntimeStatusInvocation()),
        runtime.invoke(const PluginTransferOfferListInvocation()),
      ]);
      final plugins = snapshots[0] as List<InstalledPlugin>;
      expect(plugins.single.engine, PluginEngine.native);
      final id = plugins.single.id;
      final status = snapshots[1] as RuntimeStatusResult;
      expect(status.runtimeVersion, isNotEmpty);
      expect(status.plugins.single.id, id);
      final offers = snapshots[2] as List<PluginTransferOffer>;
      final exported = await runtime.materializePluginArtifact(offers.single);
      final bytes = await exported.bytes.fold<int>(
        0,
        (count, chunk) => count + chunk.length,
      );
      expect(bytes, await File(artifact).length());

      await runtime.invoke(
        SetPluginEnabledInvocation(pluginId: id, enabled: false),
      );
      expect(
        (await runtime.invoke(
          const InstalledPluginsInvocation(),
        )).single.enabled,
        isFalse,
      );

      await runtime.invoke(UninstallPluginInvocation(pluginId: id));
      final startsAfterUninstall = runtime.debugDesktopProcessStartCount;
      expect(await runtime.invoke(const InstalledPluginsInvocation()), isEmpty);
      expect(
        (await runtime.invoke(const RuntimeStatusInvocation())).uptimeMs,
        0,
      );
      expect(runtime.debugDesktopProcessStartCount, startsAfterUninstall);
    },
    skip:
        Platform.isWindows &&
            host.isNotEmpty &&
            artifact.isNotEmpty &&
            directImports
        ? false
        : 'Requires the built Windows native host and an installable fixture.',
  );
}
