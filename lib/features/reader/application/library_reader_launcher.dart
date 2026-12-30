import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';

/// Resolves a shelf item's stable identifier into a host-owned reader session.
abstract interface class LibraryReaderLauncher {
  /// Builds the data source and state store required by the reader plugin.
  Future<ReaderLaunchRequest> launch(String libraryItemId);
}

/// Resolves a source identity before launching the same durable reader used
/// by the shelf. The detail page has already loaded the catalog.
abstract interface class SourceReaderLauncher implements LibraryReaderLauncher {
  Future<ReaderLaunchRequest> launchSource({
    required BookshelfAddRequest book,
    required PluginChaptersResult catalog,
    required SourceReaderEntry entry,
  });
}

/// Composition port. The app bootstrap supplies the persistent implementation.
final libraryReaderLauncherProvider = Provider<LibraryReaderLauncher>((Ref ref) => const _UnavailableLibraryReaderLauncher());

final class _UnavailableLibraryReaderLauncher implements LibraryReaderLauncher {
  const _UnavailableLibraryReaderLauncher();

  @override
  Future<ReaderLaunchRequest> launch(String libraryItemId) =>
      Future<ReaderLaunchRequest>.error(StateError('Persistent bookshelf reading is unavailable.'));
}
