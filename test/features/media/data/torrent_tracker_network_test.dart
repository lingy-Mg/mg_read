import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/media/data/torrent_tracker_network.dart';

typedef _Reply = ({int status, String? location, Stream<List<int>> body});

_Reply _reply(String text, {int status = 200, String? location}) =>
    (status: status, location: location, body: Stream.value(utf8.encode(text)));

void main() {
  final public = InternetAddress('93.184.216.34');
  final source = Uri.parse('https://lists.example.org/trackers?lang=zh');
  final http = Uri.parse('http://tracker.example.org:8080/announce');
  final udp = Uri.parse('udp://tracker.example.org:6969/announce');
  const failure = 'd14:failure reason17:Missing info_hashe';

  TorrentTrackerNetwork network({
    Future<List<InternetAddress>> Function(String)? lookup,
    Future<_Reply> Function(Uri, InternetAddress)? get,
    Stream<Datagram> Function(InternetAddress, int, Uint8List)? send,
    Duration timeout = const Duration(seconds: 1),
  }) {
    final result = TorrentTrackerNetwork.forTesting(
      lookup: lookup ?? (_) async => [public],
      get: get ?? (_, _) => throw StateError('unexpected HTTP request'),
      send: send ?? (_, _, _) => throw StateError('unexpected UDP packet'),
      timeout: timeout,
    );
    addTearDown(result.close);
    return result;
  }

  test('tracker syntax matches the native public announce list', () {
    for (final value in ['UDP://TRACKER.EXAMPLE.ORG:06969', 'udp://tracker.example.org:6969/', udp.toString()]) {
      expect(parsePublicTracker(value), udp);
    }
    expect(parsePublicTracker('HTTP://TRACKER.EXAMPLE.ORG:80/announce').toString(), 'http://tracker.example.org/announce');
    expect(parsePublicTracker(http.toString()), http);
    for (final value in [
      'https://tracker.example.org/announce',
      'udp://tracker.example.org',
      'http://tracker.example.org/',
      'http://tracker.example.org/ANNOUNCE',
      'http://tracker.example.org/../announce',
      'http://tracker.example.org/private/announce',
      'http://tracker.example.org/%61nnounce',
      'http://tracker.example.org:0/announce',
      'http://tracker.example.org:65536/announce',
      'http://tracker.example.org:000080/announce',
      'http://name:token@tracker.example.org/announce',
      'http://@tracker.example.org/announce',
      'http://tracker.example.org/announce#',
      'http://tracker.example.org/announce?',
      'http://tracker.example.org/announce?token=secret',
      'udp://tracker.example.org:6969/scrape',
      'udp://8.8.8.8:80/announce',
      'udp://[2001:4860:4860::8888]:80/announce',
      'http://xn--fsq.org/announce',
      'http://tracker.local/announce',
      'http://bad-.org/announce',
      'http://tracker..org/announce',
      'http://${'x' * 500}.org/announce',
    ]) {
      expect(parsePublicTracker(value), isNull, reason: value);
    }
  });

  test('subscriptions allow ordinary HTTPS queries but no credentials or local literals', () {
    expect(parseTrackerSubscription(source.toString()), source);
    expect(parseTrackerSubscription('https://[2606:4700:4700::1111]:443/a.txt'), isNotNull);
    for (final value in [
      'http://lists.example.org/best',
      'https://me:password@lists.example.org/best',
      'https://@lists.example.org/',
      'https://lists.example.org/#key',
      'https://lists.example.org:65536/',
      'https://lists.example.org/%0afoo',
      'https://localhost/',
      'https://intranet.home/',
      'https://a.localdomain/',
      'https://0x7f000001/',
      'https://127.1/',
      'https://127.0.0.1/',
      'https://10.2.3.4/',
      'https://[::1]/',
      'https://[::ffff:127.0.0.1]/',
      'https://[fe80::1]/',
      'https://[fd00::1234]/',
    ]) {
      expect(parseTrackerSubscription(value), isNull, reason: value);
    }
  });

  test('rechecks DNS on every hop, using only the validated result for each socket', () async {
    final visited = <(String, String)>[];
    final answers = [public, InternetAddress('2606:4700:4700::1111'), public];
    final client = network(
      lookup: (_) async => [answers.removeAt(0)],
      get: (uri, address) async {
        visited.add((uri.toString(), address.address));
        return switch (visited.length) {
          1 => _reply('', status: 301, location: '../next'),
          2 => _reply('', status: 307, location: 'https://cdn.example.org/best.txt'),
          _ => _reply('名单\n${udp.toString()}'),
        };
      },
    );
    expect(await client.download(source), '名单\n${udp.toString()}');
    expect(visited, [
      (source.toString(), public.address),
      ('https://lists.example.org/next', '2606:4700:4700::1111'),
      ('https://cdn.example.org/best.txt', public.address),
    ]);
  });

  test('stops on a redirect downgrade, credentials, loop or DNS rebinding', () async {
    for (final location in ['http://cdn.example.org/a', 'https://user:pass@cdn.example.org/', 'https://127.0.0.1/', '/next']) {
      var sent = 0;
      final client = network(
        lookup: (_) async => [sent == 0 ? public : InternetAddress('192.168.0.7')],
        get: (_, _) async {
          sent++;
          return _reply('', status: 302, location: location);
        },
      );
      await expectLater(client.download(source), throwsA(anyOf(isA<FormatException>(), isA<SocketException>())));
      expect(sent, 1);
    }
    var calls = 0;
    final looping = network(get: (_, _) async => _reply('', status: 308, location: '/${++calls}'));
    await expectLater(looping.download(source), throwsA(isA<HttpException>()));
    expect(calls, 3);
  });

  test('rejects mixed private, reserved, mapped and tunnel addresses before opening any socket', () async {
    var calls = 0;
    for (final blocked in [
      '0.0.0.0',
      '100.64.0.1',
      '127.0.0.1',
      '169.254.169.254',
      '172.31.255.255',
      '192.0.2.1',
      '192.168.0.1',
      '198.18.1.1',
      '198.51.100.1',
      '203.0.113.1',
      '224.0.0.1',
      '255.255.255.255',
      '::',
      '::1',
      '::ffff:10.0.0.1',
      '64:ff9b::a00:1',
      '64:ff9b::7f00:1',
      '64:ff9b:1::5db8:d822',
      '2001::1',
      '2001:db8::1',
      '2002:7f00:1::',
      '3fff::1',
      'fc00::1',
      'fe80::1',
      'ff02::1',
    ]) {
      final client = network(
        lookup: (_) async => [public, InternetAddress(blocked)],
        get: (_, _) async {
          calls++;
          return _reply(failure);
        },
        send: (_, _, _) {
          calls++;
          return const Stream.empty();
        },
      );
      expect(await client.probe(http), isNull, reason: blocked);
      expect(await client.probe(udp), isNull, reason: blocked);
    }
    expect(calls, 0);
  });

  test('mobile DNS64 can reach public IPv4 endpoints through the standard NAT64 prefix', () async {
    final translated = InternetAddress('64:ff9b::5db8:d822');
    final client = network(lookup: (_) async => [translated], get: (_, address) async => _reply(address.address));
    expect(await client.download(source), translated.address);
  });

  test('bounded subscription consumption covers chunked bodies', () async {
    final client = network(
      get: (_, _) async => (
        status: 200,
        location: null,
        body: Stream.fromIterable([
          Uint8List(256 * 1024),
          [1],
        ]),
      ),
    );
    await expectLater(client.download(source), throwsFormatException);
  });

  test('only a parameterless HTTP request and a complete tracker dictionary count', () async {
    final seen = <Uri>[];
    var response = _reply(failure, status: 400);
    final client = network(
      get: (uri, _) async {
        seen.add(uri);
        return response;
      },
    );
    expect(await client.probe(http), isPositive);
    expect(seen.single, http);
    for (final body in ['d14:failure reason11:bad request8:intervali60ee\r\n', 'd8:intervali60e5:peers0:e', 'd5:peersle8:intervali60ee']) {
      response = _reply(body);
      expect(await client.probe(http), isPositive, reason: body);
    }
    for (final body in [
      '<html>14:failure reason</html>',
      'd14:failure reason15:private trackere',
      'd14:failure reason7:offlinee',
      'd14:failure reason0:e',
      'd14:failure reason3:badejunk',
      'd14:failure reason5:bade',
      'd14:failure reason1:ae14:failure reason1:be',
      'd8:intervali30e5:peers4:j unke',
      'd4:link3:urle',
      'd1:al' * 500,
      'x' * 8193,
    ]) {
      response = _reply(body);
      expect(await client.probe(http), isNull, reason: body.substring(0, body.length.clamp(0, 36)));
    }
    response = _reply(failure, status: 302, location: 'https://tracker.example.org/announce');
    expect(await client.probe(http), isNull);
  });

  test('UDP sends only a BEP 15 connect and checks source, action, size and transaction', () async {
    final sent = <Uint8List>[];
    var succeed = false;
    final client = network(
      send: (address, port, packet) async* {
        sent.add(packet);
        final id = ByteData.sublistView(packet).getUint32(12);
        Uint8List packetFor(int action, int transaction) =>
            (ByteData(16)
                  ..setUint32(0, action)
                  ..setUint32(4, transaction)
                  ..setUint64(8, 123))
                .buffer
                .asUint8List();
        yield Datagram(packetFor(0, id), InternetAddress('1.1.1.1'), port);
        yield Datagram(packetFor(0, id), address, port + 1);
        yield Datagram(packetFor(1, id), address, port);
        yield Datagram(packetFor(0, id ^ 1), address, port);
        yield Datagram(packetFor(0, id).sublist(0, 15), address, port);
        if (succeed) yield Datagram(packetFor(0, id), address, port);
      },
    );
    expect(await client.probe(udp), isNull);
    succeed = true;
    expect(await client.probe(udp), isPositive);
    expect(sent, hasLength(2));
    for (final packet in sent) {
      expect(packet.length, 16);
      expect(ByteData.sublistView(packet).getUint64(0), 0x41727101980);
      expect(ByteData.sublistView(packet).getUint32(8), 0);
    }
  });

  test('timeout and close stop pending DNS without any late connection', () async {
    var calls = 0;
    for (final cancel in [false, true]) {
      final dns = Completer<List<InternetAddress>>();
      final client = network(
        timeout: const Duration(milliseconds: 20),
        lookup: (_) => dns.future,
        get: (_, _) async {
          calls++;
          return _reply(failure);
        },
      );
      final pending = client.probe(http);
      if (cancel) client.close();
      expect(await pending, isNull);
      dns.complete([public]);
      await Future<void>.delayed(Duration.zero);
      client.close();
      expect(await client.probe(http), isNull);
      await expectLater(client.download(source), throwsA(isA<SocketException>()));
    }
    expect(calls, 0);
  });
}
