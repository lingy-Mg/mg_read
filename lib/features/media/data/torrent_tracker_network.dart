/// Public tracker subscriptions and protocol-only reachability probes.
/// Keep the accepted tracker grammar in sync with native/torrent/trackers.hpp.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

final _tracker = RegExp(r'^(udp|http)://([a-z0-9.-]+)(?::([0-9]{1,5}))?(/announce|/)?$');
final _subscription = RegExp(r'^https://(\[[a-f0-9:.]+\]|[a-z0-9.-]+)(?::([0-9]{1,5}))?(?:[/?].*)?$', caseSensitive: false);
final _unsafe = RegExp(r'[^\x21-\x7e]|\\|#|%(?:00|0a|0d|5c)', caseSensitive: false);
final _suffix = RegExp(r'^[a-z]{2,63}$');
const _local = {
  'localhost',
  'local',
  'lan',
  'internal',
  'home',
  'localdomain',
  'onion',
  'invalid',
  'test',
  'example',
  'arpa',
  'corp',
  'intranet',
  'private',
  'alt',
};

bool _domain(String host) {
  if (host.length > 253) return false;
  final labels = host.split('.');
  return labels.length > 1 &&
      _suffix.hasMatch(labels.last) &&
      !_local.contains(labels.last) &&
      labels.every(
        (label) => label.isNotEmpty && label.length <= 63 && !label.startsWith('-') && !label.endsWith('-') && !label.startsWith('xn--'),
      );
}

bool _port(String? port) {
  if (port == null) return true;
  final value = int.parse(port);
  return value > 0 && value <= 65535;
}

Uri? parsePublicTracker(String raw) {
  final text = raw.trim();
  if (text.length > 512 || _unsafe.hasMatch(text)) return null;
  final fields = _tracker.firstMatch(text.toLowerCase());
  if (fields == null || !_domain(fields[2]!) || !_port(fields[3])) return null;
  if (fields[1] == 'udp' ? fields[3] == null : fields[4] != '/announce') return null;
  // URL paths are case sensitive, unlike the scheme and host.
  if (fields[4] == '/announce' && !text.endsWith('/announce')) return null;
  return Uri(scheme: fields[1], host: fields[2], port: int.tryParse(fields[3] ?? ''), path: '/announce');
}

Uri? parseTrackerSubscription(String raw) {
  final text = raw.trim();
  if (text.length > 4096 || _unsafe.hasMatch(text)) return null;
  final fields = _subscription.firstMatch(text);
  if (fields == null || !_port(fields[2])) return null;
  final uri = Uri.tryParse(text);
  if (uri == null || uri.userInfo.isNotEmpty || uri.hasFragment) return null;
  if (_domain(uri.host)) return uri;
  final literal = InternetAddress.tryParse(uri.host);
  return literal != null && literal.address == uri.host && _public(literal) ? uri : null;
}

// IANA special-purpose registries. In particular, do not treat an IPv4
// alias, local NAT64 mapping, 6to4 or Teredo tunnel as a public IPv6 peer.
bool _public(InternetAddress address) {
  final b = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    return switch ((b[0], b[1], b[2])) {
      (0 || 10 || 127 || >= 224, _, _) ||
      (100, >= 64 && <= 127, _) ||
      (169, 254, _) ||
      (172, >= 16 && <= 31, _) ||
      (192, 0, 0 || 2) ||
      (192, 88, 99) ||
      (192, 168, _) ||
      (198, 18 || 19, _) ||
      (198, 51, 100) ||
      (203, 0, 113) => false,
      _ => true,
    };
  }
  if (address.type != InternetAddressType.IPv6) return false;
  // IPv6-only mobile networks can synthesize RFC 6052 well-known addresses.
  // Validate the embedded IPv4 endpoint, never accept a private mapping.
  if (b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && b.skip(4).take(8).every((byte) => byte == 0)) {
    return _public(InternetAddress.fromRawAddress(Uint8List.sublistView(b, 12)));
  }
  if (b[0] & 0xe0 != 0x20) return false;
  return !(b[0] == 0x20 && (b[1] == 2 || b[1] == 1 && (b[2] < 2 || b[2] == 0x0d && b[3] == 0xb8)) ||
      b[0] == 0x3f && b[1] == 0xff && b[2] < 16);
}

typedef _Reply = ({int status, String? location, Stream<List<int>> body});
typedef _Lookup = Future<List<InternetAddress>> Function(String);
typedef _Get = Future<_Reply> Function(Uri, InternetAddress);
typedef _Send = Stream<Datagram> Function(InternetAddress, int, Uint8List);

class TorrentTrackerNetwork {
  TorrentTrackerNetwork() : this._(InternetAddress.lookup, null, null, const Duration(milliseconds: 2500));

  // Test transports exercise validation, DNS pinning and the protocol codecs
  // without opening sockets or sending requests to third parties.
  TorrentTrackerNetwork.forTesting({
    required Future<List<InternetAddress>> Function(String) lookup,
    required Future<({int status, String? location, Stream<List<int>> body})> Function(Uri, InternetAddress) get,
    required Stream<Datagram> Function(InternetAddress, int, Uint8List) send,
    Duration timeout = const Duration(milliseconds: 2500),
  }) : this._(lookup, get, send, timeout);

  TorrentTrackerNetwork._(this._lookup, this._get, this._send, this._timeout);
  final _Lookup _lookup;
  final _Get? _get;
  final _Send? _send;
  final Duration _timeout;
  final _pending = <_Operation>{};
  bool _closed = false;

  Future<String> download(Uri uri) => _run(const Duration(seconds: 15), (op) async {
    final target = parseTrackerSubscription(uri.toString());
    if (target == null) throw const FormatException('请输入公开的 HTTPS 订阅地址。');
    return utf8.decode(await _read(op, target, subscription: true));
  });

  Future<int?> probe(Uri tracker) async {
    final uri = parsePublicTracker(tracker.toString());
    if (uri == null || _closed) return null;
    final elapsed = Stopwatch()..start();
    try {
      final valid = await _run(_timeout, (op) async {
        if (uri.scheme == 'udp') return _connect(op, await _resolve(op, uri), uri.port);
        return _TrackerReply(await _read(op, uri, subscription: false)).valid();
      });
      return valid ? max(1, (elapsed.elapsedMicroseconds + 999) ~/ 1000) : null;
    } on Object {
      return null;
    }
  }

  void close() {
    _closed = true;
    for (final op in _pending) {
      op.close();
    }
    _pending.clear();
  }

  Future<T> _run<T>(Duration limit, Future<T> Function(_Operation) action) async {
    if (_closed) throw const SocketException('Tracker 请求已取消。');
    final op = _Operation();
    _pending.add(op);
    try {
      return await Future.any([action(op), op.done.future.then<T>((_) => throw const SocketException('Tracker 请求已取消。'))]).timeout(limit);
    } finally {
      _pending.remove(op);
      op.close();
    }
  }

  Future<InternetAddress> _resolve(_Operation op, Uri uri) async {
    final ip = InternetAddress.tryParse(uri.host);
    final answers = ip == null ? await _lookup(uri.host).timeout(const Duration(seconds: 4)) : [ip];
    // Reject a mixed private/public response. A late OS resolver completion
    // after cancellation must never create a new socket.
    if (op.done.isCompleted || answers.isEmpty || !answers.every(_public)) throw const SocketException('Tracker 地址不可用。');
    return answers.first;
  }

  Future<Uint8List> _read(_Operation op, Uri uri, {required bool subscription}) async {
    final limit = subscription ? 256 * 1024 : 8192;
    for (var hop = 0; ; hop++) {
      final address = await _resolve(op, uri);
      try {
        final response = await (_get?.call(uri, address) ?? _request(op, uri, address, limit));
        if (subscription && hop < 2 && const {301, 302, 303, 307, 308}.contains(response.status)) {
          final location = response.location;
          if (location == null || location.isEmpty || location.length > 4096 || _unsafe.hasMatch(location)) {
            throw const FormatException('订阅跳转地址无效。');
          }
          final link = Uri.parse(location);
          final next = parseTrackerSubscription(
            link.hasScheme
                ? location
                : link.hasAuthority
                ? 'https:$location'
                : uri.resolveUri(link).toString(),
          );
          if (next == null) throw const FormatException('订阅跳转地址无效。');
          uri = next;
          continue;
        }
        if (response.status != 200 && (subscription || response.status != 400)) throw const HttpException('Tracker 服务不可用。');
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.body) {
          if (bytes.length + chunk.length > limit) throw const FormatException('Tracker 响应过大。');
          bytes.add(chunk);
        }
        return bytes.takeBytes();
      } finally {
        op.release();
      }
    }
  }

  Future<_Reply> _request(_Operation op, Uri uri, InternetAddress address, int limit) async {
    // A fresh client per hop cannot forward cookies or credentials. Supplying
    // an InternetAddress pins the IP while retaining its lookup host for TLS.
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.autoUncompress = false;
    client.connectionFactory = (target, proxy, _) {
      if (op.done.isCompleted || proxy != null || target.origin != uri.origin || address.host != uri.host) {
        throw const SocketException('Tracker 连接地址无效。');
      }
      return uri.scheme == 'https' ? SecureSocket.startConnect(address, uri.port) : Socket.startConnect(address, uri.port);
    };
    op.dispose = () => client.close(force: true);
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.persistentConnection = false;
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final response = await request.close();
    if (response.contentLength > limit) throw const FormatException('Tracker 响应过大。');
    return (status: response.statusCode, location: response.headers.value(HttpHeaders.locationHeader), body: response);
  }

  Future<bool> _connect(_Operation op, InternetAddress address, int port) async {
    // BEP 15 connect only. Never send announce, scrape, info_hash or peer_id.
    final id = Random.secure().nextInt(1 << 32);
    final packet =
        (ByteData(16)
              ..setUint64(0, 0x41727101980)
              ..setUint32(12, id))
            .buffer
            .asUint8List();
    final replies = _send?.call(address, port, packet) ?? _datagrams(op, address, port, packet);
    await for (final reply in replies) {
      if (reply.address != address || reply.port != port || reply.data.length < 16) continue;
      final data = ByteData.sublistView(reply.data);
      if (data.getUint32(0) == 0 && data.getUint32(4) == id) return true;
    }
    return false;
  }

  Stream<Datagram> _datagrams(_Operation op, InternetAddress address, int port, Uint8List bytes) async* {
    final bind = address.type == InternetAddressType.IPv4 ? InternetAddress.anyIPv4 : InternetAddress.anyIPv6;
    final socket = await RawDatagramSocket.bind(bind, 0);
    if (op.done.isCompleted) {
      socket.close();
      return;
    }
    op.dispose = socket.close;
    socket.writeEventsEnabled = false;
    if (socket.send(bytes, address, port) != bytes.length) return;
    await for (final event in socket) {
      if (event == RawSocketEvent.read) {
        final reply = socket.receive();
        if (reply != null) yield reply;
      }
    }
  }
}

class _Operation {
  final done = Completer<void>();
  void Function()? dispose;

  void release() {
    dispose?.call();
    dispose = null;
  }

  void close() {
    if (!done.isCompleted) done.complete();
    release();
  }
}

// BEP 3. Some trackers reply to a parameterless GET with HTTP 400 and a
// bencoded failure dictionary. A generic web error or redirect is not proof.
class _TrackerReply {
  // Missing announce parameters are expected for our empty GET. A well-formed
  // "private tracker", "offline" or other denial does not establish usability.
  static final _missingParameters = RegExp(
    r'info[ _-]?hash|peer[ _-]?id|\bport\b|(?:missing|invalid|no) (?:required )?(?:parameter|field|argument)|(?:bad|invalid|malformed) (?:request|query|announce)',
    caseSensitive: false,
  );
  _TrackerReply(Uint8List bytes) : text = latin1.decode(bytes).trimRight();
  final String text;
  int offset = 0;
  int tokens = 0;

  bool valid() {
    final reply = _value(0);
    if (offset != text.length || reply is! Map<String, Object>) return false;
    final failure = reply['failure reason'];
    if (failure != null) return failure is String && _missingParameters.hasMatch(failure);
    final peers = reply['peers'];
    final interval = reply['interval'];
    return interval is int &&
        interval > 0 &&
        (peers is String && peers.length % 6 == 0 ||
            peers is List && peers.every((p) => p is Map && p['ip'] is String && p['port'] is int));
  }

  bool _take(String marker) {
    if (!text.startsWith(marker, offset)) return false;
    offset++;
    return true;
  }

  Object _value(int depth) {
    if (depth > 5 || ++tokens > 256) throw const FormatException();
    if (_take('d')) {
      final entries = <String, Object>{};
      while (!_take('e')) {
        final key = _string();
        if (entries.containsKey(key)) throw const FormatException();
        entries[key] = _value(depth + 1);
      }
      return entries;
    }
    if (_take('l')) {
      final list = <Object>[];
      while (!_take('e')) {
        list.add(_value(depth + 1));
      }
      return list;
    }
    if (_take('i')) return _integer('e');
    return _string();
  }

  int _integer(String delimiter) {
    final end = text.indexOf(delimiter, offset);
    if (end < 0 || end - offset > 18) throw const FormatException();
    final number = text.substring(offset, end);
    offset = end + 1;
    final value = int.parse(number, radix: 10);
    if (number != value.toString()) throw const FormatException();
    return value;
  }

  String _string() {
    final length = _integer(':');
    if (length < 0 || offset + length > text.length) throw const FormatException();
    offset += length;
    return text.substring(offset - length, offset);
  }
}
