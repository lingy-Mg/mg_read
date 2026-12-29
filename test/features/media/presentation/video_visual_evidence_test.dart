/// Production video view and settings; only transport and durable state are fake.
/// No MediaKit/native playback, network, database, or desktop window is started.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/features/tv_companion/presentation/video_tv_picker_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

import '../../../support/visual_evidence.dart';

void main() {
  for (final (name, size, platform, tvMode) in [
    ('portrait', const Size(390, 844), TargetPlatform.android, false),
    ('phone-landscape', const Size(844, 390), TargetPlatform.android, false),
    ('desktop', const Size(1120, 720), TargetPlatform.windows, false),
    ('tv', const Size(1280, 720), TargetPlatform.android, true),
  ]) {
    testWidgets('production video controls and panels evidence $name', (tester) async {
      await loadVisualEvidenceFonts();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _VisualVideoBackend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        visualEvidenceHost(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.dark(),
            home: VideoPlayerView(
              contentId: 'visual-video',
              dataSource: const _VisualVideoSource(),
              stateStore: _VisualVideoStore(),
              backendFactory: () => backend,
              controller: controller,
              tvMode: tvMode,
              topRightAction: IconButton(
                tooltip: '在电视上播放',
                onPressed: () {},
                icon: const Icon(Icons.cast_rounded, color: Colors.white),
              ),
              controlsAutoHideDelay: const Duration(hours: 1),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('video-player-loading')), findsOneWidget);
      expect(find.byKey(const Key('video-player-play-pause')), findsNothing);
      await tester.pump(const Duration(milliseconds: 440));
      await captureVisualEvidence(tester, 'video-$name-loading');
      backend.state.value = backend.state.value.copyWith(firstFrameReady: true);
      await tester.pumpAndSettle();
      if (tvMode) {
        await controller.handleRemoteKey(VideoRemoteKey.up);
        await tester.pumpAndSettle();
      }
      expect(find.byKey(Key(tvMode ? 'tv-video-bottom-band' : 'video-player-controls')), findsOneWidget);
      expect(find.text('本地视频测试'), findsWidgets);
      expect(backend.openCalls, 1);
      backend.state.value = backend.state.value.copyWith(
        position: const Duration(minutes: 2, seconds: 17),
        bufferedPosition: const Duration(minutes: 6),
      );
      await tester.pumpAndSettle();
      await captureVisualEvidence(tester, 'video-$name-content-controls');
      if (tvMode) {
        await tester.tap(find.byKey(const Key('tv-video-rate')));
        await tester.pumpAndSettle();
        await captureVisualEvidence(tester, 'video-$name-rate-picker');
        await controller.handleRemoteKey(VideoRemoteKey.back);
        await tester.pumpAndSettle();
      }
      if (!tvMode) {
        final timeline = find.byKey(const Key('video-player-slider'));
        final center = tester.getCenter(timeline);
        if (platform == TargetPlatform.windows) {
          final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer(location: center - const Offset(0, 50));
          await mouse.moveTo(center);
          await tester.pumpAndSettle();
          await captureVisualEvidence(tester, 'video-$name-hover');
          await mouse.removePointer();
        }
        final drag = await tester.startGesture(center);
        await drag.moveBy(const Offset(45, 0));
        await tester.pump(const Duration(milliseconds: 200));
        await captureVisualEvidence(tester, 'video-$name-scrub');
        await drag.moveBy(const Offset(0, -90));
        await drag.moveBy(const Offset(60, 0));
        await tester.pump();
        await captureVisualEvidence(tester, 'video-$name-fine');
        await drag.cancel();
        await tester.pumpAndSettle();
        expect(backend.state.value.position, const Duration(minutes: 2, seconds: 17));
      }
      if (tvMode || platform == TargetPlatform.windows) {
        if (tvMode) {
          await controller.handleRemoteKey(VideoRemoteKey.back);
          await tester.pumpAndSettle();
        }
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 650));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(backend.state.value.position, const Duration(minutes: 2, seconds: 47));
        await captureVisualEvidence(tester, 'video-$name-key-seek');
        await tester.pump(const Duration(seconds: 1));
      }
      if (!tvMode) {
        if (platform == TargetPlatform.android) {
          final finger = await tester.startGesture(Offset(size.width * .21, size.height * .39));
          final other = await tester.startGesture(Offset(size.width * .74, size.height * .39));
          await other.moveBy(const Offset(66, 0));
          await tester.pump();
          await captureVisualEvidence(tester, 'video-$name-pinch');
          await finger.cancel();
          await other.up();
          await tester.pump();
          expect(controller.snapshot.fitMode, VideoFitMode.contain);
          final right = Offset(size.width * .82, size.height * .38);
          await tester.tapAt(right);
          await tester.pump(const Duration(milliseconds: 80));
          await tester.tapAt(right);
          await tester.pump();
          expect(backend.state.value.position, const Duration(minutes: 2, seconds: 27));
          await captureVisualEvidence(tester, 'video-$name-quick-seek');
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.tap(find.byKey(const Key('video-player-rate-quick')));
        await tester.pumpAndSettle();
        await captureVisualEvidence(tester, 'video-$name-rate-picker');
        await tester.tap(find.byKey(const Key('video-player-rate-close')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('video-player-settings')));
        await tester.pumpAndSettle();
        expect(find.byType(platform == TargetPlatform.windows ? Dialog : BottomSheet), findsOneWidget);
        await captureVisualEvidence(tester, 'video-$name-settings');
        final guide = find.text(platform == TargetPlatform.windows ? '鼠标与快捷键' : '手势指南');
        await tester.ensureVisible(guide);
        await tester.tap(guide);
        await tester.pumpAndSettle();
        await captureVisualEvidence(tester, 'video-$name-guide');
        await tester.tap(find.byKey(const Key('video-player-guide-close')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('video-player-settings-close')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(Key(tvMode ? 'tv-video-episodes' : 'video-player-episodes')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await captureVisualEvidence(tester, 'video-$name-episodes');
      await tester.tap(find.byKey(const Key('video-player-episodes-close')));
      await tester.pumpAndSettle();
      if (!tvMode) {
        await tester.tap(find.byKey(const Key('video-player-details')));
        await tester.pumpAndSettle();
        await captureVisualEvidence(tester, 'video-$name-details');
        await tester.tap(find.byKey(const Key('video-details-close')));
        await tester.pumpAndSettle();
      }
      await controller.pause();
      await tester.pumpAndSettle();
      await captureVisualEvidence(tester, 'video-$name-paused');
      if (name == 'phone-landscape') {
        await controller.requestFullscreen(true);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('video-player-controls-lock')));
        await tester.pumpAndSettle();
        await captureVisualEvidence(tester, 'video-$name-locked');
        await tester.tap(find.byKey(const Key('video-player-controls-lock')));
        await tester.pumpAndSettle();
      }
      await controller.play();
      backend.state.value = backend.state.value.copyWith(buffering: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 3));
      await captureVisualEvidence(tester, 'video-$name-buffering');
      backend.state.value = backend.state.value.copyWith(buffering: false, errorMessage: 'test error');
      await tester.pumpAndSettle();
      await captureVisualEvidence(tester, 'video-$name-failure');
      if (tvMode) {
        await controller.handleRemoteKey(VideoRemoteKey.confirm);
      } else {
        await tester.tap(find.byKey(const Key('video-player-retry')));
      }
      await tester.pumpAndSettle();
      expect(backend.openCalls, 2);
      await controller.setAutoAdvance(false);
      backend.state.value = backend.state.value.copyWith(playing: false, completed: true, position: backend.state.value.duration);
      await tester.pumpAndSettle();
      await captureVisualEvidence(tester, 'video-$name-completed');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(backend.disposed, isTrue);
    }, variant: TargetPlatformVariant.only(platform));
  }
  for (final (name, size, scale) in [
    ('tv-compact', const Size(640, 320), 1.0),
    ('tv-large-type', const Size(720, 360), 1.6),
    ('tv-lines', const Size(1280, 720), 1.0),
  ]) {
    testWidgets('TV controls remain navigable at $name', (tester) async {
      await loadVisualEvidenceFonts();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _VisualVideoBackend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        visualEvidenceHost(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: VideoPlayerView(
              contentId: 'visual-video',
              dataSource: _VisualVideoSource(lines: name == 'tv-lines'),
              stateStore: _VisualVideoStore(),
              backendFactory: () => backend,
              controller: controller,
              tvMode: true,
              tvAction: name == 'tv-lines' ? (label: '下载缓存', icon: Icons.download_rounded, onPressed: () async {}) : null,
              controlsAutoHideDelay: const Duration(hours: 1),
            ),
          ),
        ),
      );
      await tester.pump();
      backend.state.value = backend.state.value.copyWith(firstFrameReady: true);
      await tester.pumpAndSettle();
      await controller.handleRemoteKey(VideoRemoteKey.up);
      await tester.pumpAndSettle();
      await captureVisualEvidence(tester, 'video-$name-content-controls');
      final episodes = find.byKey(const Key('tv-video-episodes'));
      await tester.ensureVisible(episodes);
      await tester.pumpAndSettle();
      await tester.tap(episodes);
      // The active episode has a looping playback indicator.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await captureVisualEvidence(tester, 'video-$name-episodes');
      await controller.handleRemoteKey(VideoRemoteKey.back);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
  testWidgets('production video TV picker evidence', (tester) async {
    await loadVisualEvidenceFonts();
    tester.view.physicalSize = const Size(1120, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      visualEvidenceHost(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: SizedBox(
                width: 560,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: VideoTvPickerSheet(
                    loading: false,
                    endpoints: const [],
                    onSelect: (_) {},
                    onManual: () {},
                    onRetry: () {},
                    onClose: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await captureVisualEvidence(tester, 'video-desktop-cast-picker');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _VisualVideoSource implements VideoDataSource {
  const _VisualVideoSource({this.lines = false});
  final bool lines;
  @override
  Future<VideoContent> load(String contentId) async => VideoContent(
    id: contentId,
    title: '本地视频测试',
    groups: [
      VideoEpisodeGroup(
        id: 'group-1',
        title: lines ? '线路一' : '第一组',
        episodes: [
          VideoEpisode(id: 'episode-1', title: '第一集', uri: 'https://example.invalid/one.mp4', durationHint: const Duration(minutes: 20)),
          VideoEpisode(id: 'episode-2', title: '第二集', uri: 'https://example.invalid/two.mp4', durationHint: const Duration(minutes: 24)),
          if (lines)
            for (var i = 3; i <= 20; i++)
              VideoEpisode(
                id: 'episode-$i',
                title: '第 $i 集',
                uri: 'https://example.invalid/$i.mp4',
                durationHint: const Duration(minutes: 24),
              ),
        ],
      ),
      if (lines)
        VideoEpisodeGroup(
          id: 'group-2',
          title: '线路二',
          episodes: [
            VideoEpisode(id: 'episode-1', title: '第一集', uri: 'https://example.invalid/alt.mp4', durationHint: const Duration(minutes: 20)),
          ],
        ),
    ],
  );
}

class _VisualVideoStore implements VideoPlaybackStateStore {
  @override
  Future<VideoPlaybackProgress?> load(String contentId) async => null;
  @override
  Future<void> save(VideoPlaybackProgress progress) async {}
}

class _VisualVideoBackend implements VideoPlaybackBackend {
  @override
  final ValueNotifier<VideoPlaybackBackendState> state = ValueNotifier<VideoPlaybackBackendState>(const VideoPlaybackBackendState());
  var openCalls = 0;
  var disposed = false;

  @override
  Widget buildSurface({required BoxFit fit, Key? key}) => ColoredBox(key: key, color: const Color(0xFF242424));
  @override
  Future<void> open(VideoEpisode episode, {required Duration initialPosition, required bool play}) async {
    openCalls++;
    state.value = VideoPlaybackBackendState(
      playing: play,
      position: initialPosition,
      duration: episode.durationHint!,
      firstFrameReady: openCalls > 1,
    );
  }

  @override
  Future<void> play() async => state.value = state.value.copyWith(playing: true);
  @override
  Future<void> pause() async => state.value = state.value.copyWith(playing: false);
  @override
  Future<void> seek(Duration position) async => state.value = state.value.copyWith(position: position);
  @override
  Future<void> setRate(double rate) async => state.value = state.value.copyWith(rate: rate);
  @override
  Future<void> setVolume(double volume) async => state.value = state.value.copyWith(volume: volume);
  @override
  Future<void> dispose() async {
    disposed = true;
    state.dispose();
  }
}
