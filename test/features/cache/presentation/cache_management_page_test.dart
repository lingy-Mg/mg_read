/// 统一缓存管理页组件测试。
///
/// 职责：
/// - 验证缓存分类、真实用量投影和封面/漫画正文图片清理交互。
///
/// 注意：
/// - 使用窄网关替身，不访问 Runtime、Content Library 或文件系统。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/cache/application/cover_cache_manager.dart';
import 'package:mg_read/features/cache/application/database_cache_manager.dart';
import 'package:mg_read/features/cache/presentation/cache_management_page.dart';
import 'package:mg_read/features/plugins/application/plugin_cache_manager.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';

import '../../../support/visual_evidence.dart';

part 'cache_visual_golden_part.dart';

void main() {
  testWidgets('separates source, cover, and manga-image caches', (tester) async {
    final coverGateway = _CoverCacheGateway();
    final mangaImageGateway = _MangaImageCacheGateway();
    final databaseGateway = _DatabaseCacheGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          coverCacheGatewayProvider.overrideWithValue(coverGateway),
          mangaImageCacheGatewayProvider.overrideWithValue(mangaImageGateway),
          databaseCacheGatewayProvider.overrideWithValue(databaseGateway),
          pluginCacheGatewayProvider.overrideWithValue(const _PluginCacheGateway()),
          pluginRuntimeConnectionProvider.overrideWith(
            (ref) async => const PluginRuntimeConnection(
              isHealthy: true,
              nodeVersion: '26.10.0',
              runtimeVersion: 'test',
              plugins: <PluginRuntimePlugin>[
                PluginRuntimePlugin(
                  activeVersion: '1.0.0',
                  contentKinds: <String>['novel'],
                  displayName: '测试数据源',
                  enabled: true,
                  id: 'org.mgread.fixture',
                  name: 'fixture',
                  pendingVersion: null,
                  status: 'active',
                ),
              ],
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: CacheManagementPage(onBackRequested: () {}, onDestinationRequested: (AppNavigationDestination _) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('缓存管理'), findsOneWidget);
    expect(find.byKey(const Key('cache-management-overview')), findsOneWidget);
    expect(find.text('数据源网页与文件缓存'), findsOneWidget);
    expect(find.text('13.5 KB'), findsOneWidget);
    expect(find.text('1.5 KB'), findsOneWidget);
    expect(find.text('测试数据源'), findsNothing);
    await tester.tap(find.byKey(const Key('cache-source-details')));
    await tester.pumpAndSettle();
    expect(find.text('测试数据源'), findsOneWidget);
    await tester.tap(find.byKey(const Key('plugin-cache-clear-org.mgread.fixture')));
    await tester.pumpAndSettle();
    expect(find.text('清理 测试数据源 的缓存？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plugin-cache-back')));
    await tester.pumpAndSettle();
    expect(find.text('13.5 KB'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('数据库缓存'), 240, scrollable: find.byType(Scrollable));
    expect(find.text('数据库缓存'), findsOneWidget);
    expect(find.byKey(const Key('database-cache-clear')), findsNothing);
    expect(databaseGateway.inspectCalls, 1);
    await tester.scrollUntilVisible(find.text('封面缓存'), 240, scrollable: find.byType(Scrollable));
    expect(find.text('封面缓存'), findsOneWidget);
    expect(find.text('4.0 KB'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('漫画正文图片缓存'), 240, scrollable: find.byType(Scrollable));
    expect(find.text('漫画正文图片缓存'), findsOneWidget);
    expect(find.text('8.0 KB'), findsOneWidget);
    expect(find.text('漫画甲'), findsNothing);
    await tester.tap(find.byKey(const Key('manga-image-cache-details')));
    await tester.pumpAndSettle();
    expect(find.text('各漫画缓存'), findsOneWidget);
    expect(find.text('漫画甲'), findsOneWidget);
    expect(find.text('漫画乙'), findsOneWidget);
    expect(find.text('旧版缓存（无法归属）'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('manga-image-cache-entry-manga-a')), matching: find.text('6.0 KB')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('cover-cache-clear')));
    await tester.tap(find.byKey(const Key('cover-cache-clear')));
    await tester.pumpAndSettle();
    expect(find.text('清理封面缓存？'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cover-cache-confirm')));
    await tester.pumpAndSettle();

    expect(coverGateway.clearCalls, 1);
    expect(find.text('封面缓存已清理完成。'), findsOneWidget);
    expect(find.text('9.5 KB'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('manga-image-cache-clear')));
    await tester.tap(find.byKey(const Key('manga-image-cache-clear')));
    await tester.pumpAndSettle();
    expect(find.text('清理漫画正文图片缓存？'), findsOneWidget);
    expect(find.textContaining('书架、章节目录、阅读进度和书签都会保留'), findsOneWidget);

    await tester.tap(find.byKey(const Key('manga-image-cache-confirm')));
    await tester.pumpAndSettle();

    expect(mangaImageGateway.clearCalls, 1);
    expect(find.text('漫画正文图片缓存已清理完成。'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cache-management-overview')), matching: find.text('1.5 KB')), findsOneWidget);
    expect(find.byKey(const Key('manga-image-cache-unattributed')), findsNothing);
    expect(find.byKey(const Key('manga-image-cache-entry-manga-a')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('database-cache-details')));
    await tester.tap(find.byKey(const Key('database-cache-details')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('database-cache-clear')));
    await tester.tap(find.byKey(const Key('database-cache-clear')));
    await tester.pumpAndSettle();
    expect(find.text('清理数据库缓存？'), findsOneWidget);
    expect(find.textContaining('移出书架后保留的内容不会受到影响'), findsOneWidget);
    await tester.tap(find.byKey(const Key('database-cache-confirm')));
    await tester.pumpAndSettle();
    expect(databaseGateway.clearCalls, 1);
    expect(find.textContaining('数据库缓存已清理'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('database-cache-compact')));
    await tester.tap(find.byKey(const Key('database-cache-compact')));
    await tester.pumpAndSettle();
    expect(find.text('压缩数据库？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('database-cache-compact-confirm')));
    await tester.pumpAndSettle();
    expect(databaseGateway.compactCalls, 1);
    expect(find.textContaining('数据库压缩完成'), findsOneWidget);
  });

  testWidgets('retries manga-image cache usage after an initial failure', (tester) async {
    final mangaImageGateway = _RetryingMangaImageCacheGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          coverCacheGatewayProvider.overrideWithValue(_CoverCacheGateway()),
          mangaImageCacheGatewayProvider.overrideWithValue(mangaImageGateway),
          databaseCacheGatewayProvider.overrideWithValue(_DatabaseCacheGateway()),
          pluginCacheGatewayProvider.overrideWithValue(const _PluginCacheGateway()),
          pluginRuntimeConnectionProvider.overrideWith(
            (ref) async => const PluginRuntimeConnection(
              isHealthy: true,
              nodeVersion: '26.10.0',
              runtimeVersion: 'test',
              plugins: <PluginRuntimePlugin>[],
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: CacheManagementPage(onBackRequested: () {}, onDestinationRequested: (AppNavigationDestination _) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.byKey(const Key('manga-image-cache-retry')), 240, scrollable: find.byType(Scrollable));
    expect(find.text('漫画正文图片缓存信息暂不可用。'), findsOneWidget);
    expect(find.text('部分用量未能读取'), findsOneWidget);
    await tester.tap(find.byKey(const Key('manga-image-cache-retry')));
    await tester.pumpAndSettle();

    expect(mangaImageGateway.usageCalls, 2);
    expect(find.text('2.0 KB'), findsOneWidget);
    expect(find.text('6.0 KB'), findsOneWidget);
  });

  testWidgets('automatically scans database cache and retries a failed scan', (tester) async {
    final databaseGateway = _RetryingDatabaseCacheGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          coverCacheGatewayProvider.overrideWithValue(_CoverCacheGateway()),
          mangaImageCacheGatewayProvider.overrideWithValue(_MangaImageCacheGateway()),
          databaseCacheGatewayProvider.overrideWithValue(databaseGateway),
          pluginCacheGatewayProvider.overrideWithValue(const _PluginCacheGateway()),
          pluginRuntimeConnectionProvider.overrideWith(
            (ref) async => const PluginRuntimeConnection(
              isHealthy: true,
              nodeVersion: '26.10.0',
              runtimeVersion: 'test',
              plugins: <PluginRuntimePlugin>[],
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: CacheManagementPage(onBackRequested: () {}, onDestinationRequested: (AppNavigationDestination _) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('数据库缓存信息暂不可用。'), 240, scrollable: find.byType(Scrollable));
    expect(databaseGateway.inspectCalls, 1);
    await tester.tap(find.byKey(const Key('database-cache-retry')));
    await tester.pumpAndSettle();

    expect(databaseGateway.inspectCalls, 2);
    expect(find.text('可整理 128 B 的闲置正文'), findsOneWidget);
  });

  testWidgets('renders the cache page before the database scan completes', (tester) async {
    final databaseGateway = _GatedDatabaseCacheGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseCacheGatewayProvider.overrideWithValue(databaseGateway),
          pluginCacheGatewayProvider.overrideWithValue(const _PluginCacheGateway()),
          pluginRuntimeConnectionProvider.overrideWith(
            (ref) async => const PluginRuntimeConnection(
              isHealthy: true,
              nodeVersion: '26.10.0',
              runtimeVersion: 'test',
              plugins: <PluginRuntimePlugin>[],
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: CacheManagementPage(onBackRequested: () {}, onDestinationRequested: (AppNavigationDestination _) {}),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('缓存管理'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('正在扫描可清理的数据库缓存…'), 240, scrollable: find.byType(Scrollable));
    expect(databaseGateway.inspectCalls, 1);

    databaseGateway.complete();
    await tester.pumpAndSettle();
    expect(find.text('暂无可整理的正文'), findsOneWidget);
  });
  testWidgets('bulk cleanup is cancelable and never includes database space or unselected images', (tester) async {
    final covers = _CoverCacheGateway(), manga = _MangaImageCacheGateway(), database = _DatabaseCacheGateway();
    await tester.pumpWidget(_cachePreview(covers: covers, manga: manga, database: database));
    await tester.pumpAndSettle();
    expect(find.text('12.0 KB'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cache-choose')));
    await tester.pumpAndSettle();
    expect(find.text('清理 12.0 KB'), findsOneWidget);
    expect(find.byKey(const Key('cache-choose-sources')), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(covers.clearCalls + manga.clearCalls, 0);
    await tester.tap(find.byKey(const Key('cache-choose')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cache-choose-manga')));
    await tester.pumpAndSettle();
    expect(find.text('清理 4.0 KB'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cache-choose-covers')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('cache-choose-confirm'))).onPressed, isNull);
    await tester.tap(find.byKey(const Key('cache-choose-covers')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cache-choose-confirm')));
    await tester.pumpAndSettle();
    expect(covers.clearCalls, 1);
    expect(manga.clearCalls, 0);
    expect(database.clearCalls + database.compactCalls, 0);
    expect(find.descendant(of: find.byKey(const Key('cache-management-overview')), matching: find.text('8.0 KB')), findsOneWidget);
  });

  testWidgets('short TV screen keeps cancel as the first remote confirmation', (tester) async {
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final covers = _CoverCacheGateway(), manga = _MangaImageCacheGateway();
    await tester.pumpWidget(_cachePreview(tv: true, dark: true, covers: covers, manga: manga));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cache-choose')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cache-choose-confirm')), findsNothing);
    expect(covers.clearCalls + manga.clearCalls, 0);
    expect(tester.takeException(), isNull);
  });
  _registerCacheVisualGoldens();
}

final class _DatabaseCacheGateway implements DatabaseCacheGateway {
  int inspectCalls = 0;
  int clearCalls = 0;
  int compactCalls = 0;
  var _cleared = false;
  var _compacted = false;

  @override
  Future<DatabaseCacheUsage> inspect() async {
    inspectCalls++;
    return DatabaseCacheUsage(
      orphanContentObjects: _cleared ? 0 : 1,
      reclaimableContentBytes: _cleared ? 0 : 4096,
      estimatedReclaimableBytes: _cleared ? 0 : 5120,
      compactableDatabaseBytes: _compacted ? 0 : 4096,
    );
  }

  @override
  Future<DatabaseCacheCleanupResult> clearAll() async {
    clearCalls++;
    _cleared = true;
    return const DatabaseCacheCleanupResult(deletedContentObjects: 1, releasedLogicalBytes: 5120);
  }

  @override
  Future<DatabaseCacheCompactionResult> compact() async {
    compactCalls++;
    _compacted = true;
    return const DatabaseCacheCompactionResult(releasedBytes: 4096);
  }
}

final class _RetryingDatabaseCacheGateway implements DatabaseCacheGateway {
  int inspectCalls = 0;

  @override
  Future<DatabaseCacheUsage> inspect() async {
    inspectCalls++;
    if (inspectCalls == 1) throw StateError('fixture scan failure');
    return const DatabaseCacheUsage(
      orphanContentObjects: 1,
      reclaimableContentBytes: 0,
      estimatedReclaimableBytes: 128,
      compactableDatabaseBytes: 0,
    );
  }

  @override
  Future<DatabaseCacheCleanupResult> clearAll() async => const DatabaseCacheCleanupResult();

  @override
  Future<DatabaseCacheCompactionResult> compact() async => const DatabaseCacheCompactionResult();
}

final class _GatedDatabaseCacheGateway implements DatabaseCacheGateway {
  final Completer<DatabaseCacheUsage> _inspection = Completer<DatabaseCacheUsage>();
  int inspectCalls = 0;

  void complete() => _inspection.complete(const DatabaseCacheUsage.empty());

  @override
  Future<DatabaseCacheUsage> inspect() {
    inspectCalls++;
    return _inspection.future;
  }

  @override
  Future<DatabaseCacheCleanupResult> clearAll() async => const DatabaseCacheCleanupResult();

  @override
  Future<DatabaseCacheCompactionResult> compact() async => const DatabaseCacheCompactionResult();
}

final class _CoverCacheGateway implements CoverCacheGateway {
  int clearCalls = 0;

  @override
  Future<int> usageBytes() async => 4096;

  @override
  Future<int> clear() async {
    clearCalls++;
    return 4096;
  }
}

final class _MangaImageCacheGateway implements MangaImageCacheGateway {
  int clearCalls = 0;

  @override
  Future<MangaImageCacheUsage> loadUsage() async => const MangaImageCacheUsage(
    totalBytes: 8192,
    unattributedBytes: 1024,
    entries: <MangaImageCacheEntry>[
      MangaImageCacheEntry(itemId: 'manga-a', title: '漫画甲', bytes: 6144),
      MangaImageCacheEntry(itemId: 'manga-b', title: '漫画乙', bytes: 1024),
    ],
  );

  @override
  Future<int> clear() async {
    clearCalls++;
    return 8192;
  }
}

final class _RetryingMangaImageCacheGateway implements MangaImageCacheGateway {
  int usageCalls = 0;

  @override
  Future<MangaImageCacheUsage> loadUsage() async {
    usageCalls++;
    if (usageCalls == 1) throw StateError('fixture usage failure');
    return const MangaImageCacheUsage(
      totalBytes: 2048,
      entries: <MangaImageCacheEntry>[MangaImageCacheEntry(itemId: 'manga-retry', title: '重试漫画', bytes: 2048)],
    );
  }

  @override
  Future<int> clear() async => 0;
}

final class _PluginCacheGateway implements PluginCacheGateway {
  const _PluginCacheGateway();

  @override
  Future<List<PluginCacheUsage>> listUsage() async => const <PluginCacheUsage>[
    PluginCacheUsage(pluginId: 'org.mgread.fixture', bytes: 1536),
  ];

  @override
  Future<PluginCacheUsage> usageForPlugin(String pluginId) async => PluginCacheUsage(pluginId: pluginId, bytes: 1536);

  @override
  Future<PluginCacheClearResult> clearAll() async => const PluginCacheClearResult(items: <PluginCacheClearItem>[]);

  @override
  Future<PluginCacheClearResult> clearPlugin(String pluginId) async => const PluginCacheClearResult(items: <PluginCacheClearItem>[]);
}
