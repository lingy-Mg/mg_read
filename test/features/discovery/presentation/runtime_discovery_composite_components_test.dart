import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/discovery/presentation/discovery_composite_components.dart';
import 'package:mg_read/features/discovery/presentation/discovery_semantic_icons.dart';
import 'package:mg_read/features/discovery/presentation/discovery_view_data.dart';
import 'package:mg_read/features/discovery/presentation/runtime_discovery_page.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_book_cover.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_form_dialog.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_content_list_item.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_landscape_content_list_item.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_landscape_cover_collection.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_portrait_content_list_item.dart';
import 'package:mg_read/shared/presentation/widgets/async_book_cover_loader.dart';
import 'package:mg_read/shared/presentation/widgets/app_navigation_extras.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';

void main() {
  testWidgets('a narrow movie wall keeps both scores, heat and genres and opens the correct film', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const facts = [
      PluginContentAttribute(key: 'videoFacts', label: '影片信息', value: '2026 / 美国 / 剧情 / 喜剧 / 爱情'),
      PluginContentAttribute(key: 'doubanRating', label: '豆瓣', value: '6.6'),
      PluginContentAttribute(key: 'imdbRating', label: 'IMDb', value: '6.3'),
      PluginContentAttribute(key: 'heat', label: '热度', value: '1.6万'),
      PluginContentAttribute(key: 'magnetCount', label: '磁力', value: '7'),
    ];
    for (final landscape in [false, true]) {
      final items = [
        _videoItem(orientation: landscape ? PluginCoverOrientation.landscape : PluginCoverOrientation.portrait, attributes: facts),
      ];
      PluginContentSummary? selected;
      void open(PluginContentSummary item) => selected = item;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: landscape
                ? DiscoveryLandscapeCoverGrid(items: items, onPressed: open, isInBookshelf: (_) => false)
                : DiscoveryCoverGrid(items: items, onPressed: open, isInBookshelf: (_) => false),
          ),
        ),
      );
      await tester.pump();
      for (final value in ['6.6', '6.3', '1.6万', '2026 / 美国 / 剧情 / 喜剧 / 爱情', '磁力 7']) {
        expect(find.text(value), findsOneWidget);
      }
      await tester.tap(find.text('6.3'));
      expect(selected, same(items.single.content));
      expect(tester.takeException(), isNull);
    }
  });

  test('maps the public video semantic icon to the host movie glyph', () {
    expect(discoverySemanticIcon(PluginDiscoveryIcon.video), Icons.movie_rounded);
  });

  setUpAll(() async {
    final miSans = FontLoader('packages/novel_reader_ui/MiSans')
      ..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'));
    final materialIcons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait(<Future<void>>[miSans.load(), materialIcons.load()]);
  });

  testWidgets('会员页余额操作只提交一次，底栏不遮挡操作，窄屏放大后仍能确认退出', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.binding.setSurfaceSize(const Size(400, 704));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final sent = <String>[];
    var refreshes = 0;
    Widget membership({bool large = false}) => ProviderScope(
      overrides: [
        sourceDialogInvokeProvider.overrideWithValue((request, _) async {
          if (request.action == PluginDialogAction.submit) sent.add(request.id);
          return const PluginDialogReply(PluginDialogState.done, '操作完成', 0);
        }),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: large ? AppTheme.dark() : AppTheme.light(color: AppThemeColor.purple),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(large ? 1.6 : 1)),
          child: child!,
        ),
        home: AppNavigationExtras(
          items: [
            AppNavigationExtra(
              id: 'membership',
              label: '会员中心',
              icon: Icons.star_outline_rounded,
              before: AppNavigationDestination.profile,
              selected: true,
              onTap: () {},
            ),
          ],
          child: RuntimeDiscoveryPage(
            accountTitle: '会员中心',
            result: _membership,
            onDestinationRequested: (_) {},
            onSourcePressed: () {},
            onTabSelected: (_) {},
            onCategorySelected: (_) {},
            onContentPressed: (_) {},
            onRefreshRequested: () => refreshes++,
            onLoadMore: (_) {},
            canNavigateBack: false,
            onBackRequested: () {},
            loadingCollectionId: null,
          ),
        ),
      ),
    );
    await tester.pumpWidget(membership());
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('查询余额')).dy, closeTo(tester.getCenter(find.text('5 分钟')).dy, 18));
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/runtime_account_membership_compact_light.png'));
    await tester.tap(find.text('查询余额'));
    await tester.pumpAndSettle();
    expect(sent, ['query']);
    expect(refreshes, 1);
    expect(find.textContaining('不会自动购买'), findsNothing);
    await tester.tap(find.text('查看说明'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不会自动购买'), findsOneWidget);
    await tester.tap(find.text('收起说明'));
    await tester.pumpAndSettle();
    expect(find.text('退出当前账号'), findsNothing);
    await tester.binding.setSurfaceSize(const Size(320, 640));
    await tester.pumpWidget(membership(large: true));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('账号管理'), 180, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('账号管理').hitTestable(), findsOneWidget);
    await tester.tap(find.text('账号管理'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('退出当前账号'), 220, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('退出当前账号')).dy, lessThan(tester.getTopLeft(find.byKey(const Key('app-bottom-navigation'))).dy));
    await tester.tap(find.text('退出当前账号'));
    await tester.pumpAndSettle();
    expect(find.text('确认退出'), findsOneWidget);
    expect(sent, ['query']);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('renders a reusable account profile on the discovery home', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? selectedCategory;
    final result = PluginDiscoveryDocumentResult(
      pluginId: 'account.source',
      sourceName: '番茄小说',
      document: PluginDiscoveryDocument(
        components: <PluginDiscoveryComponent>[
          PluginDiscoverySectionComponent(
            id: 'account',
            title: '我的番茄账号',
            subtitle: null,
            children: <PluginDiscoveryComponent>[
              PluginDiscoveryProfileCardComponent(
                id: 'profile',
                name: '番茄读者',
                subtitle: '喜欢阅读',
                badge: '已登录',
                avatarUrl: null,
                details: const <PluginDiscoveryMetric>[PluginDiscoveryMetric(label: '用户 ID', value: '12345')],
              ),
              PluginDiscoveryCategoryCollectionComponent(
                id: 'action-list',
                layout: PluginDiscoveryCategoryLayout.chips,
                categories: const <PluginDiscoveryCategory>[
                  PluginDiscoveryCategory(id: 'shelf', title: '查看番茄书架', target: 'bookshelf', count: null, url: null),
                  PluginDiscoveryCategory(id: 'site', title: '打开番茄小说', target: 'login', count: null, url: null),
                ],
              ),
            ],
          ),
          PluginDiscoverySectionComponent(
            id: 'channels',
            title: '番茄小说',
            subtitle: '公开分类',
            children: <PluginDiscoveryComponent>[
              PluginDiscoveryCategoryCollectionComponent(
                id: 'channel-list',
                layout: PluginDiscoveryCategoryLayout.chips,
                categories: const <PluginDiscoveryCategory>[
                  PluginDiscoveryCategory(id: 'urban', title: '都市', target: 'channel:1', count: null, url: null),
                  PluginDiscoveryCategory(id: 'fantasy', title: '玄幻', target: 'channel:7', count: null, url: null),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: RuntimeDiscoveryPage(
          result: result,
          onDestinationRequested: (_) {},
          onSearchRequested: () {},
          onSourcePressed: () {},
          onTabSelected: (_) {},
          onCategorySelected: (value) => selectedCategory = value,
          onContentPressed: (_) {},
          onRefreshRequested: () {},
          onLoadMore: (_) {},
          canNavigateBack: false,
          onBackRequested: () {},
          loadingCollectionId: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('runtime-discovery-profile-name')), findsOneWidget);
    expect(find.byKey(const Key('runtime-discovery-nested-header')), findsNothing);
    expect(find.text('12345'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/runtime_discovery_profile_home_compact_light.png'));
    await tester.tap(find.text('查看番茄书架'));
    expect(selectedCategory, 'bookshelf');
  });

  testWidgets('renders source-composed discovery layouts and keeps actions typed', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? selectedCategory;
    String? selectedContent;

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: RuntimeDiscoveryPage(
          result: _result,
          onDestinationRequested: (_) {},
          onSearchRequested: () {},
          onSourcePressed: () {},
          onTabSelected: (_) {},
          onCategorySelected: (value) => selectedCategory = value,
          onContentPressed: (value) => selectedContent = value.id,
          onRefreshRequested: () {},
          onLoadMore: (_) {},
          canNavigateBack: false,
          onBackRequested: () {},
          loadingCollectionId: null,
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('runtime-discovery-cover-grid')), findsOneWidget);
    expect(find.byKey(const Key('runtime-discovery-book-shelf')), findsOneWidget);
    expect(find.byKey(const Key('runtime-discovery-compact-list')), findsOneWidget);
    expect(find.byKey(const Key('runtime-discovery-category-chips')), findsOneWidget);
    expect(find.byIcon(Icons.today_rounded), findsOneWidget);
    expect(find.byIcon(Icons.date_range_rounded), findsOneWidget);
    expect(find.byIcon(Icons.calendar_month_rounded), findsOneWidget);
    expect(find.byIcon(Icons.emoji_events_rounded), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('runtime-discovery-book-shelf'))).height, AppSpacing.discoveryShelfHeight);
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('runtime-discovery-compact-book:1'))).height,
      inInclusiveRange(AppSpacing.discoveryCompactRowMinHeight, AppSpacing.discoveryCompactRowMinHeight + 1),
    );
    final categoryChip = find.byKey(const ValueKey<String>('runtime-discovery-category-category:fantasy'));
    expect(tester.getSize(categoryChip).height, AppSpacing.minimumTouchTarget);
    expect(
      tester.getSize(find.descendant(of: categoryChip, matching: find.byKey(const Key('runtime-discovery-expanded-chip-surface')))).height,
      AppSpacing.discoveryChipVisualHeight,
    );
    final title = tester.widget<Text>(find.byKey(const ValueKey<String>('runtime-discovery-section-title-rankings')));
    final subtitle = tester.widget<Text>(find.byKey(const ValueKey<String>('runtime-discovery-section-subtitle-rankings')));
    expect(title.style?.fontSize, AppTypography.sectionTitle);
    expect(
      subtitle.style?.color,
      AppThemeTokens.of(tester.element(find.byKey(const ValueKey<String>('runtime-discovery-section-subtitle-rankings')))).mutedText,
    );

    await tester.tap(find.byKey(const ValueKey<String>('runtime-discovery-cover-book:1')).first);
    expect(selectedContent, 'book:1');
    await tester.tap(find.byKey(const ValueKey<String>('runtime-discovery-category-category:fantasy')));
    expect(selectedCategory, 'category:fantasy');
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/runtime_discovery_composite_wide_light.png'));
  });

  testWidgets('matches the unified compact discovery component rhythm', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: RuntimeDiscoveryPage(
          result: _result,
          onDestinationRequested: (_) {},
          onSearchRequested: () {},
          onSourcePressed: () {},
          onTabSelected: (_) {},
          onCategorySelected: (_) {},
          onContentPressed: (_) {},
          onRefreshRequested: () {},
          onLoadMore: (_) {},
          canNavigateBack: false,
          onBackRequested: () {},
          loadingCollectionId: null,
        ),
      ),
    );
    await tester.pump();

    final compactList = tester.getRect(find.byKey(const Key('runtime-discovery-compact-list')));
    expect(compactList.left, AppSpacing.discoveryPagePadding);
    expect(390 - compactList.right, AppSpacing.discoveryPagePadding);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/runtime_discovery_composite_compact_light.png'));
  });

  testWidgets('keeps a compact tab visual while exposing the full touch target', (tester) async {
    final semantics = tester.ensureSemantics();
    var pressed = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Center(
            child: DiscoveryComponentChip(label: '推荐', onPressed: () => pressed = true),
          ),
        ),
      ),
    );
    await tester.pump();

    final chip = find.byType(DiscoveryComponentChip);
    final visualChip = find.byType(ChoiceChip);
    expect(tester.getSize(chip).height, AppSpacing.minimumTouchTarget);
    expect(tester.getSize(visualChip).height, AppSpacing.discoveryChipVisualHeight);

    final Rect target = tester.getRect(chip);
    await tester.tapAt(Offset(target.center.dx, target.top + 1));
    expect(pressed, isTrue);

    final SemanticsNode semanticsNode = tester.getSemantics(find.bySemanticsLabel('推荐'));
    expect(semanticsNode.rect.height, AppSpacing.minimumTouchTarget);
    expect(semanticsNode.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });

  testWidgets('passes the remote cover identity through the recommendation carousel', (tester) async {
    BookCoverRequest? request;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bookCoverBytesLoaderProvider.overrideWithValue(_RecordingBookCoverLoader((value) => request = value))],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          home: RuntimeDiscoveryPage(
            result: _carouselResult,
            onDestinationRequested: (_) {},
            onSearchRequested: () {},
            onSourcePressed: () {},
            onTabSelected: (_) {},
            onCategorySelected: (_) {},
            onContentPressed: (_) {},
            onRefreshRequested: () {},
            onLoadMore: (_) {},
            canNavigateBack: false,
            onBackRequested: () {},
            loadingCollectionId: null,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(request?.remoteContentId, 'novel:recommendation-1');
    expect(request?.coverUrl, Uri.parse('https://covers.example/recommendation-1.jpg'));
  });

  testWidgets('uses three cover columns on phones and four on wider layouts', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Future<void> pumpAtWidth(double width) async {
      await tester.binding.setSurfaceSize(Size(width, 1000));
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: DiscoveryCoverGrid(
                items: <PluginDiscoveryContentItem>[for (var index = 1; index <= 6; index++) _item('book:$index', '第$index本书', index)],
                onPressed: (_) {},
                isInBookshelf: (_) => false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    bool areInSameRow(int first, int second) {
      final firstRect = tester.getRect(find.byKey(ValueKey<String>('runtime-discovery-cover-book:$first')));
      final secondRect = tester.getRect(find.byKey(ValueKey<String>('runtime-discovery-cover-book:$second')));
      return (firstRect.top - secondRect.top).abs() < 0.01;
    }

    await pumpAtWidth(390);
    expect(find.byKey(const Key('runtime-discovery-cover-grid')), findsOneWidget);
    expect(areInSameRow(1, 3), isTrue);
    expect(areInSameRow(1, 4), isFalse);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/runtime_discovery_cover_grid_phone_light.png'));

    await pumpAtWidth(760);
    expect(areInSameRow(1, 4), isTrue);
  });

  testWidgets('renders the dedicated generic landscape cover grid without playback decoration', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: DiscoveryLandscapeCoverGrid(
              items: <PluginDiscoveryContentItem>[_videoItem()],
              onPressed: (_) {},
              isInBookshelf: (_) => false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final cover = find.byType(DiscoveryBookCover);
    final size = tester.getSize(cover);
    final grid = tester.widget<GridView>(find.byKey(const Key('runtime-discovery-landscape-cover-grid')));
    expect((grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount).crossAxisCount, 2);
    expect(size.height, closeTo(size.width * 9 / 16, 0.01));
    expect(tester.widget<DiscoveryBookCover>(cover).presentation, DiscoveryCoverPresentation.landscape);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    expect(find.byKey(const ValueKey<String>('default-cover-kind-video')), findsOneWidget);
    expect(find.text('视频'), findsOneWidget);
    expect(find.byType(DiscoveryCoverGrid), findsNothing);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/runtime_discovery_video_grid_phone_light.png'));
  });

  testWidgets('routes landscape covers to the generic landscape list component', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: DiscoveryContentListItem(
              item: _videoItem(),
              variant: DiscoveryCoverVariant.dawn,
              onPressed: () {},
              keyPrefix: 'video-list-test',
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(DiscoveryLandscapeContentListItem), findsOneWidget);
    expect(find.byType(DiscoveryNovelListItem), findsNothing);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    expect(find.byKey(const ValueKey<String>('default-cover-kind-video')), findsOneWidget);
    expect(find.text('视频'), findsOneWidget);
    final cover = tester.widget<DiscoveryBookCover>(find.byType(DiscoveryBookCover));
    expect(cover.presentation, DiscoveryCoverPresentation.landscape);
    expect(
      tester.getSize(find.byType(DiscoveryBookCover)).height,
      closeTo(tester.getSize(find.byType(DiscoveryBookCover)).width * 9 / 16, 0.01),
    );
  });

  testWidgets('routes portrait video posters to the portrait grid and portrait list component', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final portraitVideo = _videoItem(orientation: PluginCoverOrientation.portrait);
    final result = PluginDiscoveryDocumentResult(
      pluginId: 'portrait-video.source',
      sourceName: '竖向海报源',
      document: PluginDiscoveryDocument(
        components: <PluginDiscoveryComponent>[
          PluginDiscoveryContentCollectionComponent(
            id: 'portrait-video-grid',
            layout: PluginDiscoveryContentLayout.coverGrid,
            items: <PluginDiscoveryContentItem>[portraitVideo],
            continuation: null,
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          home: RuntimeDiscoveryPage(
            result: result,
            onDestinationRequested: (_) {},
            onSearchRequested: () {},
            onSourcePressed: () {},
            onTabSelected: (_) {},
            onCategorySelected: (_) {},
            onContentPressed: (_) {},
            onRefreshRequested: () {},
            onLoadMore: (_) {},
            canNavigateBack: false,
            onBackRequested: () {},
            loadingCollectionId: null,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(DiscoveryCoverGrid), findsOneWidget);
    expect(find.byType(DiscoveryLandscapeCoverGrid), findsNothing);
    final cover = tester.widget<DiscoveryBookCover>(find.byType(DiscoveryBookCover));
    expect(cover.presentation, DiscoveryCoverPresentation.portrait);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: DiscoveryContentListItem(
            item: portraitVideo,
            variant: DiscoveryCoverVariant.dawn,
            onPressed: () {},
            keyPrefix: 'portrait-video-list-test',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(DiscoveryPortraitVideoListItem), findsOneWidget);
    expect(find.byType(DiscoveryLandscapeContentListItem), findsNothing);
  });

  testWidgets('falls back to media-specific list rows for a mixed collection', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          home: RuntimeDiscoveryPage(
            result: _mixedMediaResult,
            onDestinationRequested: (_) {},
            onSearchRequested: () {},
            onSourcePressed: () {},
            onTabSelected: (_) {},
            onCategorySelected: (_) {},
            onContentPressed: (_) {},
            onRefreshRequested: () {},
            onLoadMore: (_) {},
            canNavigateBack: false,
            onBackRequested: () {},
            loadingCollectionId: null,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(DiscoveryNovelListItem), findsOneWidget);
    expect(find.byType(DiscoveryLandscapeContentListItem), findsOneWidget);
    expect(find.byType(DiscoveryCoverGrid), findsNothing);
    expect(find.byType(DiscoveryLandscapeCoverGrid), findsNothing);
  });

  testWidgets('fills adaptive category columns with equal-width visible buttons', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const categories = <PluginDiscoveryCategory>[
      PluginDiscoveryCategory(id: 'short', title: '科幻', target: 'short', count: null, url: null, icon: PluginDiscoveryIcon.scienceFiction),
      PluginDiscoveryCategory(id: 'medium', title: '经典', target: 'medium', count: null, url: null, icon: PluginDiscoveryIcon.classic),
      PluginDiscoveryCategory(
        id: 'long',
        title: '这是一个需要省略的超长分类标题',
        target: 'long',
        count: null,
        url: null,
        icon: PluginDiscoveryIcon.urban,
      ),
      PluginDiscoveryCategory(id: 'fourth', title: '乡村', target: 'fourth', count: null, url: null, icon: PluginDiscoveryIcon.rural),
      PluginDiscoveryCategory(id: 'fifth', title: '奇幻小说', target: 'fifth', count: null, url: null, icon: PluginDiscoveryIcon.fantasy),
      PluginDiscoveryCategory(id: 'sixth', title: '历史', target: 'sixth', count: null, url: null, icon: PluginDiscoveryIcon.history),
      PluginDiscoveryCategory(id: 'seventh', title: '悬疑', target: 'seventh', count: null, url: null, icon: PluginDiscoveryIcon.mystery),
      PluginDiscoveryCategory(id: 'eighth', title: '现实', target: 'eighth', count: null, url: null, icon: PluginDiscoveryIcon.other),
    ];
    String? selectedCategory;

    Future<void> pumpAtWidth(double width) async {
      await tester.binding.setSurfaceSize(Size(width, 600));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(AppSpacing.discoveryPagePadding),
              child: DiscoveryCategoryCollection(
                categories: categories,
                layout: PluginDiscoveryCategoryLayout.chips,
                onSelected: (value) => selectedCategory = value,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Finder targetFinder(String id) => find.byKey(ValueKey<String>('runtime-discovery-category-$id'));
    Finder surfaceFinder(String id) =>
        find.descendant(of: targetFinder(id), matching: find.byKey(const Key('runtime-discovery-expanded-chip-surface')));
    Rect targetRect(String id) => tester.getRect(targetFinder(id));
    Rect surfaceRect(String id) => tester.getRect(surfaceFinder(id));

    await pumpAtWidth(390);
    final compact = <Rect>[surfaceRect('short'), surfaceRect('medium'), surfaceRect('long')];
    expect(compact.map((rect) => rect.width), everyElement(closeTo(compact.first.width, 0.01)));
    expect(compact.first.left, AppSpacing.discoveryPagePadding);
    expect(compact.last.right, closeTo(390 - AppSpacing.discoveryPagePadding, 0.01));
    expect(surfaceRect('fourth').top, greaterThan(compact.first.top));
    expect(surfaceRect('seventh').width, closeTo(compact.first.width, 0.01));
    expect(surfaceRect('fourth').top - compact.first.bottom, AppSpacing.minimumTouchTarget - AppSpacing.discoveryChipVisualHeight);
    expect(targetRect('short').height, AppSpacing.minimumTouchTarget);
    expect(surfaceRect('short').left, targetRect('short').left);
    expect(surfaceRect('short').right, targetRect('short').right);
    final longLabel = tester.widget<Text>(find.descendant(of: targetFinder('long'), matching: find.byType(Text)));
    expect(longLabel.maxLines, 1);
    expect(longLabel.overflow, TextOverflow.ellipsis);
    final seventhTarget = targetRect('seventh');
    await tester.tapAt(Offset(seventhTarget.center.dx, seventhTarget.top + 1));
    expect(selectedCategory, 'seventh');

    await pumpAtWidth(760);
    final wide = <Rect>[surfaceRect('short'), surfaceRect('medium'), surfaceRect('long'), surfaceRect('fourth')];
    expect(wide.map((rect) => rect.width), everyElement(closeTo(wide.first.width, 0.01)));
    expect(wide.first.left, AppSpacing.discoveryPagePadding);
    expect(wide.last.right, closeTo(760 - AppSpacing.discoveryPagePadding, 0.01));
    expect(surfaceRect('fifth').top, greaterThan(wide.first.top));
    expect(surfaceRect('eighth').width, closeTo(wide.first.width, 0.01));
  });

  testWidgets('allows a mouse drag to scroll the horizontal shelf on desktop', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: DiscoveryBookShelf(
            items: <PluginDiscoveryContentItem>[for (var index = 1; index <= 8; index++) _item('book:$index', '第$index本书', index)],
            onPressed: (_) {},
            isInBookshelf: (_) => false,
          ),
        ),
      ),
    );
    await tester.pump();

    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.pixels, 0);
    await tester.dragFrom(const Offset(320, 100), const Offset(-180, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();

    expect(scrollable.position.pixels, greaterThan(0));
  });

  testWidgets('renders the legacy ranking layout with the standard compact list', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_hostResult(_singleLayoutResult(PluginDiscoveryContentLayout.ranking)));
    await tester.pump();

    expect(find.byKey(const Key('runtime-discovery-compact-list')), findsOneWidget);
    expect(find.byKey(const Key('discovery-ranking-board')), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('runtime-discovery-compact-legacy:1'))).height,
      greaterThanOrEqualTo(AppSpacing.discoveryCompactRowMinHeight),
    );
  });

  testWidgets('keeps grid groups layout-only without nested component surfaces', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_hostResult(_groupedCompactResult(PluginDiscoveryGroupLayout.grid)));
    await tester.pump();

    expect(find.byType(DiscoveryComponentSurface), findsNWidgets(2));
    final Rect first = tester.getRect(find.byType(DiscoveryComponentSurface).at(0));
    final Rect second = tester.getRect(find.byType(DiscoveryComponentSurface).at(1));
    expect(first.top, closeTo(second.top, 0.01));
    expect(first.width, closeTo(second.width, 0.01));
  });

  testWidgets('allows a horizontal group to follow a mouse drag before release', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_hostResult(_groupedCompactResult(PluginDiscoveryGroupLayout.horizontal)));
    await tester.pump();

    final Finder group = find.byKey(const ValueKey<String>('runtime-discovery-component-grouped'));
    final Finder scrollableFinder = find.descendant(of: group, matching: find.byType(Scrollable));
    final ScrollPosition position = tester.state<ScrollableState>(scrollableFinder).position;
    final TestGesture gesture = await tester.startGesture(tester.getCenter(group), kind: PointerDeviceKind.mouse);
    await gesture.moveBy(const Offset(-60, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-60, 0));
    await tester.pump();

    expect(position.pixels, greaterThan(0));
    await gesture.up();
  });

  testWidgets('renders every ranking section with one readable full-width component', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_hostResult(_rankingOverviewResult));
    await tester.pump();

    expect(find.byType(DiscoveryComponentSurface), findsNWidgets(5));
    expect(find.byKey(const ValueKey<String>('runtime-discovery-compact-book:1')), findsNWidgets(5));
    for (var index = 0; index < 5; index++) {
      expect(tester.getSize(find.byType(DiscoveryComponentSurface).at(index)).width, closeTo(358, 0.01));
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/runtime_discovery_rankings_unified_compact_light.png'));
  });
}

Widget _hostResult(PluginDiscoveryDocumentResult result) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: AppTheme.light(),
  home: RuntimeDiscoveryPage(
    result: result,
    onDestinationRequested: (_) {},
    onSearchRequested: () {},
    onSourcePressed: () {},
    onTabSelected: (_) {},
    onCategorySelected: (_) {},
    onContentPressed: (_) {},
    onRefreshRequested: () {},
    onLoadMore: (_) {},
    canNavigateBack: false,
    onBackRequested: () {},
    loadingCollectionId: null,
  ),
);

PluginDiscoveryDocumentResult _singleLayoutResult(PluginDiscoveryContentLayout layout) => PluginDiscoveryDocumentResult(
  pluginId: 'legacy-layout.source',
  sourceName: '兼容布局数据源',
  document: PluginDiscoveryDocument(
    components: <PluginDiscoveryComponent>[
      PluginDiscoverySectionComponent(
        id: 'legacy-ranking',
        title: '旧榜单',
        subtitle: null,
        children: <PluginDiscoveryComponent>[
          PluginDiscoveryContentCollectionComponent(
            id: 'legacy-items',
            layout: layout,
            items: <PluginDiscoveryContentItem>[_item('legacy:1', '兼容榜单作品', 1)],
            continuation: null,
          ),
        ],
      ),
    ],
  ),
);

PluginDiscoveryDocumentResult _groupedCompactResult(PluginDiscoveryGroupLayout layout) => PluginDiscoveryDocumentResult(
  pluginId: 'grouped.source',
  sourceName: '组合数据源',
  document: PluginDiscoveryDocument(
    components: <PluginDiscoveryComponent>[
      PluginDiscoveryGroupComponent(
        id: 'grouped',
        layout: layout,
        children: <PluginDiscoveryComponent>[
          _section('grid:first', '第一榜', PluginDiscoveryContentLayout.compact),
          _section('grid:second', '第二榜', PluginDiscoveryContentLayout.compact),
        ],
      ),
    ],
  ),
);

final PluginDiscoveryDocumentResult _rankingOverviewResult = PluginDiscoveryDocumentResult(
  pluginId: 'rankings.source',
  sourceName: '榜单数据源',
  document: PluginDiscoveryDocument(
    components: <PluginDiscoveryComponent>[
      PluginDiscoveryGroupComponent(
        id: 'rankings',
        layout: PluginDiscoveryGroupLayout.vertical,
        children: <PluginDiscoveryComponent>[
          _section('rising', '上升最快', PluginDiscoveryContentLayout.compact),
          _section('popular', '人气排行榜', PluginDiscoveryContentLayout.compact),
          _section('favorites', '收藏榜', PluginDiscoveryContentLayout.compact),
          _section('rewards', '打赏榜', PluginDiscoveryContentLayout.compact),
          _section('monthly', '月票榜', PluginDiscoveryContentLayout.compact),
        ],
      ),
    ],
  ),
);

final PluginDiscoveryDocumentResult _result = PluginDiscoveryDocumentResult(
  pluginId: 'composite.source',
  sourceName: '组合数据源',
  document: PluginDiscoveryDocument(
    components: <PluginDiscoveryComponent>[
      _section('covers', '封面精选', PluginDiscoveryContentLayout.coverGrid),
      _section('shelf', '横向书架', PluginDiscoveryContentLayout.shelf),
      PluginDiscoveryGroupComponent(
        id: 'overview',
        layout: PluginDiscoveryGroupLayout.vertical,
        children: <PluginDiscoveryComponent>[
          _section('compact', '紧凑榜单', PluginDiscoveryContentLayout.compact),
          PluginDiscoverySectionComponent(
            id: 'rankings',
            title: '热门榜单',
            subtitle: '按时段查看热度排行',
            icon: PluginDiscoveryIcon.ranking,
            children: <PluginDiscoveryComponent>[
              PluginDiscoveryCategoryCollectionComponent(
                id: 'ranking-grid',
                layout: PluginDiscoveryCategoryLayout.grid,
                categories: const <PluginDiscoveryCategory>[
                  PluginDiscoveryCategory(
                    id: 'ranking:day',
                    title: '本日排行',
                    target: 'ranking:day',
                    count: null,
                    url: null,
                    icon: PluginDiscoveryIcon.dailyRanking,
                  ),
                  PluginDiscoveryCategory(
                    id: 'ranking:week',
                    title: '本周排行',
                    target: 'ranking:week',
                    count: null,
                    url: null,
                    icon: PluginDiscoveryIcon.weeklyRanking,
                  ),
                  PluginDiscoveryCategory(
                    id: 'ranking:month',
                    title: '本月排行',
                    target: 'ranking:month',
                    count: null,
                    url: null,
                    icon: PluginDiscoveryIcon.monthlyRanking,
                  ),
                  PluginDiscoveryCategory(
                    id: 'ranking:total',
                    title: '总排行',
                    target: 'ranking:total',
                    count: null,
                    url: null,
                    icon: PluginDiscoveryIcon.allTimeRanking,
                  ),
                ],
              ),
            ],
          ),
          PluginDiscoverySectionComponent(
            id: 'categories',
            title: '题材',
            subtitle: null,
            icon: PluginDiscoveryIcon.category,
            children: <PluginDiscoveryComponent>[
              PluginDiscoveryCategoryCollectionComponent(
                id: 'category-chips',
                layout: PluginDiscoveryCategoryLayout.chips,
                categories: const <PluginDiscoveryCategory>[
                  PluginDiscoveryCategory(
                    id: 'category:fantasy',
                    title: '玄幻',
                    target: 'category:fantasy',
                    count: null,
                    url: null,
                    icon: PluginDiscoveryIcon.fantasy,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  ),
);

PluginDiscoverySectionComponent _section(String id, String title, PluginDiscoveryContentLayout layout) => PluginDiscoverySectionComponent(
  id: id,
  title: title,
  subtitle: null,
  children: <PluginDiscoveryComponent>[
    PluginDiscoveryContentCollectionComponent(
      id: '$id-books',
      layout: layout,
      items: <PluginDiscoveryContentItem>[_item('book:1', '第一本书', 1), _item('book:2', '第二本书', 2)],
      continuation: null,
    ),
  ],
);

PluginDiscoveryContentItem _item(String id, String title, int rank) => PluginDiscoveryContentItem(
  content: PluginContentSummary(
    id: id,
    title: title,
    contentKind: PluginContentKind.novel,
    author: '作者',
    url: null,
    coverUrl: null,
    description: '简介',
    language: 'zh-CN',
    status: PluginContentStatus.ongoing,
    access: PluginAccessKind.free,
    wordCount: null,
    chapterCount: null,
    publishedAt: null,
    updatedAt: null,
    latestChapter: null,
    categories: const <String>['玄幻'],
    tags: const <String>[],
    attributes: const <PluginContentAttribute>[],
  ),
  rank: rank,
  metric: const PluginDiscoveryMetric(label: '热度', value: '1万'),
  recommendation: null,
);

PluginDiscoveryContentItem _videoItem({
  PluginCoverOrientation orientation = PluginCoverOrientation.landscape,
  List<PluginContentAttribute> attributes = const [],
}) => PluginDiscoveryContentItem(
  content: PluginContentSummary(
    id: 'video:101',
    title: '麻豆横版电影',
    contentKind: PluginContentKind.video,
    coverOrientation: orientation,
    author: null,
    url: null,
    coverUrl: Uri.parse('https://hsck.la/upload/fixture-cover.jpg'),
    description: null,
    language: 'zh-CN',
    status: PluginContentStatus.ongoing,
    access: PluginAccessKind.unknown,
    wordCount: null,
    chapterCount: null,
    publishedAt: null,
    updatedAt: null,
    latestChapter: null,
    categories: const <String>[],
    tags: const <String>[],
    attributes: attributes,
  ),
  rank: null,
  metric: null,
  recommendation: null,
);

final PluginDiscoveryDocumentResult _mixedMediaResult = PluginDiscoveryDocumentResult(
  pluginId: 'mixed.source',
  sourceName: '混合媒体测试数据源',
  document: PluginDiscoveryDocument(
    components: <PluginDiscoveryComponent>[
      PluginDiscoverySectionComponent(
        id: 'mixed-section',
        title: '混合媒体',
        subtitle: null,
        children: <PluginDiscoveryComponent>[
          PluginDiscoveryContentCollectionComponent(
            id: 'mixed-content',
            layout: PluginDiscoveryContentLayout.coverGrid,
            items: <PluginDiscoveryContentItem>[_item('novel:101', '小说条目', 1), _videoItem()],
            continuation: null,
          ),
        ],
      ),
    ],
  ),
);

final PluginDiscoveryDocumentResult _carouselResult = PluginDiscoveryDocumentResult(
  pluginId: 'carousel.source',
  sourceName: '轮播数据源',
  document: PluginDiscoveryDocument(
    components: <PluginDiscoveryComponent>[
      PluginDiscoverySectionComponent(
        id: 'featured',
        title: '重磅推荐',
        subtitle: null,
        children: <PluginDiscoveryComponent>[
          PluginDiscoveryContentCollectionComponent(
            id: 'featured-books',
            layout: PluginDiscoveryContentLayout.carousel,
            items: <PluginDiscoveryContentItem>[
              PluginDiscoveryContentItem(
                content: PluginContentSummary(
                  id: 'novel:recommendation-1',
                  title: '有真实封面的推荐书',
                  contentKind: PluginContentKind.novel,
                  author: '推荐作者',
                  url: null,
                  coverUrl: Uri.parse('https://covers.example/recommendation-1.jpg'),
                  description: '推荐简介',
                  language: 'zh-CN',
                  status: PluginContentStatus.ongoing,
                  access: PluginAccessKind.free,
                  wordCount: null,
                  chapterCount: null,
                  publishedAt: null,
                  updatedAt: null,
                  latestChapter: null,
                  categories: const <String>['玄幻'],
                  tags: const <String>[],
                  attributes: const <PluginContentAttribute>[],
                ),
                rank: null,
                metric: null,
                recommendation: null,
              ),
            ],
            continuation: null,
          ),
        ],
      ),
    ],
  ),
);

PluginDiscoveryFormDialogComponent _action(
  String id,
  String label, {
  bool direct = false,
  bool? value,
  String? description,
  PluginDialogFieldKind? field,
}) => PluginDiscoveryFormDialogComponent(
  id: id,
  label: label,
  title: label,
  description: description,
  fields: [if (field != null) PluginDialogField(id: 'input', label: '登录', kind: field, maxLength: 48)],
  requestLabel: null,
  submitLabel: id == 'logout' ? '确认退出' : '确认',
  toggleValue: value,
  direct: direct,
);

final _membership = PluginDiscoveryDocumentResult(
  pluginId: 'example.audio',
  sourceName: '喜马拉雅',
  document: PluginDiscoveryDocument(
    components: [
      PluginDiscoveryProfileCardComponent(
        id: 'profile',
        name: '山谷里的风',
        subtitle: '账号尾号 2018',
        badge: '已登录',
        avatarUrl: null,
        details: const [PluginDiscoveryMetric(label: '听时余额', value: '5 分钟')],
      ),
      _action('query', '查询余额', direct: true),
      PluginDiscoverySectionComponent(
        id: 'listening',
        title: '听时管理',
        icon: PluginDiscoveryIcon.audio,
        subtitle: '领取已暂停，请先在官方 App 核对余额',
        children: [
          _action('resume', '核对后恢复领取'),
          _action('automatic', '自动领取听时', value: true, direct: true, description: '每 5 分钟检查，低于 2 小时尝试补至 4 小时'),
          const PluginDiscoveryTextComponent(id: 'rights', text: '会员和已购内容按单集授权。使用听时前会请你确认，按实际收听时间和倍速结算，暂停和缓冲不计时。不会自动购买。'),
        ],
      ),
      PluginDiscoverySectionComponent(
        id: 'management',
        title: '账号管理',
        icon: PluginDiscoveryIcon.system,
        subtitle: '添加账号或退出登录',
        children: [
          _action('phone', '用短信添加账号', field: PluginDialogFieldKind.phone),
          _action('cookie', '用 Cookie 添加账号', field: PluginDialogFieldKind.password),
          _action('logout', '退出当前账号'),
        ],
      ),
    ],
  ),
);

final class _RecordingBookCoverLoader implements BookCoverBytesLoader {
  const _RecordingBookCoverLoader(this.onRequest);

  final void Function(BookCoverRequest request) onRequest;

  @override
  Future<List<int>?> resolve(BookCoverRequest request) async {
    onRequest(request);
    return null;
  }
}
