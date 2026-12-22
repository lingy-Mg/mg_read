// Test transport only. Flutter method envelopes pass through without replacing
// WebView2 responses. The profile and allowed URLs belong to this one test.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const bookPlugin = 'org.mgread.webview-book-check';
const alicePlugin = 'org.mgread.aisishuwu';
const _catalog = 'https://standardebooks.org/ebooks/lewis-carroll/alices-adventures-in-wonderland/john-tenniel/text';
const _channel = 'mgread_plugin_runtime/browser_session';
const _codec = StandardMethodCodec();

class BookWebViewPipe {
  BookWebViewPipe._(this._process, this._root, this._pluginId) {
    _process.stdout.listen(
      _onBytes,
      onDone: () {
        for (final response in _requests.values) {
          response.completeError(StateError('WebView2 test pipe closed'));
        }
        _requests.clear();
      },
    );
    _process.stderr.transform(utf8.decoder).listen(stderr.write);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(_channel, _send);
  }
  static Future<BookWebViewPipe> start(Directory root, {required String pluginId}) async {
    final build = Directory('build/windows/x64').absolute;
    final executable = File.fromUri(build.uri.resolve('plugins/mgread_plugin_runtime/Release/mgread_browser_thread_test.exe'));
    final dll = Directory.fromUri(build.uri.resolve('runner/Release/'));
    final process = await Process.start(
      executable.path,
      ['--book-pipe'],
      environment: {'PATH': '${dll.path};${Platform.environment['PATH']}'},
    );
    return BookWebViewPipe._(process, root, pluginId);
  }

  final Process _process;
  final Directory _root;
  final String _pluginId;
  final _chapterByUrl = <String, String>{};
  String? _secondUrl;
  final _requests = <int, Completer<ByteData>>{};
  var _id = 0;
  var _bytes = Uint8List(0);
  final chapters = <String, String>{};
  final visits = <String>[];
  final secondStarted = Completer<void>();
  final resumeSecond = Completer<void>();
  int created = 0;
  int disposed = 0;
  final disposalAcknowledged = Completer<void>();
  int visibilityChecks = 0;
  bool _closed = false;

  void configureChapters(List<String> ids) {
    for (final id in ids) {
      final String url;
      if (_pluginId == alicePlugin) {
        final match = RegExp(r'^chapter:read:(\d+)$').firstMatch(id);
        if (match == null) throw StateError('Invalid Alice chapter id');
        url = 'https://www.alicesw.com/read/${match[1]}';
      } else {
        if (!RegExp(r'^chapter-\d+$').hasMatch(id)) throw StateError('Invalid chapter id');
        url = '$_catalog/$id';
      }
      if (_chapterByUrl.containsKey(url)) throw StateError('Duplicate chapter');
      _chapterByUrl[url] = id;
      if (id == ids[1]) _secondUrl = url;
    }
  }

  void _onBytes(List<int> chunk) {
    final bytes = Uint8List(_bytes.length + chunk.length)
      ..setAll(0, _bytes)
      ..setAll(_bytes.length, chunk);
    _bytes = bytes;
    while (_bytes.length >= 8) {
      final frame = ByteData.sublistView(_bytes);
      final id = frame.getUint32(0, Endian.little);
      final length = frame.getUint32(4, Endian.little);
      if (_bytes.length < length + 8) return;
      final body = ByteData.sublistView(_bytes, 8, length + 8);
      _bytes = Uint8List.sublistView(_bytes, 8 + length);
      _requests.remove(id)!.complete(body);
    }
  }

  Future<ByteData?> _send(ByteData? bytes) async {
    final call = _codec.decodeMethodCall(bytes!);
    final args = call.arguments as Map;
    if (call.method == 'show') throw StateError('Foreground request denied');
    if (call.method == 'create') {
      final path = Directory(args['profilePath'] as String).absolute.path;
      if (args['pluginId'] != _pluginId || !path.startsWith(_root.absolute.path + Platform.pathSeparator)) {
        throw StateError('Unexpected WebView2 profile');
      }
      created++;
    }
    if (call.method == 'load') {
      final url = args['url'] as String;
      final chapter = _pluginId == bookPlugin && url == _catalog ? 'text' : _chapterByUrl[url];
      if (chapter == null) throw StateError('Unexpected navigation');
      visits.add(chapter);
      stdout.writeln('WebView2 loading ${visits.last}');
    }
    final id = ++_id;
    final response = _requests[id] = Completer<ByteData>();
    final frame = ByteData(8)
      ..setUint32(0, id, Endian.little)
      ..setUint32(4, bytes.lengthInBytes, Endian.little);
    _process.stdin
      ..add(frame.buffer.asUint8List())
      ..add(Uint8List.sublistView(bytes));
    final reply = await response.future.timeout(const Duration(seconds: 40));
    Object? result;
    try {
      result = _codec.decodeEnvelope(reply);
    } on PlatformException catch (error) {
      stdout.writeln('WebView2 ${call.method} failed: ${error.code}');
      return reply;
    }
    if (call.method == 'dispose') {
      disposed++;
      disposalAcknowledged.complete();
    }
    if (call.method == 'isVisible') {
      visibilityChecks++;
      expect(result, false);
    }
    if (call.method == 'load' && args['url'] == _secondUrl && !secondStarted.isCompleted) {
      // Hold only the acknowledgement after native Navigate, so the real
      // prefetch is still subscribed when the download workers enter.
      secondStarted.complete();
      await resumeSecond.future.timeout(const Duration(seconds: 10));
    }
    if (call.method == 'executeScript' && result is String && result.startsWith('"{')) {
      final encoded = jsonDecode(result);
      if (encoded is String && encoded.startsWith('{"ok":true,')) {
        final value = jsonDecode(encoded)['response']?['value'];
        if (value is Map && value['text'] is String) {
          final alice = _pluginId == alicePlugin;
          final chapter = alice ? _chapterByUrl[value['url']] : value['chapterId'];
          final raw = value['text'] as String;
          final text = alice ? raw.trim() : raw;
          if (text.isEmpty) return reply;
          if (chapter is! String || chapter != visits.last) throw StateError('Wrong page returned');
          chapters[chapter] = sha256.convert(utf8.encode(text)).toString();
          stdout.writeln('WebView2 read $chapter ${text.length} characters');
        }
      }
    }
    return reply;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(_channel, null);
    if (!resumeSecond.isCompleted) resumeSecond.complete();
    await _process.stdin.close();
    final code = await _process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _process.kill();
        return -1;
      },
    );
    expect(code, 0);
  }
}
