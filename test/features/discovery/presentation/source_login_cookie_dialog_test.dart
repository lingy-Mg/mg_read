import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/discovery/presentation/runtime_discovery_page.dart';
import 'package:mg_read/features/discovery/presentation/widgets/source_login_cookie_dialog.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

void main() {
  testWidgets('session transfer stays reachable on a narrow signed-out home', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: RuntimeDiscoveryPage(
          sourceName: '无名小站',
          result: null,
          contentIsEmpty: true,
          siteSessionAction: TextButton.icon(
            onPressed: () => taps++,
            icon: const Icon(Icons.cookie_outlined),
            label: const Text('导入或导出登录 Cookie'),
          ),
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
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入或导出登录 Cookie'));
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });
  Future<void> open(WidgetTester tester, SourceLoginCookieDialog dialog, ValueChanged<bool?> result) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => result(await showDialog<bool>(context: context, builder: (_) => dialog, barrierDismissible: false)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('export requires explicit confirmation, switching tabs forgets pasted text', (tester) async {
    int copied = 0;
    bool? result;
    await open(
      tester,
      SourceLoginCookieDialog(
        onCopy: (_) async {
          copied++;
        },
        onImport: (_) async => fail('unexpected import'),
      ),
      (value) => result = value,
    );
    expect(tester.widget<TextField>(find.byType(TextField)).obscureText, isTrue);
    await tester.enterText(find.byType(TextField), 'fixture=value');
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    expect(copied, 0);
    expect(find.textContaining('剪贴板'), findsOneWidget);
    expect(find.textContaining('导入时才会联网验证'), findsOneWidget);
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认复制'));
    await tester.pumpAndSettle();
    expect(copied, 1);
    expect(result, isFalse);
  });
  testWidgets('verification cannot double-submit and failures do not reveal credentials', (tester) async {
    int calls = 0;
    bool? result;
    final running = Completer<void>();
    await open(
      tester,
      SourceLoginCookieDialog(
        onCopy: (_) async => fail('copy'),
        onImport: (text) async {
          calls++;
          if (calls == 1) await running.future;
          if (calls == 2) throw CookieTransferFailure.expired;
        },
      ),
      (value) => result = value,
    );
    Future<void> submit() async {
      await tester.enterText(find.byType(TextField), 'demo=sensitive');
      await tester.tap(find.text('导入并验证'));
      await tester.pump();
    }

    await submit();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    running.completeError(StateError('demo=sensitive'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sensitive'), findsNothing);
    expect(find.textContaining('导入失败'), findsOneWidget);
    await submit();
    await tester.pumpAndSettle();
    expect(find.textContaining('已恢复原 Cookie'), findsOneWidget);
    await submit();
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(calls, 3);
  });
}
