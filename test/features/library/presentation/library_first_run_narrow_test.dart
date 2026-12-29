/// Empty shelf layout and first-run actions at phone widths.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/library/presentation/library_home_view_data.dart';
import 'package:mg_read/features/library/presentation/widgets/library_home_shell.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';

void main() {
  for (final (size, theme) in [
    (const Size(320, 568), ThemeMode.light),
    (const Size(320, 568), ThemeMode.dark),
    (const Size(390, 844), ThemeMode.light),
    (const Size(390, 844), ThemeMode.dark),
  ]) {
    testWidgets('shows all first-run actions above navigation at $size in ${theme.name}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 20);
      addTearDown(tester.view.reset);
      final actions = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          themeMode: theme,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          home: LibraryHomeShell(
            data: LibraryHomeViewData.empty(),
            isRefreshing: false,
            onRefresh: () async {},
            callbacks: LibraryHomeCallbacks(
              onDiscover: () => actions.add('discover'),
              onImportLocal: () => actions.add('import'),
              onManageSources: () => actions.add('sources'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final double navigationTop = tester.getTopLeft(find.byType(AppBottomNavigation)).dy;
      for (final key in ['first-run-discover-cta', 'first-run-import-cta', 'first-run-manage-sources']) {
        final action = find.byKey(Key(key));
        expect(tester.getBottomLeft(action).dy, lessThan(navigationTop), reason: key);
        expect(action.hitTestable(), findsOneWidget);
        await tester.tap(action);
      }
      expect(actions, ['discover', 'import', 'sources']);
      expect(tester.takeException(), isNull);
    });
  }
}
