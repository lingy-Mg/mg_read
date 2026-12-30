/// Online metadata parsing must not download payloads to classify sources.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/plugins/application/source_collection_import.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

void main() {
  test('online prefetch reports HTTP chunks, verifies each file before release and shares one client per batch', () async {
    final clients = <_LocalCatalogClient>[];
    final payload = [1, 2, 3];
    final metadata = {'sha256': sha256.convert(payload).toString(), 'crc32': getCrc32(payload).toRadixString(16).padLeft(8, '0')};
    final rows = [
      _row('first', metadata),
      _row('badSha', {...metadata, 'sha256': '0' * 64}),
      _row('badCrc', {...metadata, 'crc32': '00000000'}),
      _row('last', metadata),
    ];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final release = Completer<void>();
    final requests = <String>[];
    server.listen((request) async {
      final response = request.response;
      if (request.uri.path == '/catalog.json') {
        response.write(jsonEncode({'format': 'mgread-online-plugin-catalog', 'schemaVersion': 2, 'plugins': rows}));
      } else {
        final id = request.uri.pathSegments.last.split('.').first;
        requests.add(id);
        response.contentLength = payload.length;
        response.bufferOutput = false;
        if (id == 'first') {
          response.add(payload.take(1).toList());
          await response.flush();
          await release.future;
          response.add(payload.skip(1).toList());
        } else {
          response.add(payload);
        }
      }
      await response.close();
    });
    final catalog = await OnlineSourceCatalogService(
      httpClientFactory: () async {
        final client = _LocalCatalogClient(server.port);
        clients.add(client);
        return client;
      },
      catalogUri: Uri.parse('http://127.0.0.1:${server.port}/catalog.json'),
    ).loadCatalog();
    final firstChunk = Completer<void>();
    final verifying = <String>[];
    final failures = <String, Object>{};
    final bothInvalidChecked = Completer<void>();
    final ready = <String>[];
    final events = <String>[];
    final downloads = SourcePluginDownloads(
      catalog.plugins,
      onProgress: (id, received) {
        if (id != 'first') return;
        events.add('$received');
        if (received == 1) firstChunk.complete();
      },
      onVerifying: (id) {
        verifying.add(id);
        if (id == 'first') events.add('verifying');
      },
      onFailure: (id, error) {
        failures[id] = error;
        if (failures.length == 2) bothInvalidChecked.complete();
      },
      onReady: (id) {
        ready.add(id);
        if (id == 'first') events.add('ready');
      },
    );
    addTearDown(downloads.close);
    expect(requests, isEmpty);
    final first = downloads.take('first');
    await Future.wait([firstChunk.future, bothInvalidChecked.future]).timeout(
      const Duration(seconds: 5),
      onTimeout: () => fail('HTTP progress stalled with requests $requests, events $events and verified entries $verifying'),
    );
    expect(requests, unorderedEquals(['first', 'badSha', 'badCrc']));
    expect(verifying, unorderedEquals(['badSha', 'badCrc']));
    expect(failures.keys, unorderedEquals(['badSha', 'badCrc']));
    expect(failures.values, everyElement(isA<SourceCollectionImportException>().having((e) => e.message, 'message', contains('校验值'))));
    expect(ready, isEmpty);
    expect(events, ['0', '1']);
    release.complete();
    expect(await first, payload);
    expect(events, ['0', '1', '3', 'verifying', 'ready']);
    for (final id in ['badSha', 'badCrc']) {
      await expectLater(downloads.take(id), throwsA(same(failures[id])));
    }
    expect(await downloads.take('last'), payload);
    expect(ready, ['first', 'last']);
    downloads.close();
    await Future<void>.delayed(Duration.zero);
    expect(clients, hasLength(2));
    expect(clients.every((client) => client.closed), isTrue);
    expect(await catalog.plugins.last.openBytes().single, payload);
    expect(clients, hasLength(3), reason: 'Reopening a stale catalog must sample the current proxy again.');
    expect(clients.last.closed, isTrue);
  });

  test('online catalog reports the Runtime batch limit independently of the ZIP cap', () async {
    final rows = [
      for (var i = 0; i < maxPluginTransferBatchBytes ~/ maxPluginTransferBytes; i++)
        _row('plugin$i', {
          'bytes': maxPluginTransferBytes,
          'contentKinds': ['audio'],
        }),
    ];
    expect((await _load(rows)).plugins, hasLength(rows.length));
    rows.add(
      _row('extra', {
        'bytes': 1,
        'contentKinds': ['audio'],
      }),
    );
    await expectLater(
      _load(rows),
      throwsA(
        isA<SourceCollectionImportException>().having(
          (e) => e.message,
          'message',
          contains('${maxPluginTransferBatchBytes ~/ (1024 * 1024)} MiB'),
        ),
      ),
    );
  });

  test('online catalog preserves kinds and explicit R18 flags without opening payloads', () async {
    final collection = await _load([
      _row('mixed', {
        'contentKinds': ['manga', 'video'],
        'r18': true,
      }),
      _row('music', {
        'contentKinds': ['audio'],
        'r18': false,
      }),
    ]);
    expect(collection.plugins.first.contentKinds, ['manga', 'video']);
    expect(collection.plugins.first.r18, isTrue);
    expect(collection.plugins.last.contentKinds, ['audio']);
    expect(collection.plugins.last.r18, isFalse);
  });

  test('legacy online entries remain unclassified', () async {
    final collection = await _load([_row('legacy', {})], schemaVersion: 1);
    expect(collection.plugins.single.contentKinds, isEmpty);
    expect(collection.plugins.single.r18, isNull);
  });

  test('online catalog rejects malformed classification', () async {
    for (final metadata in <Map<String, Object?>>[
      {
        'contentKinds': ['unknown'],
      },
      {'contentKinds': []},
      {
        'contentKinds': ['audio', 'audio'],
      },
      {'contentKinds': 'novel'},
      {'r18': 'false'},
      {'r18': null},
    ]) {
      await expectLater(_load([_row('invalid', metadata)]), throwsA(isA<SourceCollectionImportException>()));
    }
  });
}

/// Tests exercise the real response stream without relaxing GitHub URL checks.
final class _LocalCatalogClient implements HttpClient {
  _LocalCatalogClient(this.port);
  final int port;
  final _client = HttpClient()..findProxy = (_) => 'DIRECT';
  bool closed = false;

  @override
  Future<HttpClientRequest> getUrl(Uri url) => _client.getUrl(Uri.http('127.0.0.1:$port', url.path));

  @override
  void close({bool force = false}) {
    closed = true;
    _client.close(force: force);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, Object?> _row(String id, Map<String, Object?> metadata) => {
  'id': id,
  'name': id,
  'version': '1.0.0',
  'format': 'singleFile',
  'path': 'plugins/$id.mgplugin.js',
  'url': 'https://github.com/lingy-Mg/mg_read/releases/download/source-catalog/$id.mgplugin.js',
  'bytes': 3,
  'crc32': '00000000',
  'sha256': '0' * 64,
  ...metadata,
};

Future<SourceCollection> _load(List<Map<String, Object?>> rows, {int schemaVersion = 2}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var requests = 0;
  final subscription = server.listen((request) async {
    requests++;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({'format': 'mgread-online-plugin-catalog', 'schemaVersion': schemaVersion, 'plugins': rows}));
    await request.response.close();
  });
  try {
    return await OnlineSourceCatalogService(
      httpClientFactory: () async => HttpClient(),
      catalogUri: Uri.parse('http://127.0.0.1:${server.port}/catalog.json'),
    ).loadCatalog();
  } finally {
    await subscription.cancel();
    await server.close(force: true);
    expect(requests, 1, reason: 'Classification reads only catalog metadata.');
  }
}
