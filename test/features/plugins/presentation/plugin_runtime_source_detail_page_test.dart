import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/plugins/presentation/plugin_runtime_source_detail_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'packages/novel_reader_ui/MiSans',
    )..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  testWidgets('TV metadata and delete confirmation are reachable by remote on a short screen', (tester) async {
    await _setViewport(tester, const Size(640, 360));
    final gateway = _DirectoryGateway(_installedConnection);
    await tester.pumpWidget(_host(gateway, 'org.example.installed', tv: true, textScaler: const TextScaler.linear(1.6)));
    await tester.pumpAndSettle();
    final remove = find.byKey(const Key('data-source-detail-remove'));
    var reached = false;
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final primary = FocusManager.instance.primaryFocus?.context;
      if (primary != null && primary.findAncestorWidgetOfExactType<TvFocusable>()?.key == const Key('data-source-detail-remove')) {
        reached = true;
        break;
      }
      expect(tester.takeException(), isNull);
    }
    expect(reached, isTrue);
    expect(remove.hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('卸载数据源？'), findsOneWidget);
    expect(gateway.uninstalledPluginIds, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('卸载数据源？'), findsNothing);
    expect(gateway.uninstalledPluginIds, isEmpty, reason: 'confirmation initially focuses Cancel');
    expect(tester.takeException(), isNull);
  });
  testWidgets('keeps the shared header visible while detail is loading', (WidgetTester tester) async {
    final completer = Completer<PluginRuntimeConnection>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [pluginRuntimeConnectionProvider.overrideWith((Ref ref) => completer.future)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: PluginRuntimeSourceDetailPage(pluginId: 'org.example.loading', onBackRequested: () {}),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('data-source-detail-top-bar')), findsOneWidget);
    expect(find.byKey(const Key('data-source-detail-back')), findsOneWidget);
    expect(find.text('正在读取数据源信息。'), findsOneWidget);

    completer.complete(_installedConnection);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('data-source-detail-top-bar')), findsOneWidget);
  });

  testWidgets('distinguishes a live development source from an installed source', (WidgetTester tester) async {
    final gateway = _DirectoryGateway(_developmentConnection);
    await tester.pumpWidget(_host(gateway, 'org.example.live-source'));
    await tester.pumpAndSettle();

    expect(find.text('开发中 · 即时生效'), findsOneWidget);
    await _showMetadata(tester);
    expect(find.text('工作区开发数据源插件'), findsOneWidget);
    expect(find.text('开发中（即时生效）'), findsOneWidget);
    if (Platform.isWindows || Platform.isMacOS) {
      await tester.scrollUntilVisible(find.byKey(const Key('data-source-detail-open-directory')), 200, scrollable: find.byType(Scrollable));
      expect(find.byKey(const Key('data-source-detail-package-development')), Platform.isWindows ? findsOneWidget : findsNothing);
      expect(find.text('打开开发项目文件夹'), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('data-source-detail-open-directory')));
      await tester.pumpAndSettle();
      expect(gateway.openedPluginIds, <String>['org.example.live-source']);
      expect(find.textContaining('下一次数据源调用时生效'), findsOneWidget);
      if (Platform.isWindows) {
        await tester.ensureVisible(find.byKey(const Key('data-source-detail-package-development')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('data-source-detail-package-development')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(gateway.packagedPluginIds, <String>['org.example.live-source']);
      }
    }
  });

  testWidgets('successful uninstall returns after the source disappears from the refreshed catalog', (tester) async {
    final gateway = _DirectoryGateway(_installedConnection);
    var returned = 0;
    await tester.pumpWidget(_host(gateway, 'org.example.installed', onBack: () => returned++));
    await tester.pumpAndSettle();
    final remove = find.byKey(const Key('data-source-detail-remove'));
    await tester.scrollUntilVisible(remove, 250, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(returned, 0);
    await tester.tap(find.byKey(const Key('data-source-detail-remove-confirm')));
    await tester.pumpAndSettle();
    expect(gateway.connection.plugins, isEmpty);
    expect(returned, 1);
    expect(find.text('已卸载“已安装数据源”。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail enable and uninstall controls respect an installation started on another page', (tester) async {
    final gateway = _DirectoryGateway(_installedConnection);
    await tester.pumpWidget(_host(gateway, 'org.example.installed'));
    await tester.pumpAndSettle();
    final page = tester.element(find.byType(PluginRuntimeSourceDetailPage));
    final container = ProviderScope.containerOf(page);
    final completion = Completer<List<PluginTransferImportResult>?>();
    final importing = container.read(pluginRuntimeSourceImportProvider.notifier).importSourceCollection(() => completion.future);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('data-source-detail-enabled'))).onChanged, isNull);
    await tester.scrollUntilVisible(find.byKey(const Key('data-source-detail-remove')), 250, scrollable: find.byType(Scrollable).first);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('data-source-detail-remove'))).onPressed, isNull);
    completion.complete(null);
    await importing;
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('data-source-detail-remove'))).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('labels installed source code as a non-live Runtime copy', (WidgetTester tester) async {
    final gateway = _DirectoryGateway(_installedConnection);
    String? verifiedPluginId;
    await tester.pumpWidget(_host(gateway, 'org.example.installed', onVerificationRequested: (pluginId) => verifiedPluginId = pluginId));
    await tester.pumpAndSettle();

    expect(find.text('已安装数据源简介。'), findsOneWidget);
    expect(find.text('来源网址'), findsNothing);
    await _showMetadata(tester);
    expect(find.text('来源网址'), findsOneWidget);
    expect(find.text('未提供'), findsOneWidget);
    expect(find.text('已安装数据源插件'), findsOneWidget);
    expect(find.text('已启用'), findsNWidgets(2));
    await tester.scrollUntilVisible(find.byKey(const Key('data-source-installation-size-card')), 200, scrollable: find.byType(Scrollable));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('data-source-installation-size-card')), findsOneWidget);
    expect(find.text('安装后大小'), findsOneWidget);
    expect(find.text('共占用 0 B'), findsOneWidget);
    expect(find.textContaining('原始安装包'), findsOneWidget);
    expect(find.textContaining('数据文件'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('data-source-detail-verify')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('data-source-detail-verify')), findsOneWidget);
    await tester.tap(find.byKey(const Key('data-source-detail-verify')));
    expect(verifiedPluginId, 'org.example.installed');
    await tester.ensureVisible(find.byKey(const Key('data-source-detail-remove')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-detail-remove')));
    await tester.pumpAndSettle();
    expect(find.text('卸载数据源？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('data-source-detail-remove-confirm')));
    await tester.pumpAndSettle();
    expect(gateway.uninstalledPluginIds, <String>['org.example.installed']);
    expect(find.text('已卸载“已安装数据源”。'), findsOneWidget);
  });

  testWidgets('explains when only the original installation artifact remains', (WidgetTester tester) async {
    if (!Platform.isWindows && !Platform.isMacOS) return;
    final gateway = _DirectoryGateway(_installedConnection, directoryKind: PluginCodeDirectoryKind.archive, archiveFiles: 1);
    await tester.pumpWidget(_host(gateway, 'org.example.installed'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('data-source-detail-open-directory')), 200, scrollable: find.byType(Scrollable));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('data-source-detail-open-directory')));
    await tester.pumpAndSettle();
    expect(find.text('打开原始安装包文件夹'), findsOneWidget);
    await tester.tap(find.byKey(const Key('data-source-detail-open-directory')));
    await tester.pumpAndSettle();

    expect(gateway.openedPluginIds, <String>['org.example.installed']);
    expect(find.textContaining('已打开原始安装包文件夹'), findsOneWidget);
  });

  testWidgets('uses the Runtime icon URL on the secondary detail page', (WidgetTester tester) async {
    final gateway = _DirectoryGateway(_iconConnection);
    await tester.pumpWidget(_host(gateway, 'org.example.with-icon'));
    await tester.pumpAndSettle();

    final Image image = tester.widget<Image>(find.byKey(const Key('source-icon-network-org.example.with-icon')));
    expect(tester.getSize(find.byKey(const Key('data-source-detail-icon'))), const Size.square(AppSpacing.dataSourceManagementMarkExtent));
    expect(
      image.image,
      isA<NetworkImage>().having((NetworkImage provider) => provider.url, 'url', 'http://127.0.0.1:1/v1/plugin-icon/detail-test-token'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows audio and video kinds on the source detail page', (WidgetTester tester) async {
    final gateway = _DirectoryGateway(_mediaConnection);
    await tester.pumpWidget(_host(gateway, 'org.example.media'));
    await tester.pumpAndSettle();

    expect(find.text('音频 · 视频'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (url, available) in [('https://example.org/books', true), ('file:///books', false), ('https://bad host/', false)]) {
    testWidgets('unavailable source limits preview and validates its site link $url', (tester) async {
      final gateway = _DirectoryGateway(
        PluginRuntimeConnection(
          isHealthy: true,
          nodeVersion: '26.10.0',
          runtimeVersion: 'test',
          plugins: [
            PluginRuntimePlugin(
              activeVersion: '1.0.0',
              contentKinds: const ['novel'],
              displayName: '静夜书屋',
              enabled: true,
              id: 'org.example.invalid',
              name: '@example/invalid',
              pendingVersion: null,
              status: 'active',
              sourceState: 'invalid',
              sourceStateReason: '来源地址已失效。',
              sourceUrl: url,
            ),
          ],
        ),
      );
      final opened = <String>[];
      await tester.pumpWidget(
        _host(
          gateway,
          'org.example.invalid',
          onDiscoverSource: opened.add,
          onSearchSource: opened.add,
          onVerificationRequested: opened.add,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('来源地址已失效。'), findsOneWidget);
      expect(find.textContaining('检查数据源更新'), findsOneWidget);
      expect(find.byKey(const Key('data-source-detail-website')), available ? findsOneWidget : findsNothing);
      await tester.tap(find.text('浏览内容'));
      await tester.tap(find.text('站内搜索'));
      await tester.tap(find.text('检测数据源'));
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('keeps long metadata values readable on a phone-width viewport', (WidgetTester tester) async {
    const String longVersion = '3.0.3-devsync.1790432308072.adfb713d31da5bc78d6108eaa514406c343ff5dd4369f2b48d301525bb5a2964';
    final gateway = _DirectoryGateway(_longMetadataConnection);
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    String? discovery;
    String? search;
    await tester.pumpWidget(
      _host(
        gateway,
        'org.mgread.discovery-demo',
        onDiscoverSource: (id) => discovery = id,
        onSearchSource: (id) => search = id,
        onVerificationRequested: (_) {},
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await expectLater(find.byType(PluginRuntimeSourceDetailPage), matchesGoldenFile('goldens/source_detail_metadata_phone.png'));
    await tester.tap(find.text('浏览内容'));
    await tester.tap(find.text('站内搜索'));
    expect(discovery, 'org.mgread.discovery-demo');
    expect(search, discovery);
    expect(find.text(longVersion), findsNothing);
    await _showMetadata(tester);
    expect(find.text(longVersion), findsOneWidget);
    final Text version = tester.widget<Text>(find.text(longVersion));
    expect(version.maxLines, 1);
    expect(version.softWrap, isFalse);
    expect(find.text('org.mgread.discovery-demo'), findsOneWidget);
    expect(tester.getSize(find.text(longVersion)).height, lessThan(64));
    await tester.ensureVisible(find.byKey(const Key('data-source-detail-version')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-detail-version')));
    await tester.pumpAndSettle();
    final Finder completeVersion = find.byKey(const Key('data-source-detail-full-version'));
    expect(completeVersion, findsOneWidget);
    expect(tester.widget<SelectableText>(completeVersion).data, longVersion);
    expect(tester.getSize(completeVersion).height, greaterThan(tester.getSize(find.byKey(const Key('data-source-detail-version'))).height));
    expect(tester.getRect(completeVersion).right, lessThan(390));
    await tester.tap(find.text('关闭').hitTestable());
    await tester.pumpAndSettle();
    expect(completeVersion, findsNothing);
  });

  testWidgets('keeps detail actions reachable at narrow large text sizes', (WidgetTester tester) async {
    final gateway = _DirectoryGateway(_installedConnection);
    final SemanticsHandle semantics = tester.ensureSemantics();
    await _setViewport(tester, const Size(390, 900));
    try {
      await tester.pumpWidget(_host(gateway, 'org.example.installed'));
      await tester.pumpAndSettle();
      final Finder scrollable = find.byType(Scrollable);
      final Finder verify = find.byKey(const Key('data-source-detail-verify'));
      await tester.scrollUntilVisible(verify, 200, scrollable: scrollable);
      final Rect normalButton = tester.getRect(verify);
      expect(normalButton.height, greaterThanOrEqualTo(48));
      expect(tester.getRect(find.byIcon(Icons.fact_check_outlined)).center.dy, closeTo(tester.getRect(find.text('检测数据源')).center.dy, 1));

      tester.view.physicalSize = const Size(320, 900);
      await tester.pumpWidget(
        _host(gateway, 'org.example.installed', textScaler: const TextScaler.linear(2), onDiscoverSource: (_) {}, onSearchSource: (_) {}),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(verify, 200, scrollable: find.byType(Scrollable));

      for (final Key key in <Key>[const Key('data-source-detail-verify'), const Key('data-source-detail-remove')]) {
        await tester.scrollUntilVisible(find.byKey(key), 200, scrollable: find.byType(Scrollable));
        final Rect rect = tester.getRect(find.byKey(key));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(320));
        expect(rect.height, greaterThanOrEqualTo(48));
      }
      expect(find.text('检测数据源'), findsOneWidget);
      expect(find.text('卸载数据源'), findsOneWidget);
      await tester.ensureVisible(verify);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(verify).label, contains('检测搜索、发现与阅读链路'));
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });
}

Widget _host(
  _DirectoryGateway gateway,
  String pluginId, {
  ValueChanged<String>? onVerificationRequested,
  ValueChanged<String>? onDiscoverSource,
  ValueChanged<String>? onSearchSource,
  TextScaler? textScaler,
  bool tv = false,
  VoidCallback? onBack,
}) => ProviderScope(
  overrides: [
    pluginRuntimeGatewayProvider.overrideWithValue(gateway),
    pluginRuntimeConnectionProvider.overrideWith((Ref ref) async => gateway.connection),
  ],
  child: MaterialApp(
    theme: tv ? appTvTheme(AppTheme.light()) : AppTheme.light(),
    builder: (BuildContext context, Widget? child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: textScaler ?? MediaQuery.textScalerOf(context)),
      child: TvModeScope(enabled: tv, onChanged: (_) {}, child: child ?? const SizedBox.shrink()),
    ),
    home: PluginRuntimeSourceDetailPage(
      pluginId: pluginId,
      onBackRequested: onBack ?? () {},
      onVerificationRequested: onVerificationRequested,
      onDiscoverSource: onDiscoverSource,
      onSearchSource: onSearchSource,
    ),
  ),
);

Future<void> _showMetadata(WidgetTester tester) async {
  final metadata = find.byKey(const Key('data-source-detail-metadata'));
  await tester.ensureVisible(metadata);
  await tester.pumpAndSettle();
  await tester.tap(metadata);
  await tester.pumpAndSettle();
}

Future<void> _setViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pump();
}

const _developmentConnection = PluginRuntimeConnection(
  isHealthy: true,
  nodeVersion: '26.10.0',
  runtimeVersion: 'test',
  plugins: <PluginRuntimePlugin>[
    PluginRuntimePlugin(
      activeVersion: '0.1.0',
      contentKinds: <String>['novel'],
      description: '即时开发数据源插件简介。',
      displayName: '即时数据源',
      enabled: true,
      id: 'org.example.live-source',
      name: '@example/live-source',
      pendingVersion: null,
      status: 'development',
    ),
  ],
);

const _installedConnection = PluginRuntimeConnection(
  isHealthy: true,
  nodeVersion: '26.10.0',
  runtimeVersion: 'test',
  plugins: <PluginRuntimePlugin>[
    PluginRuntimePlugin(
      activeVersion: '1.0.0',
      contentKinds: <String>['novel'],
      description: '已安装数据源简介。',
      displayName: '已安装数据源',
      enabled: true,
      id: 'org.example.installed',
      name: '@example/installed',
      pendingVersion: null,
      status: 'active',
    ),
  ],
);

const _longMetadataConnection = PluginRuntimeConnection(
  isHealthy: true,
  nodeVersion: '26.10.0',
  runtimeVersion: 'test',
  plugins: <PluginRuntimePlugin>[
    PluginRuntimePlugin(
      activeVersion: '3.0.3-devsync.1790432308072.adfb713d31da5bc78d6108eaa514406c343ff5dd4369f2b48d301525bb5a2964',
      contentKinds: <String>['novel'],
      description: '长文本布局测试。',
      displayName: '发现组件演示',
      enabled: true,
      id: 'org.mgread.discovery-demo',
      name: '@mgread/discovery-demo',
      pendingVersion: null,
      status: 'active',
    ),
  ],
);

const _iconConnection = PluginRuntimeConnection(
  isHealthy: true,
  nodeVersion: '26.10.0',
  runtimeVersion: 'test',
  plugins: <PluginRuntimePlugin>[
    PluginRuntimePlugin(
      activeVersion: '1.0.0',
      contentKinds: <String>['novel'],
      description: '带图标的数据源。',
      displayName: '带图数据源',
      enabled: true,
      iconUrl: 'http://127.0.0.1:1/v1/plugin-icon/detail-test-token',
      id: 'org.example.with-icon',
      name: '@example/with-icon',
      pendingVersion: null,
      status: 'active',
    ),
  ],
);

const _mediaConnection = PluginRuntimeConnection(
  isHealthy: true,
  nodeVersion: '26.10.0',
  runtimeVersion: 'test',
  plugins: <PluginRuntimePlugin>[
    PluginRuntimePlugin(
      activeVersion: '1.0.0',
      contentKinds: <String>['audio', 'video'],
      description: '音视频数据源。',
      displayName: '音视频源',
      enabled: true,
      id: 'org.example.media',
      name: '@example/media',
      pendingVersion: null,
      status: 'active',
    ),
  ],
);

final class _DirectoryGateway implements PluginRuntimeGateway {
  _DirectoryGateway(this.connection, {this.directoryKind, this.archiveFiles = 0});

  PluginRuntimeConnection connection;
  final PluginCodeDirectoryKind? directoryKind;
  final int archiveFiles;
  final List<String> openedPluginIds = <String>[];
  final List<String> packagedPluginIds = <String>[];
  final List<String> uninstalledPluginIds = <String>[];

  @override
  Stream<RuntimeInitializationProgress> get initialization => const Stream<RuntimeInitializationProgress>.empty();

  @override
  Future<PluginInstallationSize> inspectInstallationSize({required String pluginId, required PluginInstallationSizeScope scope}) async =>
      PluginInstallationSize(
        bytes: 0,
        fileCount: scope == PluginInstallationSizeScope.archive ? archiveFiles : 0,
        pluginId: pluginId,
        scope: scope,
        version: 'test',
      );

  @override
  Future<PluginRuntimeConnection> inspect() async => connection;

  @override
  Future<bool> importLocalPlugin() async => false;

  @override
  Future<String?> packageDevelopmentPlugin({required String pluginId}) async {
    packagedPluginIds.add(pluginId);
    return '$pluginId-0.1.0.mgplugin.js';
  }

  @override
  Future<PluginCodeDirectoryKind> openCodeDirectory({required String pluginId}) async {
    openedPluginIds.add(pluginId);
    return directoryKind ??
        (connection.plugins.single.status == 'development' ? PluginCodeDirectoryKind.development : PluginCodeDirectoryKind.installed);
  }

  @override
  Future<void> openRuntimePrivateDirectory() async {}

  @override
  Future<PluginRuntimeDebugHttp> setDebugHttpEnabled(bool enabled) async => const PluginRuntimeDebugHttp.disabled();

  @override
  Future<PluginRuntimeDebugHttp> inspectDebugHttp() async => const PluginRuntimeDebugHttp.disabled();

  @override
  Future<bool> selectDevelopmentDirectory() async => false;

  @override
  Future<void> setEnabled({required String pluginId, required bool enabled}) async {}

  @override
  Future<void> uninstall({required String pluginId}) async {
    uninstalledPluginIds.add(pluginId);
    connection = PluginRuntimeConnection(
      isHealthy: connection.isHealthy,
      nodeVersion: connection.nodeVersion,
      runtimeVersion: connection.runtimeVersion,
      plugins: connection.plugins.where((source) => source.id != pluginId).toList(),
    );
  }

  @override
  Future<void> uninstallAll() async {}

  @override
  Future<void> controlSourceWebView({
    required String pluginId,
    required String pluginName,
    required PluginWebViewDebugAction action,
  }) async {}
}
