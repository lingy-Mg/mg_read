/// 书架条目的横向操作面板。
///
/// 职责：
/// - 在书籍行向左拖动后展示宿主提供的操作按钮。
/// - 保留子项点击、长按和语义树的原有归属。
///
/// 注意：
/// - 不拥有业务状态，按钮动作由书架列表转发给页面。
/// - 拖动动画和控制器必须在组件销毁时释放。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/library/presentation/library_book_list_view_data.dart';
import 'package:mg_read/features/library/presentation/widgets/library_book_list_action.dart';
import 'package:mg_read/features/library/presentation/widgets/library_book_menu_action.dart';

/// Wraps one book row with a revealable trailing action panel.
class LibraryBookSwipeActions extends StatefulWidget {
  const LibraryBookSwipeActions({required this.book, required this.child, required this.actions, required this.onAction, super.key});

  final LibraryBookListItemViewData book;
  final Widget child;
  final List<LibraryBookListAction> actions;
  final ValueChanged<LibraryBookListAction> onAction;

  @override
  State<LibraryBookSwipeActions> createState() => _LibraryBookSwipeActionsState();
}

class _LibraryBookSwipeActionsState extends State<LibraryBookSwipeActions> with SingleTickerProviderStateMixin {
  late final AnimationController _slide = AnimationController(vsync: this, duration: AppMotion.contentChange);
  bool _opening = false;

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.disablesAnimations(context) && _slide.isAnimating) _slide.value = _opening ? 1 : 0;
  }

  @override
  void didUpdateWidget(covariant LibraryBookSwipeActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.book.id != oldWidget.book.id || widget.actions.length != oldWidget.actions.length) _slide.value = 0;
  }

  void _setOpen(bool open) {
    _opening = open;
    final target = open ? 1.0 : 0.0;
    if (AppMotion.disablesAnimations(context)) {
      _slide.value = target;
    } else {
      _slide.animateTo(target, curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.actions.isEmpty) return widget.child;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 展开时保留原书封面，方便辨认操作对象和点按收起；五项操作也不能滑出行外。
        final width = math.min(
          widget.actions.length * 84.0,
          math.max(
            widget.actions.length * AppSpacing.minimumTouchTarget,
            constraints.maxWidth - AppSpacing.listCoverWidth - AppSpacing.compact,
          ),
        );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (details) => _slide.value -= details.delta.dx / width,
          onHorizontalDragEnd: (details) {
            final velocity = details.primaryVelocity ?? 0;
            _setOpen(velocity.abs() > 450 ? velocity < 0 : _slide.value >= .5);
          },
          onHorizontalDragCancel: () => _setOpen(false),
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _slide,
              child: widget.child,
              builder: (context, child) {
                final offset = _slide.value * width;
                return Stack(
                  children: [
                    if (offset > 0)
                      Positioned(
                        top: AppSpacing.unit,
                        bottom: AppSpacing.unit,
                        left: constraints.maxWidth - offset,
                        width: width,
                        child: Row(children: [for (final action in widget.actions) Expanded(child: _shortcut(context, action))]),
                      ),
                    Padding(
                      padding: EdgeInsets.only(right: offset),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: offset > 0 ? () => _setOpen(false) : null,
                        child: ClipRect(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: OverflowBox(
                              alignment: Alignment.centerLeft,
                              fit: OverflowBoxFit.deferToChild,
                              minWidth: constraints.maxWidth,
                              maxWidth: constraints.maxWidth,
                              child: IgnorePointer(ignoring: offset > 0, child: child),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _shortcut(BuildContext context, LibraryBookListAction action) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final item = action.toMenuAction(
      widget.book,
      onSelected: () {
        _setOpen(false);
        widget.onAction(action);
      },
    );
    final color = item.isDestructive ? theme.colorScheme.error : tokens.mutedText;
    return MotionTooltip(
      message: item.label,
      excludeFromSemantics: true,
      child: MotionMaterial(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('library-book-swipe-action-${action.id}'),
          onTap: item.onSelected,
          borderRadius: AppRadii.control,
          child: Semantics(
            label: item.label,
            button: true,
            excludeSemantics: true,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(item.icon, color: color, size: 21),
                const SizedBox(height: AppSpacing.unit),
                Text(
                  action.labelFor(widget.book),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
