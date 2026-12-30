/// Discovery failures and nested routes retain the immediate parent for retry and back.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/discovery/application/discovery_page_controller.dart';
import 'package:mg_read/features/discovery/application/discovery_page_state.dart';
import 'package:mg_read/features/discovery/application/discovery_source_selection_store.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/discovery/presentation/discovery_destination_page.dart';
import 'package:mg_read/features/discovery/presentation/runtime_discovery_page.dart';
import 'package:mg_read/features/discovery/presentation/source_preview_page.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_top_action.dart';

import 'fixtures/alice_book_house_detail_fixture.dart';

void main() {
  testWidgets('back from a failed third category retains the second category and restores each parent once', (tester) async {
    final gateway = _NestedGateway()..failNextLeaf = true;
    await _openSecondLevel(tester, gateway);
    await tester.tap(find.text('分类3'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('discovery-failure-detail')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('分类3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('runtime-discovery-back')));
    await tester.pumpAndSettle();
    expect(find.text('分类2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('分类1'), findsOneWidget);
    expect(gateway.targets, [null, '1', '2', '3']);
  });

  testWidgets('retry loads the failed child, then detail and category back each close just their own page', (tester) async {
    final gateway = _NestedGateway()..failNextLeaf = true;
    await _openSecondLevel(tester, gateway);
    await tester.tap(find.text('分类3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(gateway.targets, [null, '1', '2', '3', '3']);
    final entry = find.byKey(const Key('runtime-discovery-item-${AliceBookHouseDetailFixture.bookId}'));
    final page = tester.widget<RuntimeDiscoveryPage>(find.byType(RuntimeDiscoveryPage));
    await tester.tap(entry);
    page.onContentPressed(AliceBookHouseDetailFixture.detail.summary);
    await tester.pumpAndSettle();
    await _requestBackTwice(tester, 'source-detail-back');
    await tester.pumpAndSettle();
    expect(entry, findsOneWidget);
    await _requestBackTwice(tester, 'runtime-discovery-back');
    await tester.pumpAndSettle();
    expect(find.text('分类3'), findsOneWidget);
  });

  testWidgets('cancelling a back gesture keeps the child, committing restores the scrolled parent', (tester) async {
    final gateway = _NestedGateway()..longList = true;
    await _openSecondLevel(tester, gateway);
    final entry = find.text('分类3');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    final top = tester.getTopLeft(entry);
    expect(Scrollable.of(tester.element(entry)).position.pixels, greaterThan(0));
    await tester.tap(entry);
    await tester.pumpAndSettle();
    final back = find.byKey(const Key('runtime-discovery-back'));
    final route = ModalRoute.of(tester.element(back))!;
    expect(route.popGestureEnabled, isTrue);
    route.handleStartBackGesture();
    route.handleUpdateBackGestureProgress(progress: 0.4);
    await tester.pump();
    route.handleCancelBackGesture();
    await tester.pumpAndSettle();
    expect(route.isCurrent, isTrue);
    route.handleStartBackGesture();
    route.handleUpdateBackGestureProgress(progress: 0.8);
    await tester.pump();
    route.handleCommitBackGesture();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(entry), top);
    expect(gateway.targets, [null, '1', '2', '3']);
  });

  testWidgets('popping before the first child frame restores the controller for the next back', (tester) async {
    final gateway = _NestedGateway();
    await _openSecondLevel(tester, gateway);
    final page = tester.widget<RuntimeDiscoveryPage>(find.byType(RuntimeDiscoveryPage));
    await tester.tap(find.text('分类3'));
    page.onCategorySelected('3');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(gateway.targets, [null, '1', '2', '3']);
    expect(find.text('分类3'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('分类2'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('分类1'), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(DiscoveryDestinationPage)));
    expect(container.read(discoveryPageControllerProvider).navigationDepth, 0);
  });

  testWidgets('removing the only source dismisses its nested routes without leaving a blank screen', (tester) async {
    final gateway = _NestedGateway();
    await _openSecondLevel(tester, gateway);
    final container = ProviderScope.containerOf(tester.element(find.byType(RuntimeDiscoveryPage)));
    gateway.enabled = false;
    container.read(pluginRuntimeCatalogChangeProvider.notifier).publish(pluginIds: {AliceBookHouseDetailFixture.pluginId});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('discovery-no-sources')), findsOneWidget);
    expect(Navigator.of(tester.element(find.byType(DiscoveryDestinationPage))).canPop(), isFalse);
  });

  testWidgets('TV filters in a nested category leave its parent tab intact', (tester) async {
    final gateway = _NestedGateway()..showTabs = true;
    await _openSecondLevel(tester, gateway, tv: true);
    expect(find.byKey(const Key('runtime-discovery-back')), findsOneWidget);
    await tester.tap(find.text('最新'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('runtime-discovery-back')), findsOneWidget);
    expect(find.text('最新'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('分类2'), findsOneWidget);
    expect(find.byKey(const Key('runtime-discovery-back')), findsNothing);
  });

  testWidgets('shows a safe Runtime startup cause, next step, and stable code', (tester) async {
    _RuntimeStartupFailureDiscoveryPageController.retryCount = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [discoveryPageControllerProvider.overrideWith(_RuntimeStartupFailureDiscoveryPageController.new)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: DiscoveryDestinationPage(onDestinationRequested: (_) {}),
        ),
      ),
    );

    expect(find.textContaining('Runtime 启动参数无效或与当前应用版本不兼容。'), findsOneWidget);
    final message = tester.widget<Text>(find.textContaining('Runtime 启动参数无效或与当前应用版本不兼容。'));
    expect(find.byKey(const Key('discovery-failure')), findsOneWidget);
    expect(find.byKey(const Key('theme-mode-toggle')), findsNothing);
    expect(message.data, contains('稳定错误码：runtime_start_failed'));
    expect(find.textContaining('更新或重新安装应用后重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    expect(_RuntimeStartupFailureDiscoveryPageController.retryCount, 1);
  });

  testWidgets('explains a cancelled discovery request and gives a safe next step', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [discoveryPageControllerProvider.overrideWith(_CancelledDiscoveryPageController.new)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: DiscoveryDestinationPage(onDestinationRequested: (_) {}),
        ),
      ),
    );

    expect(find.text('已取消本次发现加载'), findsOneWidget);
    expect(find.textContaining('调用阶段：发现内容加载（source.discover.v1）'), findsOneWidget);
    expect(find.textContaining('请求在获得内容前被新的页面操作中止。'), findsOneWidget);
    expect(find.textContaining('停留在当前页后点“刷新”。'), findsOneWidget);
    expect(
      find.textContaining('诊断位置：pluginId=org.mgread.jinpai-video / capability=source.discover.v1 / runtime.invocation'),
      findsOneWidget,
    );
    expect(find.text('稳定错误码：cancelled'), findsOneWidget);
  });
}

Future<void> _requestBackTwice(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  final onPressed = tester.widget<DiscoveryTopAction>(finder).onPressed;
  await tester.tap(finder);
  // A second activation can be queued before the pop animation has finished.
  onPressed();
}

Future<void> _openSecondLevel(WidgetTester tester, _NestedGateway gateway, {bool tv = false}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sourceContentGatewayProvider.overrideWithValue(gateway),
        discoverySourceSelectionStoreProvider.overrideWithValue(PreviewSourceSelectionStore(AliceBookHouseDetailFixture.pluginId)),
      ],
      child: TvModeScope(
        enabled: tv,
        onChanged: (_) {},
        child: MaterialApp(
          theme: AppTheme.light(),
          home: DiscoveryDestinationPage(onDestinationRequested: (_) {}),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (tv) {
    final container = ProviderScope.containerOf(tester.element(find.byType(DiscoveryDestinationPage)));
    await container.read(discoveryPageControllerProvider.notifier).selectTvTab('1');
  } else {
    await tester.tap(find.text('分类1'));
  }
  await tester.pumpAndSettle();
  final category = find.text('分类2');
  await tester.tap(tv ? find.ancestor(of: category, matching: find.byType(TvFocusable)) : category);
  await tester.pumpAndSettle();
}

final class _NestedGateway implements SourceContentGateway {
  var enabled = true;
  var failNextLeaf = false;
  var longList = false;
  var showTabs = false;
  final targets = <String?>[];

  @override
  Future<List<PluginSourceDescriptor>> listSources() async => [
    if (enabled)
      PluginSourceDescriptor(id: AliceBookHouseDetailFixture.pluginId, displayName: '测试来源', contentKinds: const [PluginContentKind.novel]),
  ];

  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) async {
    targets.add(target);
    if (target == '3' && failNextLeaf) {
      failNextLeaf = false;
      throw StateError('加载失败');
    }
    final next = (int.parse(target ?? '0') + 1).toString();
    return PluginDiscoveryDocumentResult(
      pluginId: pluginId,
      sourceName: '测试来源',
      document: PluginDiscoveryDocument(
        components: [
          if (showTabs && target == '2')
            PluginDiscoveryTabsComponent(
              id: 'order',
              selectedTabId: 'default',
              tabs: const [
                PluginDiscoveryTab(id: 'default', label: '默认', target: '2'),
                PluginDiscoveryTab(id: 'latest', label: '最新', target: '3'),
              ],
            ),
          if (target != '3')
            PluginDiscoveryCategoryCollectionComponent(
              id: 'categories',
              layout: PluginDiscoveryCategoryLayout.list,
              categories: [
                if (longList && target == '2')
                  for (var index = 0; index < 24; index++)
                    PluginDiscoveryCategory(id: 'row-$index', title: '列表项$index', target: '3', count: null, url: null),
                PluginDiscoveryCategory(id: next, title: '分类$next', target: next, count: null, url: null),
              ],
            )
          else
            PluginDiscoveryContentCollectionComponent(
              id: 'books',
              layout: PluginDiscoveryContentLayout.list,
              items: [
                PluginDiscoveryContentItem(
                  content: AliceBookHouseDetailFixture.detail.summary,
                  rank: null,
                  metric: null,
                  recommendation: null,
                ),
              ],
              continuation: null,
            ),
        ],
      ),
    );
  }

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async => AliceBookHouseDetailFixture.detail;

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async =>
      AliceBookHouseDetailFixture.firstCatalogPage;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _CancelledDiscoveryPageController extends DiscoveryPageController {
  @override
  DiscoveryPageState build() => DiscoveryPageState.failure(
    sources: <PluginSourceDescriptor>[
      PluginSourceDescriptor(
        id: 'org.mgread.jinpai-video',
        displayName: '金牌影院',
        contentKinds: const <PluginContentKind>[PluginContentKind.video],
      ),
    ],
    selectedSourceId: 'org.mgread.jinpai-video',
    error: AppError.fromCode(
      AppErrorCode.cancelled,
      detail: 'The plugin request was cancelled.',
      location: 'pluginId=org.mgread.jinpai-video / capability=source.discover.v1 / runtime.invocation',
    ),
    canNavigateBack: false,
    navigationDepth: 0,
    target: null,
    previousResult: null,
  );
}

final class _RuntimeStartupFailureDiscoveryPageController extends DiscoveryPageController {
  static int retryCount = 0;

  @override
  Future<void> retry() async {
    retryCount += 1;
  }

  @override
  DiscoveryPageState build() => DiscoveryPageState.failure(
    sources: const <PluginSourceDescriptor>[],
    selectedSourceId: null,
    error: AppError.fromCode(
      AppErrorCode.runtimeStartFailed,
      detail: 'Runtime 启动参数无效或与当前应用版本不兼容。',
      location: 'capability=plugins.list.v1 / runtime.startup',
    ),
    canNavigateBack: false,
    navigationDepth: 0,
    target: null,
    previousResult: null,
  );
}
