/// Compact end-of-episode actions shown when automatic continuation is absent.
library;

// Package-private UI helper.
// ignore_for_file: public_member_api_docs

import 'package:flutter/material.dart';

import '../api/models.dart';
import 'video_episode_selection.dart';
import 'video_player_visuals.dart';

final class VideoPlayerCompletionLayer extends StatelessWidget {
  const VideoPlayerCompletionLayer({
    required this.snapshot,
    required this.tvMode,
    required this.onReplay,
    required this.onNextEpisode,
    super.key,
  });

  final VideoPlayerSnapshot snapshot;
  final bool tvMode;
  final VoidCallback onReplay;
  final VoidCallback onNextEpisode;

  @override
  Widget build(BuildContext context) {
    final next = adjacentVideoSelection(
      snapshot.groups,
      snapshot.activeGroupId,
      snapshot.activeEpisodeId,
      direction: 1,
    )?.episode;
    final size = MediaQuery.sizeOf(context);
    final large = tvMode && size.width >= 900;
    final compact = size.height < 420;
    final bigText = MediaQuery.textScalerOf(context).scale(16) > 21;
    final showNext = next != null && !compact && !bigText;
    // Let the TV control band keep its focus and its existing replay/next
    // targets. The completion notice must never block the seek bar or Back.
    if (tvMode) {
      if (snapshot.controlsVisible && (compact || bigText)) {
        return const SizedBox.shrink();
      }
      return IgnorePointer(
        child: Align(
          alignment: const Alignment(0, -.38),
          child: VideoPlayerTransientFeedbackPanel(
            key: const Key('video-player-completed'),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            child: Text(
              '本集播放完毕',
              style: TextStyle(
                fontSize: large ? 24 : 18,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ),
      );
    }
    if (snapshot.controlsLocked) return const SizedBox.shrink();
    return SafeArea(
      minimum: const EdgeInsets.symmetric(horizontal: 12),
      child: Align(
        alignment: const Alignment(0, -.08),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 410,
            maxHeight: (size.height - 210).clamp(96.0, 340.0),
          ),
          child: SingleChildScrollView(
            child: VideoPlayerGlassPanel(
              key: const Key('video-player-completed'),
              borderRadius: BorderRadius.circular(14),
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 12 : 20,
                vertical: compact ? 10 : 18,
              ),
              showShadow: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '本集播放完毕',
                    style: TextStyle(
                      color: videoPlayerForeground,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (showNext) ...[
                    const SizedBox(height: 6),
                    Text(
                      '接下来播放 · ${next.title}',
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: videoPlayerSecondary,
                        fontSize: 14,
                      ),
                    ),
                  ],
                  SizedBox(height: compact ? 8 : 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        key: const Key('video-player-replay'),
                        onPressed: onReplay,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(112, 48),
                          backgroundColor: next == null
                              ? videoPlayerAccent
                              : const Color(0xFF363636),
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.replay_rounded, size: 20),
                        label: const Text('重新播放'),
                      ),
                      if (next != null)
                        FilledButton.icon(
                          key: const Key('video-player-completed-next'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(112, 48),
                          ),
                          onPressed: onNextEpisode,
                          icon: const Icon(Icons.skip_next_rounded, size: 21),
                          label: const Text('下一集'),
                        ),
                    ],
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
