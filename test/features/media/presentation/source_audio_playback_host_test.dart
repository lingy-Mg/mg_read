/// Global audio host behavior and mini-player layout tests with no media I/O.
/// Exercise the same controller across full, navigation, bar and square presentations;
/// geometry assertions cover touch targets, status bounds and text scaling.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read_audio_player/mg_read_audio_player.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/app/app_router.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/media/application/source_audio_playback_service.dart';
import 'package:mg_read/features/media/presentation/source_audio_playback_host.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';

import '../../../app/mg_read_app_test_support.dart';
import '../../../core/settings/settings_testkit.dart';
import '../../../support/visual_evidence.dart';

part 'source_audio_visual_evidence_part.dart';

void main() {
  testWidgets('TV audio owns playback keys and back while the page underneath stays put', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await settings.set(AppSettingKeys.tvMode, true);
    await settings.set(AppSettingKeys.sourceAutoUpdateCheckEnabled, false);
    final request = _request();
    final backend = _FakeAudioBackend();
    final scope = testMgReadApp(settings, sourceGateway: _AudioGateway(request)) as ProviderScope;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [...scope.overrides, sourceAudioPlaybackBackendFactoryProvider.overrideWithValue(() => backend)],
        child: scope.child,
      ),
    );
    await tester.pumpAndSettle();
    var pageMenuOpened = false;
    unawaited(
      appRootNavigatorKey.currentState!.push<void>(
        MaterialPageRoute(
          builder: (context) => Scaffold(
            body: Focus(
              canRequestFocus: false,
              onKeyEvent: (_, event) {
                if (pageMenuOpened || event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.contextMenu) {
                  return KeyEventResult.ignored;
                }
                pageMenuOpened = true;
                unawaited(
                  showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      actions: [TextButton(autofocus: true, onPressed: () => Navigator.pop(context), child: const Text('关闭详情菜单'))],
                    ),
                  ),
                );
                return KeyEventResult.handled;
              },
              child: TextButton(autofocus: true, onPressed: () {}, child: const Text('底层详情')),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final pageFocus = FocusManager.instance.primaryFocus;
    final container = ProviderScope.containerOf(tester.element(find.text('底层详情')), listen: false);
    final service = container.read(sourceAudioPlaybackServiceProvider.notifier);
    final session = service.open(request);
    await _pumpUntil(tester, () => backend.snapshot.playing && find.byKey(const Key('media-entry-cover-transition')).evaluate().isEmpty);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await _pumpUntil(tester, () => !backend.snapshot.playing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await _pumpUntil(tester, () => backend.snapshot.position == const Duration(seconds: 10));
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
    await _pumpUntil(tester, () => backend.snapshot.playing);

    final surface = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNot(same(surface)));
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<AudioPlayerView>(), isNotNull);
    final slider = find.byKey(const Key('audio-progress-slider'));
    final sliderFocus = FocusScope.of(tester.element(slider)).traversalDescendants.firstWhere(
      (node) => node.context?.findAncestorWidgetOfExactType<MotionSlider>()?.key == const Key('audio-progress-slider'),
    );
    sliderFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await _pumpUntil(tester, () => backend.snapshot.position > const Duration(seconds: 10));
    final sought = backend.snapshot.position;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(sliderFocus.hasFocus, isFalse);
    expect(backend.snapshot.position, sought);
    await tester.tap(find.byKey(const Key('audio-settings')), kind: PointerDeviceKind.mouse);
    await _pumpUntil(tester, () => find.byKey(const Key('audio-settings-sheet')).evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    final sideBack = TestPointer(701, PointerDeviceKind.mouse);
    tester.binding.handlePointerEvent(sideBack.down(const Offset(40, 40), buttons: kBackMouseButton));
    tester.binding.handlePointerEvent(sideBack.up());
    await _pumpUntil(tester, () => find.byKey(const Key('audio-settings-sheet')).evaluate().isEmpty);
    expect(find.byKey(const Key('audio-background-exit-dialog')), findsNothing);
    await tester.tap(find.byKey(const Key('audio-queue')));
    await _pumpUntil(tester, () => find.byKey(const Key('audio-queue-list')).evaluate().isNotEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.binding.handlePopRoute();
    await _pumpUntil(tester, () => find.byKey(const Key('audio-queue-list')).evaluate().isEmpty);
    final dialog = find.byKey(const Key('audio-background-exit-dialog'));
    expect(dialog, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.escape);
    await _pumpUntil(tester, () => dialog.evaluate().isNotEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonB, physicalKey: PhysicalKeyboardKey.escape);
    await _pumpUntil(tester, () => dialog.evaluate().isEmpty);
    expect(container.read(sourceAudioPlaybackServiceProvider).presentation, SourceAudioPresentation.expanded);
    expect(find.text('底层详情'), findsOneWidget);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPause);
    await _pumpUntil(tester, () => !backend.snapshot.playing);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
    await _pumpUntil(tester, () => backend.snapshot.playing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpUntil(tester, () => dialog.evaluate().isNotEmpty);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _pumpUntil(tester, () => container.read(sourceAudioPlaybackServiceProvider).presentation == SourceAudioPresentation.minimized);
    expect(find.text('底层详情'), findsOneWidget);
    final mini = find.byKey(const Key('source-audio-mini-expand'));
    await _pumpUntil(tester, () => mini.evaluate().isNotEmpty);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, same(pageFocus));
    final miniFocus = tester.widget<InkWell>(mini).focusNode!;
    final beforeDrag = tester.getCenter(mini);
    await tester.drag(mini, const Offset(-60, -90), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(tester.getCenter(mini).dy, lessThan(beforeDrag.dy));
    expect(container.read(sourceAudioPlaybackServiceProvider).presentation, SourceAudioPresentation.minimized);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await _pumpUntil(tester, () => find.text('关闭详情菜单').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.sendKeyEvent(LogicalKeyboardKey.f6);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPause);
    await tester.pump();
    expect(miniFocus.hasFocus, isFalse);
    expect(backend.snapshot.playing, isTrue);
    await tester.tap(find.text('关闭详情菜单'));
    await _pumpUntil(tester, () => find.text('关闭详情菜单').evaluate().isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.f6);
    await tester.pump();
    expect(miniFocus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _pumpUntil(tester, () => !backend.snapshot.playing);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
    await _pumpUntil(tester, () => backend.snapshot.playing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, same(pageFocus));
    expect(find.text('底层详情'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    expect(miniFocus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _pumpUntil(tester, () => find.byKey(const Key('source-audio-player')).evaluate().isNotEmpty);
    expect(backend.openCalls, 1);
    await tester.pump(const Duration(milliseconds: 450));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpUntil(tester, () => dialog.evaluate().isNotEmpty);
    tester.view.physicalSize = const Size(960, 360);
    await tester.pump();
    await tester.tap(find.byKey(const Key('audio-background-continue')), kind: PointerDeviceKind.mouse);
    await _pumpUntil(tester, () => mini.evaluate().isNotEmpty);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, same(pageFocus));
    tester.view.physicalSize = const Size(1280, 720);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.browserBack, platform: 'windows');
    await _pumpUntil(tester, () => find.text('底层详情').evaluate().isEmpty);
    expect(backend.snapshot.playing, isTrue);
    await tester.pump(const Duration(milliseconds: 400));
    final homeFocus = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.f6);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _pumpUntil(tester, () => mini.evaluate().isEmpty);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, same(homeFocus));
    await session;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('minimized audio follows the mobile bar and keeps the same session on pages without one', (tester) async {
    // Complete platform futures in this test's fake clock before the next
    // window takes over the shared media system UI coordinator.
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    final request = _request();
    final backend = _FakeAudioBackend();
    final dispatcher = RootBackButtonDispatcher();
    Future<bool> routerFallback() async => false;
    dispatcher.addCallback(routerFallback);
    addTearDown(() => dispatcher.removeCallback(routerFallback));
    final navigator = GlobalKey<NavigatorState>();
    late WidgetRef rootRef;
    var selected = AppNavigationDestination.home;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWithValue(settings),
          sourceContentGatewayProvider.overrideWithValue(_AudioGateway(request)),
          sourceAudioPlaybackBackendFactoryProvider.overrideWithValue(() => backend),
        ],
        child: MaterialApp(
          navigatorKey: navigator,
          theme: AppTheme.light(color: AppThemeColor.purple),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              bottomNavigationBar: SafeArea(
                top: false,
                child: AppBottomNavigation(selected: selected, onSelected: (value) => setState(() => selected = value)),
              ),
            ),
          ),
          builder: (context, child) => Consumer(
            builder: (context, ref, _) {
              rootRef = ref;
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  padding: const EdgeInsets.only(bottom: 24),
                  viewPadding: const EdgeInsets.only(bottom: 24),
                  disableAnimations: true,
                ),
                child: SourceAudioPlaybackNavigator(backButtonDispatcher: dispatcher, child: child!),
              );
            },
          ),
        ),
      ),
    );

    final bar = find.byKey(const Key('app-bottom-navigation-backdrop'));
    final cover = find.byKey(const Key('source-audio-navigation-player'));
    final floating = find.byKey(const Key('source-audio-mini-drag-region'));
    final normalBar = tester.getRect(bar);
    expect(cover, findsNothing);
    final service = rootRef.read(sourceAudioPlaybackServiceProvider.notifier);
    final playback = service.open(request);
    await _pumpUntil(tester, () => find.byKey(const Key('audio-back')).evaluate().isNotEmpty);
    final sessionId = rootRef.read(sourceAudioPlaybackServiceProvider).sessionId!;
    final controller = service.controller!;
    service.minimize(sessionId);
    await _pumpUntil(tester, () => cover.evaluate().isNotEmpty);
    await tester.pump();
    expect(floating, findsNothing);
    final docked = tester.getRect(cover);
    expect(docked.left, greaterThan(tester.getRect(bar).right));
    expect(docked.center.dy, normalBar.center.dy);
    expect(docked.right, normalBar.right);
    expect(docked.size, Size.square(normalBar.height));
    expect(normalBar.bottom, lessThanOrEqualTo(720 - 24));

    await backend.seek(const Duration(seconds: 30));
    await tester.pump();
    expect(tester.getSemantics(cover).label, contains('测试音频'));
    expect(tester.getSemantics(cover).value, '25%');
    await tester.tap(find.byKey(const Key('app-nav-discover')));
    await tester.pump();
    expect(selected, AppNavigationDestination.discover);
    expect(tester.getRect(cover), docked);
    await tester.longPress(cover);
    await tester.pumpAndSettle();
    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
    expect(backend.snapshot.playing, isFalse);
    expect(tester.getSemantics(cover).value, '25%');
    await tester.longPress(cover);
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续播放'));
    await tester.pumpAndSettle();
    expect(backend.snapshot.playing, isTrue);

    unawaited(navigator.currentState!.push<void>(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('详情页')))));
    await _pumpUntil(tester, () => floating.evaluate().isNotEmpty);
    expect(cover, findsNothing);
    await backend.seek(const Duration(seconds: 90));
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(floating, findsNothing);
    expect(cover, findsOneWidget);
    expect(tester.getSemantics(cover).value, '75%');

    await tester.tap(cover);
    await _pumpUntil(tester, () => find.byKey(const Key('audio-back')).evaluate().isNotEmpty);
    expect(cover, findsNothing);
    expect(service.controller, same(controller));
    expect(backend.openCalls, 1);
    service.minimize(sessionId);
    await _pumpUntil(tester, () => cover.evaluate().isNotEmpty);
    await tester.longPress(cover);
    await tester.pumpAndSettle();
    await tester.tap(find.text('停止并关闭'));
    await tester.pumpAndSettle();
    await playback;
    expect(cover, findsNothing);
    expect(floating, findsNothing);
    expect(tester.getRect(bar), normalBar);
    expect(backend.disposeCalls, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('metered audio remains unopened until the listener confirms', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    final request = _request();
    final backend = _FakeAudioBackend();
    final dispatcher = RootBackButtonDispatcher();
    Future<bool> fallback() async => false;
    dispatcher.addCallback(fallback);
    addTearDown(() => dispatcher.removeCallback(fallback));
    final calls = <PluginAudioUsageAction>[];
    late WidgetRef root;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWithValue(settings),
          sourceContentGatewayProvider.overrideWithValue(_AudioGateway(request, calls: calls)),
          sourceAudioPlaybackBackendFactoryProvider.overrideWithValue(() => backend),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(),
          builder: (context, child) => Consumer(
            builder: (context, ref, _) {
              root = ref;
              return Stack(
                fit: StackFit.expand,
                children: [
                  child!,
                  SourceAudioPlaybackNavigator(backButtonDispatcher: dispatcher),
                ],
              );
            },
          ),
        ),
      ),
    );
    final service = root.read(sourceAudioPlaybackServiceProvider.notifier);
    final playback = service.open(request);
    await _pumpUntil(tester, () => find.text('使用听时收听').evaluate().isNotEmpty);
    expect(find.textContaining('当前听时 100 秒'), findsOneWidget);
    expect(backend.openCalls, 0);
    expect(calls, isEmpty);
    await tester.tap(find.text('继续收听'));
    await _pumpUntil(tester, () => backend.snapshot.playing && find.text('使用听时收听').evaluate().isEmpty);
    expect(calls, [PluginAudioUsageAction.open]);
    expect(find.text('使用听时收听'), findsNothing);
    await service.stop();
    await playback;
    expect(calls.last, PluginAudioUsageAction.close);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('remembers continue choice and restores from the mini player', (tester) async {
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    final request = _request();
    final backend = _FakeAudioBackend();
    final backButtonDispatcher = RootBackButtonDispatcher();
    final systemUiModes = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
        systemUiModes.add(call.arguments);
      }
      return null;
    });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    Future<bool> routerFallback() async => false;
    backButtonDispatcher.addCallback(routerFallback);
    var underlyingActionCalls = 0;
    late WidgetRef rootRef;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWithValue(settings),
          sourceContentGatewayProvider.overrideWithValue(_AudioGateway(request)),
          sourceAudioPlaybackBackendFactoryProvider.overrideWithValue(() => backend),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text('详情页'),
                  TextButton(
                    key: const Key('underlying-reading-action'),
                    onPressed: () => underlyingActionCalls++,
                    child: const Text('继续看小说'),
                  ),
                ],
              ),
            ),
          ),
          builder: (context, child) => Consumer(
            builder: (context, ref, _) {
              rootRef = ref;
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  child ?? const SizedBox.shrink(),
                  SourceAudioPlaybackNavigator(backButtonDispatcher: backButtonDispatcher),
                ],
              );
            },
          ),
        ),
      ),
    );

    final service = rootRef.read(sourceAudioPlaybackServiceProvider.notifier);
    final playback = service.open(request);
    await _pumpUntil(
      tester,
      () =>
          find.byKey(const Key('audio-back')).evaluate().isNotEmpty &&
          find.byKey(const Key('media-entry-cover-transition')).evaluate().isEmpty,
      describeFailure: () {
        final state = rootRef.read(sourceAudioPlaybackServiceProvider);
        return 'presentation=${state.presentation} controller=${state.controller != null} '
            'setupFailure=${state.setupFailure} presented=${state.playerPresented}';
      },
    );
    expect(find.byKey(const Key('source-audio-artwork')), findsNWidgets(2));
    expect(systemUiModes.last, 'SystemUiMode.immersiveSticky');

    await tester.tap(find.byKey(const Key('audio-queue')));
    await _pumpUntil(tester, () => find.byKey(const Key('audio-queue-list')).evaluate().isNotEmpty);
    expect(find.byKey(const Key('audio-queue-list')), findsOneWidget);
    expect(find.byKey(const Key('audio-queue-artwork-chapter-1')), findsOneWidget);
    expect(find.byKey(const Key('source-audio-queue-cover-chapter-1')), findsOneWidget);
    final Future<bool> queueBackHandled = backButtonDispatcher.invokeCallback(Future<bool>.value(false));
    await tester.pump();
    expect(await queueBackHandled, isTrue);
    await _pumpUntil(tester, () => find.byKey(const Key('audio-queue-list')).evaluate().isEmpty);
    expect(find.byKey(const Key('audio-queue-list')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('audio-settings')));
    await tester.tap(find.byKey(const Key('audio-settings')));
    await _pumpUntil(tester, () => find.byKey(const Key('audio-settings-sheet')).evaluate().isNotEmpty);
    expect(find.byKey(const Key('audio-settings-sheet')), findsOneWidget);
    final rememberToggle = find.byKey(const Key('audio-remember-position-switch'));
    await tester.ensureVisible(rememberToggle);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<Switch>(rememberToggle).value, isTrue);
    final originalEngine = service.engine;
    await tester.tap(rememberToggle);
    await tester.pump();
    expect(settings.get(AppSettingKeys.audioRememberPosition), isFalse);
    expect(tester.widget<Switch>(rememberToggle).value, isFalse);
    expect(service.engine, same(originalEngine));
    final Future<bool> settingsBackHandled = backButtonDispatcher.invokeCallback(Future<bool>.value(false));
    await tester.pump();
    expect(await settingsBackHandled, isTrue);
    await _pumpUntil(tester, () => find.byKey(const Key('audio-settings-sheet')).evaluate().isEmpty);
    expect(find.byKey(const Key('audio-settings-sheet')), findsNothing);

    await tester.tap(find.byKey(const Key('audio-settings')));
    await _pumpUntil(tester, () => find.byKey(const Key('audio-settings-sheet')).evaluate().isNotEmpty);
    expect(tester.widget<Switch>(rememberToggle).value, isFalse);
    final closeSettings = backButtonDispatcher.invokeCallback(Future<bool>.value(false));
    await tester.pump();
    expect(await closeSettings, isTrue);
    await _pumpUntil(tester, () => find.byKey(const Key('audio-settings-sheet')).evaluate().isEmpty);

    await tester.ensureVisible(find.byKey(const Key('audio-back')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('audio-back')));
    await _pumpUntil(tester, () => find.byKey(const Key('audio-background-exit-dialog')).evaluate().isNotEmpty);
    expect(find.ancestor(of: find.byKey(const Key('audio-background-exit-dialog')), matching: find.byType(BackdropFilter)), findsNothing);
    final exitDialog = tester.widget<AlertDialog>(find.byKey(const Key('audio-background-exit-dialog')));
    expect(exitDialog.backgroundColor, isNull);
    expect(exitDialog.shape, isNull);
    expect(exitDialog.titleTextStyle, isNull);
    expect(exitDialog.contentTextStyle, isNull);
    expect(tester.widget<ModalBarrier>(find.byKey(const Key('audio-background-exit-barrier'))).color, Colors.black54);
    expect(tester.widget<FilledButton>(find.byKey(const Key('audio-background-continue'))).style, isNull);
    await tester.tap(find.byKey(const Key('audio-background-remember-choice')));
    await tester.tap(find.byKey(const Key('audio-background-continue')));
    await _pumpUntil(tester, () => find.byKey(const Key('source-audio-mini-player')).evaluate().isNotEmpty);
    expect(find.ancestor(of: find.byKey(const Key('source-audio-mini-player')), matching: find.byType(BackdropFilter)), findsOneWidget);
    expect(tester.widget<MotionMaterial>(find.byKey(const Key('source-audio-mini-player'))).color, Colors.transparent);
    expect(find.byKey(const Key('source-audio-player')), findsNothing);
    expect(backend.disposeCalls, 0);
    expect(service.controller, isNotNull);
    expect(systemUiModes.last, 'SystemUiMode.edgeToEdge');

    expect(settings.get(AppSettingKeys.audioExitBehavior), 'continue');
    expect(find.text('详情页'), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('source-audio-mini-playing-indicator'))), const Size.square(22));
    await settings.set(AppSettingKeys.audioMiniPlayerStyle, 'square');
    await tester.pump();
    expect(tester.getSize(find.byKey(const Key('source-audio-mini-player'))), const Size(100, 100));
    expect(find.byKey(const Key('source-audio-mini-playing-indicator')), findsOneWidget);
    expect(find.byKey(const Key('source-audio-mini-cover')), findsOneWidget);
    final miniCover = find.descendant(of: find.byKey(const Key('source-audio-mini-cover')), matching: find.byType(Image));
    expect(miniCover, findsOneWidget);
    expect(tester.widget<Image>(miniCover).image, isA<MemoryImage>());

    _expectMiniControlsSeparate(tester);
    final toggle = find.byKey(const Key('source-audio-mini-toggle'));

    await tester.tap(toggle);
    await tester.pump();
    expect(backend.snapshot.playing, isFalse);
    expect(find.byKey(const Key('source-audio-player')), findsNothing);
    await tester.tap(toggle);
    await tester.pump();
    expect(backend.snapshot.playing, isTrue);
    expect(backend.openCalls, 1);

    final Rect miniBeforeDrag = tester.getRect(find.byKey(const Key('source-audio-mini-player')));
    final TestGesture dragGesture = await tester.startGesture(miniBeforeDrag.center);
    await dragGesture.moveBy(const Offset(20, -15));
    await dragGesture.moveBy(const Offset(20, -15));
    await dragGesture.moveBy(const Offset(20, -15));
    await tester.pump();
    await dragGesture.up();
    final Rect miniAfterDrag = tester.getRect(find.byKey(const Key('source-audio-mini-player')));
    expect(miniAfterDrag.center.dx, closeTo(miniBeforeDrag.center.dx + 60, 1));
    expect(miniAfterDrag.center.dy, closeTo(miniBeforeDrag.center.dy - 45, 1));

    await tester.tap(find.byKey(const Key('underlying-reading-action')));
    await tester.pump();
    expect(underlyingActionCalls, 1);

    backend.emitError('lock-screen next decoder failed');
    await tester.pump();
    expect(find.byTooltip('播放遇到错误，请稍后重试。\n发生位置：播放器读取音频资源\n诊断编号：audio_backend_error\n技术原因：lock-screen next decoder failed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('source-audio-mini-drag-region')));
    await _pumpUntil(tester, () => find.byKey(const Key('audio-back')).evaluate().isNotEmpty);
    expect(backend.openCalls, 1);
    expect(systemUiModes.last, 'SystemUiMode.immersiveSticky');
    expect(find.text('技术原因：lock-screen next decoder failed'), findsOneWidget);

    final TestPointer pointer = TestPointer(1, PointerDeviceKind.mouse);
    tester.binding.handlePointerEvent(pointer.down(const Offset(20, 20), buttons: kBackMouseButton));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const Key('source-audio-mini-player')).evaluate().isNotEmpty);
    expect(find.byKey(const Key('audio-background-exit-dialog')), findsNothing);

    await tester.tap(find.byKey(const Key('source-audio-mini-stop')));
    await _pumpUntil(tester, () => find.byKey(const Key('source-audio-mini-player')).evaluate().isEmpty);
    await service.stop().timeout(const Duration(seconds: 2));
    await playback;
    await tester.pump();
    expect(systemUiModes.last, 'SystemUiMode.edgeToEdge');
    expect(find.byKey(const Key('source-audio-mini-player')), findsNothing);
    expect(backend.pauseCalls, greaterThanOrEqualTo(1));
    await settings.flush();
    await tester.pump(const Duration(milliseconds: 350));
    backButtonDispatcher.removeCallback(routerFallback);
  }, timeout: const Timeout(Duration(seconds: 15)));

  for (final dark in <bool>[false, true]) {
    testWidgets('mini layouts stay separate and usable with large text, dark=$dark', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
      await settings.initialize();
      addTearDown(settings.close);
      final request = _request();
      final backend = _FakeAudioBackend();
      final dispatcher = RootBackButtonDispatcher();
      Future<bool> routerFallback() async => false;
      dispatcher.addCallback(routerFallback);
      addTearDown(() => dispatcher.removeCallback(routerFallback));
      late WidgetRef rootRef;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsProvider.overrideWithValue(settings),
            sourceContentGatewayProvider.overrideWithValue(_AudioGateway(request)),
            sourceAudioPlaybackBackendFactoryProvider.overrideWithValue(() => backend),
          ],
          child: MaterialApp(
            theme: dark ? AppTheme.dark() : AppTheme.light(),
            home: const Scaffold(body: Center(child: Text('书架'))),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6), disableAnimations: true),
              child: Consumer(
                builder: (context, ref, _) {
                  rootRef = ref;
                  return Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      child!,
                      SourceAudioPlaybackNavigator(backButtonDispatcher: dispatcher),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
      final service = rootRef.read(sourceAudioPlaybackServiceProvider.notifier);
      final playback = service.open(request);
      await _pumpUntil(tester, () => find.byKey(const Key('audio-back')).evaluate().isNotEmpty);
      expect(tester.takeException(), isNull, reason: 'Expanded player must fit large text');
      final controller = service.controller!;
      final sessionId = rootRef.read(sourceAudioPlaybackServiceProvider).sessionId!;
      service.minimize(sessionId);
      await _pumpUntil(tester, () => find.byKey(const Key('source-audio-mini-player')).evaluate().isNotEmpty);

      for (final style in <String>['bar', 'square']) {
        await settings.set(AppSettingKeys.audioMiniPlayerStyle, style);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$style mini player must fit large text');
        _expectMiniControlsSeparate(tester);
        if (style == 'bar') _expectMiniTextContrast(tester);
        final toggle = find.byKey(const Key('source-audio-mini-toggle'));
        await tester.tap(toggle);
        await tester.pump();
        expect(controller.snapshot.playing, isFalse);
        expect(find.byWidgetPredicate((widget) => widget is MotionTooltip && widget.message == '音频已暂停'), findsOneWidget);
        await tester.tap(toggle);
        await tester.pump();
        expect(controller.snapshot.playing, isTrue);
        expect(tester.takeException(), isNull);
      }

      await tester.tap(find.byKey(const Key('source-audio-mini-status')));
      await _pumpUntil(tester, () => find.byKey(const Key('audio-back')).evaluate().isNotEmpty);
      expect(service.controller, same(controller));
      expect(backend.openCalls, 1);
      expect(backend.disposeCalls, 0);
      expect(tester.takeException(), isNull);
      await service.stop();
      await playback;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 350));
    });
  }
  _registerSourceAudioVisualEvidence();
}

void _expectMiniTextContrast(WidgetTester tester) {
  final glass = find.byKey(const Key('source-audio-mini-glass'));
  final background = (tester.widget<DecoratedBox>(glass).decoration as BoxDecoration).color!;
  expect(background.a, lessThan(1), reason: 'Artwork should remain visible beneath the bar');
  final labels = tester.widgetList<Text>(find.descendant(of: glass, matching: find.byType(Text)));
  expect(labels, hasLength(2));
  for (final cover in [Colors.black, Colors.white]) {
    final surface = Color.alphaBlend(background, cover);
    final base = surface.computeLuminance() + .05;
    for (final label in labels) {
      final ink = Color.alphaBlend(label.style!.color!, surface).computeLuminance() + .05;
      expect(ink > base ? ink / base : base / ink, greaterThanOrEqualTo(4.5), reason: '${label.data} over $cover');
    }
  }
}

void _expectMiniControlsSeparate(WidgetTester tester) {
  final player = tester.getRect(find.byKey(const Key('source-audio-mini-player')));
  final status = tester.getRect(find.byKey(const Key('source-audio-mini-status')));
  final toggle = tester.getRect(find.byKey(const Key('source-audio-mini-toggle')));
  final stop = tester.getRect(find.byKey(const Key('source-audio-mini-stop')));
  final indicator = tester.getRect(find.byKey(const Key('source-audio-mini-playing-indicator')));
  expect(indicator.size, const Size.square(22));
  expect(indicator.center, status.center);
  expect(status.overlaps(toggle), isFalse);
  expect(status.overlaps(stop), isFalse);
  expect(toggle.overlaps(stop), isFalse);
  for (final control in <Rect>[status, toggle, stop]) {
    expect(player.intersect(control), control);
    expect(control.size.shortestSide, greaterThanOrEqualTo(44));
  }
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition, {String Function()? describeFailure}) async {
  for (var index = 0; index < 80 && !condition(); index++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(condition(), isTrue, reason: describeFailure?.call());
}

final class _AudioGateway implements SourceContentGateway, SourceAudioUsageGateway {
  const _AudioGateway(this.request, {this.calls});
  final List<PluginAudioUsageAction>? calls;
  @override
  Future<PluginAudioUsageReply> audioUsage(SourceAudioUsageInvocation invocation) async {
    calls!.add(invocation.action);
    return PluginAudioUsageReply(stop: false, remainingMs: 100000 - invocation.playedMs);
  }

  final SourceAudioPlaybackRequest request;

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async => request.detail;

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async => request.firstCatalogPage;

  @override
  Future<PluginChapterContent> getContent({
    required String pluginId,
    required String id,
    required String chapterId,
    String? playbackSession,
  }) async => PluginChapterContent(
    pluginId: pluginId,
    sourceName: '测试源',
    contentKind: PluginContentKind.audio,
    chapterId: chapterId,
    title: '第一章',
    updatedAt: null,
    text: null,
    pages: const <PluginMangaPage>[],
    audioUsage: calls == null ? null : const PluginAudioUsageOffer(scope: 'test_session_scope', notice: '当前听时 100 秒', remainingMs: 100000),
    media: PluginMediaResource(
      url: Uri.parse('https://example.test/audio.mp3'),
      resourceType: PluginMediaResourceType.audio,
      resourcePolicy: PluginMediaResourcePolicy.sessionOnly,
      expiresAt: null,
      mimeType: 'audio/mpeg',
      headers: const <String, String>{},
    ),
  );

  @override
  Future<List<PluginSourceDescriptor>> listSources() => throw UnimplementedError();

  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) =>
      throw UnimplementedError();

  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) => throw UnimplementedError();

  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) =>
      throw UnimplementedError();
}

final class _FakeAudioBackend implements AudioPlaybackBackend {
  final StreamController<AudioPlaybackBackendSnapshot> _states = StreamController<AudioPlaybackBackendSnapshot>.broadcast(sync: true);
  AudioPlaybackBackendSnapshot _snapshot = const AudioPlaybackBackendSnapshot(duration: Duration(minutes: 2));
  int pauseCalls = 0;
  int openCalls = 0;
  int disposeCalls = 0;

  @override
  AudioPlaybackBackendSnapshot get snapshot => _snapshot;

  @override
  Stream<AudioPlaybackBackendSnapshot> get snapshots => _states.stream;

  void _emit(AudioPlaybackBackendSnapshot value) {
    _snapshot = value;
    _states.add(value);
  }

  void emitError(String message) {
    _emit(_snapshot.copyWith(errorMessage: message));
  }

  @override
  Future<void> open(List<AudioTrack> tracks, {required int initialIndex, bool play = false}) async {
    openCalls++;
    _emit(AudioPlaybackBackendSnapshot(currentIndex: initialIndex, duration: const Duration(minutes: 2), playing: play));
  }

  @override
  Future<void> append(List<AudioTrack> tracks) async {}

  @override
  Future<void> play() async => _emit(_snapshot.copyWith(playing: true));

  @override
  Future<void> pause() async {
    pauseCalls++;
    _emit(_snapshot.copyWith(playing: false));
  }

  @override
  Future<void> seek(Duration position) async => _emit(_snapshot.copyWith(position: position));

  @override
  Future<void> setRate(double rate) async => _emit(_snapshot.copyWith(rate: rate));

  @override
  Future<void> setVolume(double volume) async => _emit(_snapshot.copyWith(volume: volume));

  @override
  Future<void> previous() async {}

  @override
  Future<void> next() async {}

  @override
  Future<void> jump(int index) async => _emit(_snapshot.copyWith(currentIndex: index, position: Duration.zero));

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

SourceAudioPlaybackRequest _request() {
  final chapter = PluginChapterSummary(
    id: 'chapter-1',
    title: '第一章',
    order: 0,
    url: null,
    volumeTitle: null,
    wordCount: null,
    updatedAt: null,
    isLocked: false,
    attributes: const <PluginContentAttribute>[],
  );
  final summary = PluginContentSummary(
    id: 'audio-1',
    title: '测试音频',
    contentKind: PluginContentKind.audio,
    author: '播讲者',
    url: null,
    coverUrl: Uri.parse('https://covers.example/test-audio.png'),
    coverBytes: _onePixelPng,
    description: null,
    language: 'zh-CN',
    status: PluginContentStatus.unknown,
    access: PluginAccessKind.unknown,
    wordCount: null,
    chapterCount: 1,
    publishedAt: null,
    updatedAt: null,
    latestChapter: null,
    categories: const <String>[],
    tags: const <String>[],
    attributes: const <PluginContentAttribute>[],
  );
  return SourceAudioPlaybackRequest(
    detail: PluginContentDetail(pluginId: 'test.audio', sourceName: '测试源', summary: summary, aliases: const <String>[], catalogUrl: null),
    firstCatalogPage: PluginChaptersResult(pluginId: 'test.audio', sourceName: '测试源', items: <PluginChapterSummary>[chapter]),
    chapter: chapter,
    libraryItemId: null,
  );
}

const List<int> _onePixelPng = <int>[
  137,
  80,
  78,
  71,
  13,
  10,
  26,
  10,
  0,
  0,
  0,
  13,
  73,
  72,
  68,
  82,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  1,
  8,
  6,
  0,
  0,
  0,
  31,
  21,
  196,
  137,
  0,
  0,
  0,
  13,
  73,
  68,
  65,
  84,
  120,
  156,
  99,
  248,
  207,
  192,
  240,
  31,
  0,
  5,
  0,
  1,
  255,
  137,
  153,
  61,
  29,
  0,
  0,
  0,
  0,
  73,
  69,
  78,
  68,
  174,
  66,
  96,
  130,
];
