import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/source_picker_sheet.dart';

void main() {
  final sources = <PluginSourceDescriptor>[
    PluginSourceDescriptor(
      id: 'org.mgread.aisishuwu',
      displayName: '爱丽丝书屋',
      description: '成人向原创网络小说数据源。',
      r18: true,
      contentKinds: const <PluginContentKind>[PluginContentKind.novel],
    ),
    PluginSourceDescriptor(
      id: 'org.example.manga',
      displayName: '示例漫画源',
      iconUrl: 'http://127.0.0.1:1/v1/plugin-icon/picker-test-token',
      contentKinds: const <PluginContentKind>[PluginContentKind.manga],
    ),
  ];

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
    expect(find.text('成人向原创网络小说数据源。'), findsOneWidget);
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
    final Image image = tester.widget<Image>(find.byKey(const Key('source-icon-network-org.example.manga')));
    expect(
      image.image,
      isA<NetworkImage>().having((NetworkImage provider) => provider.url, 'url', 'http://127.0.0.1:1/v1/plugin-icon/picker-test-token'),
    );
    await tester.tap(find.byKey(const ValueKey('source-kind-manga')));
    await tester.pumpAndSettle();
    expect(find.text('爱丽丝书屋'), findsNothing);
    expect(find.text('R18'), findsNothing);
    expect(find.text('示例漫画源'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('source-kind-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('discovery-source-picker-search-toggle')));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const Key('discovery-source-picker-search'))).height,
      greaterThanOrEqualTo(AppSpacing.minimumTouchTarget),
    );
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    expect(tester.getSize(header).height, lessThanOrEqualTo(120));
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
    await tester.tap(find.byKey(const ValueKey<String>('discovery-source-picker-org.example.manga')));
    await tester.pumpAndSettle();

    expect(result, isA<DiscoverySourceSelected>());
    expect((result! as DiscoverySourceSelected).sourceId, 'org.example.manga');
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
              onPressed: () => showDiscoverySourcePicker(
                context,
                selectedSourceId: 's0',
                sources: [
                  for (var i = 0; i < 16; i++)
                    PluginSourceDescriptor(
                      id: 's$i',
                      displayName: '长名称测试数据源$i',
                      contentKinds: [PluginContentKind.values[i % 4]],
                      r18: i.isEven,
                    ),
                ],
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.textContaining('长名称测试数据源').hitTestable().evaluate().length, greaterThanOrEqualTo(8));
    await tester.tap(find.byKey(const Key('discovery-source-picker-search-toggle')));
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding(bottom: 300 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.enterText(find.byKey(const Key('discovery-source-picker-search')), '数据源15');
    await tester.pumpAndSettle();
    expect(find.text('长名称测试数据源15').hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(740, 360);
    tester.view.viewInsets = FakeViewPadding(bottom: 224 * tester.view.devicePixelRatio);
    await tester.pumpAndSettle();
    expect(find.text('长名称测试数据源15').hitTestable(), findsOneWidget);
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
    await tester.tap(find.text('示例漫画源'));
    await tester.pumpAndSettle();
    expect(result, isA<DiscoverySourceSelected>().having((s) => s.sourceId, 'id', 'org.example.manga'));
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

  testWidgets('picker orders available sources by display name after pinned sources', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDiscoverySourcePicker(
              context,
              sources: <PluginSourceDescriptor>[sources[1], sources[0]],
              selectedSourceId: 'org.mgread.aisishuwu',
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
      lessThan(tester.getTopLeft(find.byKey(const ValueKey<String>('discovery-source-picker-org.example.manga'))).dy),
    );
  });

  testWidgets('picker pins a source, persists the callback and moves it to the top', (tester) async {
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
    await tester.tap(find.byKey(const ValueKey<String>('discovery-source-picker-pin-org.example.manga')));
    await tester.pumpAndSettle();

    expect(pinnedSourceIds, <String>['org.example.manga']);
    expect(find.text('已置顶'), findsOneWidget);
    expect(find.text('其他数据源'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey<String>('discovery-source-picker-org.example.manga'))).dy,
      lessThan(tester.getTopLeft(find.byKey(const ValueKey<String>('discovery-source-picker-org.mgread.aisishuwu'))).dy),
    );
    expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);
  });
}

Future<void> _openPicker(
  WidgetTester tester,
  List<PluginSourceDescriptor> sources, {
  required ValueChanged<DiscoverySourcePickerResult?> onResult,
  double scale = 1,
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
              onResult(await showDiscoverySourcePicker(context, sources: sources, selectedSourceId: sources.firstOrNull?.id));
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
