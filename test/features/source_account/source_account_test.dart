/// 通过应用真实路由验证激活范围、网页登录确认、栏目跳转与取消。
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/features/discovery/application/active_source.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/features/source_account/application/source_account.dart';
import '../../app/mg_read_app_test_support.dart';

const _item = PluginAccountDestination(id: 'shelf', label: '番茄书架', icon: 'books', target: 'bookshelf');
final _fanqie = PluginSourceDescriptor(
  id: 'org.test.fanqie',
  displayName: '番茄小说',
  contentKinds: [PluginContentKind.novel],
  account: PluginWebsiteAccount(loginUrl: Uri.parse('https://fanqienovel.com/'), bottom: const [_item]),
);
final _guest = PluginSourceDescriptor(id: 'org.test.guest', displayName: '公开来源', contentKinds: [PluginContentKind.novel]);

PluginAccountResult _signedIn(String name) => PluginAccountResult(
  PluginAccountStatus.signedIn,
  PluginDiscoveryDocumentResult(
    pluginId: _fanqie.id,
    sourceName: _fanqie.displayName,
    document: PluginDiscoveryDocument(
      components: [
        PluginDiscoveryProfileCardComponent(id: 'user', name: name, subtitle: '读者', badge: '已登录', avatarUrl: null, details: []),
        PluginDiscoveryCategoryCollectionComponent(
          id: 'actions',
          layout: PluginDiscoveryCategoryLayout.chips,
          categories: const [PluginDiscoveryCategory(id: 'shelf', title: '查看番茄书架', target: 'bookshelf', count: null, url: null)],
        ),
      ],
    ),
  ),
);

void main() {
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
    await tester.tap(find.text('查看番茄书架'));
    await tester.pumpAndSettle();
    expect(find.text('书架上的第一本书'), findsOneWidget);
    expect(calls.where((a) => a == PluginAccountAction.page), hasLength(1));
    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    scope.read(activeSourceChoiceProvider.notifier).select(_guest.id);
    await tester.pumpAndSettle();
    expect(find.text('小禾'), findsNothing);
    expect(find.text('番茄书架'), findsNothing);
    expect(find.byTooltip('编辑资料'), findsOneWidget);
    scope.read(activeSourceChoiceProvider.notifier).select(_fanqie.id);
    await tester.pumpAndSettle();
    expect(requested.map((r) => r.pluginId), everyElement(_fanqie.id));
    expect(requested.singleWhere((r) => r.action == PluginAccountAction.page).target, 'bookshelf');
    expect(find.text('小禾'), findsOneWidget);
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出登录').last);
    await tester.pumpAndSettle();
    expect(find.text('小禾'), findsNothing);
    expect(find.text('登录番茄小说'), findsOneWidget);
    expect(find.text('番茄书架'), findsOneWidget);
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
