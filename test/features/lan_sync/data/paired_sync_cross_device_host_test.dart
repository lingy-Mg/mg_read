/// Two independent peers on the local LAN interface. Real device drivers live in test_driver/lan_sync.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/lan_sync/data/lan_sync_transport.dart';

import 'paired_sync_cross_device_support.dart';

void main() {
  test('paired HTTP transfers books, progress and plugins between two peers', () async {
    final addresses = await eligibleLanSyncAddresses();
    if (addresses.isEmpty) {
      markTestSkipped('No private LAN interface for the HTTP peers.');
      return;
    }
    await verifyPairedHost((port) => verifyPairedClient(addresses.first, port));
  });
}
