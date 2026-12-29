/// Presents app-scoped video downloads with offline playback as the primary
/// action. Player actions capture the selected episode by identity.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/features/local_import/data/local_import_ingress.dart';
import 'package:mg_read/features/media/application/source_video_cache.dart';
import 'package:mg_read/features/media/application/source_video_data_source.dart';
import 'package:mg_read/features/media/application/source_video_download_cover.dart';
import 'package:mg_read/features/media/application/source_video_export.dart';
import 'package:mg_read/features/media/application/torrent_video_playback.dart';
import 'package:mg_read/features/media/application/torrent_video_session.dart';
import 'package:mg_read/features/media/presentation/torrent_network_settings.dart';
import 'package:mg_read/features/network_proxy/application/network_proxy_settings.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/app_cover_image.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';
import 'package:mg_read/shared/presentation/widgets/async_book_cover_loader.dart';

part 'torrent_video_import.dart';

typedef SourceVideoDownloadPlay = Future<void> Function(BuildContext context, SourceVideoCacheEntry entry);
typedef SourceTorrentVideoPlay = Future<void> Function(BuildContext context, TorrentVideoSession session, TorrentVideoFile selectedFile);

enum _CurrentVideoAction { download, downloads, export }

Future<void> showSourceVideoDownloadActions(
  BuildContext context, {
  required SourceVideoCache cache,
  required SourceVideoCacheKey key,
  required String title,
  required String episodeTitle,
  required Future<VideoEpisode> Function() resolve,
  List<int>? coverBytes,
  SourceVideoDownloadPlay? onPlay,
  SourceTorrentVideoPlay? onPlayTorrent,
}) async {
  try {
    await cache.ready;
  } on Object {
    if (context.mounted) _showMessage(context, '暂时无法读取视频缓存。');
    return;
  }
  if (!context.mounted) return;
  final action = await showDialog<_CurrentVideoAction>(
    context: context,
    animationStyle: AppMotion.overlayStyle(context),
    builder: _downloadDialogBuilder(
      context,
      (dialogContext) => ListenableBuilder(
        listenable: cache,
        builder: (_, _) {
          final entry = cache.entryOf(key);
          final completed = entry?.status == SourceVideoCacheStatus.completed;
          final canDownload = entry == null || entry.status == SourceVideoCacheStatus.failed;
          return MotionAlertDialog(
            scrollable: true,
            title: const Text('下载缓存'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(episodeTitle, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (entry != null) ...[const SizedBox(height: AppSpacing.compact), _DownloadStatus(entry: entry)],
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, _CurrentVideoAction.downloads), child: const Text('下载列表')),
              if (completed && canExportSourceVideo)
                FilledButton(onPressed: () => Navigator.pop(dialogContext, _CurrentVideoAction.export), child: const Text('导出视频')),
              if (canDownload)
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, _CurrentVideoAction.download),
                  child: Text(entry == null ? '下载此集' : '重试下载'),
                ),
            ],
          );
        },
      ),
    ),
  );
  if (!context.mounted || action == null) return;
  switch (action) {
    case _CurrentVideoAction.download:
      unawaited(
        _startDownload(context, cache, key: key, title: title, episodeTitle: episodeTitle, coverBytes: coverBytes, resolve: resolve),
      );
      _showMessage(context, '已加入视频下载。');
    case _CurrentVideoAction.downloads:
      await _openDownloads(context, onPlay, onPlayTorrent);
    case _CurrentVideoAction.export:
      await _exportVideo(context, cache, key);
  }
}

Future<void> _openDownloads(BuildContext context, SourceVideoDownloadPlay? onPlay, SourceTorrentVideoPlay? onPlayTorrent) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SourceVideoDownloadsPage(onPlay: onPlay, onPlayTorrent: onPlayTorrent),
      ),
    );

final class SourceVideoDownloadsPage extends ConsumerStatefulWidget {
  const SourceVideoDownloadsPage({super.key, this.onPlay, this.onPlayTorrent});

  final SourceVideoDownloadPlay? onPlay;
  final SourceTorrentVideoPlay? onPlayTorrent;

  @override
  ConsumerState<SourceVideoDownloadsPage> createState() => _SourceVideoDownloadsPageState();
}

final class _SourceVideoDownloadsPageState extends ConsumerState<SourceVideoDownloadsPage> {
  SourceVideoCacheKey? _exporting;
  SourceVideoCacheKey? _openingPlayer;
  final _changingTransfers = <SourceVideoCacheKey>{};

  @override
  Widget build(BuildContext context) {
    final cache = ref.watch(sourceVideoCacheProvider);
    return MotionScaffold(
      body: SafeArea(
        child: AppSecondaryPageContent(
          child: Column(
            children: [
              AppSecondaryPageTopBar(
                title: '视频下载',
                onBack: () => Navigator.of(context).maybePop(),
                actions: [
                  if (widget.onPlayTorrent case final play?) ...[
                    AppSecondaryPageIconButton(
                      label: 'BT 网络设置',
                      icon: Icons.tune_rounded,
                      onPressed: () => showTorrentNetworkSettings(context),
                    ),
                    AppSecondaryPageIconButton(
                      label: '磁力链接与 BT 种子',
                      icon: Icons.add_rounded,
                      onPressed: () => showTorrentVideoImport(context, onPlay: play),
                    ),
                  ],
                ],
              ),
              Expanded(
                child: FutureBuilder<void>(
                  future: cache.ready,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) return const Center(child: Text('暂时无法读取视频缓存。'));
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: MotionCircularProgressIndicator(semanticsLabel: '正在读取视频下载'));
                    }
                    return ListenableBuilder(listenable: cache, builder: (context, _) => _buildList(cache));
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildList(SourceVideoCache cache) {
    final entries = cache.entries;
    if (entries.isEmpty) {
      return _EmptyDownloads(canStreamTorrent: widget.onPlayTorrent != null);
    }
    final completedEntries = entries.where((entry) => entry.status == SourceVideoCacheStatus.completed).toList();
    final totalBytes = completedEntries.fold(0, (total, entry) => total + entry.receivedBytes);
    final ordered = [...entries.where((entry) => entry.status != SourceVideoCacheStatus.completed), ...completedEntries];
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        AppDetailMetrics.horizontalPadding,
        AppSpacing.regular,
        AppDetailMetrics.horizontalPadding,
        AppSpacing.section,
      ),
      itemCount: ordered.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.regular),
      itemBuilder: (context, index) {
        if (index == 0) return _DownloadSummary(completed: completedEntries.length, totalBytes: totalBytes);
        final entry = ordered[index - 1];
        final completed = entry.status == SourceVideoCacheStatus.completed;
        final failed = entry.status == SourceVideoCacheStatus.failed;
        final torrent = entry.key.pluginId == torrentVideoDownloadSource;
        final canPlay = completed || torrent;
        final play = widget.onPlay;
        final exporting = _exporting == entry.key;
        final changing = _changingTransfers.contains(entry.key);
        final pause = torrent && !completed && !failed && !entry.paused;
        return _DownloadCard(
          key: ValueKey(entry.key),
          entry: entry,
          stats: pause && entry.status == SourceVideoCacheStatus.downloading ? cache.torrentStats(entry.key) : null,
          canPlay: canPlay && play != null,
          opening: _openingPlayer == entry.key,
          exporting: exporting,
          onPlay: canPlay && play != null && _openingPlayer == null && !changing ? () => _play(play, entry) : null,
          onExport: completed && canExportSourceVideo && _exporting == null ? () => _export(cache, entry.key) : null,
          onTransfer: changing || _openingPlayer == entry.key ? null : () => _changeTransfer(cache, entry, pause: pause),
          onRemove: exporting || changing ? null : () => _remove(cache, entry),
        );
      },
    );
  }

  Future<void> _changeTransfer(SourceVideoCache cache, SourceVideoCacheEntry entry, {required bool pause}) async {
    final key = entry.key;
    if (key.pluginId == torrentVideoDownloadSource) {
      if (_changingTransfers.contains(key)) return;
      setState(() => _changingTransfers.add(key));
      try {
        if (pause) {
          await cache.pauseTorrent(key);
        } else {
          await cache.retryTorrent(key);
        }
      } on SourceVideoCacheException catch (error) {
        if (mounted) _showMessage(context, error.message);
      } on TorrentVideoException catch (error) {
        if (mounted) _showMessage(context, error.message);
      } on Object {
        if (mounted) _showMessage(context, pause ? '暂时无法暂停下载，请重试。' : '暂时无法继续下载，请重试。');
      } finally {
        if (mounted) setState(() => _changingTransfers.remove(key));
      }
      return;
    }
    final dataSource = SourceVideoDataSource(
      gateway: ref.read(sourceContentGatewayProvider),
      pluginId: key.pluginId,
      adFilterEnabled: ref.read(appSettingsProvider).get(AppSettingKeys.videoAdFilterEnabled),
    );
    return _startDownload(
      context,
      cache,
      key: key,
      title: entry.title,
      episodeTitle: entry.episodeTitle,
      coverBytes: entry.coverBytes,
      resolve: () => dataSource.resolveDownloadEpisode(key.contentId, groupId: key.groupId, episodeId: key.episodeId),
    );
  }

  Future<void> _export(SourceVideoCache cache, SourceVideoCacheKey key) async {
    if (_exporting != null) return;
    setState(() => _exporting = key);
    try {
      await _exportVideo(context, cache, key);
    } finally {
      if (mounted) setState(() => _exporting = null);
    }
  }

  Future<void> _play(SourceVideoDownloadPlay play, SourceVideoCacheEntry entry) async {
    if (_openingPlayer != null) return;
    setState(() => _openingPlayer = entry.key);
    try {
      await play(context, entry);
    } on TorrentVideoException catch (error) {
      if (mounted) _showMessage(context, error.message);
    } on SourceVideoCacheException catch (error) {
      if (mounted) _showMessage(context, error.message);
    } on Object {
      if (mounted) _showMessage(context, '暂时无法打开视频，请重试。');
    } finally {
      if (mounted) setState(() => _openingPlayer = null);
    }
  }

  Future<void> _remove(SourceVideoCache cache, SourceVideoCacheEntry entry) async {
    if (entry.status == SourceVideoCacheStatus.completed) {
      final confirmed = await showDialog<bool>(
        context: context,
        animationStyle: AppMotion.overlayStyle(context),
        builder: _downloadDialogBuilder(
          context,
          (context) => MotionAlertDialog(
            title: const Text('删除此集缓存？'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
            ],
          ),
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    try {
      await cache.remove(entry.key);
    } on SourceVideoCacheException catch (error) {
      if (mounted) _showMessage(context, error.message);
    } on Object {
      if (mounted) _showMessage(context, '视频缓存暂时无法移除，请重试。');
    }
  }
}

final class _EmptyDownloads extends StatelessWidget {
  const _EmptyDownloads({required this.canStreamTorrent});

  final bool canStreamTorrent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.section),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: tokens.accentSoft, shape: BoxShape.circle),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.regular),
                child: Icon(Icons.download_rounded, size: 32, color: tokens.accent),
              ),
            ),
            const SizedBox(height: AppSpacing.regular),
            Text('暂无下载的视频', style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: AppSpacing.compact),
            Text(
              canStreamTorrent ? '点右上角「＋」打开磁力链接或 BT 种子，选择「提前缓存」。\n也可以在播放器内选择「下载缓存」。' : '在播放器内选择「下载缓存」即可下载当前选集。',
              style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

final class _DownloadSummary extends StatelessWidget {
  const _DownloadSummary({required this.completed, required this.totalBytes});

  final int completed;
  final int totalBytes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.unit),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: AppSpacing.regular,
        runSpacing: AppSpacing.unit,
        children: [
          Text('$completed 集已下载', style: theme.textTheme.labelLarge),
          if (completed > 0)
            Text(
              '占用 ${formatVideoBytes(totalBytes)}',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

enum _DownloadCardAction { export, remove }

final class _DownloadCard extends StatelessWidget {
  const _DownloadCard({
    required this.entry,
    required this.stats,
    required this.canPlay,
    required this.opening,
    required this.exporting,
    required this.onPlay,
    required this.onExport,
    required this.onTransfer,
    required this.onRemove,
    super.key,
  });

  final SourceVideoCacheEntry entry;
  final TorrentVideoStats? stats;
  final bool canPlay;
  final bool opening;
  final bool exporting;
  final VoidCallback? onPlay;
  final VoidCallback? onExport;
  final VoidCallback? onTransfer;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final completed = entry.status == SourceVideoCacheStatus.completed;
    final failed = entry.status == SourceVideoCacheStatus.failed;
    final torrent = entry.key.pluginId == torrentVideoDownloadSource;
    final managed = completed || failed || entry.paused;
    final subtitle = entry.episodeTitle.trim().replaceFirst(RegExp('^(?:播放\\s*)?${RegExp.escape(entry.title)}(?=\\s*第)'), '').trim();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border.all(color: tokens.divider),
        borderRadius: AppRadii.card,
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.regular),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!torrent || entry.coverBytes != null || entry.coverFile != null) ...[
              _DownloadCover(entry: entry),
              const SizedBox(width: AppSpacing.regular),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle.isNotEmpty && subtitle != entry.title) ...[
                    const SizedBox(height: AppSpacing.unit),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.compact),
                  _DownloadStatus(entry: entry, stats: stats),
                  const SizedBox(height: AppSpacing.unit),
                  Wrap(
                    spacing: AppSpacing.compact,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (canPlay)
                        FilledButton.icon(
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(opening ? '正在打开' : (completed ? '离线播放' : '继续观看')),
                          onPressed: onPlay,
                        ),
                      if (failed)
                        FilledButton.tonalIcon(icon: const Icon(Icons.refresh_rounded), label: const Text('重试下载'), onPressed: onTransfer)
                      else if (torrent && !completed)
                        TextButton(onPressed: onTransfer, child: Text(entry.paused ? '继续下载' : '暂停下载')),
                      if (managed)
                        MotionPopupMenuSurface(
                          child: PopupMenuButton<_DownloadCardAction>(
                            tooltip: '更多操作',
                            icon: const Icon(Icons.more_horiz_rounded),
                            popUpAnimationStyle: AppMotion.overlayStyle(context),
                            enabled: onRemove != null,
                            onSelected: (action) => switch (action) {
                              _DownloadCardAction.export => onExport?.call(),
                              _DownloadCardAction.remove => onRemove?.call(),
                            },
                            itemBuilder: (context) => [
                              if (completed && canExportSourceVideo)
                                PopupMenuItem(value: _DownloadCardAction.export, enabled: onExport != null, child: const Text('导出视频')),
                              PopupMenuItem(
                                value: _DownloadCardAction.remove,
                                child: Text(completed ? '删除缓存' : '移除任务', style: TextStyle(color: theme.colorScheme.error)),
                              ),
                            ],
                          ),
                        )
                      else
                        TextButton(onPressed: onRemove, child: const Text('取消下载')),
                      if (exporting) const Text('正在导出…'),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _DownloadCover extends ConsumerWidget {
  const _DownloadCover({required this.entry});

  final SourceVideoCacheEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = AppThemeTokens.of(context);
    final file = entry.coverFile;
    final remote = file == null && entry.coverBytes == null && entry.key.pluginId != torrentVideoDownloadSource
        ? ref.watch(sourceVideoDownloadCoverProvider((pluginId: entry.key.pluginId, contentId: entry.key.contentId)))
        : null;
    final bytes = entry.coverBytes ?? remote?.value;
    final ImageProvider? image = switch ((file, bytes)) {
      (final file?, _) => FileImage(file),
      (_, final bytes?) when bytes.isNotEmpty => MemoryImage(normalizeBookCoverBytes(bytes)),
      _ => null,
    };
    return ClipRRect(
      borderRadius: AppRadii.control,
      child: AppCoverImage(
        image: image == null ? null : ResizeImage.resizeIfNeeded((80 * MediaQuery.devicePixelRatioOf(context)).round(), null, image),
        label: '${entry.title} 的封面',
        width: 80,
        height: 114,
        placeholder: ColoredBox(
          color: tokens.mutedSurface,
          child: Center(child: Icon(Icons.movie_outlined, color: tokens.mutedText)),
        ),
      ),
    );
  }
}

final class _DownloadStatus extends StatelessWidget {
  const _DownloadStatus({required this.entry, this.stats});

  final SourceVideoCacheEntry entry;
  final TorrentVideoStats? stats;

  @override
  Widget build(BuildContext context) {
    final progress = entry.progress;
    final received = formatVideoBytes(entry.receivedBytes);
    final total = entry.totalBytes;
    final size = entry.key.pluginId == torrentVideoDownloadSource && total != null ? '$received / ${formatVideoBytes(total)}' : received;
    final status = switch (entry.status) {
      SourceVideoCacheStatus.queued when entry.paused => '已暂停 · $size',
      SourceVideoCacheStatus.queued when entry.receivedBytes > 0 => '等待续传 · $size',
      SourceVideoCacheStatus.queued => '等待下载',
      SourceVideoCacheStatus.downloading => progress == null ? '下载中 · $received' : '下载中 · ${(progress * 100).floor()}% · $size',
      SourceVideoCacheStatus.completed => '已下载 · $received',
      SourceVideoCacheStatus.failed => entry.error ?? '下载失败，请重试。',
    };
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          status,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: entry.status == SourceVideoCacheStatus.failed ? colors.error : colors.onSurfaceVariant),
        ),
        if (stats case final transfer?) ...[
          const SizedBox(height: AppSpacing.unit),
          Tooltip(
            message: '已上传 ${formatVideoBytes(transfer.uploadedBytes)}',
            child: Text(
              '↓ ${formatVideoBytes(transfer.bytesPerSecond)}/s   ↑ ${formatVideoBytes(transfer.uploadBytesPerSecond)}/s   ${transfer.peers} 个节点',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
        ],
        if (entry.status == SourceVideoCacheStatus.downloading || (entry.paused && progress != null)) ...[
          const SizedBox(height: AppSpacing.compact),
          MotionLinearProgressIndicator(value: progress),
        ],
      ],
    );
  }
}

Future<void> _startDownload(
  BuildContext context,
  SourceVideoCache cache, {
  required SourceVideoCacheKey key,
  required String title,
  required String episodeTitle,
  required Future<VideoEpisode> Function() resolve,
  List<int>? coverBytes,
}) async {
  try {
    await cache.download(key: key, title: title, episodeTitle: episodeTitle, coverBytes: coverBytes, resolve: resolve);
  } on SourceVideoCacheException catch (error) {
    if (context.mounted) _showMessage(context, error.message);
  } on Object {
    if (context.mounted) _showMessage(context, '暂时无法开始下载，请重试。');
  }
}

Future<void> _exportVideo(BuildContext context, SourceVideoCache cache, SourceVideoCacheKey key) async {
  try {
    final exported = await cache.withExportFile(key, exportSourceVideo);
    if (exported && context.mounted) _showMessage(context, '视频已导出。');
  } on SourceVideoCacheException catch (error) {
    if (context.mounted) _showMessage(context, error.message);
  } on Object {
    if (context.mounted) _showMessage(context, '视频导出失败，请检查保存位置后重试。');
  }
}

void _showMessage(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)?.showMotionSnackBar(context, SnackBar(content: Text(message)));

WidgetBuilder _downloadDialogBuilder(BuildContext origin, WidgetBuilder builder) {
  final tvMode = TvModeScope.isEnabled(origin);
  return motionOverlayBuilder(
    origin,
    (context) => TvRemoteShortcuts(
      enabled: tvMode,
      child: Builder(builder: builder),
    ),
  );
}

String formatVideoBytes(int bytes) {
  const kib = 1024;
  const mib = kib * 1024;
  const gib = mib * 1024;
  if (bytes >= gib) return '${(bytes / gib).toStringAsFixed(1)} GB';
  if (bytes >= mib) return '${(bytes / mib).toStringAsFixed(1)} MB';
  if (bytes >= kib) return '${(bytes / kib).toStringAsFixed(1)} KB';
  return '$bytes B';
}
