/// Direct LAN TV selection, playback control, and TV-side reception status.
///
/// Leaving this page stops only its discovery subscription and control lease;
/// it never stops playback on either device. Presentation widgets receive
/// projections and callbacks; only this route coordinates discovery and IO.
library;

import 'package:mg_read_motion/mg_read_motion.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/lan_sync/application/device_sync_controller.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/tv_search_shortcuts.dart';

import '../application/companion_controller.dart';
import '../domain/companion_models.dart';
import 'companion_catalog_page.dart';
import 'companion_discovery_startup.dart';
import 'companion_devices_view.dart';
import 'companion_history_page.dart';
import 'companion_messages.dart';
import 'companion_remote.dart';
import 'companion_receiver_view.dart';
import 'companion_widgets.dart';
import 'manual_tv_address_dialog.dart';

Future<void> openCompanionPage(BuildContext context, {bool openRemote = false}) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(
    builder: (_) => CompanionPage(openRemote: openRemote),
    settings: const RouteSettings(name: 'tv-companion'),
  ),
);

final class CompanionPage extends ConsumerStatefulWidget {
  const CompanionPage({this.onBackRequested, this.openRemote = false, super.key});

  final VoidCallback? onBackRequested;
  final bool openRemote;

  @override
  ConsumerState<CompanionPage> createState() => _CompanionPageState();
}

final class _CompanionPageState extends ConsumerState<CompanionPage> {
  late final CompanionController service;
  late final DeviceSyncController _sync;
  late final CompanionNavigationGuard _guard;
  ModalRoute<dynamic>? _route;
  bool _busy = false, _discoveryStarted = false;
  Timer? _autoConnectTimer;
  bool _selectionHandled = false;
  int _tab = 0;
  String? _notice;

  @override
  void initState() {
    super.initState();
    service = ref.read(companionControllerProvider);
    if (widget.openRemote && service.connectionStatus == CompanionConnectionStatus.connected) _tab = 1;
    service.addListener(_scheduleAutoConnect);
    _sync = ref.read(deviceSyncControllerProvider.notifier);
    _guard = ref.read(companionNavigationGuardProvider)..enter(this, isCurrent: () => mounted && (_route?.isCurrent ?? true));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  Future<void> _start() async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      if (TvModeScope.isEnabled(context)) {
        await service.setTvMode(true);
        if (mounted) await service.ensureDiscoveryHost(() => _sync.setReceiverHostRequested(true));
        return;
      }
      if (!_discoveryStarted) {
        _discoveryStarted = await startCompanionDiscovery(
          discover: () => service.discover(true),
          ensurePeerServices: () => service.ensureDiscoveryHost(_sync.ensurePeerServices),
          isMounted: () => mounted,
          stopDiscovery: () async {
            await service.discover(false);
            await _sync.reloadDevices();
          },
          onDiscoveryStarted: () => _discoveryStarted = true,
        );
        if (!mounted || !_discoveryStarted) return;
      } else {
        await service.ensureDiscoveryHost(_sync.ensurePeerServices);
      }
    } on Object catch (error) {
      if (mounted) setState(() => _notice = companionErrorText(error is CompanionFailure ? error.code : 'operation_failed'));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _scheduleAutoConnect();
      }
    }
  }

  // Give responding TVs a moment to announce together before choosing one.
  // A remembered TV wins. On a new phone, an ambiguous choice stays with the user.
  void _scheduleAutoConnect() {
    if (!_discoveryStarted || _busy || _selectionHandled || !mounted || _autoConnectTimer != null) return;
    if (service.connectionStatus == CompanionConnectionStatus.connected) {
      _selectionHandled = true;
      return;
    }
    if (service.connectionStatus != CompanionConnectionStatus.disconnected || _autoTarget == null) return;
    _autoConnectTimer = Timer(const Duration(seconds: 1), () {
      _autoConnectTimer = null;
      if (_busy ||
          _selectionHandled ||
          !mounted ||
          _route?.isCurrent == false ||
          service.connectionStatus != CompanionConnectionStatus.disconnected) {
        return;
      }
      final target = _autoTarget;
      if (target != null) unawaited(_connect(target, automatic: true));
    });
  }

  CompanionEndpoint? get _autoTarget {
    final now = DateTime.now();
    final candidates = service.endpoints.values.where((e) => e.receiving && e.expiresAt.isAfter(now));
    final selected = service.selectedDeviceId;
    return selected == null ? candidates.singleOrNull : candidates.where((e) => e.deviceId == selected).firstOrNull;
  }

  Future<void> _connect(CompanionEndpoint target, {bool automatic = false}) {
    _selectionHandled = true;
    return _run(() async {
      await service.connect(target, automatic: automatic);
      if (mounted && service.connectionStatus == CompanionConnectionStatus.connected) setState(() => _tab = 1);
    });
  }

  @override
  void dispose() {
    _autoConnectTimer?.cancel();
    service.removeListener(_scheduleAutoConnect);
    if (_discoveryStarted) unawaited(service.discover(false).then((_) => _sync.reloadDevices()).catchError((Object _) {}));
    unawaited(service.releaseControl());
    _guard.leave(this);
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) setState(() => _notice = companionErrorText(error is CompanionFailure ? error.code : 'operation_failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tv = TvModeScope.isEnabled(context);
    return AnimatedBuilder(
      animation: service,
      builder: (context, _) => tv
          ? TvSearchShortcuts(
              onRefresh: _busy ? null : _start,
              child: MotionScaffold(
                body: SafeArea(
                  child: AppSecondaryPageContent(
                    child: Column(
                      children: [
                        AppSecondaryPageTopBar(
                          title: '手机辅助 TV',
                          onBack: widget.onBackRequested ?? () => Navigator.of(context).maybePop(),
                          actions: [
                            TvFocusable(
                              key: const Key('companion-receiver-refresh'),
                              // _start ignores repeats without dropping the remote focus.
                              onPressed: _start,
                              child: Text(_busy ? '刷新中…' : '刷新状态'),
                            ),
                          ],
                        ),
                        Expanded(child: _receiverStatus()),
                      ],
                    ),
                  ),
                ),
              ),
            )
          : MotionScaffold(
              body: SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 800),
                    child: Column(
                      children: [
                        AppSecondaryPageTopBar(
                          title: '电视遥控器',
                          onBack: widget.onBackRequested ?? () => Navigator.of(context).maybePop(),
                          actions: [AppSecondaryPageIconButton(label: '观看记录', icon: Icons.history_rounded, onPressed: _history)],
                        ),
                        SizedBox(height: 3, child: _busy ? const MotionLinearProgressIndicator() : null),
                        if (service.connectionStatus == CompanionConnectionStatus.connected)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.compactPagePadding,
                              AppSpacing.compact,
                              AppSpacing.compactPagePadding,
                              0,
                            ),
                            child: CompanionPageTabs(selected: _tab, onChanged: (value) => setState(() => _tab = value)),
                          ),
                        Expanded(
                          child: service.connectionStatus != CompanionConnectionStatus.connected
                              ? _devicePicker()
                              : _tab == 1
                              ? CompanionRemote(service: service)
                              : _tab == 2
                              ? CompanionCatalogPage(key: ValueKey(service.selectedDeviceId), service: service, embedded: true)
                              : _devicePicker(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  void _history() => Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => const CompanionHistoryPage()));

  Widget _tools() => CompanionTools(
    onHistory: _history,
    onSync: _busy && !TvModeScope.isEnabled(context) ? null : () => _run(() => ref.read(companionOpenDeviceSyncProvider)()),
  );

  Widget _receiverStatus() => CompanionReceiverView(
    enabled: service.receiverEnabled,
    error: _notice,
    label: service.identity?.label ?? '本机 TV',
    addresses: [
      if (service.hostPort != null)
        for (final address in service.localAddresses) '$address:${service.hostPort}',
    ],
    controllers: service.connectedControllerIds.map(service.deviceLabel).toList(),
    tools: _tools(),
  );

  Widget _devicePicker() {
    final endpoints =
        service.endpoints.values.where((endpoint) => endpoint.receiving && endpoint.expiresAt.isAfter(DateTime.now())).toList()
          ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return CompanionDevicesView(
      endpoints: endpoints,
      status: service.connectionStatus,
      selectedId: service.selectedDeviceId,
      selectedLabel: service.selectedLabel,
      stale: service.stale,
      playingTitle: service.remoteState?.content?.title,
      busy: _busy,
      discovering: _discoveryStarted && _notice == null,
      error: _notice ?? (service.errorCode == null ? null : companionErrorText(service.errorCode)),
      onRefresh: _start,
      onManual: _manual,
      onDisconnect: () => _run(service.disconnect),
      onRemote: () => setState(() => _tab = 1),
      onCatalog: () => setState(() => _tab = 2),
      onConnect: _connect,
      tools: _tools(),
    );
  }

  Future<void> _manual() async {
    final target = await showManualTvAddressDialog(context);
    if (target == null) return;
    _selectionHandled = true;
    await _run(() async {
      await service.connectManual(address: target.address, port: target.port);
      if (mounted) setState(() => _tab = 1);
    });
  }
}
