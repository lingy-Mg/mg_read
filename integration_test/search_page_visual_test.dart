import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/app/mg_read_app_test_support.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('search reference preview renders in light mode', (WidgetTester tester) async {
    final settings = await createTestAppSettings(themeMode: 'light');
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('app-nav-discover')));
    await tester.pumpAndSettle(const Duration(milliseconds: 150));
    await tester.tap(find.byKey(const Key('discovery-search-action')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('search-back')), findsOneWidget);
    expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);
    expect(find.text('历史'), findsOneWidget);
    expect(find.text('先添加一个数据源'), findsOneWidget);
    expect(find.text('全部数据源'), findsOneWidget);
    expect(find.byKey(const Key('search-page-scroll')), findsOneWidget);

    await binding.convertFlutterSurfaceToImage();
    await tester.pump();
    await binding.takeScreenshot('search_page_reference_light');
  });
}
