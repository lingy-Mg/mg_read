/// TV speed choices keep the active value marked when focus moves away.
part of 'video_player_tv_chrome.dart';

class _TvRatePicker extends StatelessWidget {
  const _TvRatePicker({required this.rate});
  final double rate;

  @override
  Widget build(BuildContext context) {
    final fontSize = MediaQuery.textScalerOf(context).scale(22);
    final initial = videoPlayerRates.contains(rate) ? rate : 1.0;
    return MotionDialog(
      key: const Key('tv-video-rate-picker'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      constraints: const BoxConstraints(maxWidth: 620),
      backgroundColor: videoPlayerGlass,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '播放速度',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: videoPlayerForeground,
                      fontSize: 24,
                      fontWeight: videoPlayerMedium,
                    ),
                  ),
                ),
                FilledButton(
                  key: const Key('tv-video-rate-close'),
                  style: videoPlayerTvButtonStyle(context, compact: true),
                  onPressed: () => Navigator.pop(context),
                  child: const Icon(Icons.close_rounded, semanticLabel: '关闭'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const gap = 12.0;
                    final available = constraints.maxWidth + gap;
                    final columns = available >= (fontSize * 3.4 + 48) * 4
                        ? 4
                        : available >= (fontSize * 3.4 + 48) * 2
                        ? 2
                        : 1;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final option in videoPlayerRates)
                          SizedBox(
                            width: available / columns - gap,
                            child: Builder(
                              builder: (context) =>
                                  _choice(context, option, initial),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _choice(BuildContext context, double option, double initial) =>
      Semantics(
        selected: option == rate,
        child: FilledButton(
          key: Key('tv-video-rate-$option'),
          autofocus: option == initial,
          onFocusChange: (focused) {
            if (focused) {
              Scrollable.ensureVisible(context, alignment: .5);
            }
          },
          style: videoPlayerTvButtonStyle(context, selected: option == rate),
          onPressed: () => Navigator.pop(context, option),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (option == rate) ...[
                const Icon(Icons.check_rounded, color: videoPlayerAccent),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  videoPlayerRateLabel(option),
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: option == rate
                        ? videoPlayerMedium
                        : videoPlayerRegular,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}
