/// 全局当前源只由发现选择和可用列表决定。读取账号或导航不会触发发现首页请求。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'discovery_source_selection_store.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';

final restoredSourceIdProvider = FutureProvider<String?>((ref) async {
  try {
    return await ref.watch(discoverySourceSelectionStoreProvider).load();
  } on Object {
    return null;
  }
});

final activeSourceChoiceProvider = NotifierProvider<ActiveSourceChoice, String?>(ActiveSourceChoice.new);

final class ActiveSourceChoice extends Notifier<String?> {
  @override
  String? build() => null;

  // Publish before persistence so a pending disk write cannot keep the previous
  // account visible. Persisted selection is only consulted until the first choice.
  void select(String id) => state = id;
}

PluginSourceDescriptor? resolveActiveSource(List<PluginSourceDescriptor> sources, String? id) =>
    sources.where((s) => s.id == id).firstOrNull ?? sources.firstOrNull;

final activeSourceProvider = Provider<PluginSourceDescriptor?>((ref) {
  final sources = ref.watch(availablePluginSourcesProvider).asData?.value;
  if (sources == null || sources.isEmpty) return null;
  final current = ref.watch(activeSourceChoiceProvider);
  if (current != null) return resolveActiveSource(sources, current);
  final saved = ref.watch(restoredSourceIdProvider).asData;
  return saved == null ? null : resolveActiveSource(sources, saved.value);
});
