/// Brief in-app confirmation of a completed phone connection on the TV.
library;

import 'dart:async';

import 'package:flutter/material.dart';

class CompanionConnectionNotice extends StatefulWidget {
  const CompanionConnectionNotice({required this.connections, super.key});

  final Stream<String> connections;

  @override
  State<CompanionConnectionNotice> createState() => _CompanionConnectionNoticeState();
}

class _CompanionConnectionNoticeState extends State<CompanionConnectionNotice> with WidgetsBindingObserver {
  late StreamSubscription<String> _subscription;
  Timer? _hide;
  String? _lastPhone;
  final _sinceNotice = Stopwatch();
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = widget.connections.listen(_connected);
  }

  @override
  void didUpdateWidget(CompanionConnectionNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.connections != oldWidget.connections) {
      unawaited(_subscription.cancel());
      _subscription = widget.connections.listen(_connected);
    }
  }

  void _connected(String phone) {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted || state != null && state != AppLifecycleState.resumed) return;
    if (_lastPhone == phone && _sinceNotice.elapsed < const Duration(seconds: 10)) return;
    _lastPhone = phone;
    _sinceNotice
      ..reset()
      ..start();
    setState(() => _visible = true);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), _dismiss);
  }

  void _dismiss() {
    if (mounted && _visible) setState(() => _visible = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _dismiss();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription.cancel());
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    return IgnorePointer(
      child: SafeArea(
        minimum: const EdgeInsets.all(24),
        child: Align(
          alignment: Alignment.topRight,
          child: Semantics(
            liveRegion: true,
            child: Material(
              borderRadius: BorderRadius.circular(12),
              color: Theme.of(context).colorScheme.inverseSurface,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                child: Text('手机已连接', style: TextStyle(color: Theme.of(context).colorScheme.onInverseSurface)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
