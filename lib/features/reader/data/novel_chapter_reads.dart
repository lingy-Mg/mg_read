/// Coordinates shelf novel reads from prefetch, navigation and downloads.
/// Only outstanding work is shared. Content Library owns durable bodies.
library;

import 'dart:async';

import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/content_limits.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/data/novel_chapter_request.dart';

typedef _Key = ({String shelf, String plugin, String version, String book, String chapter});

/// Reading may proceed as soon as [content] is validated. Download progress
/// must await [persistence], including when a different caller started the IO.
typedef NovelChapterRead = ({PluginChapterContent content, Future<void> persistence, bool fromDisk});

final class _Read {
  _Read(PluginInvocationPriority priority) : owner = PluginInvocationCancellation(priority: priority);

  final PluginInvocationCancellation owner;
  final result = Completer<NovelChapterRead>();
  Future<void>? writing;
  int subscribers = 0;
}

final class NovelChapterReads {
  NovelChapterReads._(this._library, this._gateway);

  // A replaced library or gateway must not inherit another runtime's work.
  static final _libraries = Expando<Expando<NovelChapterReads>>();
  static NovelChapterReads forLibrary(ContentLibrary library, SourceContentGateway gateway) {
    final gateways = _libraries[library] ??= Expando<NovelChapterReads>();
    return gateways[gateway] ??= NovelChapterReads._(library, gateway);
  }

  final ContentLibrary _library;
  final SourceContentGateway _gateway;
  final Map<_Key, _Read> _active = {};

  _Key _key(LibraryItem item, String chapterId) {
    final source = item.source;
    return (shelf: item.id.value, plugin: source.pluginId, version: source.pluginVersion, book: source.remoteContentId, chapter: chapterId);
  }

  bool isLoading(LibraryItem item, String chapterId) => _active.containsKey(_key(item, chapterId));

  // Promotion can record a newer plugin version for a previously retained
  // book. Do not invalidate that open session. A shelf read still stops on
  // removal, and a different source, work or local ID always fences writes.
  bool _sameSource(LibraryItem? item, _Key key, LibraryItem original) {
    if (item == null || item.kind != ContentKind.novel || item.id.value != key.shelf) return false;
    final source = item.source;
    if (source.pluginId != key.plugin || source.remoteContentId != key.book) return false;
    if (original.isOnShelf != item.isOnShelf) return item.isOnShelf;
    return source.pluginVersion == key.version;
  }

  Future<NovelChapterRead> load(
    LibraryItem item,
    String chapterId, {
    PluginInvocationCancellation? subscriber,
    Future<int>? catalogReady,
    bool refresh = false,
  }) async {
    if (subscriber?.isCancelled == true) throw cancelledChapterRequest;
    final key = _key(item, chapterId);
    final priority = subscriber?.priority ?? PluginInvocationPriority.foreground;
    final previous = _active[key];
    final start = previous == null || refresh;
    final read = start ? _Read(priority) : previous;
    if (start) {
      _active[key] = read;
      // A refresh never attaches to an older body. If its write has already
      // started, finish that write before taking the new entry version.
      previous?.owner.cancel();
    }
    read.subscribers++;
    read.owner.promote(priority);
    var released = false;
    void release() {
      if (released) return;
      released = true;
      if (--read.subscribers == 0 && !read.result.isCompleted) {
        if (identical(_active[key], read)) _active.remove(key);
        read.owner.cancel();
      }
    }

    final stopped = Completer<NovelChapterRead>();
    final unlisten = subscriber?.onCancel(() {
      release();
      stopped.completeError(cancelledChapterRequest);
    });
    final unpromote = subscriber?.onPromote(() => read.owner.promote(subscriber.priority));
    try {
      if (start) {
        unawaited(_run(key, read, item, catalogReady, refresh, previous?.writing));
      }
      final ready = catalogReady != null && !start ? (read.result.future, catalogReady).wait.then((both) => both.$1) : read.result.future;
      return await Future.any([ready, stopped.future]).timeout(const Duration(seconds: ContentLimits.contentTimeoutSeconds));
    } finally {
      unlisten?.call();
      unpromote?.call();
      release();
    }
  }

  Future<void> _run(_Key key, _Read read, LibraryItem item, Future<int>? catalogReady, bool refresh, Future<void>? priorWrite) async {
    void checkCurrent() {
      if (read.owner.isCancelled || !identical(_active[key], read)) throw cancelledChapterRequest;
    }

    Future<PluginChapterContent> fetch() => requestNovelChapter(
      () => _gateway.getContent(pluginId: key.plugin, id: key.book, chapterId: key.chapter),
      gateway: _gateway,
      owner: read.owner,
    );

    try {
      if (priorWrite != null) {
        try {
          await priorWrite;
        } on Object {
          // A forced refresh is still allowed after a failed cache write.
        }
      }
      checkCurrent();
      PluginChapterContent? content;
      if (catalogReady != null) {
        // First opening a book overlaps catalog commit with the network read.
        final results = await Future.wait<Object>([catalogReady, fetch()], eagerError: true);
        content = results.last as PluginChapterContent;
      }
      final session = await _library.openNovelReaderSession(item.id);
      if (session == null || !_sameSource(session.item, key, item)) throw cancelledChapterRequest;
      final entry = await session.itemByRemoteIdentity(key.chapter);
      if (entry == null) throw cancelledChapterRequest;
      checkCurrent();
      if (!refresh && entry.contentReference != null) {
        final cached = await session.readContent(entry);
        checkCurrent();
        if (cached is NovelChapterContent) {
          read.result.complete((
            content: PluginChapterContent(
              pluginId: key.plugin,
              sourceName: item.sourceName ?? '书架缓存',
              contentKind: PluginContentKind.novel,
              chapterId: key.chapter,
              title: entry.title,
              updatedAt: null,
              text: cached.text,
              pages: const [],
            ),
            persistence: Future<void>.value(),
            fromDisk: true,
          ));
          return;
        }
      }
      if (content == null) {
        content = await fetch();
        // Shelf removal may retain the catalog and its cached content. Do not
        // let an in-flight request keep populating it after a source change.
        if (!_sameSource(await _library.getLibraryItem(item.id), key, item)) throw cancelledChapterRequest;
      }
      checkCurrent();
      if (content.pluginId != key.plugin ||
          content.chapterId != key.chapter ||
          content.contentKind != PluginContentKind.novel ||
          content.text == null ||
          content.text!.isEmpty) {
        throw StateError('Unexpected novel chapter response.');
      }
      // Compare against the captured row/version so removed or replaced
      // chapters cannot receive an older network response.
      final persistence = session.refreshChapter(entry: entry, text: content.text!);
      read.writing = persistence;
      read.result.complete((content: content, persistence: persistence, fromDisk: false));
      await persistence;
    } on Object catch (error, stack) {
      // A persistence failure is reported on its own Future. A reader may
      // already be displaying the validated text by this point.
      if (!read.result.isCompleted) {
        read.owner.cancel();
        read.result.completeError(error, stack);
      }
    } finally {
      if (identical(_active[key], read)) _active.remove(key);
    }
  }
}
