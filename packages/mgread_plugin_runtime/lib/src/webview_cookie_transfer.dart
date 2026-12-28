/// Local, foreground-only cookie transfer for one app-approved website.
/// Nothing in this file is callable from a source or the reverse browser wire.
library;

import 'dart:io';

import 'package:flutter/services.dart';

typedef SiteCookie = Map<String, Object?>;
typedef CookieReader = Future<List<SiteCookie>> Function();
typedef CookieWriter = Future<void> Function(List<SiteCookie> updates);

enum CookieTransferFailure {
  invalid,
  empty,
  busy,
  unsupported,
  expired,
  unavailable,
  restoreFailed,
}

/// A request header carries no server attributes. Only import cookie pairs.
/// In particular, never interpret Domain, Path or expiry supplied by a user.
final class WebViewCookieTransfer {
  WebViewCookieTransfer(this.site, this.read, this.write);

  final Uri site;
  final CookieReader read;
  final CookieWriter write;
  static const maxLength = 16384;
  static const lifetime = Duration(days: 7);
  static final _name = RegExp(r"^[a-zA-Z0-9!#$%&'*+.^_`|~-]+$");
  static final _value = RegExp(
    r'^[\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]*$',
  );
  static const _attributes = {
    'expires',
    'max-age',
    'domain',
    'path',
    'samesite',
    'secure',
    'httponly',
    'partitioned',
    'priority',
  };
  static bool _deviceOnly(String key) =>
      key.startsWith('__cf') ||
      key.startsWith('cf_') ||
      key.startsWith('_cfuvid');

  static Map<String, String> parse(String input) {
    if (input.length > maxLength) throw CookieTransferFailure.invalid;
    final raw = input.trim().replaceFirst(
      RegExp(r'^Cookie:[ \t]*', caseSensitive: false),
      '',
    );
    if (raw.isEmpty || raw.contains(RegExp(r'[\x00-\x08\x0a-\x1f\x7f]')))
      throw CookieTransferFailure.invalid;
    final pairs = <String, String>{};
    final tokens = raw.split(';');
    if (tokens.last.trim().isEmpty) tokens.removeLast();
    for (final token in tokens) {
      final index = token.indexOf('=');
      if (index < 1) throw CookieTransferFailure.invalid;
      final key = token.substring(0, index).trim();
      final value = token.substring(index + 1).trim();
      if (!_name.hasMatch(key) ||
          !_value.hasMatch(value) ||
          _attributes.contains(key.toLowerCase()) ||
          pairs.containsKey(key) ||
          key.length + value.length > 4096)
        throw CookieTransferFailure.invalid;
      if (!_deviceOnly(key)) pairs[key] = value;
    }
    if (pairs.length > 128 || !pairs.values.any((value) => value.isNotEmpty))
      throw CookieTransferFailure.invalid;
    return pairs;
  }

  // The source's page.release can arrive just after the discovery reply.
  // Retry only observation, never a write, verification or user gesture.
  Future<List<SiteCookie>> _readIdle() async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await read();
      } catch (error) {
        final busy =
            error == CookieTransferFailure.busy ||
            (error is PlatformException && error.code == 'busy');
        if (!busy || attempt >= 5) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }
  }

  Future<List<SiteCookie>> _snapshot() async {
    final cookies = await _readIdle();
    final result = <SiteCookie>[];
    for (final cookie in cookies) {
      final name = cookie['name'];
      final value = cookie['value'];
      final domain = cookie['domain'];
      if (name is! String ||
          value is! String ||
          domain is! String ||
          cookie['path'] != '/')
        continue;
      final host = domain.toLowerCase();
      if (host != site.host &&
          !(host.startsWith('.') &&
              site.host.endsWith(host) &&
              host.indexOf('.', 1) > 1))
        continue;
      if (_deviceOnly(name)) continue;
      result.add(cookie);
    }
    return result;
  }

  Future<String> exportHeader() async {
    final saved = await _snapshot();
    if (saved.isEmpty) throw CookieTransferFailure.empty;
    final header = saved.map((c) => '${c["name"]}=${c["value"]}').join('; ');
    parse(header);
    return header;
  }

  Future<void> _replace(
    List<SiteCookie> previous,
    List<SiteCookie> next,
  ) async {
    // Remove only cookies matching this root URL. Never clear an entire
    // browser profile. Existing parent-domain names must not mask new ones.
    final keep = {for (final c in next) (c['name'], c['domain'])};
    await write([
      for (final c in previous)
        if (!keep.contains((c['name'], c['domain'])))
          {...c, 'value': '', 'remove': true},
      ...next,
    ]);
  }

  Future<bool> _matches(List<SiteCookie> expected) async {
    final actual = await _snapshot();
    final values = {
      for (final item in actual) (item['name'], item['domain'], item['value']),
    };
    return actual.length == expected.length &&
        expected.every(
          (item) =>
              values.contains((item['name'], item['domain'], item['value'])),
        );
  }

  Future<void> importHeader(
    String input,
    Future<bool> Function() verify,
  ) async {
    final pairs = parse(input);
    final saved = await _snapshot();
    final expires = DateTime.now().add(lifetime).millisecondsSinceEpoch;
    final replacement = <SiteCookie>[
      for (final pair in pairs.entries)
        {
          'name': pair.key,
          'value': pair.value,
          'domain': site.host,
          'path': '/',
          'secure': true,
          'httpOnly': true,
          'expires': expires,
        },
    ];
    var failure = CookieTransferFailure.unavailable;
    var wrote = false;
    try {
      await _replace(saved, replacement);
      wrote = true;
      if (!await _matches(replacement)) throw CookieTransferFailure.unavailable;
      if (await verify()) return;
      failure = CookieTransferFailure.expired;
    } catch (error) {
      // A busy platform refuses the entire batch before any side effect.
      if (!wrote &&
          (error == CookieTransferFailure.busy ||
              error == CookieTransferFailure.unsupported ||
              (error is PlatformException &&
                  (error.code == 'busy' || error.code == 'unsupported'))))
        rethrow;
    }
    try {
      await _replace(await _snapshot(), saved);
      if (!await _matches(saved)) throw CookieTransferFailure.restoreFailed;
    } on Object {
      throw CookieTransferFailure.restoreFailed;
    }
    throw failure;
  }
}

/// Both Android backends use the main process WebView profile. No cookie
/// string crosses the Node/Javet bridge or enters a page script.
WebViewCookieTransfer androidCookieTransfer(
  String id,
  Uri site, {
  required bool privateNode,
}) {
  final channel = MethodChannel(
    privateNode
        ? 'mgread_plugin_runtime/android_node'
        : 'mgread_plugin_runtime/android',
  );
  final scope = {'pluginId': id, 'url': site.toString()};
  return WebViewCookieTransfer(
    site,
    () async {
      final items = await channel.invokeListMethod<String>(
        'siteCookieInfo',
        scope,
      );
      if (items == null) throw CookieTransferFailure.unsupported;
      final cookies = <SiteCookie>[];
      for (final raw in items) {
        final c = Cookie.fromSetCookieValue(raw);
        final domain = c.domain;
        cookies.add({
          'name': c.name,
          'value': c.value,
          'domain': domain == null || domain == site.host
              ? site.host
              : domain.startsWith('.')
              ? domain
              : '.$domain',
          'path': c.path ?? '/',
          'secure': c.secure,
          'httpOnly': c.httpOnly,
          'expires': c.expires?.millisecondsSinceEpoch,
          'sameSite': c.sameSite?.name,
        });
      }
      return cookies;
    },
    (updates) async {
      final headers = <String>[];
      for (final entry in updates) {
        final c = Cookie(entry['name']! as String, entry['value']! as String)
          ..path = '/'
          ..secure = entry['secure'] == true
          ..httpOnly = entry['httpOnly'] == true;
        final domain = entry['domain']! as String;
        if (domain.startsWith('.')) c.domain = domain;
        if (entry['remove'] == true) {
          c.maxAge = 0;
        } else if (entry['expires'] case final int ms) {
          c.expires = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
        }
        c.sameSite = SameSite.values
            .where((s) => s.name == entry['sameSite'])
            .firstOrNull;
        headers.add(c.toString());
      }
      final applied = await channel.invokeMethod<bool>('setSiteCookies', {
        ...scope,
        'updates': headers,
      });
      if (applied != true) throw CookieTransferFailure.unavailable;
    },
  );
}
