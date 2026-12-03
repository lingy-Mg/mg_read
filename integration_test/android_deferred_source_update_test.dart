/// Two-launch device acceptance for deferred source updates using real artifacts.
/// The runner uses an isolated application ID, stages the two private input files,
/// runs once, stops that test app, then runs the same APK again with its data.
/// The marker lives beside the private inputs; Android clears code_cache (the
/// Dart system-temp directory) when the driver reinstalls the same test APK.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'support/source_update_artifact.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('source updates stay deferred across Core restarts and activate on the next app launch', (tester) async {
    await const MethodChannel('mgread_plugin_runtime/android_backend').invokeMethod<void>('select', {'backend': 'javet'});
    await AndroidNodeRuntimeSettings.instance.initialize();
    final runtime = PluginRuntime();
    const previousPath = String.fromEnvironment('MGREAD_TEST_PREVIOUS_ARTIFACT_PATH');
    const nextPath = String.fromEnvironment('MGREAD_TEST_ARTIFACT_PATH');
    expect(previousPath, isNotEmpty);
    expect(nextPath, isNotEmpty);
    final previous = await readSourceUpdateArtifact(previousPath);
    final next = await readSourceUpdateArtifact(nextPath);
    final inputDirectory = File(const String.fromEnvironment('MGREAD_TEST_ARTIFACT_PATH')).parent;
    final marker = File('${inputDirectory.path}/mgread-deferred-source-update.json');
    Future<InstalledPlugin> installed() async =>
        (await runtime.invoke(const InstalledPluginsInvocation())).singleWhere((plugin) => plugin.id == next.artifact.pluginId);
    if (await marker.exists()) {
      final plugin = await installed();
      expect(plugin.activeVersion, next.artifact.version);
      expect(plugin.pendingVersion, isNull);
      expect(plugin.status, 'active');
      await runtime.invoke(SourceSearchSuggestionsInvocation(pluginId: plugin.id, pageSize: 1));
      await marker.delete();
      binding.reportData = {'phase': 'next-launch', 'activeVersion': plugin.activeVersion, 'activated': true};
      // ignore: avoid_print
      print('DEFERRED_SOURCE_UPDATE_NEXT_LAUNCH_PASS active=${plugin.activeVersion}');
      return;
    }
    await runtime.importPluginArtifacts([previous], forceUpgradePluginIds: {previous.artifact.pluginId});
    await runtime.stagePluginUpdates([next]);
    expect((await installed()).activeVersion, previous.artifact.version);
    await runtime.importPluginArtifacts(
      [await readSourceUpdateArtifact(previousPath)],
      forceUpgradePluginIds: {previous.artifact.pluginId},
    );
    expect((await installed()).activeVersion, previous.artifact.version);
    await marker.writeAsString(jsonEncode({'version': next.artifact.version}), flush: true);
    binding.reportData = {'phase': 'staged', 'activeVersion': previous.artifact.version, 'stagedVersion': next.artifact.version};
    // ignore: avoid_print
    print('DEFERRED_SOURCE_UPDATE_STAGED_PASS active=${previous.artifact.version} staged=${next.artifact.version}');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
