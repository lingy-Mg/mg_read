/// Android packaged-artifact acceptance for the host-owned WebView.
///
/// The fixture evaluates a local expression in the app process through the
/// published Source API, without relying on an external website.
library;

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android Source WebView executes in the host process', (WidgetTester tester) async {
    await tester.pump();
    final keyboard = _KeyboardObserver(tester);
    binding.addObserver(keyboard);
    addTearDown(() => binding.removeObserver(keyboard));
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
    final guards = await runtime.invoke(
      const SourceSearchInvocation(pluginId: 'org.mgread.android-runtime-fixture', query: 'android-input-guards'),
    );
    final guardResult = jsonDecode(guards.items.single.title) as Map<String, dynamic>;
    binding.reportData!['guards'] = guardResult;
    expect(guardResult['codes'], ['plugin_execution_failed', 'interaction_required', 'timeout', 'new']);
    expect(guardResult['running'], ['start0', 'end0', 'start1', 'end1', 'start2', 'end2']);
    final miss = await runtime.invoke(
      const SourceSearchInvocation(pluginId: 'org.mgread.android-runtime-fixture', query: 'android-missed-focus'),
    );
    binding.reportData!['missedFocus'] = miss.items.single.title;
    expect(miss.items.single.title, 'interaction_required/keep');
    const peer = String.fromEnvironment('MGREAD_TEST_BROWSER_PEER');
    if (peer.isNotEmpty) {
      final ids = ['org.mgread.android-runtime-fixture', peer];
      final owners = await Future.wait(
        ids.map((id) async {
          final response = await runtime.invoke(SourceSearchInvocation(pluginId: id, query: 'android-input-owner'));
          return jsonDecode(response.items.single.title) as Map<String, dynamic>;
        }),
      );
      binding.reportData!['owners'] = owners;
      expect(owners.map((o) => o['owner']), ids);
      expect(owners.first['started'], lessThan(owners.last['ended'] as int));
      expect(owners.last['started'], lessThan(owners.first['ended'] as int));
    }
    final layout = await runtime.invoke(
      const SourceSearchInvocation(pluginId: 'org.mgread.android-runtime-fixture', query: 'android-input-layout'),
    );
    final layoutResult = jsonDecode(layout.items.single.title) as Map<String, dynamic>;
    binding.reportData!['layout'] = layoutResult;
    expect(layoutResult, {
      'moved': 'accepted',
      'text': 'follow',
      'locked': 'interaction_required',
      'switched': 'interaction_required',
      'second': '',
      'tab': 'tab',
    });
    for (var round = 0; round < 5; round++) {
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
      expect(evidence['secondLog'], containsAllInOrder(['click', 'input']));
      expect(tester.view.viewInsets.bottom, 0);
    }
    binding.reportData!['keyboardAppeared'] = keyboard.appeared;
    expect(keyboard.appeared, isFalse);
  });
}

class _KeyboardObserver extends WidgetsBindingObserver {
  _KeyboardObserver(this.tester);

  final WidgetTester tester;
  bool appeared = false;

  @override
  void didChangeMetrics() {
    if (tester.view.viewInsets.bottom > 0) appeared = true;
  }
}
