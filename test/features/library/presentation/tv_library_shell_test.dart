import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/library/domain/library_item_summary.dart';
import 'package:mg_read/features/library/presentation/library_book_list_view_data.dart';
import 'package:mg_read/features/library/presentation/library_home_view_data.dart';
import 'package:mg_read/features/library/presentation/tv_library_data.dart';
import 'package:mg_read/features/library/presentation/widgets/tv_library_cards.dart';
import 'package:mg_read/features/library/presentation/widgets/tv_library_shell.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

void main() {
  testWidgets('shelf hints follow local input without moving focus or consuming remote actions', (tester) async {
    final played = <String>[];
    await _mount(tester, onPlay: (book) async => played.add(book.id));
    final focus = FocusManager.instance.primaryFocus;
    const corner = Offset(6, 6);
    await tester.tapAt(corner);
    await tester.pumpAndSettle();
    expect(find.textContaining('轻触打开'), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: corner);
    await mouse.moveTo(const Offset(12, 6));
    await tester.pumpAndSettle();
    expect(find.textContaining('右键更多'), findsOneWidget);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(corner);
    await pad.up();
    await tester.pumpAndSettle();
    expect(find.textContaining('双指横滑'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, focus);
    expect(played, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.textContaining('长按 OK'), findsOneWidget);
    expect(played, ['series']);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(find.textContaining('Esc 返回'), findsOneWidget);
    await mouse.removePointer();
  });

  testWidgets('TV shelf accepts search and refresh keys without repeating or bypassing the menu', (tester) async {
    var searches = 0;
    var refreshes = 0;
    await _mount(
      tester,
      callbacks: LibraryHomeCallbacks(onSearch: () => searches++),
      onRefresh: () async => refreshes++,
    );
    for (final modifier in [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.metaLeft]) {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(modifier);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(searches, 2);
    expect(refreshes, 1);

    final card = find.byKey(const Key('tv-card-movie'));
    await tester.ensureVisible(card);
    tester.widget<Focus>(find.descendant(of: card, matching: find.byType(Focus)).first).focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('取消'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.browserSearch);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(searches, 2);
    expect(refreshes, 1);
  });

  testWidgets('holding OK opens the card menu and releasing keeps its default action unselected', (tester) async {
    final played = <String>[];
    await _mount(tester, onPlay: (book) async => played.add(book.id));
    await tester.scrollUntilVisible(
      find.byKey(const Key('tv-card-movie')),
      180,
      scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
    );
    final card = find.byKey(const Key('tv-card-movie'));
    final focus = tester.widget<Focus>(find.descendant(of: card, matching: find.byType(Focus)).first).focusNode!;
    focus.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    expect(played, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home removes fixed movie and series tabs and retains the complete video shelf', (tester) async {
    await _mount(tester);
    expect(find.byKey(const Key('tv-nav-movies')), findsNothing);
    expect(find.byKey(const Key('tv-nav-series')), findsNothing);
    expect(find.byKey(const Key('app-nav-home')), findsOneWidget);
    expect(find.byKey(const Key('tv-card-movie')), findsOneWidget);
    expect(find.byKey(const Key('tv-card-series')), findsOneWidget);
    expect(find.text('电影收藏'), findsNothing);
    expect(find.text('剧集收藏'), findsNothing);
  });

  testWidgets('holding Left on Home keeps focus in the tab strip until Down enters the shelf', (tester) async {
    await _mount(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    final home = _navFocus(tester, 'home');
    expect(home.hasPrimaryFocus, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(home.hasPrimaryFocus, isTrue);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(home.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvLibraryHero>(), isNotNull);
  });

  testWidgets('TV destination tabs stop at settings and activate on focus', (tester) async {
    final requested = <AppNavigationDestination>[];
    await _mount(tester, callbacks: LibraryHomeCallbacks(onNavigationSelected: requested.add));
    _navFocus(tester, 'home').requestFocus();
    await tester.pumpAndSettle();
    for (final id in ['discover', 'settings', 'settings']) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, _navFocus(tester, id));
    }
    expect(requested, [AppNavigationDestination.discover, AppNavigationDestination.profile]);
    expect(find.byKey(const Key('app-nav-search')), findsNothing);
  });

  testWidgets('focusing refresh still requires remote confirmation', (tester) async {
    var refreshed = 0;
    await _mount(tester, onRefresh: () async => refreshed++);
    _navFocus(tester, 'refresh').requestFocus();
    await tester.pumpAndSettle();
    expect(refreshed, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(refreshed, 1);
  });

  test('secondary media uses reading and listening labels', () {
    for (final kind in [ContentKind.novel, ContentKind.manga, ContentKind.audio]) {
      final book = LibraryBookListItemViewData(
        id: 'item',
        title: '内容',
        contentKind: kind,
        coverVariant: LibraryCoverVariant.ocean,
        status: LibraryBookStatus.local,
      );
      final verb = kind == ContentKind.audio ? '收听' : '阅读';
      expect(TvLibraryEntry(book, null).actionLabel, verb);
      expect(TvLibraryEntry(book, null).progressLabel, '尚未$verb');
      expect(TvLibraryEntry(book, LibraryItemSummary(id: 'item', title: '内容', lastReadAtUtc: DateTime.utc(2026))).progressLabel, '上次$verb');
    }
  });

  testWidgets('Left and Right stay on the current row of cards or More buttons, including the short last row', (tester) async {
    await _mount(tester, data: _videoShelf(count: 6));
    Finder item(String action, int index) => find.byKey(Key('tv-$action-video-$index'));
    FocusNode focus(String action, int index) =>
        tester.widget<Focus>(find.descendant(of: item(action, index), matching: find.byType(Focus)).first).focusNode!;
    Future<void> move(LogicalKeyboardKey key, String action, int index) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, focus(action, index), reason: '$key should land on $action $index');
    }

    await tester.ensureVisible(item('card', 0));
    focus('card', 0).requestFocus();
    await tester.pumpAndSettle();
    // At 1280×720 there are four columns, then only two in the last row.
    for (final (first, last) in [(0, 3), (4, 5)]) {
      if (first != 0) await move(LogicalKeyboardKey.arrowDown, 'card', first);
      await move(LogicalKeyboardKey.arrowLeft, 'card', first);
      for (var i = first + 1; i <= last; i++) {
        await move(LogicalKeyboardKey.arrowRight, 'card', i);
      }
      await move(LogicalKeyboardKey.arrowRight, 'card', last);
      await move(LogicalKeyboardKey.arrowDown, 'more', last);
      await move(LogicalKeyboardKey.arrowRight, 'more', last);
      for (var i = last - 1; i >= first; i--) {
        await move(LogicalKeyboardKey.arrowLeft, 'more', i);
      }
      await move(LogicalKeyboardKey.arrowLeft, 'more', first);
    }
  });

  testWidgets('Up and Down keep the same shelf column through More and stop above a missing card', (tester) async {
    await _mount(tester, data: _videoShelf(count: 6));
    Future<void> move(LogicalKeyboardKey key, String target) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvFocusable>()?.key, Key('tv-$target'));
    }

    final card = find.byKey(const Key('tv-card-video-3'));
    await tester.ensureVisible(card);
    tester.widget<Focus>(find.descendant(of: card, matching: find.byType(Focus)).first).focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await move(LogicalKeyboardKey.arrowDown, 'more-video-3');
    await move(LogicalKeyboardKey.arrowDown, 'more-video-3');
    await move(LogicalKeyboardKey.arrowUp, 'card-video-3');
    await move(LogicalKeyboardKey.arrowLeft, 'card-video-2');
    await move(LogicalKeyboardKey.arrowLeft, 'card-video-1');
    await move(LogicalKeyboardKey.arrowDown, 'more-video-1');
    await move(LogicalKeyboardKey.arrowDown, 'card-video-5');
    await move(LogicalKeyboardKey.arrowUp, 'more-video-1');
    await move(LogicalKeyboardKey.arrowUp, 'card-video-1');
  });

  testWidgets('remote directions traverse a long TV shelf without jumping back to the hero', (tester) async {
    final books = List.generate(
      100,
      (i) => LibraryBookListItemViewData(
        id: 'remote-$i',
        title: '影片 $i',
        contentKind: ContentKind.video,
        coverVariant: LibraryCoverVariant.ocean,
        status: LibraryBookStatus.local,
      ),
    );
    await _mount(
      tester,
      data: TvLibraryData(LibraryHomeViewData(isPresentationFixture: true, continueReading: null, books: books), const []),
    );
    final focus = tester.widget<Focus>(find.descendant(of: find.byKey(const Key('tv-card-remote-0')), matching: find.byType(Focus)).first);
    focus.focusNode!.requestFocus();
    await tester.pumpAndSettle();
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    final key = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvFocusable>()?.key;
    expect(key, isA<ValueKey<String>>());
    expect(int.tryParse((key! as ValueKey<String>).value.split('-').last) ?? -1, greaterThanOrEqualTo(30));
  });

  testWidgets('TV more menu fits a short display with large text', (tester) async {
    await _mount(
      tester,
      size: const Size(640, 360),
      textScale: 1.6,
      callbacks: LibraryHomeCallbacks(onRefreshBook: (_) async {}, onDeleteBook: (_) async {}),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('tv-card-movie')),
      180,
      scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('tv-card-movie')),
      180,
      scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
    );
    final focus = tester.widget<Focus>(find.descendant(of: find.byKey(const Key('tv-card-movie')), matching: find.byType(Focus)).first);
    focus.focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
    final cancel = find.ancestor(of: find.text('取消'), matching: find.byType(TvFocusable));
    expect(cancel.hitTestable(), findsOneWidget);
    final visible = tester.getRect(find.ancestor(of: cancel, matching: find.byType(Scrollable)).first);
    expect(tester.getRect(cancel).bottom, lessThanOrEqualTo(visible.bottom));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/tv_library_menu_large_text.png'));
    // The remote can still move through all five actions to Cancel.
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsNothing);
    expect(focus.focusNode!.hasFocus, isTrue);
  });

  setUpAll(() async {
    final font = FontLoader('packages/novel_reader_ui/MiSans')
      ..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'));
    final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait([font.load(), icons.load()]);
  });

  testWidgets('TV home visual reference', (tester) async {
    await _mount(tester, size: const Size(1920, 1080));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/tv_library_home_dark.png'));
  });
  test('resume ignores newer novels, filters use only explicit video classification', () {
    final data = _data();
    expect(data.resume?.book.id, 'series');
    expect(data.filtered(TvLibraryFilter.all).map((e) => e.book.id), ['movie', 'series', 'unknown']);
    expect(data.filtered(TvLibraryFilter.movies).map((e) => e.book.id), ['movie']);
    expect(data.filtered(TvLibraryFilter.series).map((e) => e.book.id), ['series']);
    expect(data.filtered(TvLibraryFilter.reading).map((e) => e.book.id), ['novel']);
  });

  testWidgets('remote centre resumes video and repeated activation is serialized', (tester) async {
    final pending = Completer<void>();
    final played = <String>[];
    await _mount(
      tester,
      onPlay: (book) {
        played.add(book.id);
        return pending.future;
      },
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(played, ['series']);
    pending.complete();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvLibraryShell>(), isNotNull);
  });

  testWidgets('remote menu, cancel and focus restoration keep the complete shelf reachable', (tester) async {
    final removed = <String>[];
    await _mount(
      tester,
      callbacks: LibraryHomeCallbacks(
        onDeleteBook: (book) async {
          removed.add(book.id);
        },
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('tv-card-movie')),
      180,
      scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
    );
    expect(find.byKey(const Key('tv-card-series')), findsOneWidget);
    expect(find.byKey(const Key('tv-card-movie')), findsOneWidget);
    final cardFocus = tester.widget<Focus>(find.descendant(of: find.byKey(const Key('tv-card-movie')), matching: find.byType(Focus)).first);
    cardFocus.focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    await tester.tap(find.text('移除收藏'));
    await tester.pumpAndSettle();
    expect(find.text('移除收藏？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
    expect(cardFocus.focusNode!.hasFocus, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv-card-series')), findsOneWidget);
  });

  testWidgets('empty television library does not promote books as video', (tester) async {
    await _mount(tester, data: TvLibraryData(LibraryHomeViewData.empty(), const []));
    expect(find.text('暂无对应的影视收藏'), findsOneWidget);
    expect(find.byKey(const Key('tv-continue')), findsNothing);
    expect(find.byKey(const Key('tv-nav-mode')), findsNothing);
  });

  testWidgets('mouse can play the banner and switch shelves without scrolling past the collection', (tester) async {
    final played = <String>[];
    await _mount(tester, size: const Size(1920, 1080), data: _videoShelf(), onPlay: (book) async => played.add(book.id));
    final cover = find.descendant(of: find.byType(TvLibraryHero), matching: find.byType(TvLibraryCover));
    await tester.tapAt(tester.getCenter(cover), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(played, ['video-0']);
    await tester.tap(find.byKey(const Key('tv-nav-reading')), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('暂无阅读内容'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tv-nav-all')), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv-card-video-0')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale, columns) in [
    (const Size(640, 360), 1.0, 3),
    (const Size(640, 360), 1.6, 3),
    (const Size(840, 390), 1.0, 4),
    (const Size(840, 390), 1.6, 4),
    (const Size(1024, 768), 1.0, 4),
    (const Size(1280, 720), 1.0, 4),
  ]) {
    testWidgets('populated TV shelf fits a complete row and its actions at $size × $scale', (tester) async {
      await _mount(tester, size: size, textScale: scale, data: _videoShelf());
      final shelf = find.byType(CustomScrollView);
      final first = find.byKey(const ValueKey('video-0'));
      await tester.scrollUntilVisible(
        first,
        120,
        scrollable: find.descendant(of: shelf, matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      final viewport = tester.getRect(shelf);
      final row = tester.getRect(first);
      expect(row.top, greaterThanOrEqualTo(viewport.top - 1));
      expect(row.bottom, lessThanOrEqualTo(viewport.bottom + 1));
      expect(tester.getTopLeft(find.byKey(ValueKey('video-${columns - 1}'))).dy, closeTo(row.top, 1));
      expect(tester.getTopLeft(find.byKey(ValueKey('video-$columns'))).dy, greaterThan(row.bottom));
      final image = tester.getSize(find.descendant(of: first, matching: find.byType(TvLibraryCover)));
      expect(image.aspectRatio, closeTo(16 / 9, .01));
      final card = find.byKey(const Key('tv-card-video-0'));
      final more = find.byKey(const Key('tv-more-video-0'));
      expect(card.hitTestable(), findsOneWidget);
      expect(more.hitTestable(), findsOneWidget);
      expect(tester.getSize(more).height, greaterThanOrEqualTo(44));
      FocusNode focus(Finder item) => tester.widget<Focus>(find.descendant(of: item, matching: find.byType(Focus)).first).focusNode!;
      focus(card).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focus(more).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final next = find.byKey(Key('tv-card-video-$columns'));
      expect(focus(next).hasPrimaryFocus, isTrue);
      expect(next.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('resizing a focused TV shelf to a short phone respects the cutout and gesture inset', (tester) async {
    final data = _videoShelf();
    await _mount(tester, size: const Size(1024, 768), data: data);
    final item = find.byKey(const ValueKey('video-0'));
    final card = find.byKey(const Key('tv-card-video-0'));
    await tester.ensureVisible(item);
    final focus = tester.widget<Focus>(find.descendant(of: card, matching: find.byType(Focus)).first).focusNode!;
    focus.requestFocus();
    await tester.pumpAndSettle();
    const insets = FakeViewPadding(left: 28, bottom: 20);
    tester.view.viewPadding = insets;
    tester.view.padding = insets;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await _mount(tester, size: const Size(686, 309), data: data);
    expect(focus.hasPrimaryFocus, isTrue);
    expect(card.hitTestable(), findsOneWidget);
    final viewport = tester.getRect(find.byType(CustomScrollView));
    expect(viewport.bottom, lessThanOrEqualTo(309 - insets.bottom));
    expect(tester.getRect(item).left, greaterThanOrEqualTo(insets.left));
    expect(tester.getSize(item).height, lessThanOrEqualTo(viewport.height));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv-more-video-0')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide shelves use extra columns and keep titles readable with larger text', (tester) async {
    final data = _videoShelf();
    Future<int> firstRow(double width, {double scale = 1}) async {
      await _mount(tester, size: Size(width, 1080), textScale: scale, data: data);
      final cards = find.byType(TvLibraryCard);
      final top = tester.getTopLeft(cards.first).dy;
      final cardWidth = tester.getSize(cards.first).width;
      expect(cardWidth, inInclusiveRange(240 * scale, 340 * scale));
      expect(tester.takeException(), isNull);
      return cards.evaluate().where((element) => (element.renderObject! as RenderBox).localToGlobal(Offset.zero).dy == top).length;
    }

    final laptop = await firstRow(1600);
    final desktop = await firstRow(1920);
    expect(desktop, greaterThan(laptop));
    expect(await firstRow(2560), greaterThan(desktop));
    expect(await firstRow(1920, scale: 1.5), lessThan(desktop));
  });

  testWidgets('large TV shelves build visible cards lazily and reach later videos', (tester) async {
    await _mount(tester, data: _videoShelf());
    expect(find.byKey(const Key('tv-card-video-50')), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const Key('tv-card-video-50')),
      500,
      maxScrolls: 30,
      scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
    );
    expect(find.byKey(const Key('tv-card-video-50')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(1280, 720), const Size(1920, 1080), const Size(640, 480)]) {
    testWidgets('TV library fits $size without overflow', (tester) async {
      await _mount(tester, size: size);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.byKey(const Key('tv-nav-reading')),
        250,
        scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tv-nav-reading')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _mount(
  WidgetTester tester, {
  Size size = const Size(1280, 720),
  TvLibraryData? data,
  LibraryHomeCallbacks callbacks = const LibraryHomeCallbacks(),
  Future<void> Function(LibraryBookListItemViewData)? onPlay,
  Future<void> Function()? onRefresh,
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTvTheme(AppTheme.dark(), viewport: size),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: TvModeScope(
          enabled: true,
          onChanged: (_) {},
          child: TvRemoteShortcuts(
            child: TvLibraryShell(
              data: data ?? _data(),
              callbacks: callbacks,
              onPlay: onPlay ?? (_) async {},
              onDetail: (_) async {},
              onRefresh: onRefresh ?? () async {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

FocusNode _navFocus(WidgetTester tester, String id) => tester
    .widget<Focus>(
      find
          .descendant(
            of: find.byKey(
              Key(const {'home', 'discover', 'settings'}.contains(id) ? 'app-nav-${id == 'settings' ? 'profile' : id}' : 'tv-nav-$id'),
            ),
            matching: find.byType(Focus),
          )
          .first,
    )
    .focusNode!;

TvLibraryData _videoShelf({int count = 100}) => TvLibraryData(
  LibraryHomeViewData(
    isPresentationFixture: true,
    continueReading: null,
    books: List.generate(
      count,
      (i) => LibraryBookListItemViewData(
        id: 'video-$i',
        title: '影片 $i',
        contentKind: ContentKind.video,
        coverVariant: LibraryCoverVariant.ocean,
        status: LibraryBookStatus.local,
      ),
    ),
  ),
  const [],
);

TvLibraryData _data() {
  final items = [
    LibraryItemSummary(
      id: 'movie',
      title: '星际归途',
      contentKind: ContentKind.video,
      categories: ['电影'],
      lastReadAtUtc: DateTime.utc(2026, 10, 28),
    ),
    LibraryItemSummary(
      id: 'series',
      title: '雾港来信',
      contentKind: ContentKind.video,
      categories: ['电视剧'],
      lastReadAtUtc: DateTime.utc(2026, 10, 29),
    ),
    const LibraryItemSummary(id: 'unknown', title: '未分类影片', contentKind: ContentKind.video, chapterCount: 1),
    LibraryItemSummary(id: 'novel', title: '测试小说', lastReadAtUtc: DateTime.utc(2026, 10, 30)),
  ];
  return TvLibraryData(
    LibraryHomeViewData(
      isPresentationFixture: true,
      continueReading: null,
      books: [
        for (final item in items)
          LibraryBookListItemViewData(
            id: item.id,
            title: item.title,
            contentKind: item.contentKind,
            coverVariant: LibraryCoverVariant.ocean,
            status: LibraryBookStatus.local,
          ),
      ],
    ),
    items,
  );
}
