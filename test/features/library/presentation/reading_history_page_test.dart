import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/library/application/library_overview_loader.dart';
import 'package:mg_read/features/library/application/library_page_controller.dart';
import 'package:mg_read/features/library/domain/library_overview.dart';
import 'package:mg_read/features/library/domain/library_item_summary.dart';

import '../../../core/settings/settings_testkit.dart';

import 'package:mg_read/features/library/presentation/reading_history_page.dart';
import 'package:mg_read/features/library/presentation/widgets/library_book_cover.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';

AppSettingsManager _settings() {
  final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
  addTearDown(settings.close);
  return settings;
}

void main() {
  testWidgets('long history loads visible entries, keeps them on refresh failure and retries in place', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final loader = _RecentLoader();
    String? opened;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(_settings()), libraryOverviewLoaderProvider.overrideWithValue(loader)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: ReadingHistoryPage(onBackRequested: () {}, onReaderRequested: (id) => opened = id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LibraryBookCover).evaluate().length, lessThan(30));
    final content = find.byKey(const Key('reading-history-content'));
    loader.fail = true;
    await tester.drag(content, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.textContaining('刷新失败'), findsOneWidget);
    await tester.tap(find.text('行旅日记 0'));
    expect(opened, 'book-0');
    loader.fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('刷新失败'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('行旅日记 30'),
      500,
      scrollable: find.descendant(of: content, matching: find.byType(Scrollable)).first,
    );
    await tester.tap(find.text('行旅日记 30'));
    expect(opened, 'book-30');
  });

  testWidgets('a pending media launch marks just the tapped history item and ignores repeated taps', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final pending = Completer<void>();
    var launches = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(_settings()), libraryOverviewLoaderProvider.overrideWithValue(_HistoryLoader())],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: ReadingHistoryPage(
            onBackRequested: () {},
            onReaderRequested: (_) {},
            onVideoEpisodeRequested: ({required detail, required firstCatalogPage, required chapter, libraryItemId}) async {
              launches++;
              await pending.future;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史video'));
    await tester.pump();
    await tester.tap(find.text('历史video'));
    expect(launches, 1);
    expect(find.bySemanticsLabel(RegExp('正在准备播放')), findsOneWidget);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('正在准备播放')), findsNothing);
  });

  testWidgets('history opens video and audio through their hosts and text through the reader', (tester) async {
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    await settings.set(AppSettingKeys.blurredCoverBookIds, ['manga']);
    final opened = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(settings), libraryOverviewLoaderProvider.overrideWithValue(_HistoryLoader())],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: ReadingHistoryPage(
            onBackRequested: () {},
            onReaderRequested: (id) => opened.add('reader:$id'),
            onVideoEpisodeRequested: ({required detail, required firstCatalogPage, required chapter, libraryItemId}) async {
              opened.add('video:$libraryItemId');
            },
            onAudioChapterRequested:
                ({required detail, required firstCatalogPage, required chapter, required pluginVersion, libraryItemId}) async {
                  opened.add('audio:$libraryItemId');
                },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('collection-manga')));
    await tester.pumpAndSettle();
    expect(find.text('历史novel'), findsNothing);
    expect(tester.widget<LibraryBookCover>(find.byType(LibraryBookCover)).isBlurred, isTrue);
    expect(find.text('已读 50%'), findsOneWidget);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    for (final kind in ['video', 'audio', 'novel', 'manga']) {
      final row = find.text('历史$kind');
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
    }
    expect(opened, ['video:video', 'audio:audio', 'reader:novel', 'reader:manga']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('uses the settings secondary-page chrome without bottom navigation', (WidgetTester tester) async {
    var backCount = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(_settings())],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: ReadingHistoryPage(onBackRequested: () => backCount += 1, onReaderRequested: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('观看与阅读记录'), findsOneWidget);
    expect(find.text('暂无观看与阅读记录'), findsOneWidget);
    expect(find.byType(AppBottomNavigation), findsNothing);

    await tester.tap(find.byKey(const Key('reading-history-back')));
    expect(backCount, 1);
  });
}

final class _RecentLoader implements LibraryOverviewLoader {
  bool fail = false;
  @override
  Future<LibraryOverview> load({LibraryVisibility visibility = LibraryVisibility.normal}) async {
    if (fail) throw StateError('load failed');
    return LibraryOverview(
      items: [
        for (var i = 0; i < 200; i++)
          LibraryItemSummary(
            id: 'book-$i',
            title: '行旅日记 $i',
            readingProgress: .5,
            lastReadAtUtc: DateTime.utc(2026, 11, 4).subtract(Duration(hours: i)),
          ),
      ],
    );
  }
}

final class _HistoryLoader implements LibraryOverviewLoader {
  @override
  Future<LibraryOverview> load({LibraryVisibility visibility = LibraryVisibility.normal}) async => LibraryOverview(
    items: [
      for (final kind in ContentKind.values)
        LibraryItemSummary(
          id: kind.name,
          title: '历史${kind.name}',
          contentKind: kind,
          readingProgress: kind == ContentKind.novel || kind == ContentKind.manga ? .5 : null,
          lastReadAtUtc: DateTime.utc(2026, 11, 4),
          coverPluginId: 'test',
          coverPluginVersion: '1',
          coverRemoteContentId: kind.name,
        ),
    ],
  );
}
