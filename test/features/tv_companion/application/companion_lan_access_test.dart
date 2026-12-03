import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/lan_sync/data/paired_sync_transport.dart';
import 'package:mg_read/features/tv_companion/domain/companion_models.dart';
import 'package:mg_read/features/tv_companion/application/companion_controller.dart';
import 'package:mg_read/features/tv_companion/domain/companion_command.dart';

import 'companion_controller_testkit.dart';

void main() {
  late CompanionPairFixture fixture;

  test('unpaired LAN connection returns only after authoritative state and can acquire control', () async {
    final privateAddress = await _privateIpv4();
    if (privateAddress == null) return markTestSkipped('No private IPv4 interface is available.');
    fixture = await CompanionPairFixture.create(allowControl: false, serverAddress: InternetAddress(privateAddress));
    addTearDown(fixture.close);
    await fixture.phoneIdentity.deletePeerSecret(companionTestTvId);
    await fixture.tvIdentity.deletePeerSecret(companionTestPhoneId);
    await fixture.phoneDevices.remove(companionTestTvId);
    await fixture.tvDevices.remove(companionTestPhoneId);

    await fixture.phone.connectManual(address: privateAddress, port: fixture.tvServer.port, deviceId: companionTestTvId);

    expect(fixture.phone.connectionStatus.name, 'connected');
    expect(fixture.phone.remoteState?.hostEpoch, fixture.tv.hostEpoch);
    expect(fixture.phone.stale, isFalse);
    expect(fixture.phone.requiresHost, isTrue);
    expect(fixture.tv.connectedControllerIds, [companionTestPhoneId]);
    final acquired = await fixture.phone.command(CompanionCommandType.acquireControl, ensureControl: false);
    expect(acquired.phase, CompanionCommandPhase.applied);
    await fixture.waitFor(() => fixture.phone.hasControl);
    expect(fixture.phone.hasControl, isTrue);
    await fixture.phone.disconnect();
    expect(fixture.phone.requiresHost, isFalse);
  });

  test('phone discovery keeps the shared LAN host alive until discovery is released', () async {
    fixture = await CompanionPairFixture.create();
    addTearDown(fixture.close);
    await fixture.phone.setTvMode(false);
    expect(fixture.phone.requiresHost, isFalse);

    await fixture.phone.discover(true);
    expect(fixture.phone.requiresHost, isTrue);
    await fixture.phone.discover(false);

    expect(fixture.phone.requiresHost, isFalse);
  });

  test('TV role automatically enables the receiver and leaving TV role disables it', () async {
    fixture = await CompanionPairFixture.create();
    addTearDown(fixture.close);
    await fixture.phone.setTvMode(true);
    expect(fixture.phone.receiverEnabled, isTrue);
    expect(fixture.phone.requiresHost, isTrue);

    await fixture.phone.setTvMode(false);
    expect(fixture.phone.receiverEnabled, isFalse);
    expect(fixture.phone.requiresHost, isFalse);
  });

  test('manual IP connection resolves the TV identity over private HTTP before LAN handshake', () async {
    final privateAddress = await _privateIpv4();
    if (privateAddress == null) return markTestSkipped('No private IPv4 interface is available.');
    fixture = await CompanionPairFixture.create(serverAddress: InternetAddress(privateAddress));
    addTearDown(fixture.close);
    await fixture.phoneIdentity.deletePeerSecret(companionTestTvId);
    await fixture.tvIdentity.deletePeerSecret(companionTestPhoneId);
    await fixture.phoneDevices.remove(companionTestTvId);
    await fixture.tvDevices.remove(companionTestPhoneId);

    final host = await PairedSyncHost.start(
      identity: await fixture.tvIdentity.loadOrCreateIdentity(),
      identityStore: fixture.tvIdentity,
      devices: fixture.tvDevices,
      peerService: fixture.tv,
      syncEnabled: () => false,
      discoveryPort: 0,
      onIncoming: (_) async => fail('unexpected file sync'),
    );
    addTearDown(host.close);
    // Send the production phone advertisement to the host and require a reply
    // to the phone socket, even when it cannot receive a broadcast.
    final address = InternetAddress(privateAddress);
    final phoneSocket = await RawDatagramSocket.bind(address, 0);
    addTearDown(phoneSocket.close);
    final response = phoneSocket.where((e) => e == RawSocketEvent.read).map((_) => phoneSocket.receive()!).first;
    phoneSocket.send(
      utf8.encode(
        jsonEncode({
          'kind': 'mgread-lan-peer',
          'protocolVersion': pairedSyncProtocolVersion,
          'transport': 'http',
          'deviceId': companionTestPhoneId,
          'label': 'Phone',
          'port': fixture.tvServer.port,
          'ttlSeconds': 10,
          'services': fixture.phone.advertisement,
        }),
      ),
      address,
      host.discoveryPort,
    );
    final advertisement = jsonDecode(utf8.decode((await response.timeout(const Duration(seconds: 5))).data)) as Map;
    expect(advertisement['services'], {'companion': 1, 'receiving': true});
    expect(advertisement['deviceId'], companionTestTvId);
    expect(advertisement['port'], host.port);

    await fixture.phone.connectManual(address: privateAddress, port: host.port);

    expect(fixture.phone.selectedDeviceId, companionTestTvId);
    expect(fixture.phone.selectedLabel, 'TV');
    expect(fixture.phone.remoteState?.hostEpoch, fixture.tv.hostEpoch);
    await fixture.phone.disconnect();
    final closedPort = host.port;
    await host.close();
    await expectLater(
      fixture.phone.connectManual(address: privateAddress, port: closedPort),
      throwsA(isA<CompanionFailure>().having((e) => e.code, 'code', 'tv_address_unreachable')),
    );
  });
}

Future<String?> _privateIpv4() async {
  for (final interface in await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false)) {
    for (final address in interface.addresses) {
      final parts = address.address.split('.').map(int.tryParse).toList();
      if (parts.length != 4 || parts.any((part) => part == null)) continue;
      final a = parts[0]!;
      final b = parts[1]!;
      if (a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168)) return address.address;
    }
  }
  return null;
}
