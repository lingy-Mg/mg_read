/// Runtime 发现页层级展示测试。
///
/// 职责：
/// - 覆盖顶级与子级页面的 chrome、返回和减动态呈现。
///
/// 注意：
/// - 此处只验证 Widget 连接；真实 Android 流程由 Integration Test 另行验收。
///
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/motion/app_content_transition.dart';
import 'package:mg_read/features/discovery/presentation/discovery_page.dart';
import 'package:mg_read/features/discovery/presentation/runtime_discovery_page.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

void main() {
  testWidgets('renders every nested discovery component and routes category taps', (tester) async {
    String? selectedTarget;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: RuntimeDiscoveryPage(
          result: _documentResult(),
          onDestinationRequested: (_) {},
          onSourcePressed: () {},
          onTabSelected: (_) {},
          onCategorySelected: (target) => selectedTarget = target,
          onContentPressed: (_) {},
          onRefreshRequested: () {},
          onLoadMore: (_) {},
          canNavigateBack: false,
          onBackRequested: () {},
          loadingCollectionId: null,
        ),
      ),
    );

    expect(find.text('嵌套分类'), findsOneWidget);
    expect(find.text('第一本'), findsWidgets);
    expect(find.text('分类一'), findsOneWidget);
    expect(find.byKey(const Key('discovery-source-selector')), findsOneWidget);
    expect(find.byKey(const Key('runtime-discovery-load-more-books')), findsOneWidget);
    expect(find.byKey(const Key('app-bottom-navigation')), findsOneWidget);

    await tester.tap(find.text('分类一'));
    expect(selectedTarget, 'category:1');
  });

  testWidgets('uses unified panel rows for list categories', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: RuntimeDiscoveryPage(
          result: _documentResult(
            categoryLayout: PluginDiscoveryCategoryLayout.list,
            categories: const <PluginDiscoveryCategory>[
              PluginDiscoveryCategory(id: 'category-1', title: '排行一', target: 'ranking:1', count: null, url: null),
              PluginDiscoveryCategory(id: 'category-2', title: '排行二', target: 'ranking:2', count: null, url: null),
            ],
          ),
          onDestinationRequested: (_) {},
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

    final first = tester.getRect(find.byKey(const Key('runtime-discovery-category-category-1')));
    final second = tester.getRect(find.byKey(const Key('runtime-discovery-category-category-2')));
    expect(first.height, AppSpacing.discoveryCompactRowMinHeight);
    expect(second.height, AppSpacing.discoveryCompactRowMinHeight);
    expect(second.top - first.bottom, 1);
  });

  testWidgets('renders a back control only for a retained navigation stack', (tester) async {
    var backPressed = false;
    var refreshPressed = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: RuntimeDiscoveryPage(
          result: _documentResult(),
          onDestinationRequested: (_) {},
          onSourcePressed: () {},
          onTabSelected: (_) {},
          onCategorySelected: (_) {},
          onContentPressed: (_) {},
          onRefreshRequested: () => refreshPressed = true,
          onLoadMore: (_) {},
          isInBookshelf: (_) => true,
          canNavigateBack: true,
          navigationDepth: 1,
          onBackRequested: () => backPressed = true,
          loadingCollectionId: null,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('runtime-discovery-back')));
    expect(backPressed, isTrue);

    expect(find.byKey(const Key('runtime-discovery-nested-header')), findsOneWidget);
    expect(find.byType(DiscoveryTopBar), findsOneWidget);
    expect(find.byKey(const Key('discovery-source-selector')), findsNothing);
    expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);
    expect(find.text('刷新'), findsNothing);
    expect(find.byType(DiscoveryEditorsChoiceCard), findsNothing);
    expect(find.text('已在书架'), findsNothing);
    final itemFinder = find.byKey(const ValueKey<String>('runtime-discovery-item-book:1'));
    final itemMaterial = tester.widget<Material>(find.ancestor(of: itemFinder, matching: find.byType(Material)).first);
    expect(itemMaterial.color, Colors.transparent);
    expect(find.descendant(of: itemFinder, matching: find.byIcon(Icons.bookmark_rounded)), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('第一本，已在书架')), findsOneWidget);

    await tester.tap(find.byTooltip('刷新发现内容'));
    expect(refreshPressed, isTrue);
  });

  testWidgets('shows detailed discovery failure reason, location, and stable code', (tester) async {
    String? copiedPayload;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: RuntimeDiscoveryPage(
          result: null,
          sourceName: '示例数据源',
          contentFailureMessage: '无法安全加载发现内容',
          contentFailureDetail:
              '原因：数据源返回内容未通过 Runtime 格式或大小校验。\n'
              '详细信息：Response validation failed at the inline payload budget.\n'
              '位置：source.discover.v1 / runtime.response.validation',
          contentFailureCode: 'invalid_format',
          contentFailureCopyPayload:
              '无法安全加载发现内容\n'
              '数据源名称：示例数据源\n'
              '插件 ID：org.example.source\n'
              '错误码：invalid_format\n'
              '诊断位置：source.discover.v1 / runtime.response.validation',
          onCopyFailure: (payload) async => copiedPayload = payload,
          onDestinationRequested: (_) {},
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

    expect(
      find.text(
        '原因：数据源返回内容未通过 Runtime 格式或大小校验。\n'
        '详细信息：Response validation failed at the inline payload budget.\n'
        '位置：source.discover.v1 / runtime.response.validation',
      ),
      findsOneWidget,
    );
    expect(find.text('稳定错误码：invalid_format'), findsOneWidget);

    expect(find.byKey(const Key('discovery-failure-detail')), findsOneWidget);
    await tester.tap(find.byKey(const Key('discovery-failure-copy')));
    await tester.pump();
    expect(copiedPayload, contains('无法安全加载发现内容'));
    expect(copiedPayload, contains('数据源名称：示例数据源'));
    expect(copiedPayload, contains('插件 ID：org.example.source'));
    expect(copiedPayload, contains('错误码：invalid_format'));
    expect(copiedPayload, contains('诊断位置：source.discover.v1 / runtime.response.validation'));
  });

  testWidgets('removes page movement when reduce motion is enabled', (tester) async {
    Widget host(int depth) => MaterialApp(
      theme: AppTheme.light(),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
      home: RuntimeDiscoveryPage(
        result: _documentResult(),
        onDestinationRequested: (_) {},
        onSourcePressed: () {},
        onTabSelected: (_) {},
        onCategorySelected: (_) {},
        onContentPressed: (_) {},
        onRefreshRequested: () {},
        onLoadMore: (_) {},
        canNavigateBack: true,
        navigationDepth: depth,
        onBackRequested: () {},
        loadingCollectionId: null,
      ),
    );
    await tester.pumpWidget(host(1));
    final before = tester.getTopLeft(find.byKey(const ValueKey('runtime-discovery-item-book:1')));
    await tester.pumpWidget(host(2));
    final fade = tester.widget<FadeTransition>(
      find.descendant(of: find.byType(AppContentTransition).first, matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, 1);
    expect(tester.getTopLeft(find.byKey(const ValueKey('runtime-discovery-item-book:1'))), before);
  });

  testWidgets('allows a locally routed child page to commit Android predictive back', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.light(),
        home: const Scaffold(body: Text('发现父页')),
      ),
    );

    navigatorKey.currentState!.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RuntimeDiscoveryPage(
          result: _documentResult(),
          onDestinationRequested: (_) {},
          onSourcePressed: () {},
          onTabSelected: (_) {},
          onCategorySelected: (_) {},
          onContentPressed: (_) {},
          onRefreshRequested: () {},
          onLoadMore: (_) {},
          canNavigateBack: true,
          navigationDepth: 1,
          onBackRequested: () => navigatorKey.currentState!.pop(),
          loadingCollectionId: null,
          allowsRoutePop: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final popScope = tester.widget<PopScope<Object?>>(find.byWidgetPredicate((widget) => widget is PopScope && widget.canPop));
    expect(popScope.canPop, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('发现父页'), findsOneWidget);
    expect(find.byType(RuntimeDiscoveryPage), findsNothing);
  });

  testWidgets('Escape returns one retained discovery category level', (tester) async {
    var backPressed = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: RuntimeDiscoveryPage(
          result: _documentResult(),
          onDestinationRequested: (_) {},
          onSourcePressed: () {},
          onTabSelected: (_) {},
          onCategorySelected: (_) {},
          onContentPressed: (_) {},
          onRefreshRequested: () {},
          onLoadMore: (_) {},
          canNavigateBack: true,
          onBackRequested: () => backPressed = true,
          loadingCollectionId: null,
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(backPressed, isTrue);
  });
}

PluginDiscoveryDocumentResult _documentResult({
  PluginDiscoveryCategoryLayout categoryLayout = PluginDiscoveryCategoryLayout.grid,
  List<PluginDiscoveryCategory> categories = const <PluginDiscoveryCategory>[
    PluginDiscoveryCategory(id: 'category-1', title: '分类一', target: 'category:1', count: 0, url: null),
  ],
}) => PluginDiscoveryDocumentResult(
  pluginId: 'org.example.source',
  sourceName: '示例数据源',
  document: PluginDiscoveryDocument(
    components: <PluginDiscoveryComponent>[
      PluginDiscoveryTabsComponent(
        id: 'tabs',
        tabs: const <PluginDiscoveryTab>[PluginDiscoveryTab(id: 'all', label: '全部', target: 'all')],
        selectedTabId: 'all',
      ),
      PluginDiscoverySectionComponent(
        id: 'section',
        title: '嵌套分类',
        subtitle: null,
        children: <PluginDiscoveryComponent>[
          PluginDiscoveryGroupComponent(
            id: 'group',
            layout: PluginDiscoveryGroupLayout.vertical,
            children: <PluginDiscoveryComponent>[
              const PluginDiscoveryTextComponent(id: 'text', text: '数据源声明的说明文字'),
              PluginDiscoveryContentCollectionComponent(
                id: 'books',
                layout: PluginDiscoveryContentLayout.list,
                items: <PluginDiscoveryContentItem>[_item('book:1', '第一本')],
                continuation: const PluginDiscoveryContinuation(target: 'category:books', cursor: 'next'),
              ),
              PluginDiscoveryCategoryCollectionComponent(id: 'categories', layout: categoryLayout, categories: categories),
            ],
          ),
        ],
      ),
    ],
  ),
);

PluginDiscoveryContentItem _item(String id, String title) => PluginDiscoveryContentItem(
  content: PluginContentSummary(
    id: id,
    title: title,
    contentKind: PluginContentKind.novel,
    author: null,
    url: null,
    coverUrl: null,
    description: null,
    language: null,
    status: PluginContentStatus.unknown,
    access: PluginAccessKind.unknown,
    wordCount: null,
    chapterCount: null,
    publishedAt: null,
    updatedAt: null,
    latestChapter: null,
    categories: const <String>[],
    tags: const <String>[],
    attributes: const <PluginContentAttribute>[],
  ),
  rank: null,
  metric: null,
  recommendation: null,
);
