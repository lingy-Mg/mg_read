/// Recovers posters for downloads created without local cover data.
/// The source lookup is shared across visible episodes of the same title.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import '../../../shared/presentation/widgets/async_book_cover_loader.dart';

final sourceVideoDownloadCoverProvider = FutureProvider.autoDispose.family<List<int>?, ({String pluginId, String contentId})>((
  ref,
  content,
) async {
  final loader = ref.watch(bookCoverBytesLoaderProvider);
  if (loader is EmptyBookCoverBytesLoader) return null;
  try {
    final gateway = ref.watch(sourceContentGatewayProvider);
    final summary = (await gateway.getDetail(pluginId: content.pluginId, id: content.contentId)).summary;
    if (summary.coverBytes case final bytes? when bytes.isNotEmpty) return bytes;
    final uri = summary.coverUrl;
    if (uri == null || !ref.mounted) return null;
    final sources = await ref.read(availablePluginSourcesProvider.future);
    final source = sources.where((source) => source.id == content.pluginId).firstOrNull;
    if (source == null || !ref.mounted) return null;
    final request = BookCoverRequest(
      pluginId: content.pluginId,
      pluginVersion: source.pluginVersion,
      remoteContentId: content.contentId,
      coverUrl: uri,
    );
    return BookCoverMemoryCache.peek(request) ?? await loader.resolve(request);
  } on Object {
    // The download remains usable when its original source is offline or gone.
    return null;
  }
});
