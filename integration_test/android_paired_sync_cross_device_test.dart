/// MuMu Android 端跨设备配对同步客户端。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/features/lan_sync/data/paired_sync_cross_device_support.dart';

const String _windowsAddress = String.fromEnvironment('MGREAD_CROSS_DEVICE_ADDRESS');
const int _windowsPort = int.fromEnvironment('MGREAD_CROSS_DEVICE_PORT');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('MuMu completes bidirectional HTTP sync with Windows', (tester) async {
    expect(_windowsAddress, isNotEmpty);
    expect(_windowsPort, inInclusiveRange(1, 65535));
    await verifyPairedClient(_windowsAddress, _windowsPort);
  });
}
