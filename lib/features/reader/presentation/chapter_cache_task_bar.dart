/// 章节缓存浮条。任务由控制器跨页保留，收起只改变展示，停止才取消调度。
/// 浮条位于根导航外，弹窗和输入期间主动让出操作区域。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

import 'package:mg_read/features/reader/application/chapter_cache_task_controller.dart';
import 'package:mg_read/shared/presentation/app_navigation_activity.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

class ChapterCacheTaskBar extends ConsumerWidget {
  const ChapterCacheTaskBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = ref.watch(chapterCacheTaskControllerProvider);
    if (task == null) return const SizedBox.shrink();
    final controller = ref.read(chapterCacheTaskControllerProvider.notifier);
    return _CacheProgress(
      key: ValueKey(controller.taskId),
      task: task,
      controller: controller,
      navigation: ref.watch(appNavigationActivityProvider),
    );
  }
}

class _CacheProgress extends StatefulWidget {
  const _CacheProgress({required this.task, required this.controller, required this.navigation, super.key});

  final ChapterCacheTaskState task;
  final ChapterCacheTaskController controller;
  final AppNavigationActivity navigation;

  @override
  State<_CacheProgress> createState() => _CacheProgressState();
}

class _CacheProgressState extends State<_CacheProgress> {
  bool _folded = false;

  @override
  void didUpdateWidget(_CacheProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 首次需要验证时展开。用户自行收起后，同一暂停期间的进度刷新不打断阅读。
    if (widget.task.status == ChapterCacheTaskStatus.waitingForInteraction && oldWidget.task.status != widget.task.status) {
      _folded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.viewInsetsOf(context).bottom > 0) return const SizedBox.shrink();
    return ValueListenableBuilder<int>(
      valueListenable: widget.navigation.changes,
      builder: (context, _, _) {
        if (widget.navigation.hasPopup) return const SizedBox.shrink();
        final bottom = TvModeScope.isEnabled(context) ? AppSpacing.regular : AppSpacing.bottomNavigationHeight + AppSpacing.unit;
        // MaterialApp.builder 在 Navigator 之上，图标提示需要自己的 Overlay。
        return Overlay.wrap(
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(AppSpacing.regular, 0, AppSpacing.regular, bottom),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Align(alignment: Alignment.centerRight, heightFactor: 1, child: _panel(context)),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _panel(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final task = widget.task;
    final done = task.status == ChapterCacheTaskStatus.completed;
    final waiting = task.status == ChapterCacheTaskStatus.waitingForInteraction;
    final opening = task.window == ChapterVerificationWindow.opening;
    final failed = task.failed > 0;
    final status = waiting
        ? '已暂停'
        : !done
        ? '正在缓存'
        : failed
        ? '缓存结束'
        : '缓存完成';
    final progress = task.total == 0 ? '没有待缓存章节' : '缓存进度 ${task.processed}/${task.total}';
    final accent = failed && done ? colors.error : colors.primary;
    final icon = waiting
        ? Icons.pause_circle_outline_rounded
        : !done
        ? Icons.downloading_rounded
        : failed
        ? Icons.error_outline_rounded
        : Icons.check_circle_outline_rounded;
    final detail = task.total == 0 ? progress : [progress, if (waiting || done) status, if (failed) '${task.failed} 章失败'].join(' · ');
    return MotionMaterial(
      key: const ValueKey<String>('global-chapter-cache-task-bar'),
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: _folded ? AppRadii.pill : AppRadii.card,
        side: BorderSide(color: theme.extension<AppThemeTokens>()?.divider ?? colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: _folded
          ? TextButton.icon(
              key: const Key('global-chapter-cache-expand'),
              onPressed: () => setState(() => _folded = false),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: accent,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable),
              ),
              icon: Icon(icon, size: 19),
              label: Text(
                done || waiting ? (done && failed ? '${task.failed} 章失败' : status) : '${task.processed}/${task.total}',
                semanticsLabel: '展开缓存进度，${task.bookTitle}，$detail',
              ),
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(icon, color: accent, size: 22),
                      const SizedBox(width: AppSpacing.regular),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(task.bookTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                            const SizedBox(height: 2),
                            Text(
                              detail,
                              key: const ValueKey<String>('global-chapter-cache-progress-label'),
                              style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      if (!done)
                        IconButton(
                          tooltip: '收起缓存进度',
                          onPressed: () => setState(() => _folded = true),
                          icon: const Icon(Icons.keyboard_arrow_down_rounded),
                        ),
                      IconButton(
                        key: const ValueKey<String>('global-chapter-cache-close'),
                        tooltip: done ? '关闭缓存任务栏' : '停止并关闭缓存任务',
                        onPressed: widget.controller.cancelAndDismiss,
                        icon: Icon(done ? Icons.close_rounded : Icons.stop_circle_outlined, size: 21),
                      ),
                    ],
                  ),
                  if (!done && !waiting)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, right: 12, bottom: 4),
                      child: MotionLinearProgressIndicator(
                        key: const ValueKey<String>('global-chapter-cache-progress'),
                        value: task.progress,
                        minHeight: 3,
                        borderRadius: AppRadii.pill,
                      ),
                    ),
                  if (waiting) ...[
                    const SizedBox(height: AppSpacing.compact),
                    Text(switch (task.window) {
                      ChapterVerificationWindow.failed => '验证页打开失败，请在数据源中完成验证。',
                      ChapterVerificationWindow.opening => '正在打开验证页…',
                      _ => '完成验证后，关闭网站窗口，再点「继续」。',
                    }, style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
                    const SizedBox(height: AppSpacing.unit),
                    Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: AppSpacing.compact,
                      children: [
                        if (task.verificationSource != null)
                          Tooltip(
                            message: '去验证',
                            excludeFromSemantics: true,
                            child: TextButton.icon(
                              onPressed: opening ? null : widget.controller.showVerification,
                              icon: const Icon(Icons.open_in_new_rounded, size: 16),
                              label: const Text('去验证'),
                            ),
                          ),
                        FilledButton.tonal(onPressed: opening ? null : widget.controller.resumeAfterInteraction, child: const Text('继续')),
                      ],
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}
