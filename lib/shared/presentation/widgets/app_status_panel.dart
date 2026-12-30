/// 页面空白或读取失败时提供下一步引导。尺寸随字号增长，由页面或 Sliver 负责滚动。
/// 仅呈现调用方传入的状态，不推断数据是否为空，也不发起重试。
library;

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';

class AppStatusPanel extends StatelessWidget {
  const AppStatusPanel({required this.icon, required this.title, this.description, this.action, this.isError = false, super.key});

  final IconData icon;
  final String title;
  final String? description;
  final Widget? action;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // 矮屏优先露出下一步操作，保留正文和系统字号。
    final short = MediaQuery.sizeOf(context).height < 440;
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppSpacing.mobileContentMaxWidth),
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: short ? AppSpacing.compact : AppSpacing.section),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!short) ...[
                  ExcludeSemantics(
                    child: AppPaperMark(icon: icon, color: isError ? colors.error : colors.primary),
                  ),
                  const SizedBox(height: AppSpacing.comfortable),
                ],
                Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
                if (description case final message? when message.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.compact),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ],
                if (action case final button?) ...[SizedBox(height: short ? AppSpacing.compact : AppSpacing.comfortable), button],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 两页错开的书签纸，图案随页面语义和主题变化。
class AppPaperMark extends StatelessWidget {
  const AppPaperMark({required this.icon, this.color, super.key});

  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = color ?? colors.primary;
    return SizedBox(
      width: 86,
      height: 72,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.translate(
            offset: const Offset(-8, -2),
            child: Transform.rotate(
              angle: -.22,
              child: DecoratedBox(
                decoration: BoxDecoration(color: ink.withValues(alpha: .17), borderRadius: AppRadii.control),
                child: const SizedBox(width: 49, height: 59),
              ),
            ),
          ),
          Transform.translate(
            offset: const Offset(6, 1),
            child: Transform.rotate(
              angle: .08,
              child: Container(
                width: 52,
                height: 62,
                decoration: BoxDecoration(
                  color: Color.alphaBlend(ink.withValues(alpha: .07), colors.surface),
                  border: Border.all(color: ink.withValues(alpha: .32)),
                  borderRadius: AppRadii.control,
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned(top: -3, right: 7, child: Icon(Icons.bookmark_rounded, size: 15, color: ink)),
                    Icon(icon, size: 28, color: ink),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
