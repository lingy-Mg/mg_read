/// 管理页操作流程测试：面板路由、删除确认、导入互斥和窄屏可访问性。
/// 使用窄端口替身，不启动 Runtime 或文件选择器。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import '../../../app/mg_read_app_test_support.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/plugins/application/source_collection_import.dart';
import 'package:mg_read/features/plugins/application/source_plugin_transfer_gateway.dart';
import 'package:mg_read/features/plugins/presentation/data_source_management_sheets.dart';
import 'package:mg_read/features/plugins/presentation/plugin_runtime_help_page.dart';
import 'package:mg_read/features/plugins/presentation/plugin_runtime_status_page.dart';

import 'plugin_runtime_status_page_fixture.dart';

late AppSettingsManager _settings;

void main() {
  setUp(() async => _settings = await createTestAppSettings());
  tearDown(() => _settings.close());
  setUpAll(() async {
    await (FontLoader(
      'packages/novel_reader_ui/MiSans',
    )..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  testWidgets('TV remote completes online source selection, import and result dismissal', (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = _SourceTransferGateway(action: PluginTransferPlanAction.upgrade, receiverVersion: '1.0.0');
    await tester.pumpWidget(_host(_Gateway(), tv: true, catalog: _CatalogReader(_catalog('1.1.0')), sourceTransfers: gateway));
    await tester.pumpAndSettle();
    _tvFocus(tester, 'data-source-add').requestFocus();
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/tv_data_source_management.png'));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(_tvFocus(tester, 'data-source-add-online-repository').hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _pumpUntilVisible(tester, find.byKey(const Key('tv-source-collection-selector')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(gateway.importCalls, 0);
    expect(_tvFocus(tester, 'source-collection-org.mgread.qidian').hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<TvFocusable>(find.byKey(const Key('source-collection-org.mgread.qidian'))).selected, isTrue);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/tv_online_source_selection.png'));
    for (var step = 0; step < 20 && !_tvFocus(tester, 'source-collection-import-selected').hasFocus; step++) {
      await tester.sendKeyEvent(
        _tvFocus(tester, 'source-collection-cancel').hasFocus ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowDown,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(_tvFocus(tester, 'source-collection-import-selected').hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _pumpUntilVisible(tester, find.text('在线数据源安装完成'));
    await tester.pumpAndSettle();
    expect(gateway.importCalls, 1);
    expect(gateway.forceUpgradePluginIds, {'org.mgread.qidian'});
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('在线数据源安装完成'), findsNothing);
    expect(_tvFocus(tester, 'data-source-add').hasFocus, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets('TV management tools remain reachable on a short screen (scale $scale)', (tester) async {
      tester.view.physicalSize = const Size(640, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_host(_Gateway(), tv: true, textScale: scale, onDiagnostics: () {}));
      await tester.pumpAndSettle();
      _tvFocus(tester, 'data-source-more').requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      for (var i = 0; i < 8; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
      }
      expect(find.text('取消').hitTestable(), findsOneWidget);
      if (scale == 1) await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/tv_data_source_tools_short.png'));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('数据源工具'), findsNothing);
      expect(_tvFocus(tester, 'data-source-more').hasFocus, isTrue);
    });
  }

  testWidgets('checks online source versions and waits for confirmation before replacing plugins', (tester) async {
    final gateway = _SourceTransferGateway(action: PluginTransferPlanAction.upgrade, receiverVersion: '1.0.0');
    final catalog = _CatalogReader(_catalog('1.1.0'));
    await tester.pumpWidget(_host(_Gateway(), catalog: catalog, sourceTransfers: gateway));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('data-source-update')), findsOneWidget);
    await tester.tap(find.byKey(const Key('data-source-update')));
    await _pumpUntilVisible(tester, find.byKey(const Key('source-updates-confirm-overwrite')));

    expect(catalog.readCount, 1);
    expect(find.text('更新 1 个数据源？'), findsOneWidget);
    final review = find.bySubtype<AlertDialog>();
    expect(find.descendant(of: review, matching: find.text('起点中文网')), findsOneWidget);
    expect(find.text('v1.0.0 → v1.1.0'), findsOneWidget);
    expect(gateway.importCalls, 0);
    await tester.tap(find.text('暂不更新'));
    await tester.pumpAndSettle();
    expect(gateway.importCalls, 0);

    await tester.tap(find.byKey(const Key('data-source-update')));
    await _pumpUntilVisible(tester, find.byKey(const Key('source-updates-confirm-overwrite')));
    await tester.tap(find.byKey(const Key('source-updates-confirm-overwrite')));
    await _pumpUntilVisible(tester, find.text('数据源更新完成'));

    expect(catalog.readCount, 2);
    expect(gateway.importCalls, 1);
    expect(gateway.forceUpgradePluginIds, <String>{'org.mgread.qidian'});
    expect(find.text('数据源更新完成'), findsOneWidget);
    expect(find.textContaining('已更新'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('live update rows survive collapsing, a broken download and a slow installation on a narrow screen', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final first = StreamController<List<int>>();
    final second = StreamController<List<int>>();
    final gateway = _SourceTransferGateway(action: PluginTransferPlanAction.upgrade, receiverVersion: '1.0.0')
      ..installation = Completer<void>();
    final catalog = _CatalogReader(
      SourceCollection([
        for (final (index, stream) in [first.stream, second.stream].indexed)
          SourceCollectionPlugin(
            id: dataSourceManagementFixture.plugins[index].id,
            name: dataSourceManagementFixture.plugins[index].displayName,
            version: '1.1.0',
            format: 'singleFile',
            byteLength: 4,
            checksum: '00000000',
            openBytes: () => stream,
          ),
      ]),
    );
    await tester.pumpWidget(_host(_Gateway(), textScale: 1.5, catalog: catalog, sourceTransfers: gateway));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-update')));
    await _pumpUntilVisible(tester, find.byKey(const Key('source-updates-confirm-overwrite')));
    await tester.tap(find.byKey(const Key('source-updates-confirm-overwrite')));
    await _pumpUntilVisible(tester, find.text('收起'));
    first.add([1, 2]);
    second.add([1]);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('下载中 50%'), findsOneWidget);
    expect(find.text('下载中 25%'), findsOneWidget);
    expect(gateway.importCalls, 0);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/source_install_progress_narrow.png'));
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('source-install-dialog')), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const Key('data-source-update'))).onPressed, isNull);
    await tester.tap(find.text('查看进度'));
    await tester.pumpAndSettle();
    second.addError(const SourceCollectionImportException('插件校验失败'));
    unawaited(second.close());
    await _pumpUntilVisible(tester, find.text('插件校验失败'));
    first.add([3, 4]);
    unawaited(first.close());
    await _pumpUntilVisible(tester, find.text('安装中'));
    expect(gateway.importCalls, 1);
    expect(gateway.importedIds, ['org.mgread.qidian']);
    expect(find.text('已更新'), findsNothing);
    gateway.installation!.complete();
    await _pumpUntilVisible(tester, find.text('数据源更新部分失败'));
    await tester.pumpAndSettle();
    expect(find.text('已更新'), findsOneWidget);
    expect(find.text('插件校验失败'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.text('查看结果'), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const Key('data-source-update'))).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('manual update check owns the installation lock before catalog loading finishes', (tester) async {
    final catalog = _CatalogReader(_catalog('1.0.0'));
    catalog.pending = Completer<SourceCollection>();
    await tester.pumpWidget(
      _host(
        _Gateway(),
        catalog: catalog,
        sourceTransfers: _SourceTransferGateway(action: PluginTransferPlanAction.same, receiverVersion: '1.0.0'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-update')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(catalog.readCount, 1);
    expect(find.text('正在检查数据源更新'), findsWidgets);
    expect(tester.widget<FilledButton>(find.byKey(const Key('data-source-add'))).onPressed, isNull);
    expect(tester.widget<FilledButton>(find.byKey(const Key('data-source-update'))).onPressed, isNull);
    await _openTools(tester, settling: false);
    await _revealRemoval(tester);
    await _expectToolEnabled(tester, 'data-source-clear-all', false);
    catalog.pending!.complete(catalog.collection);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('数据源工具'))).pop();
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('data-source-update'))).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a source toggle locks writes, keeps other sources readable, and can be undone', (tester) async {
    final gateway = _Gateway()..toggle = Completer<void>();
    await tester.pumpWidget(_host(gateway));
    await tester.pumpAndSettle();
    const first = Key('data-source-enabled-org.mgread.qidian');
    const second = Key('data-source-enabled-org.mgread.fanqie');
    await tester.tap(find.byKey(first));
    await tester.pump();
    expect(tester.widget<Switch>(find.byKey(second)).onChanged, isNull);
    expect(tester.widget<InkWell>(find.byKey(const Key('data-source-open-org.mgread.fanqie'))).onTap, isNotNull);
    expect(find.text('正在处理 · 小说', findRichText: true), findsOneWidget);
    gateway.toggle!.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byKey(first)).value, isFalse);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byKey(first)).value, isTrue);
    expect(gateway.toggleCalls, [false, true]);
  });

  testWidgets('reports when all installed sources are current', (tester) async {
    final gateway = _SourceTransferGateway(action: PluginTransferPlanAction.same, receiverVersion: '1.0.0');
    final catalog = _CatalogReader(_catalog('1.0.0'));
    await tester.pumpWidget(_host(_Gateway(), catalog: catalog, sourceTransfers: gateway));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('data-source-update')));
    await tester.pumpAndSettle();

    expect(catalog.readCount, 1);
    expect(find.text('当前已是最新版本。'), findsOneWidget);
    expect(find.byKey(const Key('source-updates-confirm-overwrite')), findsNothing);
    expect(gateway.importCalls, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows update failure and never installs when planning fails', (tester) async {
    final gateway = _SourceTransferGateway(
      action: PluginTransferPlanAction.upgrade,
      receiverVersion: '1.0.0',
      planFailure: const PluginRuntimeException('runtime_unavailable', 'The Android Runtime is not attached.'),
    );
    final catalog = _CatalogReader(_catalog('1.1.0'));
    await tester.pumpWidget(_host(_Gateway(), catalog: catalog, sourceTransfers: gateway));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('data-source-update')));
    await _pumpUntilVisible(tester, find.text('检查更新失败，请检查网络后重试。'));

    expect(gateway.importCalls, 0);
    await tester.pumpAndSettle();
    gateway.planFailure = null;
    await tester.tap(find.text('重新检查'));
    await _pumpUntilVisible(tester, find.text('更新 1 个数据源？'));
    expect(catalog.readCount, 2);
    expect(gateway.importCalls, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('online shortcut opens the catalog directly without installing anything on cancel', (tester) async {
    final catalog = _CatalogReader(_catalog('1.1.0'));
    final transfers = _SourceTransferGateway(action: PluginTransferPlanAction.upgrade, receiverVersion: '1.0.0');
    await tester.pumpWidget(_host(_Gateway(), catalog: catalog, sourceTransfers: transfers));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-online')));
    await _pumpUntilVisible(tester, find.byKey(const Key('source-collection-search')));
    // 选择期间导入锁持有，列表的未定进度动画会一直播放。
    await tester.pump(const Duration(milliseconds: 450));
    expect(catalog.readCount, 1);
    expect(find.byKey(const Key('data-source-add-node')), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(transfers.importCalls, 0);
    expect(tester.widget<FilledButton>(find.byKey(const Key('data-source-online'))).onPressed, isNotNull);
  });

  testWidgets('cache and issue shortcuts close the tools sheet before navigating', (tester) async {
    final destinations = <String>[];
    await tester.pumpWidget(_host(_Gateway(), onLogs: () => destinations.add('logs'), onCache: () => destinations.add('cache')));
    await tester.pumpAndSettle();
    for (final key in ['data-source-diagnostics', 'data-source-cache']) {
      await _openTools(tester);
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      expect(find.text('数据源工具'), findsNothing);
    }
    expect(destinations, ['logs', 'cache']);
  });

  testWidgets('tools route to diagnostics and help after closing the sheet', (tester) async {
    var diagnostics = 0;
    await tester.pumpWidget(_host(_Gateway(), onDiagnostics: () => diagnostics++));
    await tester.pumpAndSettle();
    await _openTools(tester);
    await tester.tap(find.byKey(const Key('data-source-runtime-status')));
    await tester.pumpAndSettle();
    expect(diagnostics, 1);
    expect(find.text('数据源工具'), findsNothing);
    await _openTools(tester);
    await tester.tap(find.byKey(const Key('data-source-management-help')));
    await tester.pumpAndSettle();
    expect(find.byType(PluginRuntimeHelpPage), findsOneWidget);
  });

  testWidgets('uninstall requires confirmation and blocks import while pending', (tester) async {
    final gateway = _Gateway();
    await tester.pumpWidget(_host(gateway));
    await tester.pumpAndSettle();
    await _openTools(tester);
    await _revealRemoval(tester);
    await tester.tap(find.byKey(const Key('data-source-clear-all')));
    await tester.pumpAndSettle();
    expect(find.textContaining('将删除 6 个'), findsOneWidget);
    expect(gateway.removals, 0);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(gateway.removals, 0);
    await _openTools(tester);
    await _revealRemoval(tester);
    await tester.tap(find.byKey(const Key('data-source-clear-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-clear-all-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(gateway.removals, 1);
    expect(tester.widget<FilledButton>(find.byKey(const Key('data-source-add'))).onPressed, isNull);
    gateway.removal.complete();
    await tester.pumpAndSettle();
    expect(find.text('已卸载 6 个本地数据源。'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('data-source-add'))).onPressed, isNotNull);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('import chooser cancellation is inert and pending import disables destructive actions', (tester) async {
    final gateway = _Gateway();
    await tester.pumpWidget(_host(gateway));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-add')));
    await tester.pumpAndSettle();
    expect(gateway.imports, 0);
    Navigator.of(tester.element(find.text('普通安装包'))).pop();
    await tester.pumpAndSettle();
    expect(gateway.imports, 0);
    await tester.tap(find.byKey(const Key('data-source-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-add-node')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(gateway.imports, 1);
    expect(tester.widget<FilledButton>(find.byKey(const Key('data-source-add'))).onPressed, isNull);
    await _openTools(tester, settling: false);
    await _revealRemoval(tester);
    await _expectToolEnabled(tester, 'data-source-clear-all', false);
    await _expectToolEnabled(tester, 'data-source-verify-all', false);
    gateway.importing.complete(false);
    await tester.pumpAndSettle();
    await _expectToolEnabled(tester, 'data-source-clear-all', true);
    await _expectToolEnabled(tester, 'data-source-verify-all', true);
    Navigator.of(tester.element(find.text('数据源工具'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('数据源已添加。'), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const Key('data-source-add'))).onPressed, isNotNull);
  });

  testWidgets('native import choice returns the native intent', (tester) async {
    DataSourceImportChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () async => result = await showDataSourceImportSheet(context), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-add-native')));
    await tester.pumpAndSettle();
    expect(result, DataSourceImportChoice.native);
  });

  testWidgets('add-data-source chooser exposes Node collection import', (tester) async {
    DataSourceImportChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () async => result = await showDataSourceImportSheet(context), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('data-source-add-collection')), findsOneWidget);
    await tester.tap(find.byKey(const Key('data-source-add-collection')));
    await tester.pumpAndSettle();
    expect(result, DataSourceImportChoice.collection);
  });

  testWidgets('add-data-source chooser exposes the online plugin repository', (tester) async {
    DataSourceImportChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () async => result = await showDataSourceImportSheet(context), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-add-online-repository')));
    await tester.pumpAndSettle();
    expect(result, DataSourceImportChoice.onlineRepository);
  });

  testWidgets('320dp large text keeps header clear and all tools reachable', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_host(_Gateway(), textScale: 2));
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('数据源管理'));
    expect(title.left, greaterThan(tester.getRect(find.byKey(const Key('profile-detail-back'))).right));
    expect(title.right, lessThan(tester.getRect(find.byKey(const Key('data-source-more'))).left));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    await _openTools(tester);
    await _revealRemoval(tester);
    await tester.ensureVisible(find.byKey(const Key('data-source-clear-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('data-source-clear-all')).hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.text('数据源工具'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-add')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('data-source-add-native')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('data-source-add-native')).hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
}

Future<void> _revealRemoval(WidgetTester tester) async {
  expect(find.byKey(const Key('data-source-clear-all')), findsNothing);
  final section = find.byKey(const Key('data-source-remove-section'));
  await tester.ensureVisible(section);
  await tester.pump();
  await tester.tap(section);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.ensureVisible(find.byKey(const Key('data-source-clear-all')));
  await tester.pump();
}

Future<void> _expectToolEnabled(WidgetTester tester, String key, bool enabled) async {
  final action = find.byKey(Key(key));
  await tester.ensureVisible(action);
  await tester.pump();
  expect(tester.getSemantics(action), isSemantics(isEnabled: enabled, hasTapAction: enabled));
}

Future<void> _openTools(WidgetTester tester, {bool settling = true}) async {
  await tester.tap(find.byKey(const Key('data-source-more')));
  if (settling) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _pumpUntilVisible(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    // The catalog and the Runtime fake both deliver bytes on the event queue.
    if (attempt > 0) await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Timed out waiting for ${finder.toString()}.');
}

Widget _host(
  _Gateway gateway, {
  VoidCallback? onDiagnostics,
  VoidCallback? onLogs,
  VoidCallback? onCache,
  double textScale = 1,
  OnlineSourceCatalogReader? catalog,
  SourcePluginTransferGateway? sourceTransfers,
  bool tv = false,
}) => ProviderScope(
  overrides: [
    appSettingsProvider.overrideWithValue(_settings),
    pluginRuntimeGatewayProvider.overrideWithValue(gateway),
    pluginRuntimeConnectionProvider.overrideWith((ref) async {
      ref.watch(pluginRuntimeCatalogChangeProvider);
      return gateway.connection;
    }),
    if (catalog != null) onlineSourceCatalogServiceProvider.overrideWithValue(catalog),
    if (sourceTransfers != null) sourcePluginTransferGatewayProvider.overrideWithValue(sourceTransfers),
  ],
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: tv ? appTvTheme(AppTheme.light()) : AppTheme.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: TvModeScope(onChanged: (_) async {}, enabled: tv, child: child!),
    ),
    home: PluginRuntimeStatusPage(
      onBackRequested: () {},
      onDestinationRequested: (_) {},
      onVerifyAllRequested: () {},
      onRuntimeStatusRequested: onDiagnostics,
      onDiagnosticsRequested: onLogs,
      onCacheRequested: onCache,
    ),
  ),
);

FocusNode _tvFocus(WidgetTester tester, String key) =>
    tester.widget<Focus>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Focus)).first).focusNode!;

class _Gateway implements PluginRuntimeGateway {
  int imports = 0;
  int removals = 0;
  final importing = Completer<bool>();
  final removal = Completer<void>();
  final toggleCalls = <bool>[];
  Completer<void>? toggle;

  PluginRuntimeConnection get connection {
    final fixture = dataSourceManagementFixture;
    if (toggleCalls.isEmpty || toggleCalls.last) return fixture;
    const disabled = PluginRuntimePlugin(
      activeVersion: '1.0.0',
      contentKinds: ['novel'],
      displayName: '起点中文网',
      enabled: false,
      id: 'org.mgread.qidian',
      name: 'qidian',
      pendingVersion: null,
      status: 'disabled',
    );
    return PluginRuntimeConnection(
      isHealthy: fixture.isHealthy,
      nodeVersion: fixture.nodeVersion,
      runtimeVersion: fixture.runtimeVersion,
      plugins: [disabled, ...fixture.plugins.skip(1)],
    );
  }

  @override
  Stream<RuntimeInitializationProgress> get initialization => const Stream.empty();

  @override
  Future<bool> importLocalPlugin() {
    imports++;
    return importing.future;
  }

  @override
  Future<void> uninstallAll() {
    removals++;
    return removal.future;
  }

  @override
  Future<void> setEnabled({required String pluginId, required bool enabled}) async {
    expect(pluginId, 'org.mgread.qidian');
    toggleCalls.add(enabled);
    await toggle?.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CatalogReader implements OnlineSourceCatalogReader {
  _CatalogReader(this.collection);

  final SourceCollection collection;
  int readCount = 0;
  Completer<SourceCollection>? pending;

  @override
  Future<SourceCollection> loadCatalog() async {
    readCount++;
    return pending == null ? collection : await pending!.future;
  }
}

SourceCollection _catalog(String version) => SourceCollection(<SourceCollectionPlugin>[
  SourceCollectionPlugin(
    id: 'org.mgread.qidian',
    name: '起点中文网',
    version: version,
    format: 'singleFile',
    byteLength: 3,
    checksum: '00000000',
    openBytes: () => Stream<List<int>>.value(<int>[1, 2, 3]),
    contentKinds: const ['novel'],
    r18: false,
  ),
]);

class _SourceTransferGateway implements SourcePluginTransferGateway {
  @override
  Future<List<PluginTransferImportResult>?> installUpdates(
    List<({PluginTransferArtifact artifact, Stream<List<int>> bytes})> artifacts, {
    required bool Function() canActivate,
  }) async => fail('Manual updates must use the confirmed import flow.');
  _SourceTransferGateway({required this.action, required this.receiverVersion, this.planFailure});

  final PluginTransferPlanAction action;
  final String receiverVersion;
  Object? planFailure;
  int importCalls = 0;
  Completer<void>? installation;
  final importedIds = <String>[];
  Set<String> forceUpgradePluginIds = const <String>{};

  @override
  Future<List<PluginTransferPlanItem>> plan(List<PluginTransferArtifact> artifacts) async {
    if (planFailure != null) throw planFailure!;
    return <PluginTransferPlanItem>[
      for (final artifact in artifacts)
        PluginTransferPlanItem(action: action, pluginId: artifact.pluginId, receiverVersion: receiverVersion, version: artifact.version),
    ];
  }

  @override
  Future<List<PluginTransferImportResult>> importArtifacts(
    List<({PluginTransferArtifact artifact, Stream<List<int>> bytes})> artifacts, {
    Set<String> forceUpgradePluginIds = const <String>{},
  }) async {
    importCalls++;
    this.forceUpgradePluginIds = forceUpgradePluginIds;
    for (final input in artifacts) {
      importedIds.add(input.artifact.pluginId);
      await input.bytes.drain<void>();
    }
    await installation?.future;
    return <PluginTransferImportResult>[
      for (final item in artifacts)
        PluginTransferImportResult(
          pluginId: item.artifact.pluginId,
          status: PluginTransferImportStatus.installed,
          version: item.artifact.version,
        ),
    ];
  }
}
