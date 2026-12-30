/// Loading, empty and blocking-error surfaces for the audio player.
///
/// Responsibilities:
/// - Keep non-ready states visually consistent with the immersive player.
/// - Provide clear recovery and exit actions with diagnostic details.
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import 'audio_player_artwork_stage.dart';
import 'audio_player_surface.dart';
import 'audio_player_theme.dart';

final class AudioLoadingView extends StatelessWidget {
  const AudioLoadingView({required this.onBack, super.key});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        const AudioPlayerAmbientBackground(),
        SafeArea(
          child: LayoutBuilder(
            builder: (context, viewport) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: viewport.maxHeight),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          MotionIconButtonSurface(
                            child: IconButton(
                              key: const Key('audio-back'),
                              tooltip: '返回',
                              onPressed: onBack,
                              icon: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 30,
                              ),
                            ),
                          ),
                          const Expanded(child: Center(child: Text('正在加载'))),
                          const SizedBox(width: 48),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: SizedBox.square(
                          dimension: (viewport.biggest.shortestSide - 100)
                              .clamp(120, 320),
                          child: const _SkeletonCover(),
                        ),
                      ),
                      const _SkeletonBar(width: 220, height: 18),
                      const SizedBox(height: 12),
                      const _SkeletonBar(width: 132, height: 13),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            SizedBox.square(
                              dimension: 18,
                              child: MotionCircularProgressIndicator(
                                strokeWidth: 2,
                              ),
                            ),
                            SizedBox(width: 12),
                            Text('正在准备音频…'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

final class AudioErrorView extends StatelessWidget {
  const AudioErrorView({
    required this.message,
    this.title = '暂时无法播放',
    this.location,
    this.diagnosticCode,
    this.technicalDetail,
    required this.onBack,
    required this.onRetry,
    super.key,
  });

  final String title;
  final String message;
  final String? location;
  final String? diagnosticCode;
  final String? technicalDetail;
  final VoidCallback onBack;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final diagnosticStyle = text.bodySmall?.copyWith(
      color: AudioPlayerColors.muted,
    );
    final compact = MediaQuery.sizeOf(context).height < 420;
    return Stack(
      fit: StackFit.expand,
      children: [
        const AudioPlayerAmbientBackground(),
        SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Row(
                  children: [
                    MotionIconButtonSurface(
                      child: IconButton(
                        key: const Key('audio-back'),
                        tooltip: '返回',
                        onPressed: onBack,
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                    ),
                    if (compact)
                      Expanded(
                        child: Text(
                          title,
                          style: text.titleLarge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(20, compact ? 8 : 26, 20, 24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        key: const Key('audio-error-glass'),
                        children: [
                          if (!compact) ...[
                            const Icon(
                              Icons.headset_off_rounded,
                              size: 40,
                              color: AudioPlayerColors.warning,
                            ),
                            const SizedBox(height: 14),
                            Text(
                              title,
                              textAlign: TextAlign.center,
                              style: text.titleLarge,
                            ),
                            const SizedBox(height: 8),
                          ],
                          Text(
                            message,
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(
                              color: AudioPlayerColors.muted,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            key: const Key('audio-retry'),
                            onPressed: onRetry,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(146, 48),
                              backgroundColor: AudioPlayerColors.accent,
                              foregroundColor:
                                  AudioPlayerColors.backgroundBottom,
                              textStyle: text.labelLarge,
                            ),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('重新加载'),
                          ),
                          if (location != null ||
                              diagnosticCode != null ||
                              technicalDetail != null) ...[
                            const SizedBox(height: 24),
                            AudioSurfacePanel(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                spacing: 6,
                                children: [
                                  if (location != null)
                                    Text(
                                      '发生位置：$location',
                                      style: diagnosticStyle,
                                    ),
                                  if (diagnosticCode != null)
                                    Text(
                                      '诊断编号：$diagnosticCode',
                                      style: diagnosticStyle,
                                    ),
                                  if (technicalDetail != null) ...[
                                    Text('技术原因：', style: diagnosticStyle),
                                    SelectableText(
                                      technicalDetail!,
                                      style: diagnosticStyle,
                                    ),
                                  ],
                                ],
                              ),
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
      ],
    );
  }
}

class _SkeletonCover extends StatelessWidget {
  const _SkeletonCover();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AudioPlayerColors.control,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Icon(
        Icons.graphic_eq_rounded,
        size: 52,
        color: AudioPlayerColors.track,
      ),
    );
  }
}

class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar({required this.width, required this.height});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: AudioPlayerColors.control,
      borderRadius: BorderRadius.circular(99),
    ),
  );
}
