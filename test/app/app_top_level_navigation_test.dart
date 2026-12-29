import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/app/app_router.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/app/app_top_level_transition.dart';
import 'package:mg_read/features/discovery/presentation/discovery_destination_page.dart';
import 'package:mg_read/features/discovery/presentation/search_page.dart';
import 'package:mg_read/features/library/presentation/library_page.dart';
import 'package:mg_read/features/library/presentation/private_library_page.dart';
import 'package:mg_read/features/import_export/presentation/import_export_page.dart';
import 'package:mg_read/features/media/application/source_video_cache.dart';
import 'package:mg_read/features/media/presentation/source_video_downloads_page.dart';
import 'package:mg_read/features/plugins/presentation/plugin_runtime_status_page.dart';
import 'package:mg_read/features/profile/presentation/profile_page.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';

import 'mg_read_app_test_support.dart';

void main() {
  testWidgets('top-level fade reverses continuously and keeps one animation owner across rebuilds', (WidgetTester tester) async {
    final AnimationController controller = AnimationController(vsync: const TestVSync(), duration: const Duration(seconds: 1));
    addTearDown(controller.dispose);
    Widget transition() => Directionality(
      textDirection: TextDirection.ltr,
      child: AppTopLevelTransition(animation: controller, child: const SizedBox.expand()),
    );

    await tester.pumpWidget(transition());
    controller.value = .4;
    await tester.pump();
    final double beforeReverse = tester.widget<FadeTransition>(find.byKey(const Key('top-level-destination-transition'))).opacity.value;

    controller.reverse();
    await tester.pump();
    final double atReverse = tester.widget<FadeTransition>(find.byKey(const Key('top-level-destination-transition'))).opacity.value;
    expect(atReverse, closeTo(beforeReverse, 1e-9));

    await tester.pumpWidget(transition());
    await tester.pump(const Duration(milliseconds: 100));
    final double afterReverse = tester.widget<FadeTransition>(find.byKey(const Key('top-level-destination-transition'))).opacity.value;
    expect(afterReverse, lessThan(beforeReverse));
    await tester.pumpWidget(const SizedBox.shrink());
    controller.stop();
  });

  testWidgets('top-level fade releases listeners on animation replacement and unmount', (WidgetTester tester) async {
    final first = _TrackingAnimationController(vsync: tester);
    final second = _TrackingAnimationController(vsync: tester);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    Widget transition(Animation<double> animation) => Directionality(
      textDirection: TextDirection.ltr,
      child: AppTopLevelTransition(animation: animation, child: const SizedBox.expand()),
    );

    await tester.pumpWidget(transition(first));
    expect(first.statusListenerCount, 1);
    for (var i = 0; i < 5; i++) {
      first.value = i / 10;
      await tester.pumpWidget(transition(first));
      expect(first.statusListenerCount, 1);
    }
    await tester.pumpWidget(transition(second));
    expect(first.statusListenerCount, 0);
    expect(second.statusListenerCount, 1);
    second.value = 1;
    second.reverse();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final fade = tester.widget<FadeTransition>(find.byKey(const Key('top-level-destination-transition')));
    expect(fade.opacity.value, closeTo(AppMotion.navigationReverseCurve.transform(second.value), 1e-9));

    await tester.pumpWidget(const SizedBox.shrink());
    expect(second.statusListenerCount, 0);
    second.stop();
  });

  testWidgets('switches each top-level destination through its route and preserves route-owned selection', (WidgetTester tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();

    expect(find.byType(LibraryPage), findsOneWidget);
    _expectSelectedDestination(tester, AppNavigationDestination.home);

    expect(find.byKey(const Key('app-nav-search')), findsNothing);
    await tester.tap(find.byKey(const Key('app-nav-discover')));
    await tester.pump();
    expect(find.byKey(const Key('top-level-destination-transition')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 90));
    expect(find.byKey(const Key('app-bottom-navigation-moving-indicator')), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byType(DiscoveryDestinationPage), findsOneWidget);
    _expectSelectedDestination(tester, AppNavigationDestination.discover);

    await tester.tap(find.byKey(const Key('discovery-search-action')));
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage), findsOneWidget);
    expect(find.byKey(const Key('source-search-query')), findsOneWidget);
    expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);
    expect(find.byKey(const Key('top-level-destination-transition')), findsNothing);
    await tester.tap(find.byKey(const Key('search-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('discovery-no-sources')), findsOneWidget);
    _expectSelectedDestination(tester, AppNavigationDestination.discover);

    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);
    _expectSelectedDestination(tester, AppNavigationDestination.profile);

    await tester.tap(find.byKey(const Key('app-nav-home')));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryPage), findsOneWidget);
    _expectSelectedDestination(tester, AppNavigationDestination.home);
    semantics.dispose();
  });

  testWidgets('legacy search links preserve the source and build Discovery underneath', (tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();
    final router = ProviderScope.containerOf(tester.element(find.byType(LibraryPage))).read(appRouterProvider);
    router.go('/search?source-id=example');
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.path, '/discover/search');
    expect(tester.widget<SearchPage>(find.byType(SearchPage)).initialSourceId, 'example');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DiscoveryDestinationPage), findsOneWidget);
    _expectSelectedDestination(tester, AppNavigationDestination.discover);
  });

  testWidgets('search without sources opens management and keeps the draft when returning', (tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('app-nav-discover')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('discovery-search-action')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('source-search-query')), '山海');
    await tester.tap(find.byKey(const Key('search-source-selector')));
    await tester.pumpAndSettle();
    expect(find.byType(PluginRuntimeStatusPage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('山海'), findsOneWidget);
    expect(find.byKey(const Key('search-back')), findsOneWidget);
  });

  testWidgets('long pressing home reveals and opens private library mode', (WidgetTester tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(const Key('app-nav-home')));
    await tester.pump();
    expect(find.byKey(const Key('private-library-reveal')), findsOneWidget);

    await tester.pump(AppMotion.privacyModeReveal);
    await tester.pump(AppMotion.destinationTransition);
    await tester.pumpAndSettle();

    expect(find.byType(PrivateLibraryPage), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('app-nav-home')), matching: find.byIcon(Icons.visibility_off_rounded)), findsOneWidget);
  });

  testWidgets('opens video downloads directly from the My page header and returns', (WidgetTester tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    final cache = (await tester.runAsync(() async {
      final support = await Directory.systemTemp.createTemp('mgread-profile-video-downloads-');
      final cache = SourceVideoCache(supportDirectory: () async => support);
      addTearDown(() async {
        cache.dispose();
        await support.delete(recursive: true);
      });
      await cache.ready;
      return cache;
    }))!;
    final app = testMgReadApp(settings) as ProviderScope;
    await tester.pumpWidget(
      ProviderScope(overrides: [...app.overrides, sourceVideoCacheProvider.overrideWithValue(cache)], child: app.child),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    final shortcut = find.descendant(of: find.byType(ProfileTopBar), matching: find.byKey(const Key('profile-video-downloads')));
    expect(tester.getCenter(shortcut).dx, greaterThan(tester.getCenter(find.byKey(const Key('theme-mode-toggle'))).dx));
    await tester.tap(shortcut);
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.byType(SourceVideoDownloadsPage), findsOneWidget);
    expect(find.text('暂无下载的视频'), findsOneWidget);
    await tester.tap(find.byTooltip('磁力链接与 BT 种子'));
    await tester.pumpAndSettle();
    expect(find.text('磁力链接'), findsOneWidget);
    expect(find.text('选择 .torrent 文件'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(shortcut, findsOneWidget);
  });

  testWidgets('opens import export from My and returns through the secondary route', (WidgetTester tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const Key('profile-page-content')), const Offset(0, -420));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profile-setting-data-storage')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profile-setting-import-export')));
    await tester.pumpAndSettle();

    expect(find.byType(ImportExportPage), findsOneWidget);
    expect(find.byType(ProfilePage), findsNothing);
    await tester.tap(find.byKey(const Key('import-export-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-general-setting-data-storage')), findsOneWidget);
    await tester.tap(find.byKey(const Key('secondary-placeholder-back')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);
  });
}

final class _TrackingAnimationController extends AnimationController {
  _TrackingAnimationController({required super.vsync}) : super(duration: const Duration(seconds: 1));

  final Set<AnimationStatusListener> _trackedStatusListeners = <AnimationStatusListener>{};
  int get statusListenerCount => _trackedStatusListeners.length;

  @override
  void addStatusListener(AnimationStatusListener listener) {
    _trackedStatusListeners.add(listener);
    super.addStatusListener(listener);
  }

  @override
  void removeStatusListener(AnimationStatusListener listener) {
    _trackedStatusListeners.remove(listener);
    super.removeStatusListener(listener);
  }
}

void _expectSelectedDestination(WidgetTester tester, AppNavigationDestination selected) {
  for (final AppNavigationDestination destination in AppNavigationDestination.values) {
    final SemanticsNode node = tester.getSemantics(find.byKey(Key('app-nav-${destination.name}')));
    expect(
      node.flagsCollection.isSelected,
      destination == selected ? Tristate.isTrue : Tristate.isFalse,
      reason: '${destination.name} should ${destination == selected ? '' : 'not '}be active',
    );
  }
}
