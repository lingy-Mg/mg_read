/// Package-private loading, empty and failure presentation for video sessions.
///
/// Responsibilities:
/// - Keep the first-frame placeholder visible until real video content arrives.
/// - Provide bounded retry and exit actions for terminal session states.
///
/// Notes:
/// - This layer contains no backend, persistence or host navigation logic.
library;

// Cross-file UI helpers are intentionally package-private despite Dart's
// library-level public naming rules.
// ignore_for_file: public_member_api_docs

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../api/models.dart';
import 'video_episode_selection.dart';
import 'video_player_visuals.dart';
import 'video_player_tv_style.dart';

/// First-frame, empty and failure carrier shown above the video surface.
final class VideoSessionStatusLayer extends StatelessWidget {
  const VideoSessionStatusLayer({
    required this.snapshot,
    required this.tvMode,
    this.networkStats,
    required this.onRetry,
    required this.onExit,
    required this.onEpisodes,
    super.key,
  });

  final VideoPlayerSnapshot snapshot;
  final bool tvMode;
  final Widget? networkStats;
  final Future<void> Function() onRetry;
  final Future<void> Function() onExit;
  final Future<void> Function() onEpisodes;

  @override
  Widget build(BuildContext context) {
    final bool failure = snapshot.status == VideoPlayerStatus.failure;
    final bool empty = snapshot.status == VideoPlayerStatus.empty;
    final String? failureLocation = snapshot.failure?.location;
    final String? failureCode = snapshot.failure?.code;
    final groupId = snapshot.activeGroupId;
    final episodeId = snapshot.activeEpisodeId;
    final selection = groupId == null || episodeId == null
        ? null
        : videoSelectionById(snapshot.groups, groupId, episodeId);
    final large = tvMode && MediaQuery.sizeOf(context).width >= 900;
    final secondary = TextStyle(
      fontSize: large ? 17 : 13,
      color: videoPlayerSecondary,
    );
    final preparing = !failure && !empty;
    return ColoredBox(
      color: videoPlayerBackground,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                large ? 28 : 8,
                large ? 20 : 4,
                16,
                0,
              ),
              child: Row(
                children: [
                  MotionIconButtonSurface(
                    child: IconButton(
                      key: const Key('video-player-status-back'),
                      tooltip: '返回',
                      style: IconButton.styleFrom(
                        foregroundColor: videoPlayerForeground,
                        minimumSize: const Size.square(48),
                      ),
                      onPressed: () => unawaited(onExit()),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      snapshot.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: large ? 24 : 16,
                        color: Colors.white,
                        fontWeight: videoPlayerMedium,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    8,
                    20,
                    MediaQuery.sizeOf(context).height < 480 ? 12 : 56,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: large ? 670 : 440),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (preparing)
                          const MotionCircularProgressIndicator(
                            key: Key('video-player-loading'),
                            color: videoPlayerAccent,
                          )
                        else
                          Icon(
                            failure
                                ? Icons.error_outline_rounded
                                : Icons.video_library_outlined,
                            size: large ? 48 : 36,
                            color: videoPlayerSecondary,
                          ),
                        const SizedBox(height: 14),
                        Text(
                          failure
                              ? snapshot.failure?.message ?? '视频播放失败'
                              : empty
                              ? '暂无可播放选集'
                              : '正在准备视频',
                          key: const Key('video-player-status-message'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: videoPlayerForeground,
                            fontSize: large ? 25 : 17,
                            fontWeight: failure
                                ? videoPlayerMedium
                                : videoPlayerRegular,
                            height: 1.45,
                          ),
                        ),
                        if (selection != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            '${selection.group.title} · ${selection.episode.title}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: secondary,
                          ),
                        ],
                        if (preparing) ?networkStats,
                        if (failure) ...[
                          const SizedBox(height: 20),
                          Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: [
                              _RecoveryAction(
                                id: 'video-player-retry',
                                title: '重试',
                                icon: Icons.refresh_rounded,
                                onPressed: onRetry,
                                primary: true,
                                tvMode: tvMode,
                                large: large,
                              ),
                              if (snapshot.groups.any(
                                (group) => group.episodes.isNotEmpty,
                              ))
                                _RecoveryAction(
                                  id: 'video-player-failure-episodes',
                                  title: '切换选集',
                                  icon: Icons.playlist_play_rounded,
                                  onPressed: onEpisodes,
                                  primary: false,
                                  tvMode: tvMode,
                                  large: large,
                                ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          if (failureLocation != null)
                            Text(
                              '发生位置：$failureLocation',
                              key: const Key('video-player-status-location'),
                              textAlign: TextAlign.center,
                              style: secondary,
                            ),
                          if (failureCode != null)
                            Text(
                              '诊断编号：$failureCode',
                              key: const Key('video-player-status-code'),
                              textAlign: TextAlign.center,
                              style: secondary,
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
    );
  }
}

class _RecoveryAction extends StatefulWidget {
  const _RecoveryAction({
    required this.id,
    required this.title,
    required this.icon,
    required this.onPressed,
    required this.primary,
    required this.tvMode,
    required this.large,
  });
  final String id, title;
  final IconData icon;
  final Future<void> Function() onPressed;
  final bool primary, tvMode, large;

  @override
  State<_RecoveryAction> createState() => _RecoveryActionState();
}

class _RecoveryActionState extends State<_RecoveryAction> {
  final _node = FocusNode();

  @override
  void initState() {
    super.initState();
    if (widget.primary && widget.tvMode) {
      // The picture already owns primary focus when a decoder error arrives.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) != false) {
          _node.requestFocus();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.tvMode
        ? videoPlayerTvButtonStyle(context)
        : FilledButton.styleFrom(
            backgroundColor: widget.primary
                ? videoPlayerAccent
                : const Color(0xFF303030),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          );
    return FilledButton.icon(
      key: Key(widget.id),
      focusNode: _node,
      onPressed: () => unawaited(widget.onPressed()),
      style: style.copyWith(
        minimumSize: WidgetStatePropertyAll(
          Size(widget.large ? 152 : 110, widget.large ? 60 : 48),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        ),
      ),
      icon: Icon(widget.icon, size: widget.large ? 26 : 21),
      label: Text(
        widget.title,
        style: TextStyle(
          fontSize: widget.large ? 21 : 15,
          fontWeight: widget.primary ? videoPlayerMedium : videoPlayerRegular,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }
}

/// Maps public video fit semantics to Flutter surface layout.
BoxFit videoBoxFit(VideoFitMode mode) => switch (mode) {
  VideoFitMode.contain => BoxFit.contain,
  VideoFitMode.cover => BoxFit.cover,
  VideoFitMode.stretch => BoxFit.fill,
};
