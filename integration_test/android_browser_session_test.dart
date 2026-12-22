/// Android packaged-artifact acceptance for the host-owned WebView.
///
/// The fixture evaluates a local expression in the app process through the
/// published Source API, without relying on an external website.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android Source WebView executes in the host process', (WidgetTester tester) async {
    await tester.pump();
    final runtime = PluginRuntime();
    addTearDown(runtime.debugDispose);

    final webview = await runtime.invoke(
      const SourceSearchInvocation(pluginId: 'org.mgread.android-runtime-fixture', query: 'android-webview'),
    );
    expect(webview.items.single.title, 'webview:2');
    final expired = await runtime.invoke(
      const SourceSearchInvocation(pluginId: 'org.mgread.android-runtime-fixture', query: 'android-input-expiry'),
    );
    expect(expired.items.single.title, 'invalid_request/timeout/cancelled');
    binding.reportData = {'lifecycle': expired.items.single.title};
    for (var round = 0; round < 2; round++) {
      final result = await runtime.invoke(
        const SourceSearchInvocation(pluginId: 'org.mgread.android-runtime-fixture', query: 'android-native-input'),
      );
      final evidence = jsonDecode(result.items.single.title) as Map<String, dynamic>;
      // These values come only from a local, fixed test page.
      binding.reportData!['nativeInput$round'] = evidence;
      expect(evidence['text'], '中文📚');
      expect(evidence['second'], '第二栏');
      expect(evidence['trusted'], true);
      expect(evidence['log'], containsAllInOrder(['click', 'input', 'keydownBackspace', 'keyupBackspace', 'keydownEnter', 'keyupEnter']));
      expect(tester.view.viewInsets.bottom, 0);
    }
  });
}
