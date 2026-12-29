/// Windows 端跨设备配对同步宿主。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/features/lan_sync/data/paired_sync_cross_device_support.dart';

void main() {
  test('Windows host completes bidirectional HTTP sync with Android', () async {
    await verifyPairedHost((port) async => debugPrint('MGREAD_CROSS_DEVICE_PORT=$port'));
    debugPrint('MGREAD_CROSS_DEVICE_WINDOWS_SUCCESS=true');
  }, timeout: const Timeout(Duration(minutes: 7)));
}
