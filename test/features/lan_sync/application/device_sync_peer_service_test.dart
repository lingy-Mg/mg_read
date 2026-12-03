/// Shared host lifecycle without paired sync devices; no media or sync payloads.
library;

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/lan_sync/application/device_sync_controller.dart';
import 'package:mg_read/features/lan_sync/application/device_identity_store.dart';
import 'package:mg_read/features/lan_sync/application/paired_device_repository.dart';
import 'package:mg_read/features/lan_sync/application/lan_peer_service.dart';
import 'package:mg_read/features/lan_sync/application/lan_sync_network_environment.dart';
import 'package:mg_read/features/lan_sync/application/lan_sync_preference.dart';
import 'package:mg_read/features/lan_sync/data/lan_sync_transport.dart';
import 'package:mg_read/features/lan_sync/domain/paired_device_models.dart';

import '../../../core/settings/settings_testkit.dart';

void main() {
  test('saved disabled preference skips network checks across restart and resumes when enabled', () async {
    final store = FakeSettingsStore();
    final previousSettings = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    await previousSettings.initialize();
    final previousContainer = ProviderContainer(overrides: [lanSyncSettingsProvider.overrideWithValue(previousSettings)]);
    expect(previousContainer.read(lanSyncEnabledProvider), isTrue);
    await previousContainer.read(lanSyncEnabledProvider.notifier).setEnabled(false);
    previousContainer.dispose();
    await previousSettings.close();

    final settings = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    await settings.initialize();
    final network = _Network();
    final hostObserver = _Service()..enabled = false;
    final peer = PairedDevice(
      autoSync: true,
      createdAtUtc: DateTime.utc(2026),
      deviceId: 'saved_sync_peer_12345',
      label: '已配对设备',
      mode: PairedSyncMode.bidirectional,
      platform: PairedDevicePlatform.windows,
      syncBookshelf: true,
      syncPlugins: true,
    );
    final container = ProviderContainer(
      overrides: [
        lanSyncSettingsProvider.overrideWithValue(settings),
        lanSyncNetworkEnvironmentProvider.overrideWithValue(network),
        lanPeerServiceProvider.overrideWithValue(hostObserver),
        pairedDeviceRepositoryProvider.overrideWithValue(_Devices([peer])),
        deviceIdentityStoreProvider.overrideWithValue(_Identity()),
      ],
    );
    final controller = container.read(deviceSyncControllerProvider.notifier);
    addTearDown(() async {
      await controller.stop();
      container.dispose();
      await settings.close();
    });

    expect(container.read(lanSyncEnabledProvider), isFalse);
    await controller.start();
    await controller.syncAvailablePeers(pushChanges: true);
    await controller.syncNow(peer.deviceId);
    await controller.beginPairing();
    expect(network.checks, 0);
    expect(hostObserver.port, isNull);

    await container.read(lanSyncEnabledProvider.notifier).setEnabled(true);
    await controller.start();
    expect(network.checks, 1);
    expect(container.read(deviceSyncControllerProvider).devices.single.deviceId, peer.deviceId);
    expect(container.read(deviceSyncControllerProvider).started, isTrue);

    network.available = true;
    await controller.reloadDevices();
    expect(hostObserver.port, isNotNull);
    await container.read(lanSyncEnabledProvider.notifier).setEnabled(false);
    await controller.reloadDevices();
    expect(hostObserver.port, isNull);
  });

  test('TV host starts before sync and remains reachable while sync is paused', () async {
    final service = _Service();
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    final container = ProviderContainer(
      overrides: [
        lanSyncSettingsProvider.overrideWithValue(settings),
        lanPeerServiceProvider.overrideWithValue(service),
        pairedDeviceRepositoryProvider.overrideWithValue(_Devices()),
        deviceIdentityStoreProvider.overrideWithValue(_Identity()),
      ],
    );
    final controller = container.read(deviceSyncControllerProvider.notifier);
    addTearDown(() async {
      await controller.stop();
      container.dispose();
      await settings.close();
    });
    await controller.setReceiverHostRequested(true);
    expect(service.port, isNotNull);
    expect(container.read(deviceSyncControllerProvider).started, isFalse);
    expect(container.read(deviceSyncControllerProvider).devices, isEmpty);
    final addresses = await eligibleLanSyncAddresses();
    expect(addresses, isNotEmpty);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    Future<int> request([String path = '/peer-test', String method = 'GET']) async {
      final outgoing = await client.openUrl(method, Uri.http('${addresses.first}:${service.port}', path));
      final response = await outgoing.close();
      await response.drain<void>();
      return response.statusCode;
    }

    expect(await request(), 204);
    expect(await request('/v4/identity'), HttpStatus.serviceUnavailable);
    await controller.start();
    final port = service.port;
    await container.read(lanSyncEnabledProvider.notifier).setEnabled(false);
    expect(service.port, port);
    expect(await request('/v4/identity'), HttpStatus.serviceUnavailable);
    expect(await request('/v4/sessions', 'POST'), HttpStatus.serviceUnavailable);
    expect(await request(), 204);
    await container.read(lanSyncEnabledProvider.notifier).setEnabled(true);
    await controller.start();
    expect(await request('/v4/identity'), HttpStatus.unauthorized);
    controller.pauseSyncKeepingPeerServices();
    expect(await request('/v4/identity'), HttpStatus.serviceUnavailable);
    expect(await request(), 204);
    service.enabled = false;
    await controller.reloadDevices();
    expect(service.port, isNull);
    expect(service.requests, 3);
  });
}

final class _Service implements LanPeerService {
  bool enabled = true;
  int? port;
  int requests = 0;
  @override
  bool get requiresHost => enabled;
  @override
  Future<bool> canUseNetwork() async => true;
  @override
  Map<String, Object?> get advertisement => {'test': 1};
  @override
  void hostChanged(int? value) => port = value;
  @override
  Future<bool> handleRequest(HttpRequest request) async {
    if (request.uri.path != '/peer-test') return false;
    requests++;
    request.response.statusCode = 204;
    await request.response.close();
    return true;
  }

  @override
  void trustRevoked(String deviceId) {}
  @override
  void discovered({
    required String deviceId,
    required String label,
    required String address,
    required int port,
    required Duration lifetime,
    required Map<String, Object?> services,
  }) {}
}

final class _Devices implements PairedDeviceRepository {
  _Devices([this.devices = const []]);
  final List<PairedDevice> devices;

  @override
  Future<List<PairedDevice>> list() async => devices;
  @override
  Future<PairedDevice?> read(String id) async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Network implements LanSyncNetworkEnvironment {
  int checks = 0;
  bool available = false;

  @override
  Future<bool> isLocalNetworkAvailable() async {
    checks++;
    return available;
  }
}

final class _Identity implements DeviceIdentityStore {
  @override
  Future<LocalDeviceIdentity> loadOrCreateIdentity() async => const LocalDeviceIdentity(deviceId: 'peer_host_test_12345', label: 'host');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
