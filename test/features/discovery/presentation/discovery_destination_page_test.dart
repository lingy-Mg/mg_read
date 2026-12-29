/// Discovery failure presentation keeps a human-readable cause, next step and diagnostic context.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/discovery/application/discovery_page_controller.dart';
import 'package:mg_read/features/discovery/application/discovery_page_state.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/discovery_destination_page.dart';

void main() {
  testWidgets('shows a safe Runtime startup cause, next step, and stable code', (tester) async {
    _RuntimeStartupFailureDiscoveryPageController.retryCount = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [discoveryPageControllerProvider.overrideWith(_RuntimeStartupFailureDiscoveryPageController.new)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: DiscoveryDestinationPage(onDestinationRequested: (_) {}),
        ),
      ),
    );

    expect(find.textContaining('Runtime 启动参数无效或与当前应用版本不兼容。'), findsOneWidget);
    final message = tester.widget<Text>(find.textContaining('Runtime 启动参数无效或与当前应用版本不兼容。'));
    expect(find.byKey(const Key('discovery-failure')), findsOneWidget);
    expect(find.byKey(const Key('theme-mode-toggle')), findsNothing);
    expect(message.data, contains('稳定错误码：runtime_start_failed'));
    expect(find.textContaining('更新或重新安装应用后重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    expect(_RuntimeStartupFailureDiscoveryPageController.retryCount, 1);
  });

  testWidgets('explains a cancelled discovery request and gives a safe next step', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [discoveryPageControllerProvider.overrideWith(_CancelledDiscoveryPageController.new)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: DiscoveryDestinationPage(onDestinationRequested: (_) {}),
        ),
      ),
    );

    expect(find.text('已取消本次发现加载'), findsOneWidget);
    expect(find.textContaining('调用阶段：发现内容加载（source.discover.v1）'), findsOneWidget);
    expect(find.textContaining('请求在获得内容前被新的页面操作中止。'), findsOneWidget);
    expect(find.textContaining('停留在当前页后点“刷新”。'), findsOneWidget);
    expect(
      find.textContaining('诊断位置：pluginId=org.mgread.jinpai-video / capability=source.discover.v1 / runtime.invocation'),
      findsOneWidget,
    );
    expect(find.text('稳定错误码：cancelled'), findsOneWidget);
  });
}

final class _CancelledDiscoveryPageController extends DiscoveryPageController {
  @override
  DiscoveryPageState build() => DiscoveryPageState.failure(
    sources: <PluginSourceDescriptor>[
      PluginSourceDescriptor(
        id: 'org.mgread.jinpai-video',
        displayName: '金牌影院',
        contentKinds: const <PluginContentKind>[PluginContentKind.video],
      ),
    ],
    selectedSourceId: 'org.mgread.jinpai-video',
    error: AppError.fromCode(
      AppErrorCode.cancelled,
      detail: 'The plugin request was cancelled.',
      location: 'pluginId=org.mgread.jinpai-video / capability=source.discover.v1 / runtime.invocation',
    ),
    canNavigateBack: false,
    navigationDepth: 0,
    target: null,
    previousResult: null,
  );
}

final class _RuntimeStartupFailureDiscoveryPageController extends DiscoveryPageController {
  static int retryCount = 0;

  @override
  Future<void> retry() async {
    retryCount += 1;
  }

  @override
  DiscoveryPageState build() => DiscoveryPageState.failure(
    sources: const <PluginSourceDescriptor>[],
    selectedSourceId: null,
    error: AppError.fromCode(
      AppErrorCode.runtimeStartFailed,
      detail: 'Runtime 启动参数无效或与当前应用版本不兼容。',
      location: 'capability=plugins.list.v1 / runtime.startup',
    ),
    canNavigateBack: false,
    navigationDepth: 0,
    target: null,
    previousResult: null,
  );
}
