/// App owned callback wiring for launching source backed reader and player sessions.
///
/// The app layer owns navigation and Runtime resources; presentation features
/// receive only their typed launch callbacks. Library item identity is kept on
/// persisted media callbacks and cover bytes stay attached to reader launches.
library;

import 'package:flutter/material.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/shared/presentation/app_navigation_activity.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_saver.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/application/library_reader_launcher.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/presentation/reader_destination_page.dart';

import 'package:mg_read/features/media/application/source_audio_player_launcher.dart';
import 'package:mg_read/features/media/application/source_video_player_launcher.dart';

/// Creates the app's standard launch callbacks for one route context.
final class AppSourceLaunchCallbacks {
  AppSourceLaunchCallbacks(this.context, {required this.navigatorKey});

  final BuildContext context;
  final GlobalKey<NavigatorState> navigatorKey;

  /// Push immediately. The route owns preparation, retry and cancellation,
  /// while adding to the shelf keeps the live reader and its anchor intact.
  Future<void> bookChapter({
    required PluginSourceDescriptor source,
    required bool resume,
    required PluginContentDetail detail,
    required PluginChaptersResult firstCatalogPage,
    required PluginChapterSummary chapter,
    required List<int>? entryCoverBytes,
  }) async {
    if (!context.mounted) return;
    final navigator = navigatorKey.currentState;
    if (navigator == null) throw StateError('The application navigator is not ready.');
    final container = ProviderScope.containerOf(context, listen: false);
    final launcher = container.read(libraryReaderLauncherProvider);
    final saver = container.read(discoveryBookshelfSaverProvider);
    Future<ReaderLaunchRequest> prepare() async {
      if (launcher is! SourceReaderLauncher) throw StateError('Persistent source reading is unavailable.');
      return launcher.launchSource(
        book: sourceBookRequest(source, detail),
        catalog: firstCatalogPage,
        entry: SourceReaderEntry(
          chapterId: resume ? null : chapter.id,
          coverBytes: entryCoverBytes ?? detail.summary.coverBytes,
          onAddToBookshelf: (_) => saver.save(source: source, detail: detail, catalog: firstCatalogPage),
        ),
      );
    }

    await navigator.push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: appContentSessionRouteName),
        builder: (_) => ReaderDestinationPage.fromSource(prepareSource: prepare),
      ),
    );
  }

  Future<void> audioChapter({
    required PluginContentDetail detail,
    required PluginChaptersResult firstCatalogPage,
    required PluginChapterSummary chapter,
    required String pluginVersion,
    String? libraryItemId,
  }) {
    if (!context.mounted) return Future<void>.value();
    final navigator = navigatorKey.currentState;
    if (navigator == null) return Future<void>.error(StateError('The application navigator is not ready.'));
    return openTransientSourceAudioPlayer(
      context,
      navigator: navigator,
      detail: detail,
      firstCatalogPage: firstCatalogPage,
      chapter: chapter,
      pluginVersion: pluginVersion,
      libraryItemId: libraryItemId,
    );
  }

  Future<void> videoEpisode({
    required PluginContentDetail detail,
    required PluginChaptersResult firstCatalogPage,
    required PluginChapterSummary chapter,
    String? libraryItemId,
  }) async {
    if (!context.mounted) return Future<void>.value();
    final navigator = navigatorKey.currentState;
    if (navigator == null) return Future<void>.error(StateError('The application navigator is not ready.'));
    return openTransientSourceVideoPlayer(
      context,
      navigator: navigator,
      detail: detail,
      firstCatalogPage: firstCatalogPage,
      chapter: chapter,
      libraryItemId: libraryItemId,
    );
  }
}
