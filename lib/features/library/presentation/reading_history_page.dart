/// 阅读记录二级页面。
///
/// 职责：
/// - 展示本地阅读、观看和收听记录，并按内容类型交给对应宿主。
/// - 复用设置页的二级页面顶部栏、安全区和返回行为。
///
/// 注意：
/// - 只消费 Library Page 的已投影状态，不直接访问 persistence。
/// - 页面不显示主导航栏；媒体入口复用书架投影，保存与续播由宿主负责。
/// - 媒体准备期间防止重复打开，离开页面后不得继续导航。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/widgets/app_status_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/library/application/library_book_detail_launcher.dart';
import 'package:mg_read/features/library/presentation/library_page.dart';
import 'package:mg_read/features/library/presentation/library_book_list_view_data.dart';
import 'package:mg_read/features/library/presentation/library_media_entry_data.dart';
import 'package:mg_read/features/media/application/source_audio_playback_service.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';
import 'package:mg_read/features/library/application/library_page_controller.dart';
import 'package:mg_read/features/library/application/library_page_state.dart';
import 'package:mg_read/features/library/presentation/library_home_view_data.dart';
import 'package:mg_read/features/library/presentation/widgets/library_book_cover.dart';
import 'package:mg_read/features/library/presentation/widgets/library_collection_filter.dart';
import 'package:mg_read/shared/presentation/widgets/app_loading_state.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

/// Displays the locally persisted reading history.
class ReadingHistoryPage extends ConsumerStatefulWidget {
  const ReadingHistoryPage({
    required this.onBackRequested,
    required this.onReaderRequested,
    this.onAudioChapterRequested,
    this.onVideoEpisodeRequested,
    super.key,
  });

  final VoidCallback onBackRequested;
  final ValueChanged<String> onReaderRequested;
  final LibraryAudioChapterRequested? onAudioChapterRequested;
  final LibraryVideoEpisodeRequested? onVideoEpisodeRequested;

  @override
  ConsumerState<ReadingHistoryPage> createState() => _ReadingHistoryPageState();
}

class _ReadingHistoryPageState extends ConsumerState<ReadingHistoryPage> {
  String? _openingBookId;

  Future<void> _open(LibraryBookListItemViewData book) async {
    if (_openingBookId != null) return;
    if (book.contentKind == ContentKind.novel || book.contentKind == ContentKind.manga) {
      widget.onReaderRequested(book.id);
      return;
    }
    setState(() => _openingBookId = book.id);
    try {
      final item = ref.read(libraryPageControllerProvider).overview?.items.where((item) => item.id == book.id).firstOrNull;
      if (book.contentKind == ContentKind.audio &&
          ref
              .read(sourceAudioPlaybackServiceProvider.notifier)
              .revealExistingForShelfItem(libraryItemId: book.id, contentId: item?.coverRemoteContentId ?? book.id)) {
        return;
      }
      var entry = immediateLibraryMediaEntry(item, book);
      if (entry == null) {
        final launcher = ref.read(libraryBookDetailLauncherProvider);
        if (launcher == null) throw StateError('历史内容暂时无法打开');
        final seed = await launcher.load(book.id);
        entry = persistedLibraryMediaEntry(detail: seed.initialDetail, catalog: seed.initialCatalog, book: book);
      }
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      if (book.contentKind == ContentKind.video) {
        final callback = widget.onVideoEpisodeRequested;
        if (callback == null) throw StateError('视频播放器暂不可用');
        await callback(detail: entry.detail, firstCatalogPage: entry.catalog, chapter: entry.chapter, libraryItemId: book.id);
      } else {
        final callback = widget.onAudioChapterRequested;
        if (callback == null) throw StateError('音频播放器暂不可用');
        await callback(
          detail: entry.detail,
          firstCatalogPage: entry.catalog,
          chapter: entry.chapter,
          pluginVersion: item?.coverPluginVersion ?? book.coverRequest?.pluginVersion ?? 'unknown',
          libraryItemId: book.id,
        );
      }
      if (mounted) unawaited(ref.read(libraryPageControllerProvider.notifier).refresh());
    } on Object catch (error) {
      if (mounted && ModalRoute.of(context)?.isCurrent != false) {
        final failure = AppError.fromUnknown(error);
        ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(failure.detail ?? '无法打开历史内容，请检查数据源后重试。')));
      }
    } finally {
      if (mounted) setState(() => _openingBookId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final LibraryPageState state = ref.watch(libraryPageControllerProvider);
    final LibraryPageController controller = ref.read(libraryPageControllerProvider.notifier);
    return TvFocusRegion(
      child: MotionScaffold(
        body: SafeArea(
          child: AppSecondaryPageContent(
            child: Column(
              children: <Widget>[
                AppSecondaryPageTopBar(
                  key: const Key('reading-history-top-bar'),
                  title: '观看与阅读记录',
                  onBack: widget.onBackRequested,
                  backButtonKey: const Key('reading-history-back'),
                ),
                Expanded(
                  child: _ReadingHistoryBody(
                    state: state,
                    onRefresh: controller.refresh,
                    onOpen: (book) => unawaited(_open(book)),
                    preparingBookId: _openingBookId,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReadingHistoryBody extends ConsumerWidget {
  const _ReadingHistoryBody({required this.state, required this.onRefresh, required this.onOpen, required this.preparingBookId});

  final LibraryPageState state;
  final Future<void> Function() onRefresh;
  final ValueChanged<LibraryBookListItemViewData> onOpen;
  final String? preparingBookId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (state.status == LibraryPageStatus.initialLoading) {
      return const AppLoadingState(label: '正在加载观看与阅读记录', message: '正在加载观看与阅读记录');
    }
    if (state.overview == null) {
      return Center(
        child: SingleChildScrollView(
          child: AppStatusPanel(
            icon: Icons.history_rounded,
            title: '暂时无法读取记录',
            description: '请稍后重试。',
            isError: true,
            action: FilledButton.icon(onPressed: onRefresh, icon: const Icon(Icons.refresh_rounded), label: const Text('重试')),
          ),
        ),
      );
    }

    ref.watch(appSettingsStatusProvider);
    final books = LibraryHomeViewData.fromReadingHistory(
      state.overview!,
      blurredBookIds: ref.read(appSettingsProvider).get(AppSettingKeys.blurredCoverBookIds),
    ).books;
    return LibraryCollectionFilter(
      books: books,
      builder: (visible) => MotionRefreshIndicator(
        onRefresh: onRefresh,
        child: CustomScrollView(
          key: const Key('reading-history-content'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (state.hasFailure)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compactPagePadding),
                  child: Semantics(
                    liveRegion: true,
                    child: Row(
                      children: [
                        Icon(Icons.sync_problem_rounded, size: 20, color: Theme.of(context).colorScheme.error),
                        const SizedBox(width: AppSpacing.compact),
                        Expanded(child: Text('刷新失败，仍显示上次的记录。', style: Theme.of(context).textTheme.bodyMedium)),
                        TextButton(onPressed: onRefresh, child: const Text('重试')),
                      ],
                    ),
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.compactPagePadding,
                AppSpacing.compact,
                AppSpacing.compactPagePadding,
                AppSpacing.page,
              ),
              sliver: books.isEmpty
                  ? const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: AppStatusPanel(icon: Icons.history_rounded, title: '暂无观看与阅读记录', description: '读过、看过和听过的内容会按时间排列，方便下次接着看。'),
                      ),
                    )
                  : SliverList.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, index) {
                        final book = visible[index];
                        final startsDay = index == 0 || visible[index - 1].activityLabel != book.activityLabel;
                        return Column(
                          key: ValueKey(book.id),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (startsDay && book.activityLabel != null)
                              Padding(
                                padding: EdgeInsets.only(
                                  top: index == 0 ? AppSpacing.unit : AppSpacing.comfortable,
                                  bottom: AppSpacing.unit,
                                ),
                                child: Semantics(
                                  header: true,
                                  child: Text(
                                    book.activityLabel!,
                                    style: Theme.of(context).textTheme.labelLarge?.copyWith(color: AppThemeTokens.of(context).mutedText),
                                  ),
                                ),
                              ),
                            _HistoryEntry(book: book, preparing: preparingBookId == book.id, onOpen: () => onOpen(book)),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryEntry extends StatelessWidget {
  const _HistoryEntry({required this.book, required this.preparing, required this.onOpen});
  final LibraryBookListItemViewData book;
  final bool preparing;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final media = book.contentKind == ContentKind.video || book.contentKind == ContentKind.audio;
    final progress = book.readingProgress;
    final metadata = [book.contentKindLabel, ?book.subtitle].join(' · ');
    return Semantics(
      button: true,
      liveRegion: preparing,
      label: preparing ? '正在准备播放' : (media ? '继续播放' : '继续阅读'),
      child: InkWell(
        onTap: onOpen,
        borderRadius: AppRadii.control,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.regular),
          child: Row(
            children: [
              LibraryBookCover(
                title: book.title,
                contentKind: book.contentKind,
                variant: book.coverVariant,
                coverBytes: book.coverBytes,
                coverRequest: book.coverRequest,
                isBlurred: book.isCoverBlurred,
                width: AppSpacing.listCoverWidth,
                height: AppSpacing.listCoverHeight,
                showPlaceholderLabels: false,
              ),
              const SizedBox(width: AppSpacing.regular),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.unit),
                    Text(
                      metadata,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                    ),
                    if (!media && progress != null) ...[
                      const SizedBox(height: AppSpacing.unit),
                      Text('已读 ${(progress * 100).round()}%', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.compact),
              if (preparing)
                const SizedBox.square(dimension: 20, child: MotionCircularProgressIndicator(strokeWidth: 2))
              else
                Icon(media ? Icons.play_circle_outline_rounded : Icons.chevron_right_rounded, size: 22, color: tokens.mutedText),
            ],
          ),
        ),
      ),
    );
  }
}
