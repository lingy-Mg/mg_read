/// 全局章节缓存浮动任务栏。
///
/// 职责：
/// - 在应用根导航之上显示当前书籍的缓存进度、失败数和完成状态。
/// - 提供可访问的关闭操作，并将其解释为停止任务和隐藏浮条。
///
/// 注意：
/// - 不创建 OverlayEntry，不依赖当前路由或阅读器 BuildContext。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/features/reader/application/chapter_cache_task_controller.dart';

/// Root-shell sibling that remains visible across every application route.
class ChapterCacheTaskBar extends ConsumerWidget {
  const ChapterCacheTaskBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = ref.watch(chapterCacheTaskControllerProvider);
    if (task == null) return const SizedBox.shrink();
    final bool completed = task.status == ChapterCacheTaskStatus.completed;
    final waiting = task.status == ChapterCacheTaskStatus.waitingForInteraction;
    final opening = task.window == ChapterVerificationWindow.opening;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final String progressLabel = task.total == 0 ? '没有待缓存章节' : '缓存进度 ${task.processed}/${task.total}';
    final String detailLabel = waiting
        ? task.window == ChapterVerificationWindow.failed
              ? '无法打开验证页，请在数据源中完成验证'
              : '已暂停，验证后请关闭网站窗口再继续'
        : task.failed == 0
        ? (completed ? '缓存完成' : '正在缓存')
        : '${completed ? '缓存结束' : '正在缓存'} · ${task.failed} 章失败';

    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(12, 12, 12, 18),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: MotionMaterial(
            key: const ValueKey<String>('global-chapter-cache-task-bar'),
            elevation: 3,
            color: colors.surface,
            surfaceTintColor: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: <Widget>[
                  Icon(
                    waiting
                        ? Icons.pause_circle_outline
                        : completed
                        ? Icons.download_done_rounded
                        : Icons.downloading_rounded,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(task.bookTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                        const SizedBox(height: 2),
                        Text(
                          '$progressLabel · $detailLabel',
                          key: const ValueKey<String>('global-chapter-cache-progress-label'),
                          style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                        ),
                        const SizedBox(height: 8),
                        MotionLinearProgressIndicator(
                          key: const ValueKey<String>('global-chapter-cache-progress'),
                          value: task.progress,
                          minHeight: 4,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ],
                    ),
                  ),
                  if (waiting && task.verificationSource != null)
                    IconButton(
                      tooltip: '去验证',
                      onPressed: opening ? null : ref.read(chapterCacheTaskControllerProvider.notifier).showVerification,
                      icon: const Icon(Icons.open_in_new_rounded),
                    ),
                  if (waiting)
                    TextButton(
                      onPressed: opening ? null : ref.read(chapterCacheTaskControllerProvider.notifier).resumeAfterInteraction,
                      child: const Text('继续'),
                    ),
                  Semantics(
                    button: true,
                    label: completed ? '关闭缓存任务栏' : '停止并关闭缓存任务',
                    child: MotionIconButtonSurface(
                      child: IconButton(
                        key: const ValueKey<String>('global-chapter-cache-close'),
                        onPressed: () => ref.read(chapterCacheTaskControllerProvider.notifier).cancelAndDismiss(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
