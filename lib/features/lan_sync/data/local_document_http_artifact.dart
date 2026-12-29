/// Temporary, range-readable local-book payload for paired LAN sessions.
///
/// Local originals use SHA-256 and a 256 MiB limit, separate from plugin
/// artifacts. The temporary file is deleted when its owning session closes.
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

import 'package:mg_read/features/lan_sync/data/lan_sync_http_client.dart';
import 'package:mg_read/features/lan_sync/data/lan_sync_http_file.dart';
import 'package:mg_read/features/lan_sync/domain/lan_sync_models.dart';

final class LanSyncLocalDocumentHttpArtifact {
  LanSyncLocalDocumentHttpArtifact._(this.descriptor, this._file, {required this.cover});

  final LanSyncLocalDocumentDescriptor descriptor;
  final bool cover;
  final File _file;
  bool _closed = false;

  int get bytes => cover ? descriptor.coverBytes! : descriptor.originalBytes;
  String get sha256 => cover ? descriptor.coverSha256! : descriptor.rawSha256;

  static Future<LanSyncLocalDocumentHttpArtifact> materialize(
    LanSyncLocalDocumentDescriptor descriptor,
    Stream<List<int>> bytes, {
    bool cover = false,
  }) async {
    final expectedBytes = cover ? descriptor.coverBytes : descriptor.originalBytes;
    final expectedSha256 = cover ? descriptor.coverSha256 : descriptor.rawSha256;
    final maximumBytes = cover ? lanSyncMaxLocalCoverBytes : lanSyncMaxLocalDocumentBytes;
    if (expectedBytes == null || expectedSha256 == null || expectedBytes <= 0 || expectedBytes > maximumBytes) {
      throw const LanSyncTransportException('lan_sync_local_document_too_large');
    }
    final directory = await Directory.systemTemp.createTemp('mgread-lan-local-');
    final file = File('${directory.path}${Platform.pathSeparator}original.bin');
    final sink = file.openWrite();
    var written = 0;
    var pendingBytes = 0;
    final digestSink = _DigestSink();
    var hasherClosed = false;
    final hasher = crypto.sha256.startChunkedConversion(digestSink);
    try {
      await for (final chunk in bytes.timeout(const Duration(seconds: 30))) {
        written += chunk.length;
        if (written > expectedBytes || written > maximumBytes) {
          throw const LanSyncTransportException('lan_sync_local_document_size_mismatch');
        }
        hasher.add(chunk);
        sink.add(chunk);
        pendingBytes += chunk.length;
        if (pendingBytes >= 256 * 1024) {
          await sink.flush();
          pendingBytes = 0;
        }
      }
      await sink.close();
      hasher.close();
      hasherClosed = true;
      if (written != expectedBytes || digestSink.value?.toString() != expectedSha256) {
        throw const LanSyncTransportException('lan_sync_local_document_hash_mismatch');
      }
      return LanSyncLocalDocumentHttpArtifact._(descriptor, file, cover: cover);
    } on Object {
      if (!hasherClosed) hasher.close();
      await sink.close().catchError((_) {});
      if (await file.exists()) await file.delete();
      if (await file.parent.exists()) await file.parent.delete(recursive: true);
      rethrow;
    }
  }

  String get etag => LanSyncFileKind.document.etag(sha256);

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
    await serveLanSyncFile(request, _file, bytes: bytes, etag: etag);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final directory = _file.parent;
    if (await _file.exists()) await _file.delete();
    if (await directory.exists()) await directory.delete(recursive: true);
  }
}

final class LanSyncLocalDocumentHttpClient {
  const LanSyncLocalDocumentHttpClient({this.maximumAttempts = 4});

  final int maximumAttempts;

  Future<LanSyncDownload> download(
    Uri uri,
    LanSyncLocalDocumentDescriptor descriptor, {
    HttpClient? client,
    void Function(HttpClientRequest request, String contentChecksum)? authenticate,
    bool cover = false,
  }) async {
    final expectedBytes = cover ? descriptor.coverBytes : descriptor.originalBytes;
    final expectedSha256 = cover ? descriptor.coverSha256 : descriptor.rawSha256;
    final maximumBytes = cover ? lanSyncMaxLocalCoverBytes : lanSyncMaxLocalDocumentBytes;
    if (expectedBytes == null || expectedSha256 == null || expectedBytes <= 0 || expectedBytes > maximumBytes) {
      throw const LanSyncTransportException('lan_sync_local_document_invalid');
    }
    return downloadLanSyncFile(
      uri,
      kind: LanSyncFileKind.document,
      bytes: expectedBytes,
      digest: expectedSha256,
      maximumAttempts: maximumAttempts,
      client: client,
      authenticate: authenticate,
    );
  }
}

/// A gateway may skip either stream. Release both downloads even when opening
/// the original failed after its cover was received.
Future<void> discardLocalDocumentStream(Stream<List<int>>? stream, {Stream<List<int>>? cover}) async {
  await Future.wait([if (stream is LanSyncDownload) stream.dispose(), if (cover is LanSyncDownload) cover.dispose()]);
}

final class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}
