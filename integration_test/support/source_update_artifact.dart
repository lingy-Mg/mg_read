import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

/// Reads fixture identity for the transfer request. Core verifies the artifact.
Future<({PluginTransferArtifact artifact, Stream<List<int>> bytes})> readSourceUpdateArtifact(String path) async {
  final bytes = await File(path).readAsBytes();
  final text = utf8.decode(bytes).replaceAll('\r\n', '\n');
  const currentPrefix = '/* @mgread-plugin-v2\n';
  const sourcePrefix = '/* @mgread-source-v1\n';
  const legacyPrefix = '// @mgread-plugin-v1 ';
  final String json;
  final direct = text.startsWith(sourcePrefix);
  if (direct || text.startsWith(currentPrefix)) {
    final prefix = direct ? sourcePrefix : currentPrefix;
    final end = text.indexOf('\n*/\n', prefix.length);
    if (end < 0) throw const FormatException('Incomplete plugin metadata');
    json = text.substring(prefix.length, end);
  } else if (text.startsWith(legacyPrefix)) {
    final end = text.indexOf('\n', legacyPrefix.length);
    if (end < 0) throw const FormatException('Incomplete plugin metadata');
    final encoded = text.substring(legacyPrefix.length, end);
    json = utf8.decode(base64Url.decode(base64Url.normalize(encoded)));
  } else {
    throw const FormatException('Unsupported single-file plugin format');
  }
  final metadata = jsonDecode(json) as Map<String, dynamic>;
  final descriptor = direct ? metadata : metadata['descriptor'] as Map<String, dynamic>;
  final source = direct ? descriptor : descriptor['mgread'] as Map<String, dynamic>;
  return (
    artifact: PluginTransferArtifact(
      bytes: bytes.length,
      checksum: getCrc32(bytes).toRadixString(16).padLeft(8, '0'),
      pluginId: source['id'] as String,
      version: descriptor['version'] as String,
      format: PluginArtifactFormat.singleFile,
      provenance: PluginArtifactProvenance.installed,
      developmentFingerprint: null,
      developmentRevision: null,
    ),
    bytes: Stream.value(bytes),
  );
}
