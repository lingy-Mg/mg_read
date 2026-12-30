/// Automatic Node upgrade eligibility, persisted timing and interruption recovery.
/// The clock, download streams and Runtime replies are test-owned.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/app_update/application/update_check_result.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/plugins/application/source_collection_import.dart';
import 'package:mg_read/features/plugins/application/source_plugin_transfer_gateway.dart';
import 'package:mg_read/features/plugins/application/source_update_coordinator.dart';

import '../../../core/settings/settings_testkit.dart';

void main() {
  test('interrupted downloads still honor catalog network failure backoff', () async {
    final settings = await _settings();
    var now = DateTime.utc(2026, 11, 6);
    await settings.set(AppSettingKeys.sourceUpdateCheckState, {
      'attemptedAt': now.toIso8601String(),
      'succeededAt': now.toIso8601String(),
      'failures': 2,
      'downloadPending': true,
    });
    final catalog = _Catalog()..pending.complete(const SourceCollection([]));
    final coordinator = SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: _Gateway(),
      clock: () => now,
      installed: () async => [_installed],
    );
    await coordinator.prepareAutomaticUpdates(mayContinue: () => true);
    expect(catalog.calls, 0);
    now = now.add(const Duration(minutes: 5));
    await coordinator.prepareAutomaticUpdates(mayContinue: () => true);
    expect(catalog.calls, 1);
    expect(settings.get(AppSettingKeys.sourceUpdateCheckState)['downloadPending'], false);
  });
  test('an interrupted process download retries on the next launch despite the successful catalog cadence', () async {
    final settings = await _settings();
    final catalog = _Catalog()
      ..pending.complete(
        SourceCollection([
          _update(() => Stream.value([1])),
        ]),
      );
    final firstGateway = _Gateway()..blocked = Completer<void>();
    final first = SourceUpdateCoordinator(settings: settings, catalog: catalog, gateway: firstGateway, installed: () async => [_installed]);
    final interrupted = first.prepareAutomaticUpdates(mayContinue: () => true);
    await Future<void>.delayed(Duration.zero);
    expect(firstGateway.installs, 1);
    expect(settings.get(AppSettingKeys.sourceUpdateCheckState)['downloadPending'], true);
    final nextGateway = _Gateway();
    final relaunched = SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: nextGateway,
      installed: () async => [_installed],
    );
    await relaunched.prepareAutomaticUpdates(mayContinue: () => true);
    expect(catalog.calls, 2);
    expect(nextGateway.installs, 1);
    expect(settings.get(AppSettingKeys.sourceUpdateCheckState)['downloadPending'], false);
    firstGateway.blocked!.complete();
    await interrupted;
  });
  test('idle updates share one flight and wait across navigation before installing', () async {
    final settings = await _settings();
    final catalog = _Catalog();
    final gateway = _Gateway();
    var idle = false;
    var downloads = 0;
    final update = _update(() async* {
      downloads++;
      yield [1];
    });
    final coordinator = SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: gateway,
      installed: () async => [_installed],
    );
    await coordinator.prepareAutomaticUpdates(mayContinue: () => idle);
    expect(catalog.calls, 0);
    idle = true;
    final a = coordinator.prepareAutomaticUpdates(mayContinue: () => idle);
    final b = coordinator.prepareAutomaticUpdates(mayContinue: () => idle);
    await Future<void>.delayed(Duration.zero);
    idle = false;
    catalog.pending.complete(SourceCollection([update]));
    await Future.wait([a, b]);
    expect(downloads, 0);
    expect(gateway.installs, 0);
    idle = true;
    await coordinator.prepareAutomaticUpdates(mayContinue: () => idle);
    expect(downloads, 1);
    expect(gateway.installs, 1);
    await coordinator.prepareAutomaticUpdates(mayContinue: () => idle);
    expect(downloads, 1);
    expect(catalog.calls, 1);
  });

  test('turning automatic upgrades off while verifying cancels publication without a network penalty', () async {
    final settings = await _settings();
    final gateway = _Gateway()..blocked = Completer<void>();
    final catalog = _Catalog()
      ..pending.complete(
        SourceCollection([
          _update(() => Stream.value([1])),
        ]),
      );
    final coordinator = SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: gateway,
      installed: () async => [_installed],
    );
    final installing = coordinator.prepareAutomaticUpdates(mayContinue: () => true);
    await Future<void>.delayed(Duration.zero);
    expect(gateway.installs, 1);
    await settings.set(AppSettingKeys.sourceAutoUpdateCheckEnabled, false);
    gateway.blocked!.complete();
    await installing;
    expect(coordinator.progress.paused, isTrue);
    expect(coordinator.progress.pending, 0);
    expect(settings.get(AppSettingKeys.sourceUpdateCheckState)['failures'], 0);
    await coordinator.prepareAutomaticUpdates(mayContinue: () => true);
    expect(gateway.installs, 1);
  });

  test('a manual check cannot suppress the first idle install, even when no overwrite was confirmed', () async {
    final settings = await _settings();
    final gateway = _Gateway();
    final catalog = _Catalog()
      ..pending.complete(
        SourceCollection([
          _update(() => Stream.value([1])),
        ]),
      );
    final coordinator = SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: gateway,
      installed: () async => [_installed],
    );
    expect((await coordinator.check(force: true)).status, UpdateCheckStatus.available);
    expect(gateway.installs, 0);
    expect(settings.get(AppSettingKeys.sourceUpdateCheckState)['succeededAt'], isNull);
    await coordinator.prepareAutomaticUpdates(mayContinue: () => true);
    expect(gateway.installs, 1);
    expect(settings.get(AppSettingKeys.sourceUpdateCheckState)['succeededAt'], isNotNull);
  });

  test('a successful check limits later checks for four hours but never suppresses a new launch', () async {
    final settings = await _settings();
    final catalog = _Catalog()..pending.complete(const SourceCollection([]));
    var now = DateTime.utc(2026, 11, 6);
    SourceUpdateCoordinator create() => SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: _Gateway(),
      clock: () => now,
      installed: () async => [_installed],
    );
    final coordinator = create();
    expect((await coordinator.check()).status, UpdateCheckStatus.upToDate);
    now = now.add(const Duration(hours: 3, minutes: 59));
    expect((await coordinator.check()).status, UpdateCheckStatus.skipped);
    now = now.add(const Duration(minutes: 1));
    expect((await coordinator.check()).status, UpdateCheckStatus.upToDate);
    expect((await create().check()).status, UpdateCheckStatus.upToDate);
    expect(catalog.calls, 3);
  });

  test('local development projects and synced builds never reach release planning, even with a second installed copy', () async {
    final settings = await _settings();
    final gateway = _Gateway();
    final downloads = <String>[];
    final catalog = _Catalog()
      ..pending.complete(
        SourceCollection([
          for (final id in ['source', 'local', 'replica', 'incoming'])
            _update(() async* {
              downloads.add(id);
              yield [1];
            }, id: id),
        ]),
      );
    final coordinator = SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: gateway,
      installed: () async => [
        _installed,
        _development('local'),
        _development('local', status: 'active'),
        _development('replica', status: 'disabled', active: '1.0.1-devsync.7.${'a' * 64}'),
        _development('incoming', status: 'active', pending: '1.0.1-devsync.8.${'b' * 64}'),
      ],
    );
    final manual = await coordinator.check(force: true);
    expect(manual.value!.map((item) => item.plugin.id), ['source']);
    await coordinator.prepareAutomaticUpdates(mayContinue: () => true);
    expect(gateway.planned, ['source', 'source']);
    expect(downloads, ['source']);
    expect(gateway.installs, 1);
  });

  test('development-only machines skip the repository entirely', () async {
    final settings = await _settings();
    final catalog = _Catalog()..pending.complete(const SourceCollection([]));
    final gateway = _Gateway();
    final coordinator = SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: gateway,
      installed: () async => [_development('source')],
    );
    await coordinator.prepareAutomaticUpdates(mayContinue: () => true);
    expect(catalog.calls, 0);
    expect(gateway.planned, isEmpty);
    expect(gateway.installs, 0);
  });

  test('a project taking over an ID while an update waits for idle cancels that download', () async {
    final settings = await _settings();
    final gateway = _Gateway();
    final catalog = _Catalog();
    var idle = true;
    var current = _installed;
    var downloads = 0;
    final coordinator = SourceUpdateCoordinator(settings: settings, catalog: catalog, gateway: gateway, installed: () async => [current]);
    final checking = coordinator.prepareAutomaticUpdates(mayContinue: () => idle);
    await Future<void>.delayed(Duration.zero);
    idle = false;
    catalog.pending.complete(
      SourceCollection([
        _update(() async* {
          downloads++;
          yield [1];
        }),
      ]),
    );
    await checking;
    expect(settings.get(AppSettingKeys.sourceUpdateCheckState)['downloadPending'], isTrue);
    current = _development('source');
    idle = true;
    await coordinator.prepareAutomaticUpdates(mayContinue: () => idle);
    expect(downloads, 0);
    expect(gateway.installs, 0);
    expect(settings.get(AppSettingKeys.sourceUpdateCheckState)['downloadPending'], isFalse);
    expect(settings.get(AppSettingKeys.sourceUpdateCheckState)['failures'], 0);
  });

  test('only installed Node sources without a matching pending version reach the update plan', () async {
    final settings = await _settings();
    final gateway = _Gateway();
    final downloads = <String>[];
    final catalog = _Catalog()
      ..pending.complete(
        SourceCollection([
          for (final id in ['source', 'missing', 'native', 'pending'])
            _update(() async* {
              downloads.add(id);
              yield [1];
            }, id: id),
        ]),
      );
    final coordinator = SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: gateway,
      installed: () async => [
        _installed,
        for (final id in ['native', 'pending'])
          PluginRuntimePlugin(
            activeVersion: '1.0.0',
            contentKinds: const ['novel'],
            displayName: id,
            enabled: true,
            id: id,
            name: id,
            pendingVersion: id == 'pending' ? '1.1.0' : null,
            engine: id == 'native' ? 'native' : 'node',
            status: 'active',
          ),
      ],
    );
    await coordinator.prepareAutomaticUpdates(mayContinue: () => true);
    expect(gateway.planned, ['source']);
    expect(downloads, ['source']);
    expect(gateway.installs, 1);
  });

  test('download and installation failures share escalating backoff across launches until success', () async {
    final settings = await _settings();
    var downloads = 0;
    final catalog = _Catalog()
      ..pending.complete(
        SourceCollection([
          _update(() async* {
            downloads++;
            if (downloads == 1) throw StateError('offline');
            yield [1];
          }),
        ]),
      );
    final gateway = _Gateway()..failInstall = true;
    var now = DateTime.utc(2026, 11, 6);
    SourceUpdateCoordinator create() => SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: gateway,
      clock: () => now,
      installed: () async => [_installed],
    );
    for (final (index, minutes) in [1, 5, 30].indexed) {
      await create().prepareAutomaticUpdates(mayContinue: () => true);
      expect(gateway.installs, index);
      expect(downloads, index + 1);
      final state = settings.get(AppSettingKeys.sourceUpdateCheckState);
      expect(state['failures'], index + 1);
      expect(state['succeededAt'], isNull);
      now = now.add(Duration(minutes: minutes)).subtract(const Duration(seconds: 1));
      await create().prepareAutomaticUpdates(mayContinue: () => true);
      expect(catalog.calls, index + 1);
      now = now.add(const Duration(seconds: 1));
    }
    gateway.failInstall = false;
    await create().prepareAutomaticUpdates(mayContinue: () => true);
    expect(gateway.installs, 3);
    expect(settings.get(AppSettingKeys.sourceUpdateCheckState)['failures'], 0);
  });
  test('shares checks, persists failure backoff, and manual checks bypass disabled automation', () async {
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    var now = DateTime.utc(2026, 10, 28);
    final catalog = _Catalog();
    SourceUpdateCoordinator create() => SourceUpdateCoordinator(
      settings: settings,
      catalog: catalog,
      gateway: _Gateway(),
      clock: () => now,
      installed: () async => const [
        PluginRuntimePlugin(
          activeVersion: '1.0.0',
          contentKinds: ['novel'],
          displayName: 'source',
          enabled: true,
          id: 'source',
          name: 'source',
          pendingVersion: null,
          status: 'active',
        ),
      ],
    );
    var coordinator = create();
    final a = coordinator.check();
    final b = coordinator.check();
    await Future<void>.delayed(Duration.zero);
    expect(catalog.calls, 1);
    catalog.pending.completeError(StateError('offline'));
    expect((await a).status, UpdateCheckStatus.failed);
    expect((await b).status, UpdateCheckStatus.failed);
    coordinator = create();
    expect((await coordinator.check()).status, UpdateCheckStatus.skipped);
    now = now.add(const Duration(minutes: 1));
    catalog.pending = Completer<SourceCollection>()..complete(const SourceCollection([]));
    expect((await coordinator.check()).status, UpdateCheckStatus.upToDate);
    expect(catalog.calls, 2);
    await settings.set(AppSettingKeys.sourceAutoUpdateCheckEnabled, false);
    expect((await coordinator.check()).status, UpdateCheckStatus.skipped);
    expect((await coordinator.check(force: true)).status, UpdateCheckStatus.upToDate);
    expect(catalog.calls, 3);
  });
}

final class _Catalog implements OnlineSourceCatalogReader {
  int calls = 0;
  Completer<SourceCollection> pending = Completer();
  @override
  Future<SourceCollection> loadCatalog() {
    calls++;
    return pending.future;
  }
}

final class _Gateway implements SourcePluginTransferGateway {
  int installs = 0;
  bool failInstall = false;
  final planned = <String>[];
  Completer<void>? blocked;
  @override
  Future<List<PluginTransferImportResult>?> installUpdates(
    List<({PluginTransferArtifact artifact, Stream<List<int>> bytes})> artifacts, {
    required bool Function() canActivate,
  }) async {
    installs++;
    if (blocked != null) await blocked!.future;
    for (final input in artifacts) {
      await input.bytes.drain<void>();
    }
    if (!canActivate()) return null;
    return [
      for (final input in artifacts)
        PluginTransferImportResult(
          pluginId: input.artifact.pluginId,
          status: failInstall ? PluginTransferImportStatus.failed : PluginTransferImportStatus.installed,
          version: input.artifact.version,
        ),
    ];
  }

  @override
  Future<List<PluginTransferPlanItem>> plan(List<PluginTransferArtifact> artifacts) async {
    planned.addAll(artifacts.map((artifact) => artifact.pluginId));
    return [
      for (final artifact in artifacts)
        PluginTransferPlanItem(
          action: PluginTransferPlanAction.upgrade,
          pluginId: artifact.pluginId,
          receiverVersion: '1.0.0',
          version: artifact.version,
        ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<AppSettingsManager> _settings() async {
  final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
  await settings.initialize();
  addTearDown(settings.close);
  return settings;
}

PluginRuntimePlugin _development(String id, {String status = 'development', String active = '1.0.0', String? pending}) =>
    PluginRuntimePlugin(
      activeVersion: active,
      contentKinds: const ['novel'],
      displayName: id,
      enabled: status != 'disabled',
      id: id,
      name: id,
      pendingVersion: pending,
      status: status,
    );

const _installed = PluginRuntimePlugin(
  activeVersion: '1.0.0',
  contentKinds: ['novel'],
  displayName: 'source',
  enabled: true,
  id: 'source',
  name: 'source',
  pendingVersion: null,
  status: 'active',
);

SourceCollectionPlugin _update(Stream<List<int>> Function() openBytes, {String id = 'source'}) => SourceCollectionPlugin(
  id: id,
  name: id,
  version: '1.1.0',
  format: 'singleFile',
  byteLength: 1,
  checksum: '00000000',
  openBytes: openBytes,
);
