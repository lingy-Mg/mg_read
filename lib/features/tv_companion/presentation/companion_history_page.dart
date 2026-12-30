/// Local video history remains available when the TV is offline. Concurrent
/// device branches are shown explicitly instead of silently picking a winner.
library;

import 'package:mg_read_motion/mg_read_motion.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/widgets/app_status_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/tv_search_shortcuts.dart';

import '../application/companion_controller.dart';
import '../domain/companion_models.dart';
import '../domain/companion_command.dart';
import 'companion_messages.dart';

class CompanionHistoryPage extends ConsumerStatefulWidget {
  const CompanionHistoryPage({super.key});
  @override
  ConsumerState<CompanionHistoryPage> createState() => _CompanionHistoryPageState();
}

class _CompanionHistoryPageState extends ConsumerState<CompanionHistoryPage> {
  List<VideoHistoryCheckpoint> _entries = [];
  bool _busy = false;
  String? _error;
  VideoHistoryCheckpoint? _resuming;
  (VideoHistoryCheckpoint, String)? _resumeError;
  final _errorKey = GlobalKey();
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _resumeError = null;
    });
    try {
      final getter = ref.read(companionLibraryProvider);
      if (getter == null) throw const CompanionFailure('library_unavailable');
      final entries = await (await getter()).listVideoHistory(limit: 500, includeRemoteBranches: true);
      final distinct = <String, VideoHistoryCheckpoint>{};
      for (final entry in entries) {
        final item = entry.checkpoint;
        distinct.putIfAbsent(jsonEncode([item.sourceKey, item.originDeviceId, item.playbackSessionId, item.sequence]), () => item);
      }
      if (mounted) setState(() => _entries = distinct.values.toList(growable: false));
    } on Object {
      if (mounted) setState(() => _error = '观看记录暂时无法读取，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(companionControllerProvider);
    final tv = TvModeScope.isEnabled(context);
    const title = '本机与 TV 观看记录';
    void refresh() {
      if (_busy) return;
      unawaited(_load());
    }

    Widget action(VideoHistoryCheckpoint entry, {required bool remote}) {
      final available = !remote || service.connectionStatus == CompanionConnectionStatus.connected;
      final label = remote ? '在 ${service.selectedLabel} 继续' : '在本机继续';
      final icon = Icon(remote ? Icons.tv : Icons.phone_android);
      void play() => _play(entry, remote);
      if (!tv) {
        return TextButton.icon(onPressed: available && !_busy ? play : null, icon: icon, label: Text(label));
      }
      // Keep the selected device branch focused while its player covers this page.
      return TvFocusable(
        onPressed: available ? play : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(width: 8),
            Flexible(child: Text(label)),
          ],
        ),
      );
    }

    return AnimatedBuilder(
      animation: service,
      builder: (context, _) {
        final body = ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'TV 离线时也能查看已同步的记录。在手机上继续播放不会停止电视上的播放。',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            if (_busy && _resuming == null) const MotionLinearProgressIndicator(key: Key('companion-history-loading')),
            if (_error != null)
              AppStatusPanel(
                icon: Icons.cloud_off_rounded,
                title: _error!,
                isError: true,
                action: tv
                    ? TvFocusable(onPressed: refresh, child: const Text('重新读取'))
                    : TextButton.icon(onPressed: refresh, icon: const Icon(Icons.refresh_rounded), label: const Text('重新读取')),
              ),
            if (_entries.isEmpty && !_busy && _error == null)
              const AppStatusPanel(icon: Icons.history_rounded, title: '暂无观看记录', description: '开始播放后，视频进度会自动保存在这里。'),
            for (final entry in _entries)
              MotionCard(
                margin: const EdgeInsets.only(bottom: 12),
                key: ValueKey((entry.sourceKey, entry.originDeviceId, entry.playbackSessionId, entry.sequence)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.title, style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        '${entry.originDeviceId == service.identity?.deviceId ? '本机' : service.deviceLabel(entry.originDeviceId)} · ${_time(entry.position)} / ${_time(entry.duration)}',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      if (entry.duration > Duration.zero || _resuming == entry) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: MotionLinearProgressIndicator(
                            value: _resuming == entry
                                ? null
                                : (entry.position.inMicroseconds / entry.duration.inMicroseconds).clamp(0.0, 1.0),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        entry.updatedAtUtc.toLocal().toString().substring(0, 19),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                      Wrap(spacing: 12, runSpacing: tv ? 8 : 0, children: [action(entry, remote: false), action(entry, remote: true)]),
                      if (_resumeError?.$1 == entry)
                        Semantics(
                          key: _errorKey,
                          liveRegion: true,
                          child: Text(
                            _resumeError!.$2,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
        final page = MotionScaffold(
          body: SafeArea(
            child: AppSecondaryPageContent(
              child: Column(
                children: [
                  AppSecondaryPageTopBar(
                    title: title,
                    onBack: () => Navigator.of(context).maybePop(),
                    actions: [AppSecondaryPageIconButton(label: '刷新观看记录', icon: Icons.refresh_rounded, onPressed: refresh)],
                  ),
                  Expanded(child: body),
                ],
              ),
            ),
          ),
        );
        return tv ? TvSearchShortcuts(onRefresh: refresh, child: page) : page;
      },
    );
  }

  Future<void> _play(VideoHistoryCheckpoint checkpoint, bool tv) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _resuming = checkpoint;
      _resumeError = null;
    });
    try {
      if (tv) {
        final service = ref.read(companionControllerProvider);
        final result = await service.handoff(
          CompanionContentRef(
            pluginId: checkpoint.pluginId,
            pluginVersion: checkpoint.pluginVersion,
            contentId: checkpoint.contentId,
            title: checkpoint.title,
            groupId: checkpoint.groupId,
            episodeId: checkpoint.episodeId,
            positionMs: checkpoint.position.inMilliseconds,
          ),
        );
        if (result.phase != CompanionCommandPhase.started) throw CompanionFailure(result.code ?? 'operation_failed');
        if (mounted) ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('TV 已实际起播。')));
      } else {
        await ref.read(companionLocalResumeLauncherProvider)(checkpoint);
      }
    } on Object catch (error) {
      // 续播失败只影响选中的设备分支，不刷新列表或把提示挪到屏幕外的页首。
      if (!mounted) return;
      _resumeError = (checkpoint, companionErrorText(error is CompanionFailure ? error.code : 'operation_failed'));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _errorKey.currentContext;
        if (target != null) Scrollable.ensureVisible(target, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _resuming = null;
        });
        if (_resumeError == null) unawaited(_load());
      }
    }
  }

  String _time(Duration value) => '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';
}
