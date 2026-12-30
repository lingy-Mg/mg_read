/// Bottom-sheet surface for long audio queues.
///
/// Responsibilities:
/// - Present a safe, scrollable chapter catalog and preserve locked entries.
///
/// Notes:
/// - Sheets issue commands through the public controller and own no media state.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/audio_artwork.dart';
import '../api/audio_controller.dart';
import '../api/audio_models.dart';
import 'audio_player_surface.dart';
import 'audio_player_theme.dart';

Future<void> showAudioQueueSheet(
  BuildContext context, {
  required AudioPlayerSnapshot snapshot,
  required AudioPlayerController controller,
  AudioQueueArtworkBuilder? artworkBuilder,
}) => showModalBottomSheet<void>(
  enableDrag: !motionDisabled(context),
  context: context,
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  barrierColor: AudioPlayerColors.scrim,
  builder: motionOverlayBuilder(
    context,
    (sheetContext) => MotionTheme(
      data: Theme.of(sheetContext),
      child: _AudioQueueSheet(
        snapshot: snapshot,
        controller: controller,
        artworkBuilder: artworkBuilder,
        itemExtent: _queueItemExtent(sheetContext),
      ),
    ),
  ),
);

// Keep the initial chapter offset and list layout on the same row height.
// A two-line tile has 26 px of vertical padding and a 2 px label gap.
double _queueItemExtent(BuildContext context) {
  final text = Theme.of(context).textTheme;
  final scaler = MediaQuery.textScalerOf(context);
  double lineHeight(TextStyle? style, double size) =>
      (scaler.scale(style?.fontSize ?? size) * (style?.height ?? 1.5))
          .ceilToDouble();
  return math.max(
    76.0,
    30 + lineHeight(text.bodyMedium, 14) + lineHeight(text.bodySmall, 12),
  );
}

class _AudioQueueSheet extends StatefulWidget {
  const _AudioQueueSheet({
    required this.snapshot,
    required this.controller,
    required this.artworkBuilder,
    required this.itemExtent,
  });

  final AudioPlayerSnapshot snapshot;
  final AudioPlayerController controller;
  final AudioQueueArtworkBuilder? artworkBuilder;
  final double itemExtent;

  @override
  State<_AudioQueueSheet> createState() => _AudioQueueSheetState();
}

class _AudioQueueSheetState extends State<_AudioQueueSheet> {
  static const _padding = EdgeInsets.fromLTRB(16, 12, 16, 24);
  ScrollController? _scrollController;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handlePlayerChanged);
  }

  // Center once using the actual room below the header. Later playback
  // changes must not move the list away from the user's browsing position.
  ScrollController _initialController(
    AudioPlayerSnapshot snapshot,
    double height,
  ) {
    final currentIndex = snapshot.queueEntries.indexWhere(
      (entry) => entry.id == snapshot.currentTrack?.id,
    );
    final extent = widget.itemExtent;
    final maxScroll =
        _padding.vertical + snapshot.queueEntries.length * extent - height;
    final center = _padding.top + (currentIndex + .5) * extent;
    return ScrollController(
      initialScrollOffset: (center - height / 2).clamp(
        0.0,
        math.max(0.0, maxScroll),
      ),
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handlePlayerChanged);
    _scrollController?.dispose();
    super.dispose();
  }

  void _handlePlayerChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final liveSnapshot = widget.controller.snapshot;
    final snapshot = liveSnapshot.status == AudioPlayerStatus.ready
        ? liveSnapshot
        : widget.snapshot;
    final compact = MediaQuery.sizeOf(context).height < 420;
    return SafeArea(
      top: false,
      child: FractionallySizedBox(
        heightFactor: 0.84,
        alignment: Alignment.bottomCenter,
        child: AudioSurfacePanel(
          key: const Key('audio-queue-glass'),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AudioPlayerMetrics.sheetRadius),
          ),
          tone: AudioSurfaceTone.strong,
          child: MotionMaterial(
            color: Colors.transparent,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const _SheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 16, 14),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Wrap(
                          direction: compact ? Axis.horizontal : Axis.vertical,
                          crossAxisAlignment: compact
                              ? WrapCrossAlignment.center
                              : WrapCrossAlignment.start,
                          spacing: compact ? 12 : 3,
                          children: <Widget>[
                            Text(
                              '章节列表',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            Text(
                              '共 ${snapshot.queueEntries.length} 集',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: AudioPlayerColors.muted),
                            ),
                          ],
                        ),
                      ),
                      MotionIconButtonSurface(
                        child: IconButton(
                          key: const Key('audio-queue-close'),
                          tooltip: '关闭章节列表',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: AudioPlayerColors.divider),
                Expanded(
                  child: snapshot.queueEntries.isEmpty
                      ? const Center(child: Text('暂无可播放章节'))
                      : LayoutBuilder(
                          builder: (context, constraints) => ListView.builder(
                            key: const Key('audio-queue-list'),
                            controller: _scrollController ??=
                                _initialController(
                                  snapshot,
                                  constraints.maxHeight,
                                ),
                            padding: _padding,
                            itemExtent: widget.itemExtent,
                            itemCount: snapshot.queueEntries.length,
                            itemBuilder: (context, index) {
                              final entry = snapshot.queueEntries[index];
                              final selected =
                                  entry.id == snapshot.currentTrack?.id;
                              return _AudioQueueTile(
                                key: Key('audio-queue-track-${entry.id}'),
                                entry: entry,
                                index: index,
                                selected: selected,
                                playing: selected && snapshot.playing,
                                artworkBuilder: widget.artworkBuilder,
                                onTap: entry.isLocked
                                    ? null
                                    : () {
                                        Navigator.of(context).pop();
                                        if (!selected) {
                                          unawaited(
                                            widget.controller.selectQueueEntry(
                                              entry.id,
                                            ),
                                          );
                                        }
                                      },
                              );
                            },
                          ),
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

class _AudioQueueTile extends StatelessWidget {
  const _AudioQueueTile({
    required this.entry,
    required this.index,
    required this.selected,
    required this.playing,
    required this.artworkBuilder,
    required this.onTap,
    super.key,
  });

  final AudioQueueEntry entry;
  final int index;
  final bool selected;
  final bool playing;
  final AudioQueueArtworkBuilder? artworkBuilder;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final titleStyle = (text.bodyMedium ?? DefaultTextStyle.of(context).style)
        .copyWith(
          color: entry.isLocked
              ? AudioPlayerColors.subtle
              : AudioPlayerColors.ink,
          fontWeight: selected ? text.titleSmall?.fontWeight : null,
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: MotionMaterial(
        color: selected
            ? AudioPlayerColors.selectedSurface
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            child: Row(
              children: <Widget>[
                _AudioQueueArtwork(
                  entry: entry,
                  index: index,
                  selected: selected,
                  playing: playing,
                  artworkBuilder: artworkBuilder,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      selected
                          ? _OverflowingQueueTitle(
                              text: entry.title,
                              style: titleStyle,
                            )
                          : Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: titleStyle,
                            ),
                      const SizedBox(height: 2),
                      Text(
                        entry.isLocked
                            ? '需解锁后播放'
                            : selected
                            ? (playing ? '正在播放' : '已暂停')
                            : entry.creator ?? '可播放',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: selected
                              ? AudioPlayerColors.selected
                              : AudioPlayerColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  entry.isLocked
                      ? Icons.lock_outline_rounded
                      : Icons.play_arrow_rounded,
                  size: 20,
                  color: selected
                      ? AudioPlayerColors.selected
                      : AudioPlayerColors.subtle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AudioQueueArtwork extends StatelessWidget {
  const _AudioQueueArtwork({
    required this.entry,
    required this.index,
    required this.selected,
    required this.playing,
    required this.artworkBuilder,
  });

  final AudioQueueEntry entry;
  final int index;
  final bool selected;
  final bool playing;
  final AudioQueueArtworkBuilder? artworkBuilder;

  @override
  Widget build(BuildContext context) {
    final artwork = artworkBuilder?.call(context, entry);
    return SizedBox.square(
      dimension: 42,
      child: ClipRRect(
        key: Key('audio-queue-artwork-${entry.id}'),
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            artwork ?? const _AudioQueueArtworkPlaceholder(),
            if (selected)
              ColoredBox(color: Colors.black.withValues(alpha: 0.28)),
            if (selected)
              Center(child: _AudioPlayingIndicator(playing: playing))
            else
              Align(
                alignment: Alignment.bottomRight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.58),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(8),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    child: Text(
                      '${index + 1}',
                      style: Theme.of(
                        context,
                      ).textTheme.labelSmall?.copyWith(color: Colors.white),
                    ),
                  ),
                ),
              ),
            if (entry.isLocked)
              const ColoredBox(
                color: Color(0x52000000),
                child: Center(
                  child: Icon(
                    Icons.lock_outline_rounded,
                    size: 18,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AudioQueueArtworkPlaceholder extends StatelessWidget {
  const _AudioQueueArtworkPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            AudioPlayerColors.coverStart,
            AudioPlayerColors.coverEnd,
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.headphones_rounded,
          size: 22,
          color: AudioPlayerColors.ink,
        ),
      ),
    );
  }
}

class _OverflowingQueueTitle extends StatelessWidget {
  const _OverflowingQueueTitle({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textPainter = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final size = textPainter.size;
        textPainter.dispose();
        final overflow = size.width - constraints.maxWidth;
        if (overflow <= 0.5 || MediaQuery.disableAnimationsOf(context)) {
          return Text(
            text,
            key: const Key('audio-queue-current-title-static'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
        }
        final duration = Duration(
          milliseconds: ((overflow / 24) * 1000).round().clamp(2400, 9000),
        );
        return SizedBox(
          key: const Key('audio-queue-current-title'),
          height: size.height,
          child: ClipRect(
            child: _QueueTitleMarquee(
              distance: overflow,
              duration: duration,
              text: text,
              textWidth: size.width,
              style: style,
            ),
          ),
        );
      },
    );
  }
}

class _QueueTitleMarquee extends StatefulWidget {
  const _QueueTitleMarquee({
    required this.distance,
    required this.duration,
    required this.text,
    required this.textWidth,
    required this.style,
  });

  final double distance;
  final Duration duration;
  final String text;
  final double textWidth;
  final TextStyle style;

  @override
  State<_QueueTitleMarquee> createState() => _QueueTitleMarqueeState();
}

class _QueueTitleMarqueeState extends State<_QueueTitleMarquee>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(vsync: this, duration: widget.duration)
      ..repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _QueueTitleMarquee oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _animation.duration = widget.duration;
      _animation.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      child: OverflowBox(
        alignment: Alignment.centerLeft,
        minWidth: widget.textWidth,
        maxWidth: widget.textWidth,
        child: Text(
          widget.text,
          key: const Key('audio-queue-current-title-marquee'),
          maxLines: 1,
          softWrap: false,
          style: widget.style,
        ),
      ),
      builder: (context, child) => Transform.translate(
        offset: Offset(-widget.distance * _animation.value, 0),
        child: child,
      ),
    );
  }
}

class _AudioPlayingIndicator extends StatefulWidget {
  const _AudioPlayingIndicator({required this.playing});

  final bool playing;

  @override
  State<_AudioPlayingIndicator> createState() => _AudioPlayingIndicatorState();
}

class _AudioPlayingIndicatorState extends State<_AudioPlayingIndicator>
    with SingleTickerProviderStateMixin {
  static const _barCount = 5;
  static const _barLevels = <List<double>>[
    <double>[.18, .76, .42, .94, .31, .63, .24],
    <double>[.58, .22, .84, .37, .69, .16, .91, .46, .28],
    <double>[.33, .88, .19, .56, .97, .41],
    <double>[.81, .35, .62, .14, .73, .27, .92, .48],
    <double>[.26, .67, .39, .86, .18, .52, .95, .32, .71, .21],
  ];
  late final AnimationController _animation;
  bool _disableAnimations = false;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1160),
      value: 0.08,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _AudioPlayingIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) _syncAnimation();
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  void _syncAnimation() {
    if (widget.playing && !_disableAnimations) {
      _animation.repeat();
      return;
    }
    _animation.stop();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: widget.playing ? '正在播放' : '当前章节',
      child: SizedBox(
        key: const Key('audio-queue-playing-indicator'),
        width: 22,
        height: 20,
        child: AnimatedBuilder(
          animation: _animation,
          builder: (context, child) {
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: List<Widget>.generate(_barCount, (index) {
                final height = 5 + _irregularBarAmount(index) * 13;
                return SizedBox(
                  key: Key('audio-queue-playing-bar-$index'),
                  width: 2.4,
                  height: height,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      color: AudioPlayerColors.backgroundBottom,
                      borderRadius: BorderRadius.all(Radius.circular(2)),
                    ),
                  ),
                );
              }),
            );
          },
        ),
      ),
    );
  }

  double _irregularBarAmount(int index) {
    final levels = _barLevels[index];
    final position = _animation.value * levels.length;
    final current = position.floor() % levels.length;
    final next = (current + 1) % levels.length;
    final eased = Curves.easeInOutCubic.transform(position - position.floor());
    return levels[current] + (levels[next] - levels[current]) * eased;
  }
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 38,
        height: 4,
        margin: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: AudioPlayerColors.track,
          borderRadius: BorderRadius.circular(99),
        ),
      ),
    );
  }
}
