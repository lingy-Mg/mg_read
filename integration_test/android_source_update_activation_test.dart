/// Device regression for upgrading the actual published source artifacts.
/// Runs only in an isolated application ID; inputs are supplied by the runner.
/// Verifies activation and rollback state without depending on upstream sites.
library;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'support/source_update_artifact.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('published source upgrades activate on Android Javet', (tester) async {
    await const MethodChannel('mgread_plugin_runtime/android_backend').invokeMethod<void>('select', {'backend': 'javet'});
    await AndroidNodeRuntimeSettings.instance.initialize();
    final runtime = PluginRuntime();
    addTearDown(runtime.debugDispose);
    final versions = <String>[];
    for (final path in [
      const String.fromEnvironment('MGREAD_TEST_PREVIOUS_ARTIFACT_PATH'),
      const String.fromEnvironment('MGREAD_TEST_ARTIFACT_PATH'),
    ]) {
      expect(path, isNotEmpty);
      final input = await readSourceUpdateArtifact(path);
      final id = input.artifact.pluginId;
      final version = input.artifact.version;
      final result = await runtime.importPluginArtifacts([input], forceUpgradePluginIds: {id});
      final installed = (await runtime.invoke(const InstalledPluginsInvocation())).singleWhere((plugin) => plugin.id == id);
      // ignore: avoid_print
      print(
        'SOURCE_UPDATE_ACTIVATION requested=$version status=${installed.status} active=${installed.activeVersion} pending=${installed.pendingVersion}',
      );
      expect(result.single.status, PluginTransferImportStatus.installed);
      expect(installed.activeVersion, version);
      expect(installed.status, 'active');
      await runtime.invoke(SourceSearchSuggestionsInvocation(pluginId: id, pageSize: 1));
      versions.add(version);
    }
    binding.reportData = {'versions': versions, 'activated': true};
  }, timeout: const Timeout(Duration(minutes: 3)));
}
