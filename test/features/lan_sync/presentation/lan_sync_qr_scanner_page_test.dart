/// Verifies that the LAN-sync scanner owns its asynchronous startup cleanly.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'package:mg_read/features/lan_sync/domain/app_transfer_qr_payload.dart';
import 'package:mg_read/features/lan_sync/domain/lan_pairing_payload.dart';
import 'package:mg_read/features/lan_sync/domain/lan_sync_qr_payload.dart';
import 'package:mg_read/features/lan_sync/presentation/lan_sync_qr_scanner_page.dart';

void main() {
  late _ScannerPlatform camera;
  setUp(() {
    final previous = MobileScannerPlatform.instance;
    camera = _ScannerPlatform();
    MobileScannerPlatform.instance = camera;
    addTearDown(() => MobileScannerPlatform.instance = previous);
  });

  testWidgets('an unavailable camera replaces the guide and retries in the same route', (tester) async {
    camera.unavailable = true;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(540, 272);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: const LanSyncQrScannerPage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(LanSyncQrScannerPurpose.auto.scanHint), findsNothing);
    expect(find.textContaining('相机权限'), findsOneWidget);
    expect(find.byKey(const Key('lan-sync-scanner-close')).hitTestable(), findsOneWidget);
    camera.unavailable = false;
    final retry = find.text('重新打开相机');
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(camera.starts, 2);
    expect(find.textContaining('相机权限'), findsNothing);
    final hint = find.text(LanSyncQrScannerPurpose.auto.scanHint);
    final frame = tester.getRect(find.byKey(const Key('lan-sync-scan-frame')));
    expect(frame.width, closeTo(frame.height, 0.01));
    expect(frame.bottom, lessThanOrEqualTo(tester.getTopLeft(hint).dy));
    expect(tester.takeException(), isNull);
  });

  test('scanner purpose accepts the intended MgRead QR payloads', () {
    final syncPayload = _syncPayload();
    final pairingPayload = _pairingPayload();
    final appPayload = _appPayload();

    expect(LanSyncQrScannerPurpose.auto.accepts(syncPayload), isTrue);
    expect(LanSyncQrScannerPurpose.auto.accepts(pairingPayload), isTrue);
    expect(LanSyncQrScannerPurpose.auto.accepts(appPayload), isTrue);
    expect(LanSyncQrScannerPurpose.sync.accepts(syncPayload), isTrue);
    expect(LanSyncQrScannerPurpose.sync.accepts(pairingPayload), isFalse);
    expect(LanSyncQrScannerPurpose.sync.accepts(appPayload), isFalse);
    expect(LanSyncQrScannerPurpose.pairing.accepts(pairingPayload), isTrue);
    expect(LanSyncQrScannerPurpose.pairing.accepts(syncPayload), isFalse);
    expect(LanSyncQrScannerPurpose.appTransfer.accepts(appPayload), isTrue);
    expect(LanSyncQrScannerPurpose.appTransfer.accepts(syncPayload), isFalse);
    expect(LanSyncQrScannerPurpose.appTransfer.accepts(pairingPayload), isFalse);
  });

  testWidgets('scanner startup does not escape the page boundary', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: LanSyncQrScannerPage()));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('lan-sync-qr-scanner')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pairing scanner rejects a sync QR and returns a pairing QR', (tester) async {
    String? scannedPayload;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            key: const Key('open-pairing-scanner'),
            onPressed: () async {
              scannedPayload = await Navigator.of(context).push<String>(
                MaterialPageRoute<String>(builder: (_) => const LanSyncQrScannerPage(purpose: LanSyncQrScannerPurpose.pairing)),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('open-pairing-scanner')));
    await tester.pumpAndSettle();
    var scanner = tester.widget<MobileScanner>(find.byKey(const Key('lan-sync-qr-scanner')));
    scanner.onDetect!(BarcodeCapture(barcodes: <Barcode>[Barcode(rawValue: _syncPayload())]));
    await tester.pump();

    expect(find.text('这不是 MgRead 设备配对二维码'), findsOneWidget);
    expect(scannedPayload, isNull);

    scanner = tester.widget<MobileScanner>(find.byKey(const Key('lan-sync-qr-scanner')));
    final pairingPayload = _pairingPayload();
    scanner.onDetect!(BarcodeCapture(barcodes: <Barcode>[Barcode(rawValue: pairingPayload)]));
    await tester.pumpAndSettle();

    expect(scannedPayload, pairingPayload);
    expect(find.byType(LanSyncQrScannerPage), findsNothing);
  });
}

String _syncPayload() => LanSyncQrPayload.encode(
  LanSyncConnectionOffer(sessionId: 'sync_session_123456', port: 49151, addresses: const <String>['192.168.1.20']),
);

class _ScannerPlatform extends MobileScannerPlatform {
  bool unavailable = false;
  int starts = 0;

  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    starts++;
    if (unavailable) throw const MobileScannerException(errorCode: MobileScannerErrorCode.permissionDenied);
    return const MobileScannerViewAttributes(cameraDirection: CameraFacing.back, currentTorchMode: TorchState.off, size: Size(640, 480));
  }

  @override
  Widget buildCameraView() => const ColoredBox(color: Color(0xff344144));
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

String _pairingPayload() => LanPairingQrPayload.encode(
  LanPairingOffer(
    addresses: const <String>['192.168.1.20'],
    deviceId: 'desktop_device_123456',
    label: '开发电脑',
    port: 49152,
    secret: List<int>.generate(32, (index) => index),
    sessionId: 'pairing_session_123456',
  ),
);

String _appPayload() => AppTransferQrPayload.encode(
  AppTransferConnectionOffer(sessionId: 'app_session_123456', port: 49153, addresses: const <String>['192.168.1.20']),
);
