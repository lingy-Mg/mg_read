/// Exercises user consent, selection identity and cancellation without P2P.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/media/application/source_video_cache.dart';
import 'package:mg_read/features/media/application/torrent_video_playback.dart';
import 'package:mg_read/features/media/application/torrent_video_session.dart';
import 'package:mg_read/features/media/presentation/source_video_downloads_page.dart';
import 'package:mg_read/features/network_proxy/application/network_proxy_settings.dart';
import 'package:mg_read/features/media/application/torrent_video_catalog.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import '../../../core/settings/settings_testkit.dart';

const _magnet = 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567';
const _episode = TorrentVideoFile(index: 8, path: 'season/episode2.mkv', size: 1024);
const _next = TorrentVideoFile(index: 3, path: 'season/episode10.mkv', size: 2048);

void main() {
  testWidgets('a late paste cannot erase an edited magnet or start a connection before consent', (tester) async {
    final response = Completer<Object?>();
    final channel = tester.binding.defaultBinaryMessenger;
    channel.setMockMethodCallHandler(SystemChannels.platform, (call) async => call.method == 'Clipboard.getData' ? response.future : null);
    addTearDown(() => channel.setMockMethodCallHandler(SystemChannels.platform, null));
    final session = _Session([_episode]);
    await _show(tester, () => session);
    await tester.tap(_action('粘贴'));
    await tester.enterText(find.byType(EditableText), _magnet);
    response.complete({'text': 'old text'});
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, _magnet);
    expect(session.magnet, isNull);
    await _tap(tester, '同意并打开');
    expect(session.magnet, _magnet);
    await _tap(tester, '取消');
  });

  testWidgets('a season can be searched and cleared without changing the chosen file or starting playback', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final files = [for (var i = 1; i <= 24; i++) TorrentVideoFile(index: 100 + i, path: '剧集/Episode-$i.mp4', size: 1024)];
    TorrentVideoFile? chosen;
    await _show(
      tester,
      () => _Session(files),
      onCache: (_, _, file) async {
        chosen = file;
      },
      onPlay: (_, _, _) async => fail('Download must not start playback'),
    );
    await _tap(tester, '同意并打开');
    expect(find.textContaining('请粘贴 magnet:'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), _magnet);
    await tester.pumpAndSettle();
    await _tap(tester, '同意并打开');
    tester.view.viewInsets = const FakeViewPadding(bottom: 316);
    await tester.pumpAndSettle();
    final searchPosition = tester.getTopLeft(find.byType(EditableText));
    await tester.enterText(find.byType(EditableText), 'nothing');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(EditableText)), searchPosition);
    expect(find.text('没有匹配的视频'), findsOneWidget);
    await tester.tap(_action('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.text(files.first.name), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'episode-23');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(EditableText)), searchPosition);
    expect(find.text('Episode-23.mp4'), findsOneWidget);
    await tester.tap(_action('提前缓存'));
    await tester.pumpAndSettle();
    expect(chosen, same(files[22]));
  });

  test('live limits follow the session and enabling a video proxy closes direct traffic', () async {
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    final container = ProviderContainer(overrides: [appSettingsProvider.overrideWithValue(settings)]);
    addTearDown(container.dispose);
    final cache = container.read(sourceVideoCacheProvider);
    final session = _Session([_episode]);
    cache.configureTorrentSession(session);
    await settings.set(AppSettingKeys.torrentUpKiB, 726);
    cache.applyTorrentNetworkSettings();
    expect(session.limits?.$2, 726);
    expect(session.closed, isFalse);
    await saveNetworkProxySettings(
      settings,
      NetworkProxySettings(protocol: NetworkProxyProtocol.http, host: '127.0.0.1', port: 9000, enabled: {NetworkProxyTraffic.video: true}),
    );
    await container.pump();
    expect(session.closed, isTrue);
    expect(() => cache.configureTorrentSession(_Session([])), throwsA(isA<SourceVideoCacheException>()));
  });

  testWidgets('automatic saving is opt-in and shared across manual and source imports', (tester) async {
    final store = FakeSettingsStore();
    final settings = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    await _show(tester, () => _Session([_episode]), settings: settings);
    expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, '自动保存完整视频')).value, isFalse);
    await tester.ensureVisible(find.text('自动保存完整视频'));
    await _tap(tester, '自动保存完整视频');
    expect(settings.get(AppSettingKeys.videoTorrentAutoDownload), isTrue);
    await _tap(tester, '取消');
    final reopened = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    await reopened.initialize();
    addTearDown(reopened.close);
    await _show(tester, () => _Session([_episode]), settings: reopened, source: (magnet: _magnet, title: 'test'));
    expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, '自动保存完整视频')).value, isTrue);
    await _tap(tester, '取消');
  });

  testWidgets('source release resolves only after consent and always asks for a file', (tester) async {
    const id = 'btih:0123456789abcdef0123456789abcdef01234567';
    final entry = PluginChapterSummary(
      id: id,
      title: '全季 1080p',
      order: 0,
      url: null,
      volumeTitle: null,
      wordCount: null,
      updatedAt: null,
      isLocked: false,
      attributes: const [],
    );
    final catalog = PluginChaptersResult(
      pluginId: 'test',
      sourceName: 'test',
      items: [entry],
      groups: [
        PluginMediaGroup(id: 'mgread.btih.v1', title: '磁力资源', order: 0, episodes: [entry]),
      ],
    );
    expect(catalog.torrentRelease('$id&tr=untrusted'), isNull);
    expect(catalog.torrentRelease('btih:ffffffffffffffffffffffffffffffffffffffff'), isNull);
    final pending = Completer<void>();
    final session = _Session([_next], pending: pending);
    TorrentVideoFile? selected;
    await _show(
      tester,
      () => session,
      source: catalog.torrentRelease(id),
      onPlay: (_, _, file) async {
        selected = file;
      },
    );
    expect(find.byType(EditableText), findsNothing);
    expect(find.text('全季 1080p'), findsOneWidget);
    expect(session.magnet, isNull);
    await _tap(tester, '使用公共 Tracker 加速');
    expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, '使用公共 Tracker 加速')).value, isFalse);
    await _tap(tester, '同意并打开');
    expect(session.magnet, _magnet);
    expect(find.textContaining('正在查找节点'), findsOneWidget);
    pending.complete();
    await tester.pumpAndSettle();
    expect(selected, isNull);
    await _tap(tester, 'episode10.mkv');
    expect(selected, same(_next));
    expect(session.closed, isTrue);
  });

  testWidgets('magnet waits for consent and owns its session through playback', (tester) async {
    final session = _Session([_episode]);
    final exit = Completer<void>();
    TorrentVideoFile? selected;
    await _show(
      tester,
      () => session,
      onPlay: (_, _, file) async {
        selected = file;
        await exit.future;
      },
    );
    await tester.enterText(find.byType(EditableText), '  $_magnet  ');
    expect(find.textContaining('IP 地址'), findsOneWidget);
    expect(session.magnet, isNull);
    await _tap(tester, '同意并打开');
    expect(session.magnet, _magnet);
    expect(selected, isNull);
    expect(_action('提前缓存'), findsOneWidget);
    await _tap(tester, 'episode2.mkv');
    expect(selected, same(_episode));
    expect(session.closed, isFalse);
    exit.complete();
    await tester.pumpAndSettle();
    expect(session.closed, isTrue);
  });

  testWidgets('a single-file magnet can be cached on a narrow screen without starting the player or enabling auto-save', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    await settings.set(AppSettingKeys.torrentDownKiB, 500);
    await settings.set(AppSettingKeys.torrentUpKiB, 30);
    await settings.set(AppSettingKeys.torrentPeers, 32);
    const file = TorrentVideoFile(index: 9, path: 'season/a-very-long-file-name-that-does-not-fit-on-one-line.1080p.mkv', size: 8 << 30);
    final session = _Session([file]);
    final queued = Completer<void>();
    var plays = 0;
    final selections = <TorrentVideoFile>[];
    await _show(
      tester,
      () => session,
      settings: settings,
      onPlay: (_, _, _) async {
        plays++;
      },
      onCache: (_, active, selected) async {
        expect(active, same(session));
        selections.add(selected);
        await queued.future;
      },
    );
    expect(find.textContaining('自动续传'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), _magnet);
    expect(session.limits, isNull);
    await _tap(tester, '同意并打开');
    expect(session.limits, (500, 30, 32));
    expect(selections, isEmpty);
    expect(find.textContaining('8.0 GB'), findsOneWidget);
    await tester.tap(_action('提前缓存'));
    await tester.pumpAndSettle();
    expect(selections, [file]);
    expect(find.text('选择视频（1）'), findsNothing);
    expect(session.closed, isFalse);
    queued.complete();
    await tester.pumpAndSettle();
    expect(plays, 0);
    expect(session.closed, isTrue);
    expect(settings.get(AppSettingKeys.videoTorrentAutoDownload), isFalse);
    expect(find.textContaining('已加入「视频下载」'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pre-caching a torrent sends only the selected original index and reports a rejected enqueue', (tester) async {
    final session = _Session([_episode, _next]);
    final indices = <int>[];
    var plays = 0;
    await _show(
      tester,
      () => session,
      pick: () async => LocalImportInput(fileName: 'show.torrent', openRead: () => Stream.value([1, 2])),
      onPlay: (_, _, _) async {
        plays++;
      },
      onCache: (_, _, selected) async {
        indices.add(selected.index);
        throw const SourceVideoCacheException('无法保存缓存任务。');
      },
    );
    await _tap(tester, '选择 .torrent 文件');
    await _tap(tester, '同意并打开');
    expect(_action('提前缓存'), findsNWidgets(2));
    await tester.tap(_action('提前缓存').last);
    await tester.pumpAndSettle();
    expect(plays, 0);
    expect(indices, [_next.index]);
    expect(session.closed, isTrue);
    expect(find.text('无法保存缓存任务。'), findsOneWidget);
  });

  testWidgets('torrent picker streams bytes and returns the selected original file index', (tester) async {
    final session = _Session([_episode, _next]);
    int? selected;
    await _show(
      tester,
      () => session,
      pick: () async => LocalImportInput(
        fileName: 'season.TORRENT',
        openRead: () => Stream.fromIterable([
          [1, 2],
          [3, 4],
        ]),
      ),
      onPlay: (_, _, file) async {
        selected = file.index;
      },
    );
    await _tap(tester, '选择 .torrent 文件');
    expect(find.text('season.TORRENT'), findsOneWidget);
    expect(session.bytes, isNull);
    await _tap(tester, '同意并打开');
    expect(session.bytes, [1, 2, 3, 4]);
    expect(selected, isNull);
    expect(find.text('episode2.mkv'), findsOneWidget);
    await _tap(tester, 'episode10.mkv');
    expect(selected, 3);
    expect(session.closed, isTrue);
  });

  testWidgets('a cancelled metadata request cannot open the player after the dialog leaves', (tester) async {
    final pending = Completer<void>();
    final session = _Session([_episode], pending: pending);
    var played = false;
    await _show(
      tester,
      () => session,
      onPlay: (_, _, _) async {
        played = true;
      },
    );
    await tester.enterText(find.byType(EditableText), _magnet);
    await _tap(tester, '同意并打开');
    expect(find.textContaining('正在查找节点'), findsOneWidget);
    session.stats.value = const TorrentVideoStats(peers: 2);
    await tester.pump();
    expect(find.textContaining('已连接 2 个节点'), findsOneWidget);
    await _tap(tester, '取消');
    expect(session.closed, isTrue);
    pending.complete();
    await tester.pumpAndSettle();
    expect(played, isFalse);
    expect(find.text('打开'), findsOneWidget);
  });

  testWidgets('rejects oversized bytes even if the picker misreports length', (tester) async {
    var opened = false;
    var readPastLimit = false;
    var streamClosed = false;
    Stream<List<int>> read() async* {
      try {
        yield Uint8List(8 * 1024 * 1024);
        yield [1];
        readPastLimit = true;
        yield [2];
      } finally {
        streamClosed = true;
      }
    }

    await _show(tester, () {
      opened = true;
      return _Session([]);
    }, pick: () async => LocalImportInput(fileName: 'large.torrent', bytes: 1, openRead: read));
    await _tap(tester, '选择 .torrent 文件');
    expect(streamClosed, isTrue);
    expect(readPastLimit, isFalse);
    expect(find.textContaining('8 MB'), findsOneWidget);
    expect(opened, isFalse);
    await _tap(tester, '取消');
  });

  testWidgets('empty result closes the failed session and permits retry', (tester) async {
    final first = _Session([]);
    final second = _Session([_episode]);
    final sessions = [first, second];
    var played = false;
    await _show(
      tester,
      () => sessions.removeAt(0),
      onPlay: (_, _, _) async {
        played = true;
      },
    );
    await tester.enterText(find.byType(EditableText), _magnet);
    await _tap(tester, '同意并打开');
    expect(find.textContaining('没有可播放的视频'), findsOneWidget);
    expect(first.closed, isTrue);
    await _tap(tester, '重试');
    expect(second.magnet, _magnet);
    expect(played, isFalse);
    await _tap(tester, 'episode2.mkv');
    expect(played, isTrue);
    expect(second.closed, isTrue);
  });

  testWidgets('enabled video proxy prevents opening a direct P2P session', (tester) async {
    await _show(
      tester,
      () => _Session([]),
      proxy: NetworkProxySettings(
        protocol: NetworkProxyProtocol.http,
        host: '127.0.0.1',
        port: 9000,
        enabled: {NetworkProxyTraffic.video: true},
      ),
    );
    expect(find.textContaining('未发起连接'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
  });
}

Future<void> _show(
  WidgetTester tester,
  TorrentVideoSession Function() create, {
  SourceTorrentVideoPlay? onPlay,
  Future<void> Function(SourceVideoCache, TorrentVideoSession, TorrentVideoFile) onCache = cacheTorrentVideo,
  ({String magnet, String title})? source,
  Future<LocalImportInput?> Function()? pick,
  NetworkProxySettings? proxy,
  AppSettingsManager? settings,
}) async {
  if (settings == null) {
    settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appSettingsProvider.overrideWithValue(settings),
        networkProxySettingsProvider.overrideWithValue(proxy ?? NetworkProxySettings.defaults),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showTorrentVideoImport(
                context,
                source: source,
                createSession: create,
                pickTorrent: pick,
                onCache: onCache,
                onPlay: onPlay ?? (_, _, _) async {},
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, '打开');
}

Finder _action(String label) => find.byWidgetPredicate((widget) => widget is IconButton && widget.tooltip == label);

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

class _Session extends Fake implements TorrentVideoSession {
  _Session(this.files, {this.pending});
  @override
  final List<TorrentVideoFile> files;
  @override
  final ValueNotifier<TorrentVideoStats> stats = ValueNotifier(const TorrentVideoStats());
  final Completer<void>? pending;
  String? magnet;
  Uint8List? bytes;
  bool closed = false;
  final _stopped = Completer<void>();
  @override
  Future<void> get stopped => _stopped.future;
  @override
  void stopForProxy() => unawaited(close());
  (int, int, int)? limits;

  @override
  void configureNetwork({required int downKiB, required int upKiB, required int peers}) {
    expect(magnet, isNull);
    expect(bytes, isNull);
    limits = (downKiB, upKiB, peers);
  }

  @override
  Future<void> openMagnet(String magnet) async {
    this.magnet = magnet;
    await pending?.future;
  }

  @override
  Future<void> openTorrent(Uint8List bytes) async {
    this.bytes = bytes;
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!_stopped.isCompleted) _stopped.complete();
  }
}
