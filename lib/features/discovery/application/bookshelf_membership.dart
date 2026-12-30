import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A small source identity projection used to answer bookshelf questions without
/// querying persistence for every search or discovery row.
final class BookshelfMembershipEntry {
  const BookshelfMembershipEntry({required this.itemId, required this.pluginId, required this.title, this.remoteContentId});

  final String itemId;
  final String pluginId;
  final String title;
  final String? remoteContentId;

  String get key => bookshelfMembershipKey(pluginId: pluginId, title: title, remoteContentId: remoteContentId);
}

abstract interface class BookshelfMembershipLoader {
  Future<Iterable<BookshelfMembershipEntry>> load();
}

final class EmptyBookshelfMembershipLoader implements BookshelfMembershipLoader {
  const EmptyBookshelfMembershipLoader();

  @override
  Future<Iterable<BookshelfMembershipEntry>> load() async => const <BookshelfMembershipEntry>[];
}

final bookshelfMembershipLoaderProvider = Provider<BookshelfMembershipLoader>((Ref ref) => const EmptyBookshelfMembershipLoader());

final class BookshelfMembershipState {
  const BookshelfMembershipState({required this.entriesByKey, required this.isLoaded});

  const BookshelfMembershipState.initial() : entriesByKey = const <String, BookshelfMembershipEntry>{}, isLoaded = false;

  final Map<String, BookshelfMembershipEntry> entriesByKey;
  final bool isLoaded;

  bool contains({required String pluginId, required String title, String? remoteContentId}) =>
      entry(pluginId: pluginId, title: title, remoteContentId: remoteContentId) != null;

  BookshelfMembershipEntry? entry({required String pluginId, required String title, String? remoteContentId}) {
    if (remoteContentId != null) {
      final exact = entriesByKey[bookshelfMembershipKey(pluginId: pluginId, title: title, remoteContentId: remoteContentId)];
      if (exact != null) return exact;
    }
    // Only projections without a remote identity use the legacy title key.
    // Two identified books may have exactly the same title in the same source.
    return entriesByKey[bookshelfMembershipKey(pluginId: pluginId, title: title)];
  }
}

/// Process-scoped O(1) bookshelf membership index shared by search, discovery
/// and source details. Loading is one bounded-paged pass, never one query per
/// result row.
final bookshelfMembershipProvider = NotifierProvider<BookshelfMembershipController, BookshelfMembershipState>(
  BookshelfMembershipController.new,
);

class BookshelfMembershipController extends Notifier<BookshelfMembershipState> {
  late BookshelfMembershipLoader _loader;
  int _generation = 0;
  bool _disposed = false;
  Future<void>? _loadFuture;
  final Map<String, BookshelfMembershipEntry> _optimisticAdded = <String, BookshelfMembershipEntry>{};
  final Set<String> _optimisticRemoved = <String>{};
  final Set<String> _removedDuringLoad = <String>{};

  @override
  BookshelfMembershipState build() {
    _loader = ref.watch(bookshelfMembershipLoaderProvider);
    ref.onDispose(() => _disposed = true);
    scheduleMicrotask(() => unawaited(_startLoad()));
    return const BookshelfMembershipState.initial();
  }

  final Map<String, Future<void>> _mutations = {};

  /// Serializes add/remove intents for the same source book across pages.
  Future<void> mutate(String key, Future<void> Function() operation) {
    final previous = _mutations[key];
    late final Future<void> task;
    task =
        (() async {
          if (previous != null) {
            try {
              await previous;
            } on Object {
              /* Allow retry after rollback. */
            }
          }
          if (_disposed) throw StateError('Bookshelf membership is disposed.');
          await operation();
        })().whenComplete(() {
          if (identical(_mutations[key], task)) _mutations.remove(key);
        });
    _mutations[key] = task;
    return task;
  }

  bool contains({required String pluginId, required String title, String? remoteContentId}) =>
      state.contains(pluginId: pluginId, title: title, remoteContentId: remoteContentId);

  Future<bool> containsWhenReady({required String pluginId, required String title, String? remoteContentId}) async {
    if (!state.isLoaded) await reload();
    return contains(pluginId: pluginId, title: title, remoteContentId: remoteContentId);
  }

  Future<BookshelfMembershipEntry?> entryWhenReady({required String pluginId, required String title, String? remoteContentId}) async {
    if (!state.isLoaded) await reload();
    return state.entry(pluginId: pluginId, title: title, remoteContentId: remoteContentId);
  }

  /// Open details immediately see the reader's durable save without another SQL read.
  void markAdded({required String itemId, required String pluginId, required String title, String? remoteContentId}) {
    if (_disposed) return;
    _removedDuringLoad.remove(itemId);
    final entry = BookshelfMembershipEntry(itemId: itemId, pluginId: pluginId, title: title, remoteContentId: remoteContentId);
    final key = entry.key;
    _optimisticAdded[key] = entry;
    _optimisticRemoved.remove(key);
    state = BookshelfMembershipState(
      entriesByKey: <String, BookshelfMembershipEntry>{...state.entriesByKey, key: entry},
      isLoaded: state.isLoaded,
    );
  }

  /// The library screen can remove a book before its membership projection has
  /// loaded. Filter that in-flight snapshot by local ID, including private books.
  void markRemovedByItemId(String itemId) {
    if (_disposed) return;
    if (_loadFuture != null) _removedDuringLoad.add(itemId);
    final entry = state.entriesByKey.values.where((book) => book.itemId == itemId).firstOrNull;
    if (entry != null) markRemoved(entry);
  }

  /// Hides one known shelf item immediately while its durable deletion runs.
  void markRemoved(BookshelfMembershipEntry entry) {
    if (_disposed) return;
    final key = entry.key;
    _optimisticAdded.remove(key);
    _optimisticRemoved.add(key);
    state = BookshelfMembershipState(
      entriesByKey: <String, BookshelfMembershipEntry>{...state.entriesByKey}..remove(key),
      isLoaded: state.isLoaded,
    );
  }

  Future<void> reload() {
    return _startLoad();
  }

  Future<void> _startLoad() {
    final inFlight = _loadFuture;
    if (inFlight != null) return inFlight;
    final generation = ++_generation;
    final future = _load(generation);
    _loadFuture = future;
    future.whenComplete(() {
      if (identical(_loadFuture, future)) {
        _loadFuture = null;
        _removedDuringLoad.clear();
      }
    });
    return future;
  }

  Future<void> _load(int generation) async {
    try {
      final entries = await _loader.load();
      if (_disposed || generation != _generation) return;
      final entriesByKey = <String, BookshelfMembershipEntry>{
        for (final entry in entries)
          if (!_removedDuringLoad.contains(entry.itemId) && !_optimisticRemoved.contains(entry.key)) entry.key: entry,
        ..._optimisticAdded,
      };
      state = BookshelfMembershipState(entriesByKey: Map<String, BookshelfMembershipEntry>.unmodifiable(entriesByKey), isLoaded: true);
    } on Object {
      // Membership is optional display state. Keep the last known projection
      // and allow the app to remain usable if the local read is unavailable.
    }
  }
}

String bookshelfMembershipKey({required String pluginId, required String title, String? remoteContentId}) {
  final key = remoteContentId == null ? 'title:${_normalizeBookTitle(title)}' : 'id:$remoteContentId';
  return '${pluginId.trim()}\u001f$key';
}

String _normalizeBookTitle(String title) => title.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
