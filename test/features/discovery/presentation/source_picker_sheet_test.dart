import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/source_picker_sheet.dart';

import '../fixtures/source_picker_catalog.dart';

void main() {
  final sources = PickerVisualCatalog.fromProjects(const ['aisishuwu', 'kanman-manga']).sources;
  final catalog = PickerVisualCatalog.fromProjects(const [
    '35ge-info',
    '51ss-novel',
    '88xiaoshuo-novel',
    'aijjxs-novel',
    'banshanren-novel',
    'baozimh-com',
    'bilibili-audio',
    'bilibili-video',
    'biquge555-novel',
    'deqi-novel',
    'elkoparts-net',
    'fanqie-novel',
    'fanshu-anime',
    'geged-novel',
    'haohao-audio',
    'hongye-novel',
    'i275-audio',
    'ixdzs-novel',
    'jingdianbook-novel',
    'jjwxc-novel',
    'juzi-tv',
    'kanman-manga',
    'kanxiaoshuo-novel',
    'kepub-novel',
    'kuaikan-manga',
    'kxdu-novel',
    'mhua5-manga',
    'mifun-video',
    'nunubook-novel',
    'qimao-novel',
    '22mt-novel',
    'webdav',
  ]).sources;
  final byName = List.of(catalog)..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));

  testWidgets('picker searches, selects and marks the current source', (tester) async {
    DiscoverySourcePickerResult? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  result = await showDiscoverySourcePicker(context, sources: sources, selectedSourceId: 'org.mgread.aisishuwu');
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    final header = find.byKey(const Key('discovery-source-picker-header'));
    expect(tester.getSize(header).height, lessThanOrEqualTo(72));
    final all = find.byKey(const ValueKey('source-kind-all'));
    final toggle = find.byKey(const Key('discovery-source-picker-search-toggle'));
    expect(tester.getCenter(all).dy, tester.getCenter(toggle).dy);
    expect(tester.getSize(all).height, greaterThanOrEqualTo(AppSpacing.minimumTouchTarget));
    expect(find.bySemanticsLabel('切换数据源，当前为爱丽丝书屋'), findsOneWidget);
    expect(find.text('可用'), findsNothing);
    expect(find.text('最近使用'), findsNothing);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('R18'), findsOneWidget);
    expect(find.text('已启用'), findsNothing);
    expect(find.text(sources.first.description!), findsOneWidget);
    final type = find.byKey(const ValueKey('source-types-org.mgread.aisishuwu'));
    expect(tester.getCenter(type).dy, tester.getCenter(find.text('爱丽丝书屋')).dy);
    expect(tester.getTopLeft(type).dx, greaterThan(tester.getTopRight(find.text('爱丽丝书屋')).dx));
    expect(find.descendant(of: all, matching: find.text('2')), findsOneWidget);
    expect(find.textContaining('当前：'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.byKey(const Key('discovery-source-picker-search')), findsNothing);
    expect(find.byKey(const Key('discovery-source-picker-filters')), findsNothing);
    expect(find.byKey(const Key('discovery-source-picker-filter-count-可用')), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const Key('discovery-source-picker-search-toggle'))).dx,
      lessThan(tester.getTopLeft(find.byKey(const Key('discovery-source-picker-close'))).dx),
    );
    expect(find.byKey(const ValueKey<String>('discovery-source-picker-actions-org.mgread.aisishuwu')), findsOneWidget);
    final Image image = tester.widget<Image>(find.byKey(const Key('source-icon-network-org.mgread.kanman-manga')));
    expect(image.image, isA<NetworkImage>().having((NetworkImage provider) => provider.url, 'url', sources[1].iconUrl));
    await tester.tap(find.byKey(const ValueKey('source-kind-manga')));
    await tester.pumpAndSettle();
    expect(find.text('爱丽丝书屋'), findsNothing);
    expect(find.text('R18'), findsNothing);
    expect(find.text('看漫画'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('source-kind-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('discovery-source-picker-search-toggle')));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const Key('discovery-source-picker-search'))).height,
      greaterThanOrEqualTo(AppSpacing.minimumTouchTarget),
    );
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    expect(tester.getSize(header).height, lessThanOrEqualTo(72));
    expect(all, findsNothing);
    expect(find.byKey(const ValueKey('source-kind-manga')), findsNothing);
    expect(find.text('取消'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('discovery-source-picker-search')), '漫画');
    await tester.pump();

    expect(find.text('爱丽丝书屋'), findsNothing);
    expect(find.byKey(const Key('discovery-source-picker-search-clear')), findsOneWidget);
    await tester.tap(find.byKey(const Key('discovery-source-picker-search-clear')));
    await tester.pump();
    expect(find.text('爱丽丝书屋'), findsOneWidget);
    expect(find.byKey(const Key('discovery-source-picker-search-clear')), findsNothing);
    await tester.enterText(find.byKey(const Key('discovery-source-picker-search')), '漫画');
    await tester.pump();
    await tester.tap(find.byKey(const Key('discovery-source-picker-search-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('discovery-source-picker-search')), findsNothing);
    expect(find.text('爱丽丝书屋'), findsOneWidget);
    await tester.tap(find.byKey(const Key('discovery-source-picker-search-toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('discovery-source-picker-search')), '漫画');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('discovery-source-picker-org.mgread.kanman-manga')));
    await tester.pumpAndSettle();

    expect(result, isA<DiscoverySourceSelected>());
    expect((result! as DiscoverySourceSelected).sourceId, 'org.mgread.kanman-manga');
  });

  testWidgets('phone picker fits a dense source list and leaves results reachable above the keyboard', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showDiscoverySourcePicker(context, selectedSourceId: 'org.mgread.fanqie-novel', sources: catalog),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(
      catalog.where((s) => find.byKey(ValueKey('discovery-source-picker-${s.id}')).hitTestable().evaluate().isNotEmpty).length,
      greaterThanOrEqualTo(8),
    );
    await tester.tap(find.byKey(const Key('discovery-source-picker-search-toggle')));
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding(bottom: 300 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.enterText(find.byKey(const Key('discovery-source-picker-search')), '晋江');
    await tester.pumpAndSettle();
    expect(find.text('晋江文学城（公开阅读）').hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(740, 360);
    tester.view.viewInsets = FakeViewPadding(bottom: 224 * tester.view.devicePixelRatio);
    await tester.pumpAndSettle();
    expect(find.text('晋江文学城（公开阅读）').hitTestable(), findsOneWidget);
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker exposes the all-source search scope', (tester) async {
    DiscoverySourcePickerResult? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDiscoverySourcePicker(context, sources: sources, selectedSourceId: null, allowAllSources: true);
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('discovery-source-picker-all')), findsOneWidget);
    expect(find.text('并行搜索并合并重复结果'), findsOneWidget);

    await tester.tap(find.byKey(const Key('discovery-source-picker-all')));
    await tester.pumpAndSettle();
    expect(result, isA<DiscoveryAllSourcesSelected>());
  });

  testWidgets('picker exposes the Runtime-owned management entry point', (tester) async {
    DiscoverySourcePickerResult? result;
    await _openPicker(tester, sources, onResult: (value) => result = value);
    expect(find.byKey(const Key('discovery-source-picker-manage')), findsNothing);
    expect(find.byKey(const Key('discovery-source-picker-add')), findsNothing);
    final panel = tester.getRect(find.byKey(const Key('discovery-source-picker-panel')));
    expect(tester.getRect(find.byKey(const Key('discovery-source-picker-list'))).bottom, panel.bottom);

    await tester.tap(find.byKey(const Key('discovery-source-picker-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('discovery-source-picker-manage')));
    await tester.pumpAndSettle();

    expect(result, isA<DiscoverySourceManagementRequested>());
  });

  testWidgets('closing the menu preserves the search and does not change the selected source', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    DiscoverySourcePickerResult? result;
    await _openPicker(tester, sources, onResult: (value) => result = value, scale: 1.6);
    final manga = find.byKey(const ValueKey('source-kind-manga'));
    final toggle = find.byKey(const Key('discovery-source-picker-search-toggle'));
    expect(tester.getTopLeft(manga).dy, greaterThanOrEqualTo(tester.getBottomLeft(toggle).dy));
    await tester.ensureVisible(manga);
    await tester.tap(manga);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('discovery-source-picker-search-toggle')));
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('discovery-source-picker-search'));
    expect(manga, findsNothing);
    await tester.enterText(search, '爱丽丝');
    await tester.pumpAndSettle();
    expect(find.text('爱丽丝书屋'), findsOneWidget);
    await tester.enterText(search, '漫画');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('discovery-source-picker-more')));
    await tester.pumpAndSettle();
    expect(find.text('管理与添加数据源').hitTestable(), findsOneWidget);
    expect(find.text('检测全部数据源').hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, '漫画');
    await tester.tap(find.byTooltip('退出搜索'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('discovery-source-picker-search')), findsNothing);
    expect(find.text('爱丽丝书屋'), findsNothing);
    await tester.tap(find.text('看漫画'));
    await tester.pumpAndSettle();
    expect(result, isA<DiscoverySourceSelected>().having((s) => s.sourceId, 'id', 'org.mgread.kanman-manga'));
  });

  testWidgets('single-kind picker uses a short title and has no category strip', (tester) async {
    await _openPicker(tester, [sources.first], onResult: (_) {});
    expect(find.text('切换数据源'), findsOneWidget);
    expect(find.byKey(const ValueKey('source-kind-all')), findsNothing);
    expect(find.byTooltip('搜索数据源').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('discovery-source-picker-panel')), findsNothing);
  });

  testWidgets('no sources keeps a direct add action without an empty menu', (tester) async {
    DiscoverySourcePickerResult? result;
    await _openPicker(tester, const [], onResult: (value) => result = value);
    expect(find.byKey(const Key('discovery-source-picker-more')), findsNothing);
    await tester.tap(find.text('添加数据源'));
    await tester.pumpAndSettle();
    expect(result, isA<DiscoverySourceManagementRequested>());
  });

  testWidgets('picker constrains its width on wide layouts', (tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDiscoverySourcePicker(context, sources: sources, selectedSourceId: sources.first.id),
            child: const Text('打开'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byKey(const Key('discovery-source-picker-panel'))).width, 520);
  });

  testWidgets('long press exposes source WebView debug actions', (tester) async {
    DiscoverySourcePickerResult? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDiscoverySourcePicker(context, sources: sources, selectedSourceId: 'org.mgread.aisishuwu');
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey<String>('discovery-source-picker-org.mgread.aisishuwu')));
    await tester.pumpAndSettle();

    expect(find.text('进入 WebView 调试'), findsOneWidget);
    expect(find.text('显示 WebView'), findsOneWidget);
    expect(find.text('退出 WebView 调试'), findsOneWidget);
    await tester.tap(find.text('进入 WebView 调试'));
    await tester.pumpAndSettle();

    expect(result, isA<DiscoverySourceWebViewActionRequested>());
    expect((result! as DiscoverySourceWebViewActionRequested).sourceId, 'org.mgread.aisishuwu');
    expect((result! as DiscoverySourceWebViewActionRequested).action, DiscoverySourceWebViewAction.enterDebug);
  });

  testWidgets('phone list keeps the name order regardless of the selection', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDiscoverySourcePicker(
              context,
              sources: <PluginSourceDescriptor>[sources[1], sources[0]],
              selectedSourceId: sources[1].id,
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.byKey(const ValueKey<String>('discovery-source-picker-org.mgread.aisishuwu'))).dy,
      lessThan(tester.getTopLeft(find.byKey(const ValueKey<String>('discovery-source-picker-org.mgread.kanman-manga'))).dy),
    );
  });

  testWidgets('favorites can be added by menu and removed by long press without moving rows or closing the picker', (tester) async {
    final pinnedSourceIds = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDiscoverySourcePicker(
              context,
              sources: sources,
              selectedSourceId: 'org.mgread.aisishuwu',
              pinnedSourceIds: pinnedSourceIds,
              onPinChanged: (sourceId, pinned) async {
                pinnedSourceIds.remove(sourceId);
                if (pinned) pinnedSourceIds.insert(0, sourceId);
              },
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    final manga = find.byKey(const ValueKey('discovery-source-picker-org.mgread.kanman-manga'));
    final favoriteTab = find.byKey(const ValueKey('source-kind-favorites'));
    expect(favoriteTab, findsNothing);
    expect(find.byIcon(Icons.push_pin_outlined), findsNothing);
    final initialY = tester.getTopLeft(manga).dy;
    await tester.tap(find.byKey(const ValueKey('discovery-source-picker-actions-org.mgread.kanman-manga')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入常用'));
    await tester.pumpAndSettle();
    expect(pinnedSourceIds, <String>['org.mgread.kanman-manga']);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    expect(tester.getTopLeft(manga).dy, initialY);
    await tester.tap(favoriteTab);
    await tester.pumpAndSettle();
    expect(find.text('爱丽丝书屋'), findsNothing);
    expect(manga.hitTestable(), findsOneWidget);
    await tester.longPress(manga);
    await tester.pumpAndSettle();
    await tester.tap(find.text('移出常用'));
    await tester.pumpAndSettle();
    expect(pinnedSourceIds, isEmpty);
    expect(favoriteTab, findsNothing);
    expect(find.text('爱丽丝书屋'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsNothing);
  });

  testWidgets('large catalog opens on the current row and can jump back from either direction and another category', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.reset);
    const id = 'org.mgread.22mt-novel';
    final index = byName.indexWhere((s) => s.id == id);
    await _openPicker(tester, catalog, selectedId: id, onResult: (_) {});
    final list = find.byKey(const Key('discovery-source-picker-list'));
    final current = find.byKey(const ValueKey('discovery-source-picker-$id'));
    final locate = find.byKey(const Key('discovery-source-picker-locate'));
    expect(tester.getCenter(current).dy, closeTo(tester.getCenter(list).dy, 32));
    expect(find.text(byName[index - 1].displayName).hitTestable(), findsOneWidget);
    expect(find.text(byName[index + 1].displayName).hitTestable(), findsOneWidget);
    expect(find.text(byName.first.displayName), findsNothing);
    expect(locate, findsNothing);
    for (final distance in [840.0, -840.0]) {
      await tester.drag(list, Offset(0, distance));
      await tester.pumpAndSettle();
      expect(current.hitTestable(), findsNothing);
      await tester.tap(locate);
      await tester.pumpAndSettle();
      expect(tester.getCenter(current).dy, closeTo(tester.getCenter(list).dy, 32));
      expect(locate, findsNothing);
    }
    await tester.tap(find.byKey(const ValueKey('source-kind-manga')));
    await tester.pumpAndSettle();
    expect(current, findsNothing);
    await tester.tap(locate);
    await tester.pumpAndSettle();
    expect(current.hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('搜索数据源'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('discovery-source-picker-search')), '35小说');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('discovery-source-picker-org.mgread.35ge-info')).hitTestable(), findsOneWidget);
    await tester.tap(locate);
    await tester.pumpAndSettle();
    expect(current.hitTestable(), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    await tester.tap(find.byTooltip('搜索数据源'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('discovery-source-picker-search')), '没有匹配项');
    await tester.pumpAndSettle();
    await tester.tap(locate);
    await tester.pumpAndSettle();
    expect(current.hitTestable(), findsOneWidget);
  });

  testWidgets('a mixed source announces all types even when the visual label is compact', (tester) async {
    final mixed = catalog.singleWhere((s) => s.id == 'org.mgread.webdav');
    await _openPicker(tester, [mixed], onResult: (_) {}, scale: 1.6);
    expect(tester.widget<Text>(find.byKey(const ValueKey('source-types-org.mgread.webdav'))).semanticsLabel, '小说·漫画·音频·视频');
    expect(find.byIcon(Icons.menu_book_rounded), findsNothing);
    expect(find.text('--'), findsNothing);
  });
}

Future<void> _openPicker(
  WidgetTester tester,
  List<PluginSourceDescriptor> sources, {
  required ValueChanged<DiscoverySourcePickerResult?> onResult,
  double scale = 1,
  String? selectedId,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              onResult(await showDiscoverySourcePicker(context, sources: sources, selectedSourceId: selectedId ?? sources.firstOrNull?.id));
            },
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}
