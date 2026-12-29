/// 局域网同步的标准 HTTP 制品传输边界。
///
/// 职责：固定单次传输的制品版本并提供 RFC 9110 单范围响应；客户端使用
/// ETag/If-Range 从临时文件续传，完成大小与 CRC32 校验后才交给安装层。
///
/// 注意：本层不拥有 Runtime；调用方只应传入已经固定的制品流。所有临时文件
/// 在成功、失败或取消时由会话所有者关闭并删除。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';

import 'package:mg_read/features/lan_sync/data/lan_sync_checksum.dart';
import 'package:mg_read/features/lan_sync/data/lan_sync_http_client.dart';
import 'package:mg_read/features/lan_sync/data/lan_sync_http_file.dart';
import 'package:mg_read/features/lan_sync/domain/lan_sync_models.dart';

const String lanSyncHttpProtocol = 'mgread-http/1';

/// Hash verification progress for one received artifact.
typedef LanSyncArtifactVerificationProgress = void Function(int completedBytes, int totalBytes);

/// 配对密钥只用于请求认证；请求体仍由标准 HTTP 直接承载。
final class LanSyncHttpAuthentication {
  const LanSyncHttpAuthentication._();

  static const String deviceHeader = 'x-mgread-device';
  static const String timestampHeader = 'x-mgread-timestamp';
  static const String nonceHeader = 'x-mgread-nonce';
  static const String contentHashHeader = 'x-mgread-content-crc32';
  static const String authorizationHeader = 'authorization';

  static void sign(
    HttpClientRequest request, {
    required String deviceId,
    required List<int> sharedSecret,
    required String contentChecksum,
    DateTime? now,
    String? nonce,
  }) {
    final timestamp = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch ~/ 1000;
    final requestNonce = nonce ?? _nonce();
    final path = request.uri.path + (request.uri.hasQuery ? '?${request.uri.query}' : '');
    final signature = _signature(
      sharedSecret,
      method: request.method,
      path: path,
      deviceId: deviceId,
      timestamp: timestamp,
      nonce: requestNonce,
      contentChecksum: contentChecksum,
    );
    request.headers
      ..set(deviceHeader, deviceId)
      ..set(timestampHeader, timestamp.toString())
      ..set(nonceHeader, requestNonce)
      ..set(contentHashHeader, contentChecksum)
      ..set(authorizationHeader, 'MgRead-HMAC-SHA256 $signature');
  }

  static bool verify(HttpRequest request, {required List<int> sharedSecret, DateTime? now, Map<String, int>? acceptedNonces}) {
    final deviceId = request.headers.value(deviceHeader);
    final timestamp = int.tryParse(request.headers.value(timestampHeader) ?? '');
    final nonce = request.headers.value(nonceHeader);
    final contentHash = request.headers.value(contentHashHeader);
    final authorization = request.headers.value(authorizationHeader);
    if (deviceId == null ||
        timestamp == null ||
        nonce == null ||
        nonce.length < 20 ||
        contentHash == null ||
        !RegExp(r'^[a-f0-9]{8}$').hasMatch(contentHash) ||
        authorization == null ||
        !authorization.startsWith('MgRead-HMAC-SHA256 ')) {
      return false;
    }
    final current = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch ~/ 1000;
    if ((current - timestamp).abs() > 120) return false;
    final path = request.uri.path + (request.uri.hasQuery ? '?${request.uri.query}' : '');
    final expected = _signature(
      sharedSecret,
      method: request.method,
      path: path,
      deviceId: deviceId,
      timestamp: timestamp,
      nonce: nonce,
      contentChecksum: contentHash,
    );
    final actual = authorization.substring('MgRead-HMAC-SHA256 '.length);
    if (!_constantTimeEquals(expected, actual)) return false;
    if (acceptedNonces != null) {
      acceptedNonces.removeWhere((_, seenAt) => current - seenAt > 120);
      if (acceptedNonces.containsKey(nonce)) return false;
      acceptedNonces[nonce] = current;
    }
    return true;
  }

  static String bodyHash(List<int> bytes) => lanSyncChecksum(bytes);

  static String _signature(
    List<int> secret, {
    required String method,
    required String path,
    required String deviceId,
    required int timestamp,
    required String nonce,
    required String contentChecksum,
  }) {
    final canonical = '$method\n$path\n$deviceId\n$timestamp\n$nonce\n$contentChecksum';
    return base64Url.encode(Hmac(sha256, secret).convert(utf8.encode(canonical)).bytes).replaceAll('=', '');
  }

  static String _nonce() {
    final random = Random.secure();
    return base64Url.encode(List<int>.generate(18, (_) => random.nextInt(256))).replaceAll('=', '');
  }
}

bool _constantTimeEquals(String left, String right) {
  if (left.length != right.length) return false;
  var difference = 0;
  for (var index = 0; index < left.length; index++) {
    difference |= left.codeUnitAt(index) ^ right.codeUnitAt(index);
  }
  return difference == 0;
}

final class LanSyncHttpArtifact {
  LanSyncHttpArtifact._(this.descriptor, this._file);

  final LanSyncPluginDescriptor descriptor;
  final File _file;
  bool _closed = false;

  static Future<LanSyncHttpArtifact> materialize(
    LanSyncPluginDescriptor descriptor,
    Stream<List<int>> bytes, {
    Directory? temporaryDirectory,
  }) async {
    final directory = await (temporaryDirectory ?? Directory.systemTemp).createTemp('mgread-lan-http-');
    final file = File('${directory.path}${Platform.pathSeparator}artifact.bin');
    final sink = file.openWrite();
    final hashSink = LanSyncChecksumSink();
    var written = 0;
    try {
      await for (final chunk in bytes) {
        written += chunk.length;
        if (written > descriptor.bytes) {
          throw const LanSyncTransportException('lan_sync_plugin_size_mismatch');
        }
        hashSink.add(chunk);
        sink.add(chunk);
      }
      await sink.close();
      final digest = hashSink.close();
      if (written != descriptor.bytes || digest != descriptor.checksum) {
        throw const LanSyncTransportException('lan_sync_plugin_hash_mismatch');
      }
      return LanSyncHttpArtifact._(descriptor, file);
    } on Object {
      await sink.close().catchError((_) {});
      if (await file.exists()) await file.delete();
      if (await directory.exists()) await directory.delete();
      rethrow;
    }
  }

  String get etag => LanSyncFileKind.plugin.etag(descriptor.checksum);

  Stream<List<int>> openRead() {
    if (_closed) throw const LanSyncTransportException('lan_sync_connection_closed');
    return _file.openRead();
  }

  Future<void> serve(HttpRequest request) async {
    if (_closed) {
      request.response.statusCode = HttpStatus.gone;
      await request.response.close();
      return;
    }
    await serveLanSyncFile(request, _file, bytes: descriptor.bytes, etag: etag);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final directory = _file.parent;
    if (await _file.exists()) await _file.delete();
    if (await directory.exists()) await directory.delete();
  }
}

final class LanSyncHttpArtifactClient {
  const LanSyncHttpArtifactClient({this.maximumAttempts = 4});

  final int maximumAttempts;

  Future<LanSyncDownload> download(
    Uri uri,
    LanSyncPluginDescriptor descriptor, {
    HttpClient? client,
    void Function(HttpClientRequest request, String contentChecksum)? authenticate,
    LanSyncArtifactVerificationProgress? onVerificationProgress,
  }) => downloadLanSyncFile(
    uri,
    kind: LanSyncFileKind.plugin,
    bytes: descriptor.bytes,
    digest: descriptor.checksum,
    maximumAttempts: maximumAttempts,
    client: client,
    authenticate: authenticate,
    onVerificationProgress: onVerificationProgress,
  );
}
