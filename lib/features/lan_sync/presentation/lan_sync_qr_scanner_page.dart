/// 局域网同步二维码扫描页。
///
/// 职责：
/// - 管理相机扫描器生命周期，并识别 MgRead 的配对、数据同步和 App 传输二维码。
/// - 仅向上层路由返回已验证的二维码载荷；具体业务路由由页面控制器决定。
///
/// 注意：
/// - 扫描器必须在页面释放时停止和释放。
/// - 不直接启动同步或保存二维码内容。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/lan_sync/domain/lan_pairing_payload.dart';
import 'package:mg_read/features/lan_sync/domain/app_transfer_qr_payload.dart';
import 'package:mg_read/features/lan_sync/domain/lan_sync_qr_payload.dart';

enum LanSyncQrScannerPurpose {
  auto,
  sync,
  pairing,
  appTransfer;

  bool accepts(String payload) => switch (this) {
    LanSyncQrScannerPurpose.auto =>
      LanPairingQrPayload.decode(payload) != null ||
          LanSyncQrPayload.decode(payload) != null ||
          AppTransferQrPayload.decode(payload) != null,
    LanSyncQrScannerPurpose.sync => LanSyncQrPayload.decode(payload) != null,
    LanSyncQrScannerPurpose.pairing => LanPairingQrPayload.decode(payload) != null,
    LanSyncQrScannerPurpose.appTransfer => AppTransferQrPayload.decode(payload) != null,
  };

  String get title => switch (this) {
    LanSyncQrScannerPurpose.auto => '扫码',
    LanSyncQrScannerPurpose.sync => '扫描同步二维码',
    LanSyncQrScannerPurpose.pairing => '扫码配对设备',
    LanSyncQrScannerPurpose.appTransfer => '扫描 App 二维码',
  };

  String get scanHint => switch (this) {
    LanSyncQrScannerPurpose.auto => '扫描配对、数据同步或 App 传输二维码',
    LanSyncQrScannerPurpose.sync => '将发送端二维码放入取景框',
    LanSyncQrScannerPurpose.pairing => '将另一台设备的配对二维码放入取景框',
    LanSyncQrScannerPurpose.appTransfer => '将发送 App 的二维码放入取景框',
  };

  String get invalidMessage => switch (this) {
    LanSyncQrScannerPurpose.auto => '这不是有效的 MgRead 局域网二维码',
    LanSyncQrScannerPurpose.sync => '这不是 MgRead 局域网同步二维码',
    LanSyncQrScannerPurpose.pairing => '这不是 MgRead 设备配对二维码',
    LanSyncQrScannerPurpose.appTransfer => '这不是 MgRead App 传输二维码',
  };
}

class LanSyncQrScannerPage extends StatefulWidget {
  const LanSyncQrScannerPage({super.key, this.purpose = LanSyncQrScannerPurpose.auto});

  final LanSyncQrScannerPurpose purpose;

  @override
  State<LanSyncQrScannerPage> createState() => _LanSyncQrScannerPageState();
}

class _LanSyncQrScannerPageState extends State<LanSyncQrScannerPage> with WidgetsBindingObserver {
  static MobileScannerController _createController() => MobileScannerController(
    autoStart: false,
    formats: const <BarcodeFormat>[BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  MobileScannerController _controller = _createController();
  bool _handled = false;
  bool _isClosing = false;
  bool _isStarting = false;
  bool _shouldRun = true;
  bool _cameraUnavailable = false;
  bool _retrying = false;
  late String _message;

  @override
  void initState() {
    super.initState();
    _message = widget.purpose.scanHint;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_startScanner());
    });
  }

  @override
  void dispose() {
    _isClosing = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_disposeControllerSafely());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _shouldRun = true;
        unawaited(_startScanner());
      case AppLifecycleState.inactive || AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached:
        _shouldRun = false;
        unawaited(_stopScanner());
    }
  }

  Future<void> _startScanner() async {
    if (_isClosing || !_shouldRun || _isStarting || _cameraUnavailable) return;
    _isStarting = true;
    try {
      await _controller.start();
      // 插件可能在状态里报告权限错误，也可能在相机启动时直接抛出平台异常。
      if (!_isClosing && _controller.value.error != null) setState(() => _cameraUnavailable = true);
      if (_isClosing || !_shouldRun) await _stopScanner();
    } on Object {
      if (!_isClosing) setState(() => _cameraUnavailable = true);
    } finally {
      _isStarting = false;
    }
  }

  Future<void> _retry() async {
    if (_retrying || _isClosing || !_cameraUnavailable) return;
    setState(() => _retrying = true);
    // 失败的控制器可能仍处于初始化中，释放旧监听后再挂载新的取景器。
    await _disposeControllerSafely();
    if (_isClosing) return;
    setState(() {
      _controller = _createController();
      _retrying = false;
      _cameraUnavailable = false;
      _message = widget.purpose.scanHint;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_startScanner()));
  }

  Future<void> _stopScanner() async {
    try {
      await _controller.stop();
    } on Object {
      // A lifecycle transition can race with CameraX shutdown on Android.
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled || _cameraUnavailable || _isClosing) return;
    for (final barcode in capture.barcodes) {
      final payload = barcode.rawValue;
      if (payload == null) continue;
      if (!widget.purpose.accepts(payload)) {
        if (mounted) setState(() => _message = widget.purpose.invalidMessage);
        continue;
      }
      _handled = true;
      unawaited(_finish(payload));
      return;
    }
  }

  Future<void> _finish(String payload) async {
    _isClosing = true;
    await _stopScanner();
    if (mounted) Navigator.of(context).pop(payload);
  }

  Future<void> _disposeControllerSafely() async {
    await _stopScanner();
    try {
      await _controller.dispose();
    } on Object {
      // Camera resources are best-effort during widget teardown.
    }
  }

  @override
  Widget build(BuildContext context) {
    return MotionScaffold(
      appBar: MotionAppBarSurface(
        child: AppBar(
          title: Text(widget.purpose.title),
          leading: MotionIconButtonSurface(
            child: IconButton(
              key: const Key('lan-sync-scanner-close'),
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
              tooltip: '关闭扫码',
            ),
          ),
        ),
      ),
      body: Semantics(
        label: switch (widget.purpose) {
          LanSyncQrScannerPurpose.auto => 'MgRead 局域网二维码扫描器',
          LanSyncQrScannerPurpose.pairing => '设备配对二维码扫描器',
          LanSyncQrScannerPurpose.appTransfer => 'App 传输二维码扫描器',
          LanSyncQrScannerPurpose.sync => '局域网同步二维码扫描器',
        },
        child: _cameraUnavailable
            ? _CameraUnavailable(onRetry: _retrying ? null : _retry)
            : MobileScanner(
                key: const Key('lan-sync-qr-scanner'),
                controller: _controller,
                onDetect: _onDetect,
                overlayBuilder: (context, constraints) => _ScanGuide(message: _message, size: constraints.biggest),
              ),
      ),
    );
  }
}

class _CameraUnavailable extends StatelessWidget {
  const _CameraUnavailable({required this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.comfortable),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.no_photography_outlined, color: theme.colorScheme.onSurfaceVariant, size: 36),
              const SizedBox(height: AppSpacing.regular),
              Text('相机暂不可用', style: theme.textTheme.titleMedium),
              const SizedBox(height: AppSpacing.compact),
              Text(
                '请检查相机权限，或关闭正在使用相机的应用。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.comfortable),
              FilledButton.tonal(onPressed: onRetry, child: const Text('重新打开相机')),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScanGuide extends StatelessWidget {
  const _ScanGuide({required this.message, required this.size});

  final String message;
  final Size size;

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: size,
    child: SafeArea(
      minimum: const EdgeInsets.all(AppSpacing.regular),
      child: Column(
        children: [
          Expanded(
            child: IgnorePointer(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 248, maxHeight: 248),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: DecoratedBox(
                      key: const Key('lan-sync-scan-frame'),
                      decoration: BoxDecoration(
                        border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
                        borderRadius: AppRadii.control,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.compact),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: size.height * .4),
            child: Semantics(
              liveRegion: true,
              child: DecoratedBox(
                decoration: const BoxDecoration(color: Color(0xA6000000), borderRadius: AppRadii.control),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular, vertical: AppSpacing.compact),
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
