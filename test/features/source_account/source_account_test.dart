/// 通过应用真实路由验证激活范围、网页登录确认、栏目跳转与取消。
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/features/discovery/application/active_source.dart';
import 'package:mg_read/features/discovery/application/discovery_page_controller.dart';
import 'package:mg_read/features/discovery/application/discovery_page_state.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/source_account/application/source_account.dart';
import 'package:mg_read/features/source_account/presentation/account_header.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_form_dialog.dart';
import '../../app/mg_read_app_test_support.dart';

const _item = PluginAccountDestination(id: 'shelf', label: '番茄书架', icon: 'books', target: 'bookshelf');
final _fanqie = PluginSourceDescriptor(
  id: 'org.test.fanqie',
  displayName: '番茄小说',
  contentKinds: [PluginContentKind.novel],
  account: PluginWebsiteAccount(loginUrl: Uri.parse('https://fanqienovel.com/'), bottom: const [_item]),
);
final _guest = PluginSourceDescriptor(id: 'org.test.guest', displayName: '公开来源', contentKinds: [PluginContentKind.novel]);
final _webForm = PluginSourceDescriptor(
  id: 'org.test.shared',
  displayName: '影视站',
  contentKinds: [PluginContentKind.video],
  account: const PluginWebsiteAccount(loginUrl: null),
);

class _FormDiscovery extends DiscoveryPageController {
  int refreshes = 0;
  @override
  Future<void> reloadAfterAccountChange(String pluginId) async {
    expect(pluginId, _webForm.id);
    refreshes++;
  }

  @override
  DiscoveryPageState build() => DiscoveryPageState.loadingContent(
    sources: [_webForm],
    selectedSourceId: _webForm.id,
    canNavigateBack: false,
    navigationDepth: 0,
    target: null,
  );
}

PluginAccountResult _signedIn(String name) => PluginAccountResult(
  PluginAccountStatus.signedIn,
  PluginDiscoveryDocumentResult(
    pluginId: _fanqie.id,
    sourceName: _fanqie.displayName,
    document: PluginDiscoveryDocument(
      components: [
        PluginDiscoveryProfileCardComponent(
          id: 'user',
          name: name,
          subtitle: '读者',
          badge: '已登录',
          avatarUrl: null,
          details: const [PluginDiscoveryMetric(label: '用户 ID', value: '180212')],
        ),
        PluginDiscoveryCategoryCollectionComponent(
          id: 'actions',
          layout: PluginDiscoveryCategoryLayout.chips,
          categories: const [PluginDiscoveryCategory(id: 'personal-shelf', title: '番茄书架', target: 'bookshelf', count: null, url: null)],
        ),
      ],
    ),
  ),
);

void main() {
  testWidgets('站点网页在用户确认之前不刷新，返回后同步发现，验证失效时恢复表单', (tester) async {
    final discovery = _FormDiscovery();
    final actions = <PluginAccountAction>[];
    var status = PluginAccountStatus.signedOut;
    final container = ProviderContainer(
      overrides: [
        activeSourceProvider.overrideWithValue(_webForm),
        discoveryPageControllerProvider.overrideWith(() => discovery),
        accountInvokeProvider.overrideWithValue((request, _) async {
          actions.add(request.action);
          if (request.action == PluginAccountAction.page) {
            status = PluginAccountStatus.unknown;
            throw const PluginRuntimeException('interaction_required', '需验证');
          }
          return PluginAccountResult(
            status,
            PluginDiscoveryDocumentResult(
              pluginId: _webForm.id,
              sourceName: _webForm.displayName,
              document: PluginDiscoveryDocument(
                components: [
                  PluginDiscoveryFormDialogComponent(
                    id: 'web',
                    label: switch (status) {
                      PluginAccountStatus.signedOut => '网页登录',
                      PluginAccountStatus.signedIn => '退出登录',
                      PluginAccountStatus.unknown => '网页验证',
                    },
                    title: '登录影视站',
                    description: null,
                    fields: const [],
                    requestLabel: null,
                    submitLabel: '打开',
                    direct: true,
                  ),
                ],
              ),
            ),
          );
        }),
        sourceDialogInvokeProvider.overrideWithValue((_, _) async => const PluginDialogReply(PluginDialogState.stay, '关闭网页登录窗口后刷新', 0)),
      ],
    );
    addTearDown(container.dispose);
    container.read(discoveryPageControllerProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: SourceAccountHeader()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('网页登录'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('关闭网页登录窗口后刷新'), findsOneWidget);
    expect(actions, [PluginAccountAction.state]);
    expect(discovery.refreshes, 0);
    status = PluginAccountStatus.signedIn;
    await tester.tap(find.text('我已完成登录'));
    await tester.pumpAndSettle();
    expect(discovery.refreshes, 1);
    expect(find.text('已登录'), findsOneWidget);
    final page = accountPageProvider((_webForm.id, 'favorites'));
    container.read(page);
    await tester.pumpAndSettle();
    expect(container.read(page).document, isNull);
    expect(find.text('网页验证'), findsOneWidget);
    expect(find.textContaining('已过期'), findsNothing);
    expect(actions, [PluginAccountAction.state, PluginAccountAction.state, PluginAccountAction.page, PluginAccountAction.state]);
  });

  testWidgets('前台任务按账号声明的间隔执行，退到后台与销毁时取消', (tester) async {
    final tokens = <PluginInvocationCancellation>[];
    final pending = Completer<PluginAccountResult>();
    final form = PluginSourceDescriptor(
      id: 'org.test.perks',
      displayName: '听书',
      contentKinds: [PluginContentKind.audio],
      account: const PluginWebsiteAccount(loginUrl: null),
    );
    final container = ProviderContainer(
      overrides: [
        activeSourceProvider.overrideWithValue(form),
        accountInvokeProvider.overrideWithValue((request, cancel) async {
          if (request.action == PluginAccountAction.foreground) {
            tokens.add(cancel);
            return pending.future;
          }
          return const PluginAccountResult(PluginAccountStatus.signedIn, null, Duration(minutes: 5));
        }),
      ],
    );
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    container.read(sourceAccountProvider);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(tokens, hasLength(1));
    await tester.pump(const Duration(minutes: 5));
    expect(tokens, hasLength(1));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(tokens.single.isCancelled, isTrue);
    await tester.pump(const Duration(minutes: 10));
    expect(tokens, hasLength(1));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(minutes: 5));
    expect(tokens, hasLength(2));
    container.dispose();
    expect(tokens.last.isCancelled, isTrue);
    pending.complete(const PluginAccountResult(PluginAccountStatus.unknown));
    await tester.pump();
  });

  testWidgets('余额查询单击提交，开关等用户确认之后才提交', (tester) async {
    final sent = <String>[];
    DiscoveryFormDialog button(String id, bool direct) => DiscoveryFormDialog(
      pluginId: 'org.test.perks',
      onDone: () {},
      component: PluginDiscoveryFormDialogComponent(
        id: id,
        label: id,
        title: '确认开启',
        description: null,
        fields: const [],
        requestLabel: null,
        submitLabel: '开启',
        toggleValue: direct ? null : false,
        direct: direct,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceDialogInvokeProvider.overrideWithValue((request, _) async {
            if (request.action == PluginDialogAction.submit) sent.add(request.id);
            return const PluginDialogReply(PluginDialogState.done, '已处理', 0);
          }),
        ],
        child: MaterialApp(
          home: Scaffold(body: Column(children: [button('查询', true), button('自动领取听时', false)])),
        ),
      ),
    );
    await tester.tap(find.text('查询'));
    await tester.pumpAndSettle();
    expect(sent, ['查询']);
    await tester.tap(find.text('自动领取听时'));
    await tester.pumpAndSettle();
    expect(sent, ['查询']);
    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();
    expect(sent, ['查询', '自动领取听时']);
  });

  test('显式空栏目保留独立底栏，旧来源未声明时沿用原有入口', () {
    final legacy = SourceAccountState(_fanqie, status: PluginAccountStatus.signedIn);
    expect(legacy.shortcuts.single.label, '番茄书架');
    final empty = SourceAccountState(
      _fanqie,
      status: PluginAccountStatus.signedIn,
      document: PluginDiscoveryDocumentResult(
        pluginId: _fanqie.id,
        sourceName: _fanqie.displayName,
        document: PluginDiscoveryDocument(
          components: [
            PluginDiscoveryCategoryCollectionComponent(id: 'account-entries', layout: PluginDiscoveryCategoryLayout.chips, categories: []),
          ],
        ),
      ),
    );
    expect(empty.shortcuts, isEmpty);
    expect(empty.destinations.single, _item);
    expect(empty.resolve(_item.id)?.target, _item.target);
    expect(empty.resolve(AccountShortcut.childId('missing')), isNull);
  });

  testWidgets('会员中心查询只刷新当前页面，切换账号先撤下旧余额，退出后隐藏入口', (tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    final app = testMgReadApp(settings) as ProviderScope;
    final audio = PluginSourceDescriptor(
      id: 'org.test.audio',
      displayName: '声音',
      contentKinds: [PluginContentKind.audio],
      account: const PluginWebsiteAccount(
        loginUrl: null,
        bottom: [PluginAccountDestination(id: 'member', label: '会员中心', icon: 'star', target: 'member-center', requiresSignIn: true)],
      ),
    );
    var signedIn = false;
    final recheck = Completer<void>();
    var switching = false;
    final queryPage = Completer<void>();
    var queries = 0;
    final requests = <PluginAccountAction>[];

    List<PluginDiscoveryComponent> memberCenter() => [
      PluginDiscoveryProfileCardComponent(
        id: 'profile',
        name: switching ? '听海' : '山谷里的风',
        badge: null,
        avatarUrl: null,
        subtitle: null,
        details: [PluginDiscoveryMetric(label: '听时余额', value: switching ? '1 小时' : '${5 + queries} 分钟')],
      ),
      PluginDiscoveryFormDialogComponent(
        id: 'query',
        label: '查询余额',
        title: '查询余额',
        description: null,
        fields: const [],
        requestLabel: null,
        submitLabel: '查询',
        direct: true,
      ),
      PluginDiscoveryFormDialogComponent(
        id: 'switch',
        label: '切换账号',
        title: '切换到听海',
        description: null,
        fields: const [],
        requestLabel: null,
        submitLabel: '确认切换',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...app.overrides,
          availablePluginSourcesProvider.overrideWith((_) async => [audio]),
          restoredSourceIdProvider.overrideWith((_) async => audio.id),
          sourceDialogInvokeProvider.overrideWithValue((action, _) async {
            expect(action.pluginId, audio.id);
            expect(action.action, PluginDialogAction.submit);
            if (action.id == 'query') {
              queries++;
              return const PluginDialogReply(PluginDialogState.done, '查询完成', 0);
            }
            if (action.id == 'switch') {
              switching = true;
            } else {
              signedIn = action.id == 'login';
            }
            return const PluginDialogReply(PluginDialogState.done, '已完成', 0, accountChanged: true);
          }),
          accountInvokeProvider.overrideWithValue((request, _) async {
            expect(request.pluginId, audio.id);
            expect(request.action, anyOf(PluginAccountAction.state, PluginAccountAction.page));
            requests.add(request.action);
            if (request.action == PluginAccountAction.page) {
              expect(request.target, 'member-center');
              if (queries > 0) await queryPage.future;
            }
            if (switching && request.action == PluginAccountAction.state) await recheck.future;
            return PluginAccountResult(
              signedIn ? PluginAccountStatus.signedIn : PluginAccountStatus.signedOut,
              PluginDiscoveryDocumentResult(
                pluginId: audio.id,
                sourceName: audio.displayName,
                document: PluginDiscoveryDocument(
                  components: request.action == PluginAccountAction.page
                      ? memberCenter()
                      : [
                          if (signedIn)
                            PluginDiscoveryProfileCardComponent(
                              id: 'user',
                              name: switching ? '听海' : '山谷里的风',
                              badge: null,
                              avatarUrl: null,
                              subtitle: null,
                              details: [],
                            ),
                          PluginDiscoveryFormDialogComponent(
                            id: signedIn ? 'logout' : 'login',
                            label: signedIn ? '退出登录' : '会员登录',
                            title: '确认操作',
                            description: null,
                            fields: const [],
                            requestLabel: null,
                            submitLabel: '确定',
                          ),
                        ],
                ),
              ),
            );
          }),
        ],
        child: app.child,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('会员中心'), findsNothing);
    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('会员登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('山谷里的风'), findsOneWidget);
    expect(find.text('会员中心'), findsWidgets);
    await tester.tap(find.text('会员中心').last);
    await tester.pumpAndSettle();
    expect(find.text('5 分钟'), findsOneWidget);
    requests.clear();
    await tester.tap(find.text('查询余额'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('5 分钟'), findsOneWidget);
    expect(requests, [PluginAccountAction.page]);
    await tester.tap(find.text('查询余额'));
    expect(queries, 1);
    queryPage.complete();
    await tester.pumpAndSettle();
    expect(find.text('6 分钟'), findsOneWidget);
    expect(requests, [PluginAccountAction.page]);
    await tester.tap(find.text('切换账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认切换'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('6 分钟'), findsNothing);
    expect(find.text('1 小时'), findsNothing);
    recheck.complete();
    await tester.pumpAndSettle();
    expect(find.text('1 小时'), findsOneWidget);
    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    expect(find.text('听海'), findsOneWidget);
    expect(find.text('退出登录'), findsNothing);
    await tester.tap(find.byTooltip('账号操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('会员中心'), findsNothing);
    expect(find.text('会员登录'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('active source inserts a tab, verifies login and opens the same shelf from My', (tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    final app = testMgReadApp(settings) as ProviderScope;
    final requested = <SourceAccountInvocation>[];
    final calls = <PluginAccountAction>[];
    bool signedIn = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...app.overrides,
          availablePluginSourcesProvider.overrideWith((_) async => [_guest, _fanqie]),
          restoredSourceIdProvider.overrideWith((_) async => _fanqie.id),
          accountInvokeProvider.overrideWithValue((request, token) async {
            requested.add(request);
            calls.add(request.action);
            switch (request.action) {
              case PluginAccountAction.foreground:
                throw StateError('网页账号没有声明前台任务');
              case PluginAccountAction.state:
                return signedIn ? _signedIn('小禾') : const PluginAccountResult(PluginAccountStatus.signedOut);
              case PluginAccountAction.login:
              case PluginAccountAction.close:
                return const PluginAccountResult(PluginAccountStatus.unknown);
              case PluginAccountAction.logout:
                signedIn = false;
                return const PluginAccountResult(PluginAccountStatus.signedOut);
              case PluginAccountAction.page:
                if (!signedIn) throw StateError('未登录访问私有书架');
                return PluginAccountResult(
                  PluginAccountStatus.signedIn,
                  PluginDiscoveryDocumentResult(
                    pluginId: _fanqie.id,
                    sourceName: _fanqie.displayName,
                    document: PluginDiscoveryDocument(
                      components: const [PluginDiscoveryTextComponent(id: 'summary', text: '书架上的第一本书')],
                    ),
                  ),
                );
            }
          }),
        ],
        child: app.child,
      ),
    );
    await tester.pumpAndSettle();
    final scope = ProviderScope.containerOf(tester.element(find.byKey(const Key('app-nav-home'))), listen: false);
    expect(find.text('番茄书架'), findsOneWidget);
    await tester.tap(find.text('番茄书架'));
    await tester.pumpAndSettle();
    expect(calls, [PluginAccountAction.state]);
    expect(find.text('登录后查看「番茄书架」'), findsOneWidget);
    await tester.tap(find.text('登录番茄小说'));
    await tester.pumpAndSettle();
    expect(find.textContaining('fanqienovel.com'), findsOneWidget);
    await tester.tap(find.text('前往网站'));
    await tester.pumpAndSettle();
    expect(calls.last, PluginAccountAction.login);
    signedIn = true;
    await tester.tap(find.text('我已完成登录'));
    await tester.pumpAndSettle();
    expect(find.text('书架上的第一本书'), findsOneWidget);
    expect(calls, [
      PluginAccountAction.state,
      PluginAccountAction.login,
      PluginAccountAction.state,
      PluginAccountAction.close,
      PluginAccountAction.page,
    ]);
    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    expect(find.text('小禾'), findsOneWidget);
    expect(find.text('编辑资料'), findsNothing);
    expect(find.text('常用功能'), findsOneWidget);
    expect(find.text('数据源'), findsOneWidget);
    expect(find.text('局域网同步'), findsOneWidget);
    expect(find.text('TV 模式'), findsOneWidget);
    expect(find.text('本机阅读'), findsNothing);
    expect(find.text('阅读时长'), findsNothing);
    expect(find.text('阅读书籍'), findsNothing);
    expect(find.text('本地书架'), findsNothing);
    expect(find.text('书架收藏'), findsNothing);
    expect(find.text('用户 ID'), findsNothing);
    expect(find.text('退出登录'), findsNothing);
    await tester.tap(find.text('小禾'));
    await tester.pumpAndSettle();
    expect(find.text('180212'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-link-shelf')));
    await tester.pumpAndSettle();
    expect(find.text('书架上的第一本书'), findsOneWidget);
    expect(calls.where((a) => a == PluginAccountAction.page), hasLength(1));
    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('账号操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('账号详情'));
    await tester.pumpAndSettle();
    expect(find.text('180212'), findsOneWidget);
    scope.read(activeSourceChoiceProvider.notifier).select(_guest.id);
    await tester.pumpAndSettle();
    expect(find.text('180212'), findsNothing);
    expect(find.text('账号详情'), findsNothing);
    expect(find.text('小禾'), findsNothing);
    expect(find.text('番茄书架'), findsNothing);
    expect(find.text('常用功能'), findsNothing);
    expect(find.text('阅读时长'), findsOneWidget);
    expect(find.text('阅读书籍'), findsOneWidget);
    expect(find.text('书架收藏'), findsOneWidget);
    expect(find.byTooltip('编辑资料'), findsOneWidget);
    scope.read(activeSourceChoiceProvider.notifier).select(_fanqie.id);
    await tester.pumpAndSettle();
    expect(requested.map((r) => r.pluginId), everyElement(_fanqie.id));
    expect(requested.singleWhere((r) => r.action == PluginAccountAction.page).target, 'bookshelf');
    expect(find.text('小禾'), findsOneWidget);
    await tester.tap(find.byTooltip('账号操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('刷新账号'));
    await tester.pumpAndSettle();
    expect(calls.last, PluginAccountAction.state);
    await tester.tap(find.byTooltip('账号操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出登录').last);
    await tester.pumpAndSettle();
    expect(find.text('小禾'), findsNothing);
    expect(find.text('登录番茄小说'), findsOneWidget);
    expect(find.text('番茄书架'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('切换来源会撤下尚未确认的网页登录，不会向旧站发起登录', (tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    final app = testMgReadApp(settings) as ProviderScope;
    final actions = <PluginAccountAction>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...app.overrides,
          availablePluginSourcesProvider.overrideWith((_) async => [_fanqie, _guest]),
          restoredSourceIdProvider.overrideWith((_) async => _fanqie.id),
          accountInvokeProvider.overrideWithValue((request, _) async {
            actions.add(request.action);
            return const PluginAccountResult(PluginAccountStatus.signedOut);
          }),
        ],
        child: app.child,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    final scope = ProviderScope.containerOf(tester.element(find.text('登录番茄小说')), listen: false);
    await tester.tap(find.text('登录番茄小说'));
    await tester.pumpAndSettle();
    expect(find.text('前往网站'), findsOneWidget);
    scope.read(activeSourceChoiceProvider.notifier).select(_guest.id);
    await tester.pumpAndSettle();
    expect(find.text('前往网站'), findsNothing);
    expect(find.textContaining('fanqienovel.com'), findsNothing);
    expect(find.byTooltip('编辑资料'), findsOneWidget);
    expect(actions, [PluginAccountAction.state]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('个人栏目独立于底栏，窄屏大字号可进入独立页面并返回我的', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    tester.platformDispatcher.textScaleFactorTestValue = 1.45;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final settings = await createTestAppSettings(themeMode: 'dark');
    addTearDown(settings.close);
    final app = testMgReadApp(settings) as ProviderScope;
    final targets = <String?>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...app.overrides,
          availablePluginSourcesProvider.overrideWith((_) async => [_fanqie]),
          restoredSourceIdProvider.overrideWith((_) async => _fanqie.id),
          accountInvokeProvider.overrideWithValue((request, _) async {
            final page = request.action == PluginAccountAction.page;
            if (page) targets.add(request.target);
            return PluginAccountResult(
              PluginAccountStatus.signedIn,
              PluginDiscoveryDocumentResult(
                pluginId: _fanqie.id,
                sourceName: _fanqie.displayName,
                document: PluginDiscoveryDocument(
                  components: page
                      ? const [PluginDiscoveryTextComponent(id: 'private', text: '当前来源的收藏内容')]
                      : [
                          PluginDiscoveryProfileCardComponent(
                            id: 'reader',
                            name: '一位有很长很长昵称的读者',
                            subtitle: '读很多书，听很多故事。',
                            badge: '已登录',
                            avatarUrl: null,
                            details: [],
                          ),
                          PluginDiscoveryCategoryCollectionComponent(
                            id: 'account-entries',
                            layout: PluginDiscoveryCategoryLayout.chips,
                            categories: const [
                              PluginDiscoveryCategory(
                                id: 'shelf',
                                title: '我的收藏',
                                target: 'favorites',
                                count: 0,
                                url: null,
                                icon: PluginDiscoveryIcon.star,
                              ),
                            ],
                          ),
                        ],
                ),
              ),
            );
          }),
        ],
        child: app.child,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('我的收藏'), findsNothing);
    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    expect(find.text('番茄书架'), findsOneWidget);
    expect(find.text('我的收藏'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    await tester.tap(find.text('我的收藏'));
    await tester.pumpAndSettle();
    expect(find.text('当前来源的收藏内容'), findsOneWidget);
    expect(targets, ['favorites']);
    await tester.tap(find.byKey(const Key('runtime-discovery-back')));
    await tester.pumpAndSettle();
    expect(find.text('常用功能'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('A → guest → A cancels the original request and ignores its late response', () async {
    final older = Completer<PluginAccountResult>();
    final tokens = <PluginInvocationCancellation>[];
    final container = ProviderContainer(
      overrides: [
        availablePluginSourcesProvider.overrideWith((_) async => [_fanqie, _guest]),
        restoredSourceIdProvider.overrideWith((_) async => _fanqie.id),
        accountInvokeProvider.overrideWithValue((request, token) async {
          tokens.add(token);
          return tokens.length == 1 ? older.future : _signedIn('当前读者');
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(availablePluginSourcesProvider.future);
    await container.read(restoredSourceIdProvider.future);
    container.listen(sourceAccountProvider, (_, _) {}, fireImmediately: true);
    await container.pump();
    container.read(activeSourceChoiceProvider.notifier).select(_guest.id);
    await container.pump();
    expect(tokens.single.isCancelled, isTrue);
    expect(container.read(sourceAccountProvider), isNull);
    container.read(activeSourceChoiceProvider.notifier).select(_fanqie.id);
    await container.pump();
    await Future<void>.delayed(Duration.zero);
    older.complete(_signedIn('旧读者'));
    await container.pump();
    expect(tokens, hasLength(2));
    expect(container.read(sourceAccountProvider)?.profile?.name, '当前读者');
  });
}
