/// TV 发现子页面布局与阅读弹窗；只持有滚动、焦点，不访问内容或持久化服务。
/// 两区分别滚动，窄窗上下排列；长正文通过方向键逐屏阅读，边界交还焦点遍历。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

class TvDiscoveryWorkspace extends StatelessWidget {
  const TvDiscoveryWorkspace({
    required this.sidebar,
    required this.child,
    this.sidebarFraction = .32,
    this.maxSidebarWidth = 400,
    super.key,
  });
  final Widget sidebar;
  final Widget child;
  final double sidebarFraction;
  final double maxSidebarWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // 固定侧栏至少占 200，分屏后给来源卡和目录保留足够的操作宽度。
      // 旋转时只切换 Flex 主轴，保留两区的滚动位置和当前焦点。
      final stacked = constraints.maxWidth < 600;
      final padding = stacked ? const EdgeInsets.all(12) : const EdgeInsets.fromLTRB(24, 12, 24, 16);
      final content = padding.deflateSize(constraints.biggest);
      return Padding(
        padding: padding,
        child: Flex(
          direction: stacked ? Axis.vertical : Axis.horizontal,
          spacing: stacked ? (content.height * .04).clamp(0.0, 12.0) : 20,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: stacked ? null : ((content.width - 20) * sidebarFraction).clamp(200.0, maxSidebarWidth),
              height: stacked ? (content.height * .4).clamp(0.0, 320.0) : null,
              child: sidebar,
            ),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(color: AppThemeTokens.of(context).surface, borderRadius: AppRadii.detailCard),
                child: child,
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Full text remains available without sending directional keys into selection.
Future<void> showTvDiscoveryText(BuildContext context, {required String title, required String text}) => showDialog<void>(
  context: context,
  animationStyle: AppMotion.overlayStyle(context),
  builder: motionOverlayBuilder(
    context,
    (context) => TvDiscoveryDialog(
      title: title,
      pageText: true,
      actions: [TvFocusable(autofocus: true, onPressed: () => Navigator.pop(context), child: const Text('关闭'))],
      child: Text(text),
    ),
  ),
);

class TvDiscoveryDialog extends StatefulWidget {
  const TvDiscoveryDialog({required this.title, required this.child, required this.actions, this.pageText = false, super.key});
  final String title;
  final Widget child;
  final List<Widget> actions;
  final bool pageText;

  @override
  State<TvDiscoveryDialog> createState() => _TvDiscoveryDialogState();
}

class _TvDiscoveryDialogState extends State<TvDiscoveryDialog> {
  final _scroll = ScrollController();
  bool _focused = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _jump(double offset) {
    final position = _scroll.position;
    _scroll.jumpTo(offset.clamp(position.minScrollExtent, position.maxScrollExtent));
  }

  double get _step => _scroll.position.viewportDimension * .7;

  @override
  Widget build(BuildContext context) {
    final dialog = MotionDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880, maxHeight: 600),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Flexible(child: _viewport(context)),
              const SizedBox(height: 12),
              Wrap(alignment: WrapAlignment.end, spacing: 12, runSpacing: 8, children: widget.actions),
            ],
          ),
        ),
      ),
    );
    // 简介默认聚焦“关闭”。翻页不移动该焦点，菜单和确认弹窗不接管这些按键。
    if (!widget.pageText) return dialog;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.pageDown): () => _jump(_scroll.offset + _step),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => _jump(_scroll.offset - _step),
        const SingleActivator(LogicalKeyboardKey.end): () => _jump(_scroll.position.maxScrollExtent),
        const SingleActivator(LogicalKeyboardKey.home): () => _jump(_scroll.position.minScrollExtent),
      },
      child: dialog,
    );
  }

  Widget _viewport(BuildContext context) => Focus(
    onFocusChange: (value) => setState(() => _focused = value),
    onKeyEvent: (node, event) {
      if (!node.hasPrimaryFocus || !_scroll.hasClients || event is KeyUpEvent) return KeyEventResult.ignored;
      final direction = event.logicalKey == LogicalKeyboardKey.arrowDown
          ? 1
          : event.logicalKey == LogicalKeyboardKey.arrowUp
          ? -1
          : 0;
      if (direction == 0) return KeyEventResult.ignored;
      final next = (_scroll.offset + direction * _step).clamp(0.0, _scroll.position.maxScrollExtent);
      if ((next - _scroll.offset).abs() < 1) return KeyEventResult.ignored;
      _scroll.jumpTo(next);
      return KeyEventResult.handled;
    },
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: _focused ? AppThemeTokens.of(context).focusRing : Colors.transparent, width: 2),
        borderRadius: AppRadii.control,
      ),
      child: SingleChildScrollView(
        key: const Key('tv-discovery-reading-scroll'),
        controller: _scroll,
        padding: const EdgeInsets.all(12),
        child: widget.child,
      ),
    ),
  );
}
