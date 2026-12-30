/// 统一缓存管理页面。
///
/// 职责：
/// - 分别展示和清理 Runtime 数据源网页/文件缓存、数据库缓存、封面缓存与漫画正文图片缓存。
/// - 为漫画正文图片缓存展示总量、逐漫画用量和旧缓存余量。
/// - 为每类可再生缓存提供独立用量、失败重试和清理反馈。
///
/// 注意：
/// - 页面只组合独立状态，不读取任何缓存目录。
/// - 清理漫画正文图片只删除可重新下载的图片文件，不删除 manifest、进度或书签。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/shared/presentation/byte_size.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/cache/application/cover_cache_manager.dart';
import 'package:mg_read/features/cache/application/database_cache_manager.dart';
import 'package:mg_read/features/cache/presentation/database_cache_card.dart';
import 'package:mg_read/features/cache/presentation/cache_file_summary.dart';
import 'package:mg_read/features/plugins/presentation/plugin_cache_management_page.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';
import 'package:mg_read/features/cache/presentation/manga_image_cache_breakdown_card.dart';
import 'package:mg_read/features/plugins/application/plugin_cache_manager.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

class CacheManagementPage extends ConsumerWidget {
  const CacheManagementPage({
    required this.onBackRequested,
    required this.onDestinationRequested,
    this.onVideoDownloadsRequested,
    super.key,
  });

  final VoidCallback onBackRequested;
  final ValueChanged<AppNavigationDestination> onDestinationRequested;
  final VoidCallback? onVideoDownloadsRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pluginState = ref.watch(pluginCacheManagementProvider);
    final databaseState = ref.watch(databaseCacheManagementProvider);
    final coverState = ref.watch(coverCacheManagementProvider);
    final mangaImageState = ref.watch(mangaImageCacheManagementProvider);
    final plugins = pluginState.asData?.value;
    final covers = coverState.asData?.value;
    final manga = mangaImageState.asData?.value;
    final sourcesScanning = plugins?.entries.any((entry) => entry.isScanning) ?? false;
    final sourcesFailed = plugins?.entries.any((entry) => entry.status == PluginCacheEntryStatus.failed) ?? false;
    final scanning =
        pluginState.isLoading ||
        coverState.isLoading ||
        mangaImageState.isLoading ||
        sourcesScanning ||
        plugins?.isRefreshing == true ||
        covers?.isRefreshing == true ||
        manga?.isRefreshing == true;
    final clearing = plugins?.isClearing == true || covers?.isClearing == true || manga?.isClearing == true;
    final tokens = AppThemeTokens.of(context);
    final style = Theme.of(context).textTheme;
    return MotionScaffold(
      body: SafeArea(
        child: AppSecondaryPageContent(
          child: Column(
            children: [
              AppSecondaryPageTopBar(
                headerKey: const Key('cache-management-top-bar'),
                backButtonKey: const Key('cache-management-back'),
                title: '缓存管理',
                onBack: onBackRequested,
                actions: [
                  if (!scanning && !clearing && databaseState.asData?.value.isBusy != true)
                    AppSecondaryPageIconButton(
                      key: const Key('cache-management-refresh'),
                      label: '重新统计',
                      icon: Icons.refresh_rounded,
                      onPressed: () {
                        ref.read(pluginCacheManagementProvider.notifier).refresh();
                        ref.read(coverCacheManagementProvider.notifier).refresh();
                        ref.read(mangaImageCacheManagementProvider.notifier).refresh();
                        ref.read(databaseCacheManagementProvider.notifier).refresh();
                      },
                    ),
                ],
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: const Key('cache-management-content'),
                  padding: const EdgeInsets.fromLTRB(
                    AppDetailMetrics.horizontalPadding,
                    AppSpacing.comfortable,
                    AppDetailMetrics.horizontalPadding,
                    AppSpacing.section,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: AppSpacing.readableContentMaxWidth),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          CacheFileSummary(
                            key: const Key('cache-management-overview'),
                            amounts: {
                              FileCacheGroup.manga: manga?.isRefreshing == true ? null : manga?.usage.totalBytes,
                              FileCacheGroup.covers: covers?.isRefreshing == true ? null : covers?.bytes,
                              FileCacheGroup.sources: sourcesScanning || sourcesFailed || plugins?.isRefreshing == true
                                  ? null
                                  : plugins?.totalBytes,
                            },
                            scanning: scanning,
                            clearing: clearing,
                            onClear: (selected) => _clearSelected(ref, selected),
                          ),
                          const SizedBox(height: AppSpacing.page),
                          Semantics(header: true, child: Text('缓存明细', style: style.titleLarge)),
                          const SizedBox(height: AppSpacing.unit),
                          mangaImageState.when(
                            loading: () => const CacheUsageRow(icon: Icons.auto_stories_outlined, title: '漫画正文图片缓存', busy: true),
                            error: (_, _) => CacheUsageRow(
                              icon: Icons.auto_stories_outlined,
                              title: '漫画正文图片缓存',
                              amount: '重试',
                              retry: true,
                              subtitle: '漫画正文图片缓存信息暂不可用。',
                              actionKey: const Key('manga-image-cache-retry'),
                              onPressed: () => ref.read(mangaImageCacheManagementProvider.notifier).refresh(),
                            ),
                            data: (value) =>
                                MangaImageCacheBreakdownCard(state: value, onClear: () => _confirmAndClearMangaImages(context, ref)),
                          ),
                          Divider(height: 1, indent: 34, color: tokens.divider),
                          coverState.when(
                            loading: () => const CacheUsageRow(icon: Icons.image_outlined, title: '封面缓存', busy: true),
                            error: (_, _) => CacheUsageRow(
                              icon: Icons.image_outlined,
                              title: '封面缓存',
                              amount: '重试',
                              retry: true,
                              subtitle: '封面缓存信息暂不可用。',
                              actionKey: const Key('cover-cache-retry'),
                              onPressed: () => ref.read(coverCacheManagementProvider.notifier).refresh(),
                            ),
                            data: (value) => CacheUsageRow(
                              icon: Icons.image_outlined,
                              title: '封面缓存',
                              amount: value.bytes == 0 ? '无文件' : formatStorageBytes(value.bytes),
                              subtitle: switch (value.feedback) {
                                CoverCacheFeedback.cleared => '封面缓存已清理完成。',
                                CoverCacheFeedback.alreadyEmpty => '已释放内存中的封面。',
                                CoverCacheFeedback.failure => '清理失败，点按重试。',
                                null => value.bytes == 0 ? '可释放内存中的封面' : '清理后再次浏览时重新加载',
                              },
                              actionKey: const Key('cover-cache-clear'),
                              busy: value.isClearing || value.isRefreshing,
                              onPressed: value.isClearing || value.isRefreshing ? null : () => _confirmAndClearCovers(context, ref),
                            ),
                          ),
                          Divider(height: 1, indent: 34, color: tokens.divider),
                          pluginState.when(
                            loading: () => const CacheUsageRow(icon: Icons.extension_outlined, title: '数据源网页与文件缓存', busy: true),
                            error: (_, _) => CacheUsageRow(
                              icon: Icons.extension_outlined,
                              title: '数据源网页与文件缓存',
                              retry: true,
                              amount: '重试',
                              subtitle: '数据源缓存信息暂不可用。',
                              actionKey: const Key('plugin-cache-retry'),
                              onPressed: () => ref.read(pluginCacheManagementProvider.notifier).refresh(),
                            ),
                            data: (value) => CacheUsageRow(
                              icon: Icons.extension_outlined,
                              title: '数据源网页与文件缓存',
                              amount: sourcesScanning
                                  ? '统计中'
                                  : sourcesFailed
                                  ? '统计不完整'
                                  : value.totalBytes == 0
                                  ? '无缓存'
                                  : formatStorageBytes(value.totalBytes),
                              subtitle: value.isClearing
                                  ? '正在清理…'
                                  : value.feedback != null
                                  ? sourceCacheFeedbackText(value.feedback!)
                                  : sourcesFailed
                                  ? '部分用量未能读取，点按查看'
                                  : value.entries.isEmpty
                                  ? '未安装数据源'
                                  : '按数据源查看和清理',
                              actionKey: const Key('cache-source-details'),
                              onPressed: () => Navigator.of(context).push<void>(
                                MaterialPageRoute<void>(
                                  builder: (pageContext) => PluginCacheManagementPage(
                                    onBackRequested: () => Navigator.of(pageContext).pop(),
                                    onDestinationRequested: onDestinationRequested,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.section),
                          Semantics(header: true, child: Text('其他存储', style: style.titleLarge)),
                          const SizedBox(height: AppSpacing.unit),
                          DatabaseCacheSection(
                            state: databaseState,
                            onRetry: () => ref.read(databaseCacheManagementProvider.notifier).refresh(),
                            onClear: () => _confirmAndClearDatabase(context, ref),
                            onCompact: () => _confirmAndCompactDatabase(context, ref),
                          ),
                          if (onVideoDownloadsRequested != null) ...[
                            Divider(height: 1, indent: 34, color: tokens.divider),
                            CacheUsageRow(
                              actionKey: const Key('cache-management-video-downloads'),
                              title: '视频下载',
                              icon: Icons.download_rounded,
                              subtitle: '查看、导出或删除已下载的视频',
                              onPressed: onVideoDownloadsRequested,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 各分类的清理相互独立，失败和重扫状态仍由原有控制器反馈。
  /// 所有请求在确认后同步发出，避免等待一个分类期间页面已被销毁。
  Future<void> _clearSelected(WidgetRef ref, Set<FileCacheGroup> selected) async {
    await Future.wait<void>([
      if (selected.contains(FileCacheGroup.covers)) ref.read(coverCacheManagementProvider.notifier).clear(),
      if (selected.contains(FileCacheGroup.manga)) ref.read(mangaImageCacheManagementProvider.notifier).clear(),
      if (selected.contains(FileCacheGroup.sources))
        ref.read(pluginCacheManagementProvider.notifier).clearAll().catchError((Object _) {
          // 数据源控制器会先记录失败反馈，再向调用方抛出请求错误。
        }),
    ]);
  }

  Future<void> _confirmAndClearCovers(BuildContext context, WidgetRef ref) async {
    final confirmed = await _confirm(
      context,
      title: '清理封面缓存？',
      content: '将删除可重新下载的封面图片，书架、阅读进度和正文不会受到影响。',
      action: '清理',
      confirmKey: const Key('cover-cache-confirm'),
    );
    if (!confirmed || !context.mounted) return;
    await ref.read(coverCacheManagementProvider.notifier).clear();
  }

  Future<void> _confirmAndClearDatabase(BuildContext context, WidgetRef ref) async {
    final confirmed = await _confirm(
      context,
      title: '清理数据库缓存？',
      content: '仅清理不再使用的正文，空间会先供数据库复用。书架、目录、进度、书签及移出书架后保留的内容不会受到影响。',
      action: '全部清理',
      confirmKey: const Key('database-cache-confirm'),
    );
    if (!confirmed || !context.mounted) return;
    await ref.read(databaseCacheManagementProvider.notifier).clearAll();
  }

  Future<void> _confirmAndCompactDatabase(BuildContext context, WidgetRef ref) async {
    final confirmed = await _confirm(
      context,
      title: '压缩数据库？',
      content: '压缩会缩小数据库文件，可能需要接近当前数据库大小的临时空间。操作期间请保持应用开启。',
      action: '开始压缩',
      confirmKey: const Key('database-cache-compact-confirm'),
    );
    if (!confirmed || !context.mounted) return;
    await ref.read(databaseCacheManagementProvider.notifier).compact();
  }

  Future<void> _confirmAndClearMangaImages(BuildContext context, WidgetRef ref) async {
    final confirmed = await _confirm(
      context,
      title: '清理漫画正文图片缓存？',
      content: '将删除可重新下载的漫画图片，下次查看时需要联网。书架、章节目录、阅读进度和书签都会保留。',
      action: '清理',
      confirmKey: const Key('manga-image-cache-confirm'),
    );
    if (!confirmed || !context.mounted) return;
    await ref.read(mangaImageCacheManagementProvider.notifier).clear();
  }

  Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String content,
    required String action,
    required Key confirmKey,
  }) async =>
      await showDialog<bool>(
        context: context,
        animationStyle: AppMotion.overlayStyle(context),
        builder: motionOverlayBuilder(
          context,
          (dialogContext) => TvFocusRegion(
            child: MotionAlertDialog(
              scrollable: true,
              title: Text(title),
              content: Text(content),
              actions: <Widget>[
                TextButton(autofocus: true, onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('取消')),
                FilledButton(key: confirmKey, onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(action)),
              ],
            ),
          ),
        ),
      ) ??
      false;
}
