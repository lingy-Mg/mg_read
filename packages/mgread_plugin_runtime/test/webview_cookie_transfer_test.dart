/// Only fixture values, independent of real profiles and the system clipboard.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart'
    show
        InstalledPlugin,
        PluginEngine,
        PluginWebsiteAccount,
        SourceCookieTransfer;
import 'package:mgread_plugin_runtime/src/webview_cookie_transfer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final site = Uri.parse('https://www.example.test/');
  const hgeme = 'https://www.hgeme.com/';
  final homepage = Uri.parse(hgeme);
  InstalledPlugin fixture({
    String id = 'org.mgread.hgeme',
    String sourceUrl = hgeme,
    PluginWebsiteAccount? account = const PluginWebsiteAccount(loginUrl: null),
    PluginEngine engine = PluginEngine.node,
    String? activeVersion = '1.0.12',
    bool enabled = true,
  }) => InstalledPlugin(
    id: id,
    name: 'fixture',
    displayName: 'Fixture',
    status: 'installed',
    activeVersion: activeVersion,
    pendingVersion: null,
    enabled: enabled,
    engine: engine,
    sourceUrl: sourceUrl,
    account: account,
    contentKinds: const ['video'],
  );

  test('ordinary Hgeme site remains eligible across the form upgrade', () {
    expect(
      SourceCookieTransfer.allowsSite(fixture(account: null), homepage),
      isTrue,
    );
    expect(SourceCookieTransfer.allowsSite(fixture(), homepage), isTrue);
    final ordinary = fixture(
      id: 'org.test.fixture',
      sourceUrl: site.toString(),
      account: null,
    );
    expect(SourceCookieTransfer.allowsSite(ordinary, site), isTrue);
  });

  test('form compatibility never authorizes other accounts or profiles', () {
    for (final source in [
      fixture(
        account: PluginWebsiteAccount(loginUrl: homepage.resolve('user/login')),
      ),
      fixture(id: 'org.test.fixture'),
      fixture(id: 'mgaccount_fixture', account: null),
      fixture(engine: PluginEngine.native),
      fixture(enabled: false),
      fixture(activeVersion: null),
      fixture(sourceUrl: site.toString()),
    ]) {
      expect(SourceCookieTransfer.allowsSite(source, homepage), isFalse);
    }
    for (final uri in [
      site,
      homepage.replace(scheme: 'http'),
      homepage.replace(path: '/user/'),
      homepage.replace(port: 8443),
      homepage.replace(query: 'account'),
      homepage.replace(fragment: 'account'),
      homepage.replace(userInfo: 'fixture'),
    ]) {
      expect(SourceCookieTransfer.allowsSite(fixture(), uri), isFalse);
      expect(
        SourceCookieTransfer.allowsSite(
          fixture(sourceUrl: uri.toString()),
          uri,
        ),
        isFalse,
      );
    }
  });

  SiteCookie cookie(
    String name,
    String value, {
    String? domain,
    String path = '/',
  }) => {
    'name': name,
    'value': value,
    'domain': domain ?? site.host,
    'path': path,
    'secure': true,
    'httpOnly': true,
  };

  test(
    'a delayed page release retries reads without replaying a write',
    () async {
      var remaining = 1;
      final transfer = WebViewCookieTransfer(site, () async {
        if (remaining-- > 0) throw CookieTransferFailure.busy;
        return [cookie('login', 'ok')];
      }, (_) async => fail('write'));
      expect(await transfer.exportHeader(), 'login=ok');
    },
  );

  test(
    'a failed rollback is reported even if a platform silently ignored its write',
    () async {
      var state = [cookie('login', 'before')];
      var updates = 0;
      final transfer = WebViewCookieTransfer(site, () async => state, (
        items,
      ) async {
        if (updates++ == 0) state = items;
      });
      await expectLater(
        transfer.importHeader('login=after', () async => false),
        throwsA(CookieTransferFailure.restoreFailed),
      );
    },
  );
  test(
    'accepts a request header, preserves padding and skips verification cookies',
    () {
      expect(
        WebViewCookieTransfer.parse(
          'Cookie: login=dGVzdA==; second=abc%3D; cf_clearance=local;',
        ),
        {'login': 'dGVzdA==', 'second': 'abc%3D'},
      );
      for (final invalid in [
        '',
        'foo',
        'login=one; login=two',
        'login=1; Path=/',
        'login=ok; Domain=.example.test',
        'foo=a\r\nother=value',
        'Cookie: foo=a; HttpOnly',
        'secret=a b',
        'x=' + ('x' * 4096),
        '__cf_bm=local-only',
      ]) {
        expect(
          () => WebViewCookieTransfer.parse(invalid),
          throwsA(CookieTransferFailure.invalid),
        );
      }
    },
  );

  test(
    'scopes export to this site and never copies device verification or nested paths',
    () async {
      final transfer = WebViewCookieTransfer(
        site,
        () async => [
          cookie('login', 'ok', domain: '.example.test'),
          cookie('other', 'bad', domain: '.other.test'),
          cookie('bad', 'bad', domain: '.test'),
          cookie('local', 'x', path: '/account'),
          cookie('cf_clearance', 'local'),
        ],
        (_) async => fail('export wrote to the session'),
      );
      expect(await transfer.exportHeader(), 'login=ok');
    },
  );

  test(
    'invalid input leaves existing cookies untouched and never loads the site',
    () async {
      final transfer = WebViewCookieTransfer(
        site,
        () async => fail('read'),
        (_) async => fail('write'),
      );
      await expectLater(
        transfer.importHeader('login=x; login=y', () async => fail('verify')),
        throwsA(CookieTransferFailure.invalid),
      );
    },
  );

  test(
    'replace, verify, remove verification side effects and restore original attributes on rejection',
    () async {
      final initial = [
        {
          ...cookie('a', 'prev', domain: '.example.test'),
          'expires': 2059019900000,
          'sameSite': 1,
        },
        cookie('b', 'value'),
        cookie('cf_clearance', 'device'),
      ];
      final current = [...initial];
      final transfer = WebViewCookieTransfer(site, () async => [...current], (
        values,
      ) async {
        for (final item in values) {
          current.removeWhere(
            (c) => c['name'] == item['name'] && c['domain'] == item['domain'],
          );
          if (item['remove'] != true) current.add(item);
        }
      });
      final result = transfer.importHeader('a=new; c=added', () async {
        expect(await transfer.exportHeader(), 'a=new; c=added');
        expect(
          current.where((c) => c['name'] == 'a').single,
          containsPair('domain', site.host),
        );
        current.add(cookie('duringVerify', 'only'));
        return false;
      });
      await expectLater(result, throwsA(CookieTransferFailure.expired));
      expect(current, unorderedEquals(initial));
      await transfer.importHeader('a=valid', () async => true);
      expect(await transfer.exportHeader(), 'a=valid');
      final active = current.singleWhere((c) => c['name'] == 'a');
      expect(active['httpOnly'], isTrue);
      expect(active['secure'], isTrue);
      expect(
        active['expires'],
        greaterThan(DateTime.now().millisecondsSinceEpoch),
      );
    },
  );

  for (final node in [false, true]) {
    test(
      'Android ${node ? "private Node" : "Javet"} uses the selected local profile channel and secure host-only writes',
      () async {
        final channel = MethodChannel(
          node
              ? 'mgread_plugin_runtime/android_node'
              : 'mgread_plugin_runtime/android',
        );
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final headers = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          final args = call.arguments as Map;
          expect(args['pluginId'], 'org.test.fixture');
          expect(args['url'], site.toString());
          if (call.method == 'siteCookieInfo') return headers.toList();
          expect(call.method, 'setSiteCookies');
          headers.addAll((args['updates'] as List).cast<String>());
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final transfer = androidCookieTransfer(
          'org.test.fixture',
          site,
          privateNode: node,
        );
        await transfer.importHeader('login=example==', () async => true);
        expect(await transfer.exportHeader(), 'login=example==');
        expect(
          headers.single.toLowerCase(),
          allOf(
            contains('secure'),
            contains('httponly'),
            isNot(contains('domain=')),
          ),
        );
      },
    );
  }
}
