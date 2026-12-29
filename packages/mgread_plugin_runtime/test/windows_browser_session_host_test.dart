/// Windows browser-host session, response budgets and lifecycle tests using a scoped fake platform.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:mgread_plugin_runtime/src/windows_browser_session_host.dart';

import 'test_paths.dart';

void main() {
  test(
    'mobile login keeps one phone profile and rejects hidden takeover',
    () async {
      final root = await Directory.systemTemp.createTemp('mobile-browser-');
      addTearDown(() => root.delete(recursive: true));
      final platform = _FakeBrowserPlatform();
      final host = WindowsBrowserSessionHost(root, platform: platform);
      addTearDown(host.dispose);
      var serial = 0;
      Future<void> open(bool visible) async {
        await host.request(
          jobId: 'mobile:${++serial}',
          deadlineUnixMs: DateTime.now().millisecondsSinceEpoch + 5000,
          raw: _page('page.open', {
            'visible': visible,
            'pluginId': 'org.mgread.hgeme',
          }),
        );
      }

      await open(false);
      final agent =
          jsonDecode(platform.cdpCalls.first.split('Override:').last) as Map;
      expect(agent['userAgent'], contains('Mobile Safari'));
      expect(agent['userAgentMetadata']['mobile'], isTrue);
      final viewport =
          jsonDecode(platform.cdpCalls.last.split('Override:').last) as Map;
      expect(viewport['mobile'], isTrue);
      expect(viewport['width'], 390);
      await open(true);
      final shown = platform.visibleSession;
      expect(shown, isNotNull);
      await expectLater(
        open(false),
        throwsA(
          isA<WindowsBrowserSessionException>().having(
            (e) => e.code,
            'code',
            'interaction_required',
          ),
        ),
      );
      expect(platform.visibleSession, shown);
      await platform.hide(shown!);
      await open(false);
      expect(platform.cdpCalls, hasLength(2));
    },
  );

  test(
    'Windows browser accepts a 10 MiB response budget and rejects one byte more',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mgread-browser-budget-',
      );
      addTearDown(() => root.delete(recursive: true));
      const limit = 10 * 1024 * 1024;
      final platform = _FakeBrowserPlatform()..responseBody = 'x' * limit;
      final host = WindowsBrowserSessionHost(root, platform: platform);
      addTearDown(host.dispose);
      final raw = _request(presentation: 'hidden', transport: 'webview')
        ..['maxResponseBytes'] = limit;
      final result = await host.request(
        jobId: 'large',
        deadlineUnixMs: DateTime.now()
            .add(const Duration(seconds: 10))
            .millisecondsSinceEpoch,
        raw: raw,
      );
      expect(result['body'], hasLength(limit));
      raw['maxResponseBytes'] = limit + 1;
      await expectLater(
        host.request(
          jobId: 'oversized',
          deadlineUnixMs: DateTime.now()
              .add(const Duration(seconds: 10))
              .millisecondsSinceEpoch,
          raw: raw,
        ),
        throwsA(isA<WindowsBrowserSessionException>()),
      );
    },
  );
  test(
    'one source reuses one WebView for hidden and visible browser fetch',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mgread-windows-browser-',
      );
      addTearDown(() => root.delete(recursive: true));
      final platform = _FakeBrowserPlatform();
      final host = WindowsBrowserSessionHost(root, platform: platform);
      addTearDown(host.dispose);

      final hidden = await host.request(
        jobId: 's:hidden',
        deadlineUnixMs: DateTime.now()
            .add(const Duration(seconds: 5))
            .millisecondsSinceEpoch,
        raw: _request(presentation: 'hidden', transport: 'webview'),
      );
      final visible = await host.request(
        jobId: 's:visible',
        deadlineUnixMs: DateTime.now()
            .add(const Duration(seconds: 5))
            .millisecondsSinceEpoch,
        raw: _request(presentation: 'visible', transport: 'webview'),
      );

      expect(hidden['body'], 'fixture-browser-body');
      expect(visible['body'], 'fixture-browser-body');
      expect(platform.createCalls, 1);
      expect(platform.showCalls, 1);
      expect(platform.loadedUrls, hasLength(2));
    },
  );

  test(
    'recreates a manually closed visible WebView on the next request',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mgread-windows-recreate-',
      );
      addTearDown(() => root.delete(recursive: true));
      final platform = _FakeBrowserPlatform(failNextShow: true);
      final host = WindowsBrowserSessionHost(root, platform: platform);
      addTearDown(host.dispose);

      final result = await host.request(
        jobId: 's:recreate',
        deadlineUnixMs: DateTime.now()
            .add(const Duration(seconds: 5))
            .millisecondsSinceEpoch,
        raw: _request(presentation: 'visible', transport: 'webview'),
      );

      expect(result['body'], 'fixture-browser-body');
      expect(platform.createCalls, 2);
      expect(platform.showCalls, 2);
    },
  );

  test(
    'HTTP mode keeps Cookie and UA inside the Windows host and writes Set-Cookie back',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mgread-windows-http-',
      );
      addTearDown(() => root.delete(recursive: true));
      final platform = _FakeBrowserPlatform();
      final responseHeaders = _FakeHeaders()
        ..set(HttpHeaders.contentTypeHeader, 'text/html; charset=utf-8')
        ..add(
          HttpHeaders.setCookieHeader,
          'session=updated; Path=/; Secure; HttpOnly',
        );
      final response = _FakeResponse(
        200,
        responseHeaders,
        utf8.encode('fixture-http-body'),
      );
      final request = _FakeRequest(response);
      final client = _FakeHttpClient(request);
      final host = WindowsBrowserSessionHost(
        root,
        platform: platform,
        httpClientFactory: () => client,
      );
      addTearDown(host.dispose);

      final result = await host.request(
        jobId: 's:http',
        deadlineUnixMs: DateTime.now()
            .add(const Duration(seconds: 5))
            .millisecondsSinceEpoch,
        raw: _request(presentation: 'hidden', transport: 'http'),
      );

      expect(result['body'], 'fixture-http-body');
      expect(result['sessionUserAgent'], 'fixture-agent');
      expect(
        request.headers.value(HttpHeaders.cookieHeader),
        'cf_clearance=fixture',
      );
      expect(
        request.headers.value(HttpHeaders.userAgentHeader),
        'fixture-agent',
      );
      expect(platform.writtenCookies.single['name'], 'session');
      expect(platform.showCalls, 0);
      expect(platform.loadedUrls, isEmpty);
    },
  );

  test(
    'WebView fetch returns an error response for the source to inspect',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mgread-windows-fetch-cf-',
      );
      addTearDown(() => root.delete(recursive: true));
      final platform = _FakeBrowserPlatform(fetchErrorOnce: true);
      final host = WindowsBrowserSessionHost(root, platform: platform);
      addTearDown(host.dispose);

      final result = await host.request(
        jobId: 's:fetch-cf',
        deadlineUnixMs: DateTime.now()
            .add(const Duration(seconds: 5))
            .millisecondsSinceEpoch,
        raw: _request(presentation: 'visible', transport: 'webview'),
      );

      expect(result['body'], '403 Forbidden');
      expect(result['status'], 403);
      expect(platform.createCalls, 1);
      expect(platform.showCalls, 1);
      expect(platform.loadedUrls, hasLength(1));
    },
  );

  test('HTML mode returns the current page document', () async {
    final root = await Directory.systemTemp.createTemp('mgread-windows-html-');
    addTearDown(() => root.delete(recursive: true));
    final platform = _FakeBrowserPlatform();
    final host = WindowsBrowserSessionHost(root, platform: platform);
    addTearDown(host.dispose);

    final result = await host.request(
      jobId: 's:html',
      deadlineUnixMs: DateTime.now()
          .add(const Duration(seconds: 5))
          .millisecondsSinceEpoch,
      raw: _request(presentation: 'visible', transport: 'html'),
    );

    expect(result['body'], '<html><body>fixture</body></html>');
    expect(result['status'], 200);
  });

  test('WebView interactions stay scoped to the source session', () async {
    final root = await Directory.systemTemp.createTemp(
      'mgread-windows-actions-',
    );
    addTearDown(() => root.delete(recursive: true));
    final platform = _FakeBrowserPlatform();
    final host = WindowsBrowserSessionHost(root, platform: platform);
    addTearDown(host.dispose);

    final coordinates = await host.request(
      jobId: 's:coordinates',
      deadlineUnixMs: DateTime.now()
          .add(const Duration(seconds: 5))
          .millisecondsSinceEpoch,
      raw: _interactionRequest('coordinates'),
    );
    final input = await host.request(
      jobId: 's:input',
      deadlineUnixMs: DateTime.now()
          .add(const Duration(seconds: 5))
          .millisecondsSinceEpoch,
      raw: _interactionRequest('native-input', text: 'fixture-input'),
    );
    final click = await host.request(
      jobId: 's:click',
      deadlineUnixMs: DateTime.now()
          .add(const Duration(seconds: 5))
          .millisecondsSinceEpoch,
      raw: _interactionRequest('control-click'),
    );

    expect(coordinates, containsPair('action', 'coordinates'));
    expect(coordinates['x'], 12);
    expect(input, containsPair('action', 'native-input'));
    expect(click, containsPair('action', 'control-click'));
    expect(platform.createCalls, 1);
    expect(platform.loadedUrls, hasLength(3));
    expect(platform.dispatchMouseInputCalls, 2);
    expect(platform.insertedTexts, <String>['fixture-input']);
  });

  test(
    'resident WebViews stay capped during concurrent source creation',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mgread-windows-resident-cap-',
      );
      addTearDown(() => root.delete(recursive: true));
      final platform = _FakeBrowserPlatform(
        createDelay: const Duration(milliseconds: 10),
      );
      final host = WindowsBrowserSessionHost(root, platform: platform);
      addTearDown(host.dispose);

      await Future.wait(<Future<Map<String, Object?>>>[
        for (var index = 0; index < 9; index += 1)
          host.request(
            jobId: 's:cap-$index',
            deadlineUnixMs: DateTime.now()
                .add(const Duration(seconds: 10))
                .millisecondsSinceEpoch,
            raw: <String, Object?>{
              ..._request(presentation: 'hidden', transport: 'webview'),
              'pluginId': 'org.mgread.fixture$index',
            },
          ),
      ]);

      expect(platform.createCalls, 9);
      expect(platform.disposeCalls, 1);
    },
  );

  test(
    'single-page API reuses its page and supports control and native input',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mgread-windows-page-',
      );
      addTearDown(() => root.delete(recursive: true));
      final platform = _FakeBrowserPlatform();
      final host = WindowsBrowserSessionHost(root, platform: platform);
      addTearDown(host.dispose);
      final deadline = DateTime.now()
          .add(const Duration(seconds: 5))
          .millisecondsSinceEpoch;

      await host.request(
        jobId: 'p:open',
        deadlineUnixMs: deadline,
        raw: _page('page.open', <String, Object?>{'visible': true}),
      );
      await host.request(
        jobId: 'p:navigate',
        deadlineUnixMs: deadline,
        raw: _page('page.navigate', <String, Object?>{
          'url': 'https://example.com/page',
        }),
      );
      final value = await host.request(
        jobId: 'p:eval',
        deadlineUnixMs: deadline,
        raw: _page('page.evaluate', <String, Object?>{
          'code': 'await Promise.resolve(); return {ok:true};',
        }),
      );
      final cdp = await host.request(
        jobId: 'p:cdp',
        deadlineUnixMs: deadline,
        raw: _page('page.cdp', <String, Object?>{
          'method': 'Input.dispatchKeyEvent',
          'params': <String, Object?>{'type': 'keyDown', 'key': 'Enter'},
        }),
      );
      final html = await host.request(
        jobId: 'p:html',
        deadlineUnixMs: deadline,
        raw: _page('page.html'),
      );
      await host.request(
        jobId: 'p:click',
        deadlineUnixMs: deadline,
        raw: _page('page.click', <String, Object?>{'x': 12, 'y': 18}),
      );
      await host.request(
        jobId: 'p:input',
        deadlineUnixMs: deadline,
        raw: _page('page.input', <String, Object?>{'text': 'native'}),
      );
      await host.request(
        jobId: 'p:key',
        deadlineUnixMs: deadline,
        raw: _page('page.key', <String, Object?>{
          'key': 'Enter',
          'modifiers': <String>['control'],
        }),
      );
      await host.request(
        jobId: 'p:hide',
        deadlineUnixMs: deadline,
        raw: _page('page.hide'),
      );
      await host.request(
        jobId: 'p:show',
        deadlineUnixMs: deadline,
        raw: _page('page.show'),
      );
      await host.request(
        jobId: 'p:close',
        deadlineUnixMs: deadline,
        raw: _page('page.close'),
      );

      expect(value['value'], <String, Object?>{'ok': true});
      expect(cdp['value'], <String, Object?>{'protocol': 'accepted'});
      expect(html['html'], '<html><body>live</body></html>');
      expect(platform.createCalls, 1);
      expect(platform.dispatchMouseInputCalls, 1);
      expect(platform.insertedTexts, <String>['native']);
      expect(platform.dispatchedKeys, <String>['Enter']);
      expect(platform.cdpCalls, <String>[
        'Input.dispatchKeyEvent:{"type":"keyDown","key":"Enter"}',
      ]);
      expect(platform.hideCalls, 1);
      expect(platform.disposeCalls, 1);
    },
  );

  test('timed out page scripts revoke late result writes', () async {
    final root = await Directory.systemTemp.createTemp(
      'mgread-windows-page-timeout-',
    );
    addTearDown(() => root.delete(recursive: true));
    final platform = _FakeBrowserPlatform(holdPageResult: true);
    final host = WindowsBrowserSessionHost(root, platform: platform);
    addTearDown(host.dispose);
    await host.request(
      jobId: 'p:open-timeout',
      deadlineUnixMs: DateTime.now()
          .add(const Duration(seconds: 5))
          .millisecondsSinceEpoch,
      raw: _page('page.open', <String, Object?>{'visible': false}),
    );

    await expectLater(
      host.request(
        jobId: 'p:evaluate-timeout',
        deadlineUnixMs: DateTime.now()
            .add(const Duration(milliseconds: 50))
            .millisecondsSinceEpoch,
        raw: _page('page.evaluate', <String, Object?>{
          'code': 'await new Promise(() => {});',
        }),
      ),
      throwsA(
        isA<WindowsBrowserSessionException>().having(
          (error) => error.code,
          'code',
          'timeout',
        ),
      ),
    );
    expect(platform.pageJobGuarded, isTrue);
    expect(platform.pageJobActive, isFalse);

    platform.completeHeldPageScript();
    expect(platform.pageResults, isEmpty);
  });

  test(
    'debug mode pins one source WebView visible and hides without destroying it',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mgread-windows-debug-',
      );
      addTearDown(() => root.delete(recursive: true));
      final platform = _FakeBrowserPlatform();
      final host = WindowsBrowserSessionHost(root, platform: platform);
      addTearDown(host.dispose);
      final deadline = DateTime.now()
          .add(const Duration(seconds: 5))
          .millisecondsSinceEpoch;

      final result = await host.request(
        jobId: 'p:debug',
        deadlineUnixMs: deadline,
        raw: _page('debug', <String, Object?>{'action': 'enter'}),
      );
      await host.request(
        jobId: 'p:open-hidden',
        deadlineUnixMs: deadline,
        raw: _page('page.open', <String, Object?>{'visible': false}),
      );
      await host.request(
        jobId: 'p:hide',
        deadlineUnixMs: deadline,
        raw: _page('page.hide'),
      );

      expect(result, <String, Object?>{
        'accepted': true,
        'action': 'enter',
        'version': 1,
      });
      expect(platform.createCalls, 1);
      expect(platform.showCalls, 2);
      expect(platform.hideCalls, 0);
    },
  );
  group('Windows page lifecycle', () {
    late Directory root;
    late _FakeBrowserPlatform platform;
    late WindowsBrowserSessionHost host;
    var id = 0;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('mgread-windows-lifecycle-');
      platform = _FakeBrowserPlatform();
      host = WindowsBrowserSessionHost(root, platform: platform);
    });
    tearDown(() async {
      await host.dispose();
      await root.delete(recursive: true);
    });
    Future<Map<String, Object?>> send(
      Map<String, Object?> request, {
      String? jobId,
    }) => host.request(
      jobId: jobId ?? 'test:${++id}',
      deadlineUnixMs: DateTime.now()
          .add(const Duration(seconds: 10))
          .millisecondsSinceEpoch,
      raw: request,
    );
    Future<Map<String, Object?>> page(
      String name, [
      Map<String, Object?> args = const {},
    ]) => send(_page('page.$name', args));
    Matcher fails(String code) => throwsA(
      isA<WindowsBrowserSessionException>().having((e) => e.code, 'code', code),
    );

    const hidden = {
      'input': 'headless',
      'reservation': '65366aab-5e63-4116-b478-9b4be61a266f',
    };
    const openHidden = {...hidden, 'visible': false};
    const clickHidden = {...hidden, 'x': 45.5, 'y': 12};
    const typeHidden = {...hidden, 'text': '中文 👋 "test"'};

    test(
      'hidden input uses browser coordinates and atomic press/release pairs',
      () async {
        expect(await page('open', openHidden), {'input': 'headless'});
        await page('click', clickHidden);
        await page('input', typeHidden);
        await page('key', {
          ...hidden,
          'key': 'Enter',
          'modifiers': ['control', 'shift'],
        });
        await page('key', {
          ...hidden,
          'key': 'ArrowUp',
          'modifiers': <String>[],
        });
        expect(platform.cdpCalls, ['Page.getLayoutMetrics:{}']);
        final calls = platform.hiddenInputs;
        expect(calls.map((e) => e.method), [
          'Input.dispatchMouseEvent',
          'Input.insertText',
          'Input.dispatchKeyEvent',
          'Input.dispatchKeyEvent',
        ]);
        expect(calls.first.press, {
          'type': 'mousePressed',
          'x': 45.5,
          'y': 12,
          'button': 'left',
          'buttons': 1,
          'clickCount': 1,
        });
        expect(calls.first.release, {
          ...calls.first.press,
          'type': 'mouseReleased',
          'buttons': 0,
        });
        expect(calls[1].press, {'text': typeHidden['text']});
        expect(calls[1].release, isNull);
        expect(calls[2].press, {
          'type': 'keyDown',
          'key': 'Enter',
          'code': 'Enter',
          'windowsVirtualKeyCode': 13,
          'modifiers': 10,
          'text': '\r',
        });
        expect(calls[2].release?['type'], 'keyUp');
        expect(calls[2].release?.containsKey('text'), false);
        expect(calls.last.press['type'], 'rawKeyDown');
        expect(calls.last.press['windowsVirtualKeyCode'], 38);
        expect(platform.showCalls + platform.hideCalls, 0);
        expect(platform.dispatchMouseInputCalls, 0);
        expect(platform.scriptCalls, 0);
        expect(platform.targets, ['1:capture', '1:text', '1:key', '1:key']);
        expect(platform.inputDeadlines.toSet(), hasLength(1));
      },
    );

    test(
      'headless permission must be requested explicitly and expires on release',
      () async {
        await expectLater(
          page('open', {'input': 'headless', 'visible': false}),
          fails('plugin_execution_failed'),
        );
        await expectLater(
          page('open', {...openHidden, 'visible': true}),
          fails('plugin_execution_failed'),
        );
        expect(platform.createCalls, 0);
        await page('open', {
          'visible': false,
          'reservation': hidden['reservation'],
        });
        await expectLater(page('input', typeHidden), fails('cancelled'));
        await page('open', openHidden);
        await expectLater(
          page('input', {
            ...typeHidden,
            'reservation': 'c53ed463-f842-4e45-94c7-d231510d1670',
          }),
          fails('cancelled'),
        );
        await expectLater(
          page('input', {'text': 'legacy'}),
          fails('interaction_required'),
        );
        await expectLater(
          page('click', {...clickHidden, 'x': 800}),
          fails('plugin_execution_failed'),
        );
        await expectLater(
          page('click', {...clickHidden, 'y': 600}),
          fails('plugin_execution_failed'),
        );
        await page('release', {'reservation': hidden['reservation']});
        await expectLater(page('input', typeHidden), fails('cancelled'));
        expect(platform.hiddenInputs, isEmpty);
      },
    );

    test(
      'presenting a page interrupts pending input and hiding cannot revive it',
      () async {
        await page('open', openHidden);
        final gate = platform.holdCdp = Completer<void>();
        final pending = expectLater(
          page('click', clickHidden),
          fails('interaction_required'),
        );
        await platform.firstCdp.future;
        await send(_page('debug', {'action': 'enter'}));
        await pending;
        await expectLater(
          page('open', openHidden),
          fails('interaction_required'),
        );
        await send(_page('debug', {'action': 'exit'}));
        gate.complete();
        await expectLater(page('input', typeHidden), fails('cancelled'));
        expect(platform.hiddenInputs, isEmpty);
        await page('open', {'visible': true});
        await expectLater(
          page('open', openHidden),
          fails('interaction_required'),
        );
        expect(platform.visibleSession, isNotNull);
      },
    );

    test(
      'failed clicks and changed focus cannot write to the prior editor',
      () async {
        await page('open', openHidden);
        await page('click', clickHidden);
        await expectLater(
          page('click', {...clickHidden, 'x': 800}),
          fails('plugin_execution_failed'),
        );
        await expectLater(
          page('input', typeHidden),
          fails('interaction_required'),
        );
        await page('click', clickHidden);
        platform.focusMatches = false;
        await expectLater(
          page('input', typeHidden),
          fails('interaction_required'),
        );
        expect(platform.hiddenInputs.map((e) => e.method), [
          'Input.dispatchMouseEvent',
          'Input.dispatchMouseEvent',
        ]);
        platform.focusMatches = true;
        await page('key', {...hidden, 'key': 'Tab', 'modifiers': <String>[]});
        expect(platform.targets.last, '3:clear');
        await page('input', typeHidden);
        expect(platform.hiddenInputs.last.method, 'Input.insertText');
      },
    );

    test(
      'release cancels a pending focus check and permits the next owner',
      () async {
        await page('open', openHidden);
        await page('click', clickHidden);
        final gate = platform.holdFocus = Completer<void>();
        final pending = expectLater(
          page('input', typeHidden),
          fails('cancelled'),
        );
        await platform.firstFocus.future;
        await page('release', {'reservation': hidden['reservation']});
        await pending;
        const next = '40b808ef-27ef-4cfe-a20f-f745b9af61f0';
        await page('open', {...openHidden, 'reservation': next});
        await page('click', {...clickHidden, 'reservation': next});
        gate.complete();
        await page('input', {
          ...typeHidden,
          'reservation': next,
          'text': 'new',
        });
        expect(platform.hiddenInputs.map((e) => e.method), [
          'Input.dispatchMouseEvent',
          'Input.dispatchMouseEvent',
          'Input.insertText',
        ]);
        expect(platform.hiddenInputs.last.press, {'text': 'new'});
      },
    );

    test(
      'a stalled focus callback cannot outlive its page reservation',
      () async {
        await page('open', {...openHidden, 'timeoutMs': 600});
        await page('click', clickHidden);
        final gate = platform.holdFocus = Completer<void>();
        await expectLater(
          page('input', typeHidden).timeout(const Duration(seconds: 2)),
          fails('timeout'),
        );
        expect(platform.firstFocus.isCompleted, isTrue);
        const next = '40b808ef-27ef-4cfe-a20f-f745b9af61f0';
        await page('open', {...openHidden, 'reservation': next});
        gate.complete();
        await page('input', {
          ...typeHidden,
          'reservation': next,
          'text': 'fresh',
        });
        expect(platform.hiddenInputs, hasLength(2));
        expect(platform.hiddenInputs.last.press, {'text': 'fresh'});
      },
    );

    test('cancelling a queued edit revokes just its native action', () async {
      await page('open', openHidden);
      final gate = platform.holdInput = Completer<void>();
      final pending = expectLater(
        send(_page('page.input', typeHidden), jobId: 'queued'),
        fails('cancelled'),
      );
      await platform.firstInput.future;
      await host.cancel('queued');
      await pending;
      expect(platform.revokedInputs, [platform.inputTokens.single]);
      gate.complete();
      await page('input', {...typeHidden, 'text': 'next'});
      expect(platform.inputTokens.toSet(), hasLength(2));
      expect(platform.hiddenInputs.single.press, {'text': 'next'});
      expect(platform.stopCalls, 0);
    });

    test(
      'handoff while creating cannot revive a released reservation',
      () async {
        final gate = platform.holdCreate = Completer<void>();
        final pending = expectLater(
          page('open', openHidden),
          fails('cancelled'),
        );
        await platform.firstCreate.future;
        await page('release', {'reservation': hidden['reservation']});
        gate.complete();
        await pending.timeout(const Duration(seconds: 1));
        await expectLater(page('input', typeHidden), fails('unsupported'));
        expect(platform.hiddenInputs, isEmpty);
      },
    );

    test('handoff stops only the matching hidden navigation', () async {
      await page('open', openHidden);
      final gate = platform.holdLoad = Completer<void>();
      final pending = expectLater(
        page('navigate', {...hidden, 'url': 'https://example.invalid/first'}),
        fails('cancelled'),
      );
      await platform.firstLoad.future;
      await page('release', {
        'reservation': hidden['reservation'],
        'pluginId': 'org.mgread.other',
      });
      await page('release', {'reservation': 'stale'});
      expect(platform.stopCalls, 0);
      await page('release', {'reservation': hidden['reservation']});
      await pending.timeout(const Duration(seconds: 1));
      expect(platform.stopCalls, 1);
      const next = '40b808ef-27ef-4cfe-a20f-f745b9af61f0';
      await page('open', {...openHidden, 'reservation': next});
      gate.complete();
      await page('getUrl', {...hidden, 'reservation': next});
      expect(platform.polls, 0);
      expect(platform.stopCalls, 1);
    });

    test(
      'handoff revokes pending script results without stopping navigation',
      () async {
        await page('open', openHidden);
        platform.holdPageResult = true;
        final pending = expectLater(
          page('evaluate', {...hidden, 'code': 'return 1;'}),
          fails('cancelled'),
        );
        await platform.firstPageScript.future;
        await page('release', {'reservation': hidden['reservation']});
        await pending.timeout(const Duration(seconds: 1));
        platform.completeHeldPageScript();
        expect(platform.pageJobActive, isFalse);
        expect(platform.pageResults, isEmpty);
        expect(platform.stopCalls, 0);
      },
    );

    for (final control in ['page.hide', 'page.open', 'debug']) {
      test(
        'control handoff via $control prevents a late hidden navigation',
        () async {
          await page('open', openHidden);
          final gate = platform.holdLoad = Completer<void>();
          final pending = expectLater(
            page('navigate', {
              ...hidden,
              'url': 'https://example.invalid/late',
            }),
            fails('cancelled'),
          );
          await platform.firstLoad.future;
          await send(
            _page(control, {
              if (control == 'debug') 'action': 'exit',
              if (control == 'page.open') 'visible': false,
            }),
          );
          gate.complete();
          await pending;
          await page('getUrl');
          expect(platform.stopCalls, 1);
          expect(platform.polls, 0);
          await expectLater(page('input', typeHidden), fails('cancelled'));
        },
      );
    }

    test('late viewport reply cannot click in the next reservation', () async {
      await page('open', openHidden);
      final gate = platform.holdCdp = Completer<void>();
      final pending = expectLater(
        send(_page('page.click', clickHidden), jobId: 'old'),
        fails('cancelled'),
      );
      await platform.firstCdp.future;
      await host.cancel('old');
      await pending;
      const next = '40b808ef-27ef-4cfe-a20f-f745b9af61f0';
      await page('open', {...openHidden, 'reservation': next});
      await page('release', {'reservation': hidden['reservation']});
      gate.complete();
      await page('input', {...typeHidden, 'reservation': next});
      expect(platform.hiddenInputs.single.method, 'Input.insertText');
    });

    test(
      'only open creates pages and reusing hidden actually hides the previous window',
      () async {
        await expectLater(page('getUrl'), fails('unsupported'));
        expect(platform.createCalls, 0);
        await page('open', {'visible': true});
        await page('open', {'visible': false});
        expect(platform.hideCalls, 1);
        await expectLater(
          page('input', {'text': 'blocked'}),
          fails('interaction_required'),
        );
        await page('close');
        await page('close');
        await expectLater(page('getUrl'), fails('unsupported'));
        expect(platform.createCalls, 1);
        expect(platform.disposeCalls, 1);
        await page('open', {'visible': false});
        expect(platform.createCalls, 2);
      },
    );
    test(
      'close while creating discards stale owner before reopening',
      () async {
        final gate = platform.holdCreate = Completer<void>();
        final first = expectLater(
          page('open', {'visible': true}),
          fails('cancelled'),
        );
        await platform.firstCreate.future;
        await page('close');
        await first;
        final second = page('open', {'visible': false});
        // No global creation mutex. A different source can open immediately.
        await page('open', {'visible': false, 'pluginId': 'org.mgread.other'});
        gate.complete();
        await second;
        expect(platform.createCalls, 3);
        expect(platform.showCalls, 0);
        expect(platform.disposed, hasLength(1));
        expect(platform.disposed.single, contains('org.mgread.fixture'));
        await page('getUrl');
      },
    );
    test(
      'close cancels an outstanding platform callback and ignores late results',
      () async {
        await page('open', {'visible': false});
        final pending = platform.holdCdp = Completer<void>();
        final old = expectLater(
          page('cdp', {'method': 'Page.enable', 'params': {}}),
          fails('cancelled'),
        );
        await platform.firstCdp.future;
        await page('close');
        await old;
        await page('open', {'visible': false});
        pending.complete();
        await page('getUrl');
        expect(platform.createCalls, 2);
      },
    );
    test(
      'cancelling navigation releases only its own slot even when load is stalled',
      () async {
        await page('open', {'visible': false});
        final gate = platform.holdLoad = Completer<void>();
        final first = expectLater(
          send(
            _page('page.navigate', {'url': 'https://example.com/1'}),
            jobId: 'navigation',
          ),
          fails('cancelled'),
        );
        await platform.firstLoad.future;
        await host.cancel('navigation');
        await first;
        expect(platform.stopCalls, 1);
        await page('getUrl');
        gate.complete();
        await page('getUrl');
        expect(platform.polls, 0);
        expect(platform.stopCalls, 1);
      },
    );
    test(
      'old complete document with a matching nonce cannot satisfy navigation',
      () async {
        platform.stalePolls = 1;
        await page('open', {'visible': false});
        await page('navigate', {'url': 'https://example.com/page'});
        expect(platform.polls, 2);
      },
    );
    test(
      'one-shot debug show, pin and exit have distinct visibility semantics',
      () async {
        await send(_page('debug', {'action': 'show'}));
        await page('hide');
        expect(platform.visibleSession, isNull);
        await send(_page('debug', {'action': 'enter'}));
        await page('hide');
        expect(platform.visibleSession, isNotNull);
        await send(_page('debug', {'action': 'exit'}));
        expect(platform.visibleSession, isNull);
        await page('open', {'visible': false});
        expect(platform.visibleSession, isNull);
        expect(platform.createCalls, 1);
      },
    );
    test(
      'background cannot surface, displace, hide, destroy or navigate a foreground page',
      () async {
        const bg = {'background': true};
        await expectLater(
          page('open', {...bg, 'visible': true}),
          fails('interaction_required'),
        );
        expect(platform.createCalls, 0);
        await page('open', {'visible': true});
        for (final op in ['show', 'hide', 'close', 'getUrl']) {
          await expectLater(page(op, bg), fails('interaction_required'));
        }
        await expectLater(
          page('open', {...bg, 'visible': false}),
          fails('interaction_required'),
        );
        await expectLater(
          page('navigate', {...bg, 'url': 'https://example.com/2'}),
          fails('interaction_required'),
        );
        await expectLater(
          send({..._request(presentation: 'hidden', transport: 'html'), ...bg}),
          fails('interaction_required'),
        );
        expect(platform.loadedUrls, isEmpty);
        expect(platform.hideCalls, 0);
        expect(platform.disposeCalls, 0);
        await page('hide');
        await page('navigate', {...bg, 'url': 'https://example.com/2'});
      },
    );
    test(
      'foreground cancels a background navigation before presenting the page',
      () async {
        await page('open', {'visible': false});
        final gate = platform.holdLoad = Completer<void>();
        final first = expectLater(
          page('navigate', {
            'url': 'https://example.com/1',
            'background': true,
          }),
          fails('interaction_required'),
        );
        await platform.firstLoad.future;
        await page('show');
        await first;
        gate.complete();
        expect(platform.stopCalls, 1);
        expect(platform.visibleSession, isNotNull);
      },
    );
    test(
      'native visibility is rechecked after a manual close or foreground switch',
      () async {
        await page('open', {'visible': true});
        platform.hideDuringClick = true;
        await expectLater(
          page('click', {'x': 1, 'y': 2}),
          fails('interaction_required'),
        );
        expect(platform.dispatchMouseInputCalls, 0);
        await page('show');
        await page('open', {'visible': true, 'pluginId': 'org.mgread.other'});
        await expectLater(
          page('input', {'text': 'x'}),
          fails('interaction_required'),
        );
        expect(platform.insertedTexts, isEmpty);
      },
    );
    test(
      'withPage reservations protect idle gaps, reject stale release, and expire',
      () async {
        await host.dispose();
        var now = DateTime.now();
        host = WindowsBrowserSessionHost(
          root,
          platform: platform,
          clock: () => now,
        );
        await page('release', {'reservation': 'missing'});
        expect(platform.createCalls, 0);
        await page('open', {'visible': false, 'reservation': 'old'});
        await page('open', {'visible': false, 'reservation': 'current'});
        await page('release', {'reservation': 'old'});
        for (var i = 0; i < 7; i++) {
          await page('open', {
            'visible': false,
            'pluginId': 'org.mgread.reserved$i',
            'reservation': 'job$i',
          });
        }
        await expectLater(
          page('open', {'visible': false, 'pluginId': 'org.mgread.next'}),
          fails('overloaded'),
        );
        expect(platform.disposed, isEmpty);
        await page('release', {'reservation': 'current', 'background': true});
        await page('open', {
          'visible': false,
          'pluginId': 'org.mgread.next',
          'reservation': 'next',
        });
        expect(platform.disposed.single, contains('org.mgread.fixture'));
        now = now.add(const Duration(seconds: 6));
        await page('open', {'visible': false});
        expect(platform.disposed, hasLength(2));
      },
    );
    test(
      'stalled callback respects the command budget and frees the page',
      () async {
        await page('open', {'visible': false});
        final stalled = platform.holdCdp = Completer<void>();
        await expectLater(
          page('cdp', {'method': 'Page.enable', 'params': {}, 'timeoutMs': 50}),
          fails('timeout'),
        );
        await page('getUrl');
        stalled.complete();
        expect(platform.createCalls, 1);
      },
    );
    for (final expires in [false, true]) {
      test(
        'pool handoff wakes a waiting source on ${expires ? "expiry" : "release"}',
        () async {
          await page('open', {'visible': false});
          for (var i = 0; i < 7; i++) {
            await page('open', {
              'visible': false,
              'pluginId': 'org.mgread.reserved$i',
              'reservation': 'job$i',
              if (expires && i == 0) 'timeoutMs': 500,
            });
          }
          final gate = platform.holdCdp = Completer<void>();
          final busy = page('cdp', {'method': 'Page.enable', 'params': {}});
          await platform.firstCdp.future;
          final count = expires ? 1 : 2;
          final waiting = Future.wait([
            for (var i = 0; i < count; i++)
              page('open', {
                'visible': false,
                'pluginId': 'org.mgread.waiting$i',
                'reservation': 'next$i',
              }),
          ]);
          final retired = expectLater(
            send(
              _page('page.open', {
                'visible': false,
                'pluginId': 'org.mgread.retired',
              }),
              jobId: 'retired',
            ),
            fails('cancelled'),
          );
          await Future<void>.delayed(Duration.zero);
          expect(platform.createCalls, 8);
          await host.cancel('retired');
          await retired;
          if (!expires) {
            await Future.wait([
              for (var i = 0; i < count; i++)
                page('release', {
                  'pluginId': 'org.mgread.reserved$i',
                  'reservation': 'job$i',
                }),
            ]);
          }
          try {
            await waiting.timeout(const Duration(seconds: 2));
            expect(
              platform.disposed,
              unorderedEquals([
                for (var i = 0; i < count; i++)
                  contains('org.mgread.reserved$i'),
              ]),
            );
            expect(platform.createCalls, 8 + count);
          } finally {
            gate.complete();
            await busy;
          }
        },
      );
    }
    test(
      'the resident pool never evicts a foreground or pinned page',
      () async {
        await page('open', {'visible': true});
        for (var i = 0; i < 8; i++) {
          await page('open', {
            'visible': false,
            'pluginId': 'org.mgread.other$i',
          });
        }
        expect(platform.disposed, hasLength(1));
        expect(platform.disposed.single, contains('other0'));
        await page('input', {'text': 'x'});
        expect(platform.insertedTexts, ['x']);
      },
    );
    test(
      'session HTTP is independent of an active page and its visibility',
      () async {
        await host.dispose();
        final client = _FakeHttpClient(
          _FakeRequest(_FakeResponse(200, _FakeHeaders(), utf8.encode('ok'))),
        );
        host = WindowsBrowserSessionHost(
          root,
          platform: platform,
          httpClientFactory: () => client,
        );
        await page('open', {'visible': true});
        final pending = platform.holdCdp = Completer<void>();
        final first = page('cdp', {'method': 'Page.enable', 'params': {}});
        await platform.firstCdp.future;
        final response = await send({
          ..._request(presentation: 'hidden', transport: 'http'),
          'background': true,
          'timeoutMs': 100,
        });
        expect(response['body'], 'ok');
        expect(platform.loadedUrls, isEmpty);
        expect(platform.showCalls, 1);
        expect(platform.hideCalls, 0);
        pending.complete();
        await first;
      },
    );
    test('close bypasses saturation and cancels pending creates', () async {
      final gate = platform.holdCreate = Completer<void>();
      final all = List.generate(
        16,
        (_) =>
            expectLater(page('open', {'visible': false}), fails('cancelled')),
      );
      await platform.firstCreate.future;
      await expectLater(page('open', {'visible': false}), fails('overloaded'));
      await page('close');
      await Future.wait(all);
      gate.complete();
      await page('open', {'visible': false});
      expect(platform.createCalls, 2);
    });
    test(
      'HTML and fetch enforce the UTF-8 budget before wire serialization',
      () async {
        const limit = 10 * 1024 * 1024;
        await page('open', {'visible': false});
        platform.htmlBody = 'é' * (limit ~/ 2);
        expect((await page('html'))['html'], hasLength(limit ~/ 2));
        platform.htmlBody += 'a';
        await expectLater(page('html'), fails('overloaded'));
        platform.responseBody = platform.htmlBody;
        await expectLater(
          page('fetch', {
            'url': 'https://example.com/api',
            'method': 'GET',
            'headers': {},
            'responseType': 'text',
          }),
          fails('overloaded'),
        );
        await page('getUrl');
        expect(platform.createCalls, 1);
      },
    );
    test(
      'real emitted JavaScript rejects lossy JSON, preserves null and bounds the encoded value',
      () async {
        await page('open', {'visible': false});
        final scripts = <String>[];
        for (final code in [
          'return [null, {nested: 2}, false, "text"];',
          'return null;',
          'return {x:undefined};',
          'return [NaN];',
          'return {value:Infinity};',
          'return {value:()=>false};',
          'return new Date();',
          'return "z".repeat(10*1024*1024);',
        ]) {
          await page('evaluate', {'code': code});
          scripts.add(platform.scripts.last);
        }
        final node = File.fromUri(
          nodeRuntimeRepositoryRoot.uri.resolve(
            Platform.isMacOS
                ? 'tools/node-v26.10.0-darwin-arm64/bin/node'
                : 'tools/node-v26.10.0-win-x64/node.exe',
          ),
        );
        final process = await Process.start(node.path, [
          '--input-type=module',
          '-',
        ]);
        final out = process.stdout.transform(utf8.decoder).join();
        final errors = process.stderr.transform(utf8.decoder).join();
        process.stdin.writeln('globalThis.window=globalThis;');
        for (final script in scripts) {
          process.stdin.writeln('$script;');
        }
        process.stdin.writeln(
          'await new Promise(resolve=>setImmediate(resolve));console.log(JSON.stringify(Object.values(globalThis.__mgreadPageResults).map(s=>JSON.parse(s))));',
        );
        await process.stdin.close();
        expect(await process.exitCode, 0, reason: await errors);
        final responses = (jsonDecode(await out) as List).cast<Map>();
        expect(responses[0]['response']['value'], [
          null,
          {'nested': 2},
          false,
          'text',
        ]);
        expect(responses[1]['response'], {'value': null});
        expect(
          responses.skip(2).take(5).map((r) => r['code']),
          everyElement('plugin_execution_failed'),
        );
        expect(responses.last['code'], 'overloaded');
      },
      skip: !Platform.isWindows && !Platform.isMacOS,
    );
  });
}

Map<String, Object?> _page(
  String operation, [
  Map<String, Object?> extra = const <String, Object?>{},
]) => <String, Object?>{
  'version': 1,
  'operation': operation,
  'pluginId': 'org.mgread.fixture',
  'pluginName': 'Fixture Source',
  'timeoutMs': 5000,
  ...extra,
};

Map<String, Object?> _request({
  required String presentation,
  required String transport,
}) => <String, Object?>{
  'version': 1,
  'pluginId': 'org.mgread.fixture',
  'sessionKey': 'fixture',
  'url': 'https://example.com/protected',
  'method': 'GET',
  'headers': <String, String>{'accept': 'text/html'},
  'body': null,
  'interaction': 'allow',
  'presentation': presentation,
  'transport': transport,
  'timeoutMs': 5000,
  'maxResponseBytes': 4096,
};

Map<String, Object?> _interactionRequest(String action, {String? text}) =>
    <String, Object?>{
      'operation': 'interaction',
      'action': action,
      'version': 1,
      'pluginId': 'org.mgread.fixture',
      'sessionKey': 'fixture',
      'url': 'https://example.com/protected',
      'selector': '#fixture-control',
      'presentation': action == 'coordinates' ? 'hidden' : 'visible',
      'timeoutMs': 5000,
      if (text != null) 'text': text,
    };

final class _FakeBrowserPlatform implements WindowsBrowserPlatform {
  _FakeBrowserPlatform({
    this.createDelay = Duration.zero,
    this.failNextShow = false,
    this.fetchErrorOnce = false,
    this.holdPageResult = false,
  });

  final Duration createDelay;
  bool failNextShow;
  bool fetchErrorOnce;
  bool holdPageResult;
  final firstPageScript = Completer<void>();
  final firstCreate = Completer<void>();
  Completer<void>? holdCreate;
  final firstLoad = Completer<void>();
  Completer<void>? holdLoad;
  final firstCdp = Completer<void>();
  final targets = <String>[];
  final inputDeadlines = <int>[];
  final inputTokens = <String>[];
  final revokedInputs = <String>[];
  final firstInput = Completer<void>();
  Completer<void>? holdInput;
  final firstFocus = Completer<void>();
  Completer<void>? holdFocus;
  bool focusMatches = true;
  Completer<void>? holdCdp;
  int stopCalls = 0;
  bool hideDuringClick = false;
  int stalePolls = 0;
  int polls = 0;
  String? nonce;
  String? visibleSession;
  final disposed = <String>[];
  final scripts = <String>[];
  String htmlBody = '<html><body>live</body></html>';
  int createCalls = 0;
  int disposeCalls = 0;
  int showCalls = 0;
  int dispatchMouseInputCalls = 0;
  int scriptCalls = 0;
  final hiddenInputs = <({String method, Map press, Map? release})>[];
  final List<String> cdpCalls = <String>[];
  int hideCalls = 0;
  final List<String> insertedTexts = <String>[];
  final List<String> dispatchedKeys = <String>[];
  final List<String> loadedUrls = <String>[];
  final List<Map<String, Object?>> writtenCookies = <Map<String, Object?>>[];
  final pageResults = <String, Map<String, Object?>>{};
  bool pageJobActive = false;
  bool pageJobGuarded = false;
  String responseBody = 'fixture-browser-body';

  void completeHeldPageScript() {
    if (pageJobActive || !pageJobGuarded) {
      pageResults['late'] = <String, Object?>{'value': 'late'};
    }
  }

  @override
  Future<String> create({
    required String pluginId,
    required String pluginName,
    required String profilePath,
  }) async {
    if (!firstCreate.isCompleted) {
      firstCreate.complete();
      await holdCreate?.future;
    }
    await Future<void>.delayed(createDelay);
    createCalls += 1;
    return 'native:$pluginId:$createCalls';
  }

  @override
  Future<void> dispose(String sessionId) async {
    disposed.add(sessionId);
    if (visibleSession == sessionId) visibleSession = null;
    disposeCalls++;
  }

  @override
  Future<void> dispatchMouseInput(
    String sessionId, {
    required double x,
    required double y,
    required double devicePixelRatio,
  }) async {
    if (hideDuringClick) {
      visibleSession = null;
      throw PlatformException(code: 'interaction_required');
    }
    dispatchMouseInputCalls += 1;
  }

  @override
  Future<bool> checkHiddenTarget(
    String sessionId, {
    required int targetId,
    required String action,
    double? x,
    double? y,
  }) async {
    targets.add('$targetId:$action');
    if (action == 'capture') return x != null && y != null;
    if (action == 'clear') return true;
    if (!firstFocus.isCompleted) firstFocus.complete();
    await holdFocus?.future;
    return focusMatches;
  }

  @override
  Future<void> cancelHiddenInput(String inputToken) async {
    revokedInputs.add(inputToken);
  }

  @override
  Future<void> dispatchHiddenInput(
    String sessionId, {
    required String inputToken,
    required int deadlineUnixMs,
    required String method,
    required String paramsJson,
    String? releaseParamsJson,
  }) async {
    inputDeadlines.add(deadlineUnixMs);
    inputTokens.add(inputToken);
    if (!firstInput.isCompleted) firstInput.complete();
    await holdInput?.future;
    if (revokedInputs.contains(inputToken)) return;
    hiddenInputs.add((
      method: method,
      press: jsonDecode(paramsJson) as Map,
      release: releaseParamsJson == null
          ? null
          : jsonDecode(releaseParamsJson) as Map,
    ));
  }

  @override
  Future<String> callDevToolsProtocolMethod(
    String sessionId, {
    required String method,
    required String paramsJson,
  }) async {
    cdpCalls.add('$method:$paramsJson');
    if (!firstCdp.isCompleted) firstCdp.complete();
    await holdCdp?.future;
    if (method == 'Page.getLayoutMetrics') {
      return jsonEncode({
        'cssVisualViewport': {'clientWidth': 800, 'clientHeight': 600},
      });
    }
    return jsonEncode(<String, Object?>{'protocol': 'accepted'});
  }

  @override
  Future<void> insertText(String sessionId, String text) async {
    insertedTexts.add(text);
  }

  @override
  Future<void> dispatchKey(
    String sessionId, {
    required String key,
    required List<String> modifiers,
  }) async => dispatchedKeys.add(key);

  @override
  Future<String> executeScript(String sessionId, String script) async {
    scriptCalls++;
    if (script == 'document.readyState') return jsonEncode('complete');
    if (script.startsWith('window.__mgreadNavigationNonce=')) {
      nonce = jsonDecode(script.split(';').first.split('=').last) as String;
      return jsonEncode(loadedUrls.lastOrNull ?? 'about:blank');
    }
    if (script.contains('readyState:document.readyState') &&
        script.contains('__mgreadNavigationNonce')) {
      polls++;
      return jsonEncode(
        jsonEncode(<String, Object?>{
          'readyState': 'complete',
          'nonce': polls <= stalePolls ? nonce : null,
          'href': loadedUrls.last,
        }),
      );
    }
    if (script == 'location.href')
      return jsonEncode('https://example.com/page');
    if (script.contains('const html=document.documentElement')) {
      return jsonEncode(jsonEncode({'html': htmlBody}));
    }
    if (script.contains('__mgreadPageResults??=')) {
      scripts.add(script);
      pageJobActive = true;
      if (!firstPageScript.isCompleted) firstPageScript.complete();
      pageJobGuarded = script.contains(
        'globalThis.__mgreadPageJobs?.[key]===token',
      );
      if (!holdPageResult) {
        pageResults[sessionId] = script.contains('new AsyncFunction')
            ? <String, Object?>{
                'value': <String, Object?>{'ok': true},
              }
            : <String, Object?>{
                'status': fetchErrorOnce ? 403 : 200,
                'finalUrl': 'https://example.com/protected',
                'headers': {'content-type': 'text/html'},
                'body': fetchErrorOnce ? '403 Forbidden' : responseBody,
              };
        fetchErrorOnce = false;
      }
      return jsonEncode(true);
    }
    if (script.contains('?.abort();delete globalThis.__mgreadPageJobs?.[')) {
      pageJobActive = false;
      pageResults.remove(sessionId);
      return jsonEncode(true);
    }
    if (script.contains('__mgreadPageResults?.')) {
      final result = pageResults.remove(sessionId);
      if (result != null) pageJobActive = false;
      return jsonEncode(
        result == null
            ? null
            : jsonEncode(<String, Object?>{'ok': true, 'response': result}),
      );
    }
    if (script == 'location.origin') return jsonEncode('https://example.com');
    if (script == 'navigator.userAgent') return jsonEncode('fixture-agent');
    if (script.contains("action:'coordinates'")) {
      return jsonEncode(
        jsonEncode(<String, Object?>{
          'accepted': true,
          'action': 'coordinates',
          'x': 12,
          'y': 18,
          'width': 80,
          'height': 24,
        }),
      );
    }
    if (script.contains("action:'native-input'")) {
      return jsonEncode(
        jsonEncode(<String, Object?>{
          'accepted': true,
          'action': 'native-input',
          'x': 12,
          'y': 18,
          'width': 80,
          'height': 24,
          'devicePixelRatio': 1,
        }),
      );
    }
    if (script.contains("action:'control-click'")) {
      return jsonEncode(
        jsonEncode(<String, Object?>{
          'accepted': true,
          'action': 'control-click',
          'x': 12,
          'y': 18,
          'width': 80,
          'height': 24,
          'devicePixelRatio': 1,
        }),
      );
    }
    if (script.contains('document.documentElement?.outerHTML')) {
      return jsonEncode(
        jsonEncode(<String, Object?>{
          'ok': true,
          'response': <String, Object?>{
            'status': 200,
            'finalUrl': 'https://example.com/protected',
            'headers': <String, String>{'content-type': 'text/html'},
            'body': '<html><body>fixture</body></html>',
          },
        }),
      );
    }
    return jsonEncode('started');
  }

  @override
  Future<List<Map<String, Object?>>> getCookies(
    String sessionId,
    String url,
  ) async => <Map<String, Object?>>[
    <String, Object?>{'name': 'cf_clearance', 'value': 'fixture'},
  ];

  @override
  Future<void> hide(String sessionId) async {
    if (visibleSession == sessionId) visibleSession = null;
    hideCalls++;
  }

  @override
  Future<bool> isVisible(String sessionId) async => visibleSession == sessionId;

  @override
  Future<void> load(String sessionId, String url) async {
    loadedUrls.add(url);
    if (!firstLoad.isCompleted) firstLoad.complete();
    await holdLoad?.future;
  }

  @override
  Future<void> setCookie(String sessionId, Map<String, Object?> cookie) async =>
      writtenCookies.add(cookie);

  @override
  Future<void> show(String sessionId) async {
    showCalls += 1;
    if (failNextShow) {
      failNextShow = false;
      throw PlatformException(code: 'unsupported');
    }
    visibleSession = sessionId;
  }

  @override
  Future<void> stop(String sessionId) async {
    stopCalls++;
  }

  @override
  Future<void> updateStatus(String sessionId, String status) async {}
}

final class _FakeHttpClient extends Fake implements HttpClient {
  _FakeHttpClient(this.request);

  final _FakeRequest request;

  @override
  Duration? connectionTimeout;

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    request.method = method;
    request.url = url;
    return request;
  }

  @override
  void close({bool force = false}) {}
}

final class _FakeRequest extends Fake implements HttpClientRequest {
  _FakeRequest(this.response);

  final _FakeResponse response;
  @override
  final _FakeHeaders headers = _FakeHeaders();
  @override
  String method = 'GET';
  Uri? url;
  String body = '';

  @override
  bool followRedirects = true;

  @override
  void write(Object? object) => body += '$object';

  @override
  Future<HttpClientResponse> close() async => response;
}

final class _FakeResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeResponse(this.statusCode, this.headers, this.bytes);

  @override
  final int statusCode;
  @override
  final _FakeHeaders headers;
  final List<int> bytes;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeHeaders extends Fake implements HttpHeaders {
  final Map<String, List<String>> _values = <String, List<String>>{};

  @override
  ContentType? get contentType {
    final value = this.value(HttpHeaders.contentTypeHeader);
    return value == null ? null : ContentType.parse(value);
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = <String>['$value'];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _values.putIfAbsent(name.toLowerCase(), () => <String>[]).add('$value');
  }

  @override
  List<String>? operator [](String name) => _values[name.toLowerCase()];

  @override
  String? value(String name) => _values[name.toLowerCase()]?.join(', ');
}
