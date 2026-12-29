/// The phone profile listens for TVs without prompting or opening a session.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/lan_sync/application/device_sync_controller.dart';
import '../application/companion_controller.dart';
import '../domain/companion_models.dart';
import 'companion_page.dart';

class CompanionRemoteShortcut extends ConsumerStatefulWidget {
  const CompanionRemoteShortcut({super.key});

  @override
  ConsumerState<CompanionRemoteShortcut> createState() => _CompanionRemoteShortcutState();
}

class _CompanionRemoteShortcutState extends ConsumerState<CompanionRemoteShortcut> with WidgetsBindingObserver {
  late final _service = ref.read(companionControllerProvider);
  late final _sync = ref.read(deviceSyncControllerProvider.notifier);
  bool _listening = false;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_listen());
    });
  }

  Future<void> _listen() async {
    if (_starting || _listening) return;
    _starting = true;
    final service = _service;
    final sync = _sync;
    try {
      await service.discover(true, requestPermission: false);
      if (!mounted) {
        await service.discover(false);
        return;
      }
      _listening = true;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == null || lifecycle == AppLifecycleState.resumed) await sync.ensurePeerServices();
    } on Object {
      // The explicit settings entry handles missing permission or an unavailable LAN.
    } finally {
      _starting = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_listen());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_listening) unawaited(_service.discover(false).then((_) => _sync.reloadDevices()).catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _service,
    builder: (context, _) {
      final now = DateTime.now();
      final available = _service.endpoints.values.any((tv) => tv.receiving && tv.expiresAt.isAfter(now));
      if (!available && _service.connectionStatus != CompanionConnectionStatus.connected) return const SizedBox.shrink();
      return IconButton(
        key: const Key('profile-tv-remote'),
        tooltip: '电视遥控器',
        icon: const Icon(Icons.settings_remote_outlined, size: AppSpacing.topBarActionIconSize),
        onPressed: () => openCompanionPage(context, openRemote: true),
      );
    },
  );
}
