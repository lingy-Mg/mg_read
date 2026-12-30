import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/reader/application/chapter_cache_task_controller.dart';
import 'package:mg_read/features/reader/presentation/chapter_cache_task_bar.dart';
import 'package:mg_read/shared/presentation/app_navigation_activity.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';

class _WindowGateway implements PluginRuntimeGateway {
  final opened = <(String, String, PluginWebViewDebugAction)>[];
  final shown = Completer<void>();

  @override
  Future<void> controlSourceWebView({required String pluginId, required String pluginName, required PluginWebViewDebugAction action}) {
    opened.add((pluginId, pluginName, action));
    return shown.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('cache controls yield to tabs, sheets and the keyboard without losing a running job', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final task = container.read(chapterCacheTaskControllerProvider.notifier);
    final gate = Completer<ChapterCacheItemResult>();
    final tabs = <AppNavigationDestination>[];
    var cancelled = 0;
    late BuildContext home;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          navigatorObservers: [container.read(appNavigationActivityProvider)],
          builder: (_, child) => Stack(fit: StackFit.expand, children: [child!, const ChapterCacheTaskBar()]),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                home = context;
                return const SizedBox.shrink();
              },
            ),
            bottomNavigationBar: AppBottomNavigation(selected: AppNavigationDestination.home, onSelected: tabs.add),
          ),
        ),
      ),
    );
    void start() => task.start(
      bookTitle: '同一本书',
      total: 24,
      concurrency: 1,
      delay: Duration.zero,
      verificationSource: (pluginId: 'test', pluginName: '来源'),
      cacheChapter: (_) => gate.future,
      onCancel: () => cancelled++,
    );
    start();
    await tester.pumpAndSettle();
    await tester.tap(find.text('发现').hitTestable());
    expect(tabs, [AppNavigationDestination.discover]);
    await tester.tap(find.byTooltip('收起缓存进度'));
    await tester.pumpAndSettle();
    final expand = find.byKey(const Key('global-chapter-cache-expand'));
    expect(expand.hitTestable(), findsOneWidget);
    final result = showModalBottomSheet<bool>(
      context: home,
      builder: (ctx) => TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('完成选择')),
    );
    await tester.pumpAndSettle();
    expect(expand, findsNothing);
    await tester.tap(find.text('完成选择').hitTestable());
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(expand.hitTestable(), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 310);
    await tester.pumpAndSettle();
    expect(expand, findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(find.text('同一本书'), findsOneWidget);
    await tester.tap(find.byTooltip('收起缓存进度'));
    await tester.pumpAndSettle();
    expect(cancelled, 0);
    start();
    await tester.pumpAndSettle();
    expect(cancelled, 1);
    expect(find.text('同一本书'), findsOneWidget);
    await tester.tap(find.byTooltip('收起缓存进度'));
    await tester.pumpAndSettle();
    gate.complete(ChapterCacheItemResult.interactionRequired);
    await tester.pumpAndSettle();
    expect(find.text('去验证').hitTestable(), findsOneWidget);
    expect(find.text('继续').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('停止并关闭缓存任务'));
    await tester.pumpAndSettle();
    expect(cancelled, 2);
    expect(container.read(chapterCacheTaskControllerProvider), isNull);
  });

  testWidgets('one manual retry resumes the blocked chapters and a paused job can be cancelled', (tester) async {
    final gateway = _WindowGateway();
    final container = ProviderContainer(overrides: [pluginRuntimeGatewayProvider.overrideWithValue(gateway)]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ChapterCacheTaskBar())),
      ),
    );
    final controller = container.read(chapterCacheTaskControllerProvider.notifier);
    final started = <int>[];
    var blocked = true;
    var cancelled = 0;
    void start() {
      controller.start(
        bookTitle: '需验证',
        verificationSource: (pluginId: 'org.test.source', pluginName: '测试来源'),
        total: 3,
        concurrency: 2,
        delay: Duration.zero,
        onCancel: () => cancelled++,
        cacheChapter: (index) async {
          started.add(index);
          return blocked ? ChapterCacheItemResult.interactionRequired : ChapterCacheItemResult.downloaded;
        },
      );
    }

    start();
    await tester.pumpAndSettle();
    expect(started, [0, 1]);
    expect(find.textContaining('已暂停'), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
    expect(gateway.opened, isEmpty);
    await tester.tap(find.byTooltip('去验证'));
    await tester.pump();
    await controller.showVerification();
    expect(gateway.opened, [('org.test.source', '测试来源', PluginWebViewDebugAction.show)]);
    gateway.shown.complete();
    await tester.pumpAndSettle();
    expect(started, [0, 1]);
    blocked = false;
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(started, [0, 1, 0, 1, 2]);
    expect(container.read(chapterCacheTaskControllerProvider)?.cached, 3);
    expect(container.read(chapterCacheTaskControllerProvider)?.failed, 0);

    blocked = true;
    start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('global-chapter-cache-close')));
    await tester.pumpAndSettle();
    expect(cancelled, 1);
    expect(started.length, 7);
    expect(container.read(chapterCacheTaskControllerProvider), isNull);
  });

  test('runs only the selected concurrency and reports completed progress', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(chapterCacheTaskControllerProvider.notifier);
    final gates = <int, Completer<void>>{};
    var active = 0;
    var maxActive = 0;

    controller.start(
      bookTitle: '并发测试书',
      total: 4,
      concurrency: 2,
      delay: Duration.zero,
      cacheChapter: (int index) async {
        active += 1;
        maxActive = active > maxActive ? active : maxActive;
        final gate = gates[index] = Completer<void>();
        await gate.future;
        active -= 1;
        return ChapterCacheItemResult.downloaded;
      },
    );
    await _flush();
    expect(gates.keys, <int>{0, 1});
    expect(maxActive, 2);

    gates[0]!.complete();
    gates[1]!.complete();
    await _flush();
    expect(gates.keys, <int>{0, 1, 2, 3});
    gates[2]!.complete();
    gates[3]!.complete();
    await _flush();

    final state = container.read(chapterCacheTaskControllerProvider);
    expect(state?.status, ChapterCacheTaskStatus.completed);
    expect(state?.cached, 4);
    expect(state?.failed, 0);
    expect(state?.progress, 1);
  });

  test('closing the task stops scheduling later chapters', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(chapterCacheTaskControllerProvider.notifier);
    final first = Completer<void>();
    final started = <int>[];

    controller.start(
      bookTitle: '取消测试书',
      total: 3,
      concurrency: 1,
      delay: Duration.zero,
      cacheChapter: (int index) async {
        started.add(index);
        if (index == 0) await first.future;
        return ChapterCacheItemResult.downloaded;
      },
    );
    await _flush();
    controller.cancelAndDismiss();
    first.complete();
    await _flush();

    expect(started, <int>[0]);
    expect(container.read(chapterCacheTaskControllerProvider), isNull);
  });

  test('applies the selected delay before one worker starts another chapter', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(chapterCacheTaskControllerProvider.notifier);
    final started = <int>[];

    controller.start(
      bookTitle: '延迟测试书',
      total: 2,
      concurrency: 1,
      delay: const Duration(milliseconds: 40),
      cacheChapter: (int index) async {
        started.add(index);
        return ChapterCacheItemResult.downloaded;
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(started, <int>[0]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await _flush();

    expect(started, <int>[0, 1]);
    expect(container.read(chapterCacheTaskControllerProvider)?.status, ChapterCacheTaskStatus.completed);
  });

  test('already cached chapters skip the selected delay', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(chapterCacheTaskControllerProvider.notifier);
    final started = <int>[];

    controller.start(
      bookTitle: '跳过缓存测试书',
      total: 2,
      concurrency: 1,
      delay: const Duration(seconds: 1),
      cacheChapter: (int index) async {
        started.add(index);
        return ChapterCacheItemResult.alreadyCached;
      },
    );
    await _flush();

    expect(started, <int>[0, 1]);
    expect(container.read(chapterCacheTaskControllerProvider)?.status, ChapterCacheTaskStatus.completed);
  });

  testWidgets('global bar renders progress and its close action cancels the task', (WidgetTester tester) async {
    late ChapterCacheTaskController controller;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: (BuildContext context, Widget? child) => Consumer(
            builder: (BuildContext context, WidgetRef ref, Widget? _) {
              controller = ref.read(chapterCacheTaskControllerProvider.notifier);
              return Stack(fit: StackFit.expand, children: <Widget>[child ?? const SizedBox.shrink(), const ChapterCacheTaskBar()]);
            },
          ),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                key: const ValueKey<String>('open-second-route'),
                onPressed: () =>
                    Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('第二个页面')))),
                child: const Text('打开页面'),
              ),
            ),
          ),
        ),
      ),
    );
    final gate = Completer<void>();
    controller.start(
      bookTitle: '全局任务测试书',
      total: 2,
      concurrency: 1,
      delay: Duration.zero,
      cacheChapter: (_) async {
        await gate.future;
        return ChapterCacheItemResult.downloaded;
      },
    );
    await tester.pump();

    expect(find.byKey(const ValueKey<String>('global-chapter-cache-task-bar')), findsOneWidget);
    expect(find.text('全局任务测试书'), findsOneWidget);
    expect(find.textContaining('缓存进度 0/2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('open-second-route')));
    await tester.pumpAndSettle();
    expect(find.text('第二个页面'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('global-chapter-cache-task-bar')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('global-chapter-cache-close')));
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('global-chapter-cache-task-bar')), findsNothing);
    gate.complete();
  });
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}
