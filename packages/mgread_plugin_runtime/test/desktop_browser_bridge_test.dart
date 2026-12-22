import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'test_paths.dart';

void main() {
  _RealHttpTestBinding();

  test(
    'desktop Facade crosses the reverse WebView host boundary end to end',
    () async {
      const channel = MethodChannel('mgread_plugin_runtime/browser_session');
      var loadedUrl = 'https://example.invalid/';
      var createCalls = 0;
      var disposeCalls = 0;
      final started = Completer<void>();
      final release = Completer<void>();
      final focusStarted = Completer<void>();
      final releaseFocus = Completer<void>();
      final navigations = <String>[];
      final inputs = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final arguments =
                (call.arguments as Map<Object?, Object?>?) ??
                const <Object?, Object?>{};
            switch (call.method) {
              case 'create':
                createCalls += 1;
                return 'native-fixture';
              case 'load':
                loadedUrl = arguments['url']! as String;
                navigations.add(Uri.parse(loadedUrl).path);
                if (loadedUrl.endsWith('leased-first')) {
                  started.complete();
                  await release.future;
                }
                return null;
              case 'isVisible':
                return false;
              case 'updateStatus':
                return null;
              case 'callDevToolsProtocolMethod':
                expect(arguments['method'], 'Page.getLayoutMetrics');
                return jsonEncode({
                  'cssVisualViewport': {
                    'clientWidth': 800,
                    'clientHeight': 600,
                  },
                });
              case 'checkHiddenTarget':
                expect(
                  arguments.keys,
                  everyElement(
                    isIn(['sessionId', 'targetId', 'action', 'x', 'y']),
                  ),
                );
                expect(arguments['targetId'], isA<int>());
                if (arguments['action'] == 'text' &&
                    !focusStarted.isCompleted) {
                  focusStarted.complete();
                  await releaseFocus.future;
                }
                return 'true';
              case 'dispatchHiddenInput':
                expect(arguments['inputToken'], startsWith('native-fixture:'));
                expect(
                  arguments['deadlineUnixMs'],
                  greaterThan(DateTime.now().millisecondsSinceEpoch),
                );
                expect(arguments['sessionId'], 'native-fixture');
                inputs.add(arguments['method']! as String);
                return null;
              case 'executeScript':
                final script = arguments['script']! as String;
                if (script == 'document.readyState') {
                  return jsonEncode('complete');
                }
                if (script == 'location.href') return jsonEncode(loadedUrl);
                if (script.contains('readyState:document.readyState')) {
                  return jsonEncode(
                    jsonEncode({
                      'readyState': 'complete',
                      'nonce': null,
                      'href': loadedUrl,
                    }),
                  );
                }
                if (script.contains('__mgreadPageResults?.')) {
                  return jsonEncode(
                    jsonEncode(<String, Object?>{
                      'ok': true,
                      'response': <String, Object?>{
                        'status': 200,
                        'finalUrl': loadedUrl,
                        'headers': <String, String>{
                          'content-type': 'text/html',
                        },
                        'body': 'fixture-browser-body',
                      },
                    }),
                  );
                }
                return jsonEncode('started');
              case 'show':
              case 'hide':
              case 'stop':
                return null;
              case 'dispose':
                disposeCalls++;
                return null;
              default:
                throw PlatformException(code: 'unsupported');
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final repositoryRoot = nodeRuntimeRepositoryRoot;
      final dataRoot = await Directory.systemTemp.createTemp(
        'mgread-desktop-browser-bridge-',
      );
      addTearDown(() => dataRoot.delete(recursive: true));
      final developmentRoot = await Directory.systemTemp.createTemp(
        'mgread-browser-bridge-source-',
      );
      addTearDown(() => developmentRoot.delete(recursive: true));
      final fixture = Directory.fromUri(
        repositoryRoot.uri.resolve('test/fixtures/standard-plugin/'),
      );
      final project = Directory.fromUri(
        developmentRoot.uri.resolve('standard-plugin/'),
      );
      await project.create();
      await File.fromUri(
        fixture.uri.resolve('package.json'),
      ).copy(File.fromUri(project.uri.resolve('package.json')).path);
      final dist = Directory.fromUri(project.uri.resolve('dist/'));
      await dist.create();
      final entry = await File.fromUri(
        fixture.uri.resolve('dist/index.mjs'),
      ).copy(File.fromUri(dist.uri.resolve('index.mjs')).path);
      await entry.setLastModified(
        DateTime.now().add(const Duration(seconds: 1)),
      );
      final runtime = PluginRuntime.desktopForTesting(
        runtimeRepositoryRoot: repositoryRoot,
        runtimeDataRoot: dataRoot,
        developmentPluginRoot: developmentRoot,
      );
      addTearDown(runtime.debugDispose);

      final result = await runtime.invoke(
        const SourceSearchInvocation(
          pluginId: 'org.mgread.runtime.fixture',
          query: 'browser-session',
        ),
      );

      expect(result.items.single.title, '标准插件：browser-200');
      Future<String> read(
        String query, [
        PluginInvocationCancellation? token,
      ]) async {
        final response = await runtime.invoke(
          SourceSearchInvocation(
            pluginId: 'org.mgread.runtime.fixture',
            query: query,
          ),
          cancellation: token,
        );
        return response.items.single.title;
      }

      final first = read('leased-first');
      await started.future.timeout(const Duration(seconds: 4));
      final download = read(
        'leased-download',
        PluginInvocationCancellation(
          priority: PluginInvocationPriority.download,
        ),
      );
      final token = PluginInvocationCancellation(
        priority: PluginInvocationPriority.prefetch,
      );
      final selected = read('leased-selected', token);
      // An ordinary call acts as a barrier while the first navigation is held.
      await read('barrier');
      token.promote(PluginInvocationPriority.foreground);
      await read('promotion-sent');
      release.complete();
      expect(await Future.wait([first, download, selected]), [
        '标准插件：leased-first',
        '标准插件：leased-download',
        '标准插件：leased-selected',
      ]);
      expect(navigations.skip(1), [
        '/leased-first',
        '/leased-selected',
        '/leased-download',
      ]);
      expect(createCalls, 1);
      // Exercise the real scheduling and cancellation wire while only the
      // platform callback is held. The next owner must not depend on it.
      final cancelled = throwsA(
        isA<PluginRuntimeException>().having(
          (error) => error.code,
          'code',
          'cancelled',
        ),
      );
      final active = PluginInvocationCancellation(
        priority: PluginInvocationPriority.download,
      );
      final stale = PluginInvocationCancellation(
        priority: PluginInvocationPriority.prefetch,
      );
      final held = expectLater(read('headless-input', active), cancelled);
      await focusStarted.future.timeout(const Duration(seconds: 4));
      final abandoned = expectLater(read('leased-retired', stale), cancelled);
      final next = read(
        'leased-following',
        PluginInvocationCancellation(
          priority: PluginInvocationPriority.prefetch,
        ),
      );
      await read('queued-barrier');
      stale.cancel();
      await abandoned;
      await read('cancel-barrier');
      active.cancel();
      await held;
      try {
        expect(
          await next.timeout(const Duration(seconds: 4)),
          '标准插件：leased-following',
        );
      } finally {
        releaseFocus.complete();
      }
      expect(navigations, isNot(contains('/leased-retired')));
      expect(navigations.last, '/leased-following');
      expect(await read('headless-input'), '标准插件：headless-input');
      expect(inputs, [
        'Input.dispatchMouseEvent',
        'Input.dispatchMouseEvent',
        'Input.insertText',
        'Input.dispatchKeyEvent',
      ]);
      expect(createCalls, 1);
      await runtime.debugDispose();
      await Future<void>.delayed(Duration.zero);
      expect(
        disposeCalls,
        1,
        reason: 'An idle connection still owns its resident page.',
      );
    },
    skip: !Platform.isWindows,
  );
}

final class _RealHttpTestBinding extends LiveTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}
