/// Source-collection contract tests for ZIP validation and import selection.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/features/plugins/application/plugin_runtime_models.dart';
import 'package:mg_read/features/plugins/application/source_collection_import.dart';

void main() {
  test('selection is lazy, prefetch honors idle admission and closing cancels pending inputs', () async {
    var idle = false;
    final streams = <String, StreamController<List<int>>>{};
    final candidates = [
      for (final id in ['first', 'next', 'third', 'fourth'])
        SourceCollectionCandidate(
          plan: _plan(id, '1.0.0', PluginTransferPlanAction.missing),
          plugin: _plugin(
            id,
            '1.0.0',
            openBytes: () {
              final controller = StreamController<List<int>>();
              streams[id] = controller;
              return controller.stream;
            },
          ),
        ),
    ];
    final selection = sourceCollectionSelection(candidates, {for (final item in candidates) item.plugin.id});
    expect(selection!.artifacts, hasLength(4));
    final failures = <String>[];
    final downloads = SourcePluginDownloads(
      candidates.map((item) => item.plugin),
      mayStart: () => idle,
      onFailure: (id, error) => failures.add(id),
    );
    addTearDown(downloads.close);
    await expectLater(downloads.take('first'), throwsA(isA<SourcePluginDownloadDeferred>()));
    expect(streams, isEmpty);
    idle = true;
    final first = downloads.take('first');
    expect(streams.keys, ['first', 'next', 'third']);
    streams['first']!.add([1, 2, 3]);
    await streams['first']!.close();
    expect(await first, [1, 2, 3]);
    idle = false;
    final next = expectLater(downloads.take('next'), throwsA(isA<SourcePluginDownloadDeferred>()));
    expect(streams, isNot(contains('fourth')));
    downloads.close();
    await next;
    expect(streams.values.every((controller) => !controller.hasListener), isTrue);
    for (final controller in streams.values) {
      await controller.close();
    }
    expect(failures, isEmpty, reason: 'Pausing or closing a download is not a failed request.');
  });

  test('a large file occupies the prefetch window alone and a malformed stream cannot exceed its declaration', () async {
    final started = <String>[];
    final downloads = SourcePluginDownloads(
      [_plugin('large', '1.0.0', byteLength: 9 * 1024 * 1024), _plugin('overflow', '1.0.0', byteLength: 2), _plugin('valid', '1.0.0')],
      onProgress: (id, received) {
        if (received == 0) started.add(id);
      },
    );
    addTearDown(downloads.close);
    await expectLater(downloads.take('large'), throwsA(isA<SourceCollectionImportException>()));
    expect(started, ['large']);
    await expectLater(downloads.take('overflow'), throwsA(isA<SourceCollectionImportException>()));
    expect(await downloads.take('valid'), [1, 2, 3]);
  });

  test('parses single-file and archive Node entries and creates Runtime descriptors', () async {
    final bytes = _collection(<_Entry>[
      _Entry(id: 'org.example.a', version: '1.2.3', name: '来源 A', format: 'singleFile', content: utf8.encode('export default {};')),
      _Entry(id: 'org.example.b', version: '2.0.0', name: '来源 B', format: 'archive', content: utf8.encode('zip bytes')),
    ]);

    final parsed = parseSourceCollection(bytes);

    expect(parsed.plugins, hasLength(2));
    expect(parsed.plugins[0].artifact.format, PluginArtifactFormat.singleFile);
    expect(parsed.plugins[1].artifact.format, PluginArtifactFormat.archive);
    expect(parsed.plugins[0].artifact.engine, PluginEngine.node);
    expect(parsed.plugins[0].artifact.checksum, matches(RegExp(r'^[a-f0-9]{8}$')));
    expect(parsed.plugins[0].artifact.bytes, parsed.plugins[0].byteLength);
    expect(await parsed.plugins[0].openBytes().expand((chunk) => chunk).toList(), utf8.encode('export default {};'));
  });

  test('accepts an optional empty plugins directory entry', () {
    final parsed = parseSourceCollection(_collection(<_Entry>[_Entry(id: 'org.example.a')], includePluginsDirectory: true));
    expect(parsed.plugins, hasLength(1));
    expect(parsed.plugins.single.contentKinds, isEmpty);
    expect(parsed.plugins.single.r18, isNull);
  });

  test('preserves classification and rejects malformed metadata', () {
    final classified = _Entry(
      id: 'org.example.a',
      metadata: {
        'contentKinds': ['manga', 'video'],
        'r18': true,
      },
    );
    final plugin = parseSourceCollection(_collection([classified], schemaVersion: 2)).plugins.single;
    expect(plugin.contentKinds, ['manga', 'video']);
    expect(plugin.r18, isTrue);
    for (final metadata in <Map<String, Object?>>[
      {
        'contentKinds': ['unknown'],
      },
      {
        'contentKinds': ['audio', 'audio'],
      },
      {'contentKinds': 'novel'},
      {'r18': 'false'},
      {'r18': null},
    ]) {
      expect(
        () => parseSourceCollection(_collection([_Entry(id: 'org.example.a', metadata: metadata)])),
        throwsA(isA<SourceCollectionImportException>()),
      );
    }
  });

  test('rejects path mismatch, duplicate IDs and SHA-256 mismatch', () {
    expect(
      () => parseSourceCollection(_collection(<_Entry>[_Entry(id: 'org.example.a', pathOverride: 'plugins/../escape.mgplugin.js')])),
      throwsA(isA<SourceCollectionImportException>()),
    );
    expect(
      () => parseSourceCollection(_collection(<_Entry>[_Entry(id: 'org.example.a'), _Entry(id: 'org.example.a', version: '2.0.0')])),
      throwsA(isA<SourceCollectionImportException>()),
    );
    expect(
      () => parseSourceCollection(_collection(<_Entry>[_Entry(id: 'org.example.a', shaOverride: List<String>.filled(64, '0').join())])),
      throwsA(isA<SourceCollectionImportException>()),
    );
  });

  test('prechecks entry count before reading payloads', () {
    final archive = Archive();
    archive.addFile(ArchiveFile.bytes('manifest.json', utf8.encode('{}')));
    for (var index = 0; index <= sourceCollectionMaxPlugins + 1; index++) {
      archive.addFile(ArchiveFile.bytes('extra-$index', <int>[1]));
    }
    final zipped = ZipEncoder().encodeBytes(archive);

    expect(() => parseSourceCollection(zipped), throwsA(isA<SourceCollectionImportException>()));
  });

  test('plan selection requires explicit replacement and blocks downgrades', () {
    final collection = SourceCollection(<SourceCollectionPlugin>[
      _plugin('org.example.new', '1.0.0'),
      _plugin('org.example.same', '1.0.0'),
      _plugin('org.example.upgrade', '2.0.0'),
      _plugin('org.example.downgrade', '1.0.0'),
    ]);
    final candidates = planSourceCollection(
      collection: collection,
      plan: <PluginTransferPlanItem>[
        _plan('org.example.new', '1.0.0', PluginTransferPlanAction.missing),
        _plan('org.example.same', '1.0.0', PluginTransferPlanAction.same, receiver: '1.0.0'),
        _plan('org.example.upgrade', '2.0.0', PluginTransferPlanAction.upgrade, receiver: '1.0.0'),
        _plan('org.example.downgrade', '1.0.0', PluginTransferPlanAction.receiverNewer, receiver: '2.0.0'),
      ],
      installed: <PluginRuntimePlugin>[
        _installed('org.example.same', '1.0.0'),
        _installed('org.example.upgrade', '1.0.0'),
        _installed('org.example.downgrade', '2.0.0'),
      ],
    );

    expect(candidates.map((item) => item.canImport), <bool>[true, true, true, false]);
    expect(sourceCollectionAvailableUpdates(candidates).map((item) => item.plugin.id), <String>['org.example.upgrade']);
    expect(sourceCollectionSelection(candidates, <String>{'org.example.new'}), isNotNull);
    expect(sourceCollectionSelection(candidates, <String>{'org.example.same'})!.forceUpgradePluginIds, <String>{'org.example.same'});
    expect(() => sourceCollectionSelection(candidates, <String>{'org.example.downgrade'}), throwsA(isA<SourceCollectionImportException>()));
  });
}

SourceCollectionPlugin _plugin(String id, String version, {Stream<List<int>> Function()? openBytes, int? byteLength}) {
  final bytes = Uint8List.fromList(<int>[1, 2, 3]);
  return SourceCollectionPlugin(
    id: id,
    name: id,
    version: version,
    format: 'singleFile',
    byteLength: byteLength ?? bytes.length,
    checksum: getCrc32(bytes).toRadixString(16).padLeft(8, '0'),
    openBytes: openBytes ?? () => Stream<List<int>>.value(bytes),
  );
}

PluginTransferPlanItem _plan(String id, String version, PluginTransferPlanAction action, {String? receiver}) =>
    PluginTransferPlanItem(action: action, pluginId: id, receiverVersion: receiver, version: version);

PluginRuntimePlugin _installed(String id, String version) => PluginRuntimePlugin(
  activeVersion: version,
  contentKinds: const <String>[],
  displayName: id,
  enabled: true,
  id: id,
  name: id,
  pendingVersion: null,
  status: 'active',
);

class _Entry {
  _Entry({
    required this.id,
    this.version = '1.0.0',
    this.name = '来源',
    this.format = 'singleFile',
    List<int>? content,
    this.pathOverride,
    this.shaOverride,
    this.metadata = const {},
  }) : content = Uint8List.fromList(content ?? <int>[1, 2, 3]);

  final String id;
  final String version;
  final String name;
  final String format;
  final Uint8List content;
  final String? pathOverride;
  final String? shaOverride;
  final Map<String, Object?> metadata;
}

Uint8List _collection(List<_Entry> entries, {bool includePluginsDirectory = false, int schemaVersion = 1}) {
  final zip = Archive();
  if (includePluginsDirectory) zip.addFile(ArchiveFile.directory('plugins/'));
  final rows = <Map<String, Object?>>[];
  for (final entry in entries) {
    final suffix = entry.format == 'archive' ? '.mgplugin' : '.mgplugin.js';
    final path = entry.pathOverride ?? 'plugins/${entry.id}-${entry.version}$suffix';
    zip.addFile(ArchiveFile.bytes(path, entry.content));
    rows.add(<String, Object?>{
      'id': entry.id,
      'name': entry.name,
      'version': entry.version,
      'format': entry.format,
      'path': path,
      'bytes': entry.content.length,
      'sha256': entry.shaOverride ?? sha256.convert(entry.content).toString(),
      ...entry.metadata,
    });
  }
  zip.addFile(
    ArchiveFile.bytes(
      'manifest.json',
      utf8.encode(jsonEncode(<String, Object?>{'format': 'mgread-source-collection', 'schemaVersion': schemaVersion, 'plugins': rows})),
    ),
  );
  return Uint8List.fromList(ZipEncoder().encodeBytes(zip));
}
