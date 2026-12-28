/// The default Android test uses only local pages. The optional live fixture
/// tests the source's verification UI without sending an SMS or signing in.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_form_dialog.dart';

const _fixture = r'''/* @mgread-source-v1
{"id":"org.mgread.dialog-test","displayName":"验证窗口测试","version":"1.0.0","pluginApi":1,"sourceUrl":"https://example.org/","contentKinds":["novel"]}
*/
let context;
export function activate(ctx){context=ctx}
export function search(){}
export function getDetail(){}
export function getChapters(){}
export function getContent(){}
export async function discover({dialog}){
  const action = dialog.id;
  const run = {
    done: 'mgreadDialog.complete({answer:42});',
    cancel: 'mgreadDialog.cancel();',
    fail: 'mgreadDialog.fail();',
    timeout: ''
  }[action];
  let message;
  try {
    const html = '<!doctype html><meta charset="utf-8"><p>本机验证窗口</p><script>setTimeout(()=>{'+run+'},400)</script>';
    const response = await context.dialog.openWebView({title:'验证',html,timeoutMs:action==='timeout'?1800:18000});
    message = response === null ? 'cancel' : response.answer===42 ? 'done':'unexpected';
  } catch(e){message=['timeout','unsupported','plugin_execution_failed','interaction_required'].includes(e.code)?e.code:'unknown';}
  return {kind:'document',document:{components:[]},dialogReply:{state:'done',message,retryAfterSeconds:0}};
}
''';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const suffix = String.fromEnvironment('MGREAD_APPLICATION_ID_SUFFIX');
  const nodeProcess = bool.fromEnvironment('MGREAD_TEST_ANDROID_NODE_PROCESS');
  testWidgets('Android disposable verification window can open, return and reopen', (tester) async {
    expect(suffix, 'xmverify');
    await tester.pump();
    await const MethodChannel(
      'mgread_plugin_runtime/android_backend',
    ).invokeMethod<void>('select', {'backend': nodeProcess ? 'nodeProcess' : 'javet'});
    await AndroidNodeRuntimeSettings.instance.initialize();
    final runtime = PluginRuntime();
    addTearDown(runtime.debugDispose);
    final root = await Directory.systemTemp.createTemp('dialog-test-');
    addTearDown(() => root.delete(recursive: true));
    final local = await File('${root.path}/dialog.mgplugin.js').writeAsString(_fixture);
    const id = 'org.mgread.dialog-test';
    final installed = await runtime.invoke(const InstalledPluginsInvocation());
    if (!installed.any((plugin) => plugin.id == id)) await runtime.importLocalPluginForTesting(local.path);
    final status = await runtime.invoke(const RuntimeStatusInvocation());
    final results = <String>[];
    binding.reportData = {'engine': status.runtimeKind, 'actions': results};
    Future<String> act(String source, String action) async {
      final reply = await runtime.invoke(SourceDialogInvocation(pluginId: source, id: action, action: PluginDialogAction.submit));
      return reply.message;
    }

    for (final action in ['done', 'cancel', 'fail', 'timeout', 'done']) {
      final result = await act(id, action);
      results.add(result);
      expect(result, action == 'fail' ? 'plugin_execution_failed' : action, reason: action);
    }
    // See plugins/sources/ximalaya-audio/test/build-android-dialog-fixture.mjs.
    const probe = String.fromEnvironment('MGREAD_DIALOG_PROBE');
    if (probe.isNotEmpty) {
      const source = 'org.mgread.dialog-form-preview';
      if (!installed.any((plugin) => plugin.id == source)) await runtime.importLocalPluginForTesting(probe);
      final home = await runtime.invoke(const SourceDiscoverInvocation(pluginId: source)) as PluginDiscoveryDocumentResult;
      final form = home.document.components.whereType<PluginDiscoveryFormDialogComponent>().single;
      final returned = Completer<PluginDialogReply>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceDialogInvokeProvider.overrideWithValue((request, cancellation) {
              final result = runtime.invoke(request, cancellation: cancellation);
              if (request.action == PluginDialogAction.request) returned.complete(result);
              return result;
            }),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: DiscoveryFormDialog(pluginId: source, component: form),
            ),
          ),
        ),
      );
      await tester.tap(find.text(form.label));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(ValueKey(form.fields.first.id)), '000000');
      await tester.tap(find.text(form.requestLabel!));
      await tester.pump();
      final result = await returned.future.timeout(const Duration(seconds: 45));
      expect(result.state, PluginDialogState.stay);
      await tester.pumpAndSettle();
      expect(find.text(result.message), findsOneWidget);
      final retry = tester.widget<TextButton>(find.widgetWithText(TextButton, form.requestLabel!));
      expect(retry.enabled, isTrue);
      expect(find.text('000000'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      binding.reportData!['previewReady'] = true;
      binding.reportData!['formRestored'] = true;
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
