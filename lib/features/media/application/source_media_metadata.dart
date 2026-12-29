/// One work's source metadata, owned by one player adapter. Replacing this
/// object on selection changes isolates late responses from the active work.
/// Neither playback resources nor player state belong in this cache.
library;

import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/features/plugins/application/source_content_gateway.dart';

final class SourceMediaMetadata {
  SourceMediaMetadata({
    required this.contentId,
    required this.gateway,
    required this.pluginId,
    PluginContentDetail? initialDetail,
    PluginChaptersResult? initialCatalog,
  }) {
    if (initialDetail != null && initialDetail.summary.id == contentId) {
      _detail = Future.value(initialDetail);
      if (initialCatalog != null) _catalog = Future.value(initialCatalog);
    }
  }

  final String contentId;
  final SourceContentGateway gateway;
  final String pluginId;
  Future<PluginContentDetail>? _detail;
  Future<PluginChaptersResult>? _catalog;

  // Every waiter handles the same source failure at its own player boundary.
  // Future.sync also makes synchronous gateway failures retryable.
  Future<PluginContentDetail> get detail =>
      _detail ??= Future.sync(() => gateway.getDetail(pluginId: pluginId, id: contentId)).onError<Object>((error, stack) {
        _detail = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<PluginChaptersResult> get catalog =>
      _catalog ??= Future.sync(() => gateway.getChapters(pluginId: pluginId, id: contentId)).onError<Object>((error, stack) {
        _catalog = null;
        Error.throwWithStackTrace(error, stack);
      });
}
