/// 手机底栏右侧的音频封面。仅监听现有会话，点击展开，长按或右键打开播放控制。
/// 进度事件只刷新圆环和状态，切换曲目时才重新解析封面。
part of 'source_audio_playback_host.dart';

enum _NavigationAudioAction { play, pause, stop }

final class _SourceAudioNavigationPlayer extends StatefulWidget {
  const _SourceAudioNavigationPlayer({
    required this.request,
    required this.controller,
    required this.onVisibilityChanged,
    required this.onExpand,
    required this.onStop,
    super.key,
  });

  final SourceAudioPlaybackRequest request;
  final AudioPlayerController controller;
  final ValueChanged<bool> onVisibilityChanged;
  final VoidCallback onExpand;
  final VoidCallback onStop;

  @override
  State<_SourceAudioNavigationPlayer> createState() => _SourceAudioNavigationPlayerState();
}

final class _SourceAudioNavigationPlayerState extends State<_SourceAudioNavigationPlayer> {
  @override
  void initState() {
    super.initState();
    widget.onVisibilityChanged(true);
  }

  @override
  void dispose() {
    widget.onVisibilityChanged(false);
    super.dispose();
  }

  Future<void> _showControls() async {
    final controller = widget.controller;
    final playing = controller.snapshot.playing;
    final button = context.findRenderObject()! as RenderBox;
    final overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final origin = button.localToGlobal(Offset.zero, ancestor: overlay);
    final action = await showMenu<_NavigationAudioAction>(
      context: context,
      position: RelativeRect.fromRect(origin & button.size, Offset.zero & overlay.size),
      popUpAnimationStyle: AppMotion.overlayStyle(context),
      items: [
        PopupMenuItem(
          key: const Key('source-audio-mini-toggle'),
          value: playing ? _NavigationAudioAction.pause : _NavigationAudioAction.play,
          child: Text(playing ? '暂停' : '继续播放'),
        ),
        const PopupMenuItem(key: Key('source-audio-mini-stop'), value: _NavigationAudioAction.stop, child: Text('停止并关闭')),
      ],
    );
    if (!mounted || controller != widget.controller) return;
    switch (action) {
      case _NavigationAudioAction.play:
        await controller.play();
      case _NavigationAudioAction.pause:
        await controller.pause();
      case _NavigationAudioAction.stop:
        widget.onStop();
      case null:
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final summary = widget.request.detail.summary;
    AudioTrack? displayedTrack;
    Widget? artwork;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tokens.surface,
        boxShadow: [BoxShadow(color: tokens.shadow.withValues(alpha: 0.18), blurRadius: AppSpacing.regular, offset: const Offset(0, 3))],
      ),
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final snapshot = widget.controller.snapshot;
          final track = snapshot.currentTrack;
          if (artwork == null || displayedTrack != track) {
            displayedTrack = track;
            artwork = _sourceAudioArtworkFor(
              context,
              localBytes: track?.artworkBytes ?? summary.coverBytes,
              artwork: track?.artwork ?? summary.coverUrl,
              request: widget.request,
              imageKey: const Key('source-audio-artwork'),
              placeholder: ColoredBox(
                color: tokens.accentSoft,
                child: Icon(Icons.headphones_rounded, color: tokens.accent, size: AppSpacing.bottomNavigationIconSize),
              ),
            );
          }
          final duration = snapshot.duration.inMicroseconds;
          final progress = duration > 0 ? (snapshot.position.inMicroseconds / duration).clamp(0.0, 1.0) : null;
          final failed = snapshot.failure != null;
          final waiting = snapshot.buffering || snapshot.resourceLoading;
          final status = failed
              ? '播放出错'
              : waiting
              ? '正在缓冲'
              : snapshot.playing
              ? '正在播放'
              : '已暂停';
          return Semantics(
            key: const Key('source-audio-navigation-player'),
            container: true,
            button: true,
            excludeSemantics: true,
            label: '${summary.title}，${track?.title ?? widget.request.chapter.title}，$status',
            value: progress == null ? null : '${(progress * 100).round()}%',
            hint: '点按返回播放器，长按打开播放控制',
            onTap: widget.onExpand,
            onLongPress: _showControls,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Padding(
                  padding: const EdgeInsets.all(3),
                  child: ClipOval(
                    key: const Key('source-audio-mini-cover'),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        artwork!,
                        if (failed || !snapshot.playing)
                          ColoredBox(
                            color: Colors.black38,
                            child: Icon(
                              failed
                                  ? Icons.error_outline_rounded
                                  : waiting
                                  ? Icons.hourglass_top_rounded
                                  : Icons.play_arrow_rounded,
                              color: Colors.white,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                CustomPaint(painter: _AudioProgressRing(progress, failed ? tokens.warning : tokens.accent, tokens.divider)),
                MotionMaterial(
                  key: const Key('source-audio-mini-player'),
                  color: Colors.transparent,
                  child: InkResponse(
                    customBorder: const CircleBorder(),
                    containedInkWell: true,
                    onTap: widget.onExpand,
                    onLongPress: _showControls,
                    onSecondaryTap: _showControls,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

final class _AudioProgressRing extends CustomPainter {
  const _AudioProgressRing(this.progress, this.color, this.trackColor);

  final double? progress;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 1.5;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = trackColor;
    canvas.drawCircle(center, radius, paint);
    if (progress == null) return;
    const start = -math.pi / 2;
    final sweep = math.pi * 2 * progress!;
    paint.color = color;
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius), start, sweep, false, paint);
    canvas.drawCircle(center + Offset.fromDirection(start + sweep, radius), 2, paint..style = PaintingStyle.fill);
  }

  @override
  bool shouldRepaint(_AudioProgressRing oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color || oldDelegate.trackColor != trackColor;
}
