/// 首页进入隐私书架的扩散过渡。
///
/// 职责：
/// - 从首页底部图标位置扩散遮罩，并在遮罩覆盖页面后触发显式导航回调。
/// - 遵循系统“减少动态效果”设置，关闭动效时直接进入隐私书架。
///
/// 注意：
/// - 本组件不拥有路由和隐私书架状态。
/// - 覆盖层只存在于一次长按导航过渡期间，并阻止重复交互。
///
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';

/// Reveals the private-library route from [globalOrigin].
Future<void> showPrivateLibraryReveal({
  required BuildContext context,
  required Offset globalOrigin,
  required VoidCallback onCovered,
}) async {
  if (AppMotion.disablesAnimations(context)) {
    onCovered();
    return;
  }

  final OverlayState overlay = Overlay.of(context, rootOverlay: true);
  final RenderBox? overlayBox = overlay.context.findRenderObject() as RenderBox?;
  final Size overlaySize = overlayBox?.size ?? MediaQuery.sizeOf(context);
  final Offset origin = overlayBox?.globalToLocal(globalOrigin) ?? globalOrigin;
  final Completer<void> finished = Completer<void>();
  void finish() {
    if (!finished.isCompleted) finished.complete();
  }

  // 返回只取消仍在扩散的遮罩。打开新路由前先撤下这一层返回处理。
  final route = ModalRoute.of(context);
  var covered = false;
  final pending = LocalHistoryEntry(
    impliesAppBarDismissal: false,
    onRemove: () {
      if (!covered) finish();
    },
  );
  route?.addLocalHistoryEntry(pending);
  final entry = OverlayEntry(
    builder: (BuildContext context) => _PrivateLibraryReveal(
      origin: origin,
      overlaySize: overlaySize,
      onCovered: () {
        if (finished.isCompleted || route?.isCurrent == false) {
          finish();
          return;
        }
        covered = true;
        pending.remove();
        onCovered();
      },
      onCancel: () {
        if (!covered) finish();
      },
      onFinished: finish,
    ),
  );
  overlay.insert(entry);
  try {
    await finished.future;
  } finally {
    pending.remove();
    entry.remove();
    entry.dispose();
  }
}

class _PrivateLibraryReveal extends StatefulWidget {
  const _PrivateLibraryReveal({
    required this.origin,
    required this.overlaySize,
    required this.onCovered,
    required this.onCancel,
    required this.onFinished,
  });

  final Offset origin;
  final Size overlaySize;
  final VoidCallback onCovered;
  final VoidCallback onCancel;
  final VoidCallback onFinished;

  @override
  State<_PrivateLibraryReveal> createState() => _PrivateLibraryRevealState();
}

class _PrivateLibraryRevealState extends State<_PrivateLibraryReveal> with SingleTickerProviderStateMixin {
  final _focus = FocusNode();
  late final AnimationController _controller;
  late final CurvedAnimation _progress;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
    _controller = AnimationController(vsync: this, duration: AppMotion.privacyModeReveal);
    _progress = CurvedAnimation(parent: _controller, curve: AppMotion.navigationCurve);
    unawaited(_controller.forward().then((_) => _complete()));
  }

  Future<void> _complete() async {
    if (_completed || !mounted) return;
    _completed = true;
    final finish = widget.onFinished;
    final duration = AppMotion.effectiveDuration(context, AppMotion.destinationTransition);
    try {
      widget.onCovered();
      await Future<void>.delayed(duration);
    } finally {
      finish();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.disablesAnimations(context) && !_completed) {
      _controller.value = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_complete());
      });
    }
  }

  @override
  void dispose() {
    widget.onFinished();
    _focus.dispose();
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final double maxRadius = <double>[
      widget.origin.distance,
      (widget.origin - Offset(widget.overlaySize.width, 0)).distance,
      (widget.origin - Offset(0, widget.overlaySize.height)).distance,
      (widget.origin - Offset(widget.overlaySize.width, widget.overlaySize.height)).distance,
    ].reduce(math.max);

    return Positioned.fill(
      child: BlockSemantics(
        child: Focus(
          focusNode: _focus,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) widget.onCancel();
            return KeyEventResult.handled;
          },
          child: AbsorbPointer(
            child: Semantics(
              label: '正在进入隐私模式',
              liveRegion: true,
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _progress,
                  builder: (BuildContext context, Widget? child) => CustomPaint(
                    key: const Key('private-library-reveal'),
                    painter: _PrivateLibraryRevealPainter(
                      origin: widget.origin,
                      radius: maxRadius * _progress.value,
                      fillColor: Color.alphaBlend(tokens.accent.withValues(alpha: 0.08), tokens.featureSurface),
                      ringColor: tokens.accent.withValues(alpha: 0.2 * (1 - _progress.value)),
                    ),
                    child: child,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PrivateLibraryRevealPainter extends CustomPainter {
  const _PrivateLibraryRevealPainter({required this.origin, required this.radius, required this.fillColor, required this.ringColor});

  final Offset origin;
  final double radius;
  final Color fillColor;
  final Color ringColor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(origin, radius, Paint()..color = fillColor);
    if (radius > 0) {
      canvas.drawCircle(
        origin,
        radius,
        Paint()
          ..color = ringColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = AppSpacing.unit,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PrivateLibraryRevealPainter oldDelegate) {
    return oldDelegate.origin != origin ||
        oldDelegate.radius != radius ||
        oldDelegate.fillColor != fillColor ||
        oldDelegate.ringColor != ringColor;
  }
}
