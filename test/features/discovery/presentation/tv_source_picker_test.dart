/// TV source grid and picker metadata, keyboard focus and remote selection.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/async_book_cover_loader.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/features/discovery/presentation/source_picker_sheet.dart';
import 'package:mg_read/features/discovery/presentation/tv_discovery_sources_page.dart';
import 'package:mg_read/features/discovery/application/discovery_page_state.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import '../../../support/tv_discovery_test_fixture.dart';

void main() {
  testWidgets('Full HD shows at least 60 complete source cards with ratings clear of names', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1920, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: appTvTheme(AppTheme.dark()),
        builder: (_, child) => TvModeScope(enabled: true, onChanged: (_) {}, child: child!),
        home: TvDiscoverySourcesPage(
          state: DiscoveryPageState.resolved(
            result: tvDiscoveryDocument(pluginId: 's0'),
            isEmpty: false,
            sources: [
              for (var i = 0; i < 96; i++)
                PluginSourceDescriptor(
                  id: 's$i',
                  displayName: '长名称测试数据源$i',
                  description: '数据源介绍',
                  r18: i.isEven,
                  contentKinds: const [PluginContentKind.novel],
                ),
            ],
            selectedSourceId: 's0',
            canNavigateBack: false,
            navigationDepth: 0,
            target: null,
          ),
          onSearch: () {},
          onManage: () {},
          onSelected: (_) {},
          onDestinationRequested: (_) {},
          onRefresh: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final last = find.byKey(const ValueKey('tv-source-choice-s59'));
    expect(last.hitTestable(), findsOneWidget);
    expect(tester.getRect(last).bottom, lessThanOrEqualTo(1080));
    final first = find.byKey(const ValueKey('tv-source-choice-s0'));
    final badge = tester.getRect(find.descendant(of: first, matching: find.text('R18')));
    expect(badge.left, greaterThan(tester.getRect(find.text('长名称测试数据源0')).right));
    expect(badge.bottom, lessThan(tester.getRect(first).center.dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV source grid shows the declared icon, kinds and rating even with a long title', (tester) async {
    const iconUrl = 'https://icons.example/mixed.png';
    final requests = <BookCoverRequest>[];
    final selections = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          bookCoverBytesLoaderAvailableProvider.overrideWithValue(true),
          bookCoverBytesProvider.overrideWith((ref, request) async {
            requests.add(request);
            return base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
          }),
        ],
        child: MaterialApp(
          theme: appTvTheme(AppTheme.dark()).copyWith(platform: TargetPlatform.windows),
          builder: (_, child) => TvModeScope(enabled: true, onChanged: (_) {}, child: child!),
          home: TvDiscoverySourcesPage(
            state: DiscoveryPageState.resolved(
              result: tvDiscoveryDocument(pluginId: 'mixed'),
              isEmpty: false,
              sources: [
                PluginSourceDescriptor(
                  id: 'mixed',
                  displayName: '这是一个名称很长的多类型测试数据源',
                  description: '  图文与影音  ',
                  iconUrl: iconUrl,
                  r18: true,
                  contentKinds: PluginContentKind.values,
                ),
                PluginSourceDescriptor(id: 'other', displayName: '备用源', contentKinds: const [PluginContentKind.audio]),
              ],
              selectedSourceId: 'mixed',
              canNavigateBack: false,
              navigationDepth: 0,
              target: null,
            ),
            onSelected: selections.add,
            onDestinationRequested: (_) {},
            onRefresh: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    final mixed = find.byKey(const ValueKey('tv-source-choice-mixed'));
    expect(requests.single.coverUrl.toString(), iconUrl);
    expect(find.descendant(of: mixed, matching: find.byType(Image)), findsOneWidget);
    for (final label in ['图文与影音', '📖 小说', '🎨 漫画', '🎧 音频', '🎬 视频', 'R18']) {
      expect(find.descendant(of: mixed, matching: find.text(label)).hitTestable(), findsOneWidget);
    }
    expect(find.text('R18'), findsOneWidget);
    expect(find.text('备'), findsOneWidget);
    expect(find.text('--'), findsOneWidget);
    Finder filter(String code) => find.byKey(ValueKey('tv-source-filter-$code'));
    final other = find.byKey(const ValueKey('tv-source-choice-other'));
    expect(tester.widget<TvFocusable>(filter('all')).selected, isTrue);
    expect(find.descendant(of: filter('audio'), matching: find.text('2')), findsOneWidget);
    await tester.tap(filter('all'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(other, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(tester.widget<TvFocusable>(filter('novel')).selected, isTrue);
    expect(other, findsNothing);
    for (final code in ['manga', 'audio', 'video', 'all']) {
      await tester.tap(filter(code));
      await tester.pumpAndSettle();
      expect(mixed, findsOneWidget);
      expect(other, code == 'audio' || code == 'all' ? findsOneWidget : findsNothing);
    }
    expect(selections, isEmpty);
    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(selections, ['other']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV picker combines type and text filtering and can leave an empty category', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: appTvTheme(AppTheme.dark()),
        builder: (_, child) => TvModeScope(enabled: true, onChanged: (_) {}, child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showDiscoverySourcePicker(
                context,
                sources: [
                  PluginSourceDescriptor(id: 'a', displayName: '听书', contentKinds: const [PluginContentKind.audio]),
                  PluginSourceDescriptor(id: 'b', displayName: '影院', contentKinds: const [PluginContentKind.video]),
                ],
                selectedSourceId: 'a',
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tv-source-filter-video')));
    await tester.pumpAndSettle();
    expect(find.text('影院'), findsOneWidget);
    expect(find.text('听书'), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('discovery-source-picker-search'));
    final editor = find.descendant(of: field, matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
    await tester.enterText(field, '听书');
    await tester.pumpAndSettle();
    expect(find.text('暂无视频数据源'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tv-source-filter-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('discovery-source-picker-a')), findsOneWidget);
    expect(find.text('影院'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.browserSearch);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
    expect(tester.widget<EditableText>(editor).controller.text, '听书');
  });

  testWidgets('pinning and unpinning keeps the same source control focused and visible', (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: appTvTheme(AppTheme.dark()),
        builder: (_, child) => TvModeScope(
          enabled: true,
          onChanged: (_) {},
          child: TvRemoteShortcuts(child: child!),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showDiscoverySourcePicker(
                context,
                sources: [
                  for (var i = 0; i < 30; i++)
                    PluginSourceDescriptor(id: 'source-$i', displayName: '来源$i', contentKinds: const [PluginContentKind.video]),
                ],
                selectedSourceId: 'source-0',
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    final pin = find.byKey(const ValueKey('discovery-source-picker-pin-source-20'));
    await tester.scrollUntilVisible(
      pin,
      300,
      scrollable: find.descendant(of: find.byKey(const Key('tv-source-picker-scroll')), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.descendant(of: pin, matching: find.byType(Icon)))).requestFocus();
    await tester.pumpAndSettle();
    final focus = FocusManager.instance.primaryFocus;
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, same(focus));
      expect(pin.hitTestable(), findsOneWidget);
      expect(tester.widget<TvFocusable>(pin).label, i == 0 ? '取消置顶' : '置顶');
    }
    final menu = find.byKey(const ValueKey('discovery-source-picker-actions-source-20'));
    Focus.of(tester.element(find.descendant(of: menu, matching: find.byType(Icon)).first)).requestFocus();
    await tester.pumpAndSettle();
    final menuFocus = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('置顶'), findsOneWidget);
    // Dialog starts on Cancel. Move up through the action list to pin.
    final pinAction = find.text('置顶');
    Focus.of(tester.element(pinAction)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(tester.widget<TvFocusable>(pin).label, '取消置顶');
    expect(FocusManager.instance.primaryFocus, same(menuFocus));
    expect(menu.hitTestable(), findsOneWidget);
  });

  setUpAll(() async {
    await (FontLoader(
      'packages/novel_reader_ui/MiSans',
    )..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final keyboardHeight in [0.0, 140.0]) {
    testWidgets('TV source picker keeps its list reachable with large text and keyboard=$keyboardHeight', (tester) async {
      DiscoverySourcePickerResult? selected;
      tester.view.physicalSize = const Size(640, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: appTvTheme(AppTheme.dark(), viewport: tester.view.physicalSize / tester.view.devicePixelRatio),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: TvModeScope(
              enabled: true,
              onChanged: (_) {},
              child: TvRemoteShortcuts(child: child!),
            ),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                autofocus: true,
                onPressed: () async {
                  selected = await showDiscoverySourcePicker(
                    context,
                    allowAllSources: true,
                    sources: [
                      PluginSourceDescriptor(
                        id: 'video',
                        displayName: '影视测试源',
                        description: '电影与电视剧',
                        r18: true,
                        contentKinds: const [PluginContentKind.video],
                      ),
                    ],
                    selectedSourceId: 'video',
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('discovery-source-picker-search-toggle')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final field = find.byKey(const Key('discovery-source-picker-search'));
      await tester.enterText(field, '影视');
      tester.view.viewInsets = FakeViewPadding(bottom: keyboardHeight);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText))).focusNode.hasFocus, isFalse);
      final source = find.byKey(const ValueKey('discovery-source-picker-video'));
      // The filter lives in the left pane; move right into the source list.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        final focused = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvFocusable>();
        if (focused?.key == const ValueKey('discovery-source-picker-video')) break;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
      }
      expect(source.hitTestable(), findsOneWidget);
      expect(find.descendant(of: source, matching: find.text('视频')), findsOneWidget);
      expect(find.descendant(of: source, matching: find.byIcon(Icons.movie_rounded)), findsOneWidget);
      expect(find.descendant(of: source, matching: find.text('R18')), findsOneWidget);
      expect(find.descendant(of: source, matching: find.text('电影与电视剧')), findsOneWidget);
      expect(tester.getRect(source).bottom, lessThanOrEqualTo(360 - keyboardHeight));
      if (keyboardHeight == 0) {
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/tv_source_picker_short_large_text.png'));
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(selected, isA<DiscoverySourceSelected>().having((s) => s.sourceId, 'source', 'video'));
    });
  }
}
