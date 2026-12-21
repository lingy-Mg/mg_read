/// Manual update presentation. Installation only follows an
/// explicit confirmation and uses Runtime's existing exclusive import lifecycle.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/features/app_update/application/update_check_result.dart';
import '../application/plugin_runtime_connection.dart';
import '../application/source_collection_import.dart';
import '../application/source_plugin_transfer_gateway.dart';
import '../application/source_update_coordinator.dart';
import 'source_collection_import_sheet.dart';
import 'source_management_tv.dart';

Future<void> checkSourceUpdates(BuildContext context, WidgetRef ref) async {
  while (true) {
    if (!context.mounted || ref.read(pluginRuntimeSourceManagementBusyProvider)) return;
    final failure = await _runSourceUpdates(context, ref);
    if (failure == null || !context.mounted) return;
    final retry = await showSourceManagementDialog<bool>(
      context: context,
      builder: (dialogContext) => SourceManagementDialog(
        title: const Text('无法完成数据源更新'),
        content: Text(failure),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('关闭')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('重新检查')),
        ],
      ),
    );
    if (retry != true) return;
  }
}

Future<void> offerSourceUpdates(BuildContext context, WidgetRef ref, List<SourceCollectionCandidate> updates) async {
  final failure = await _runSourceUpdates(context, ref, offeredUpdates: updates);
  if (failure != null && context.mounted) {
    ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(failure)));
  }
}

Future<String?> _runSourceUpdates(BuildContext context, WidgetRef ref, {List<SourceCollectionCandidate>? offeredUpdates}) async {
  if (ref.read(pluginRuntimeSourceManagementBusyProvider)) return null;
  final importer = ref.read(pluginRuntimeSourceImportProvider.notifier);
  final gateway = ref.read(sourcePluginTransferGatewayProvider);
  var updates = offeredUpdates;
  String? failure;
  try {
    final results = await importer.importSourceCollection(() async {
      if (updates == null) {
        final result = await ref.read(sourceUpdateCoordinatorProvider).check(force: true);
        if (!context.mounted) return null;
        if (result.status != UpdateCheckStatus.available) {
          if (result.status == UpdateCheckStatus.failed) {
            failure = result.message;
          } else {
            ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(result.message)));
          }
          return null;
        }
        updates = result.value!;
      }
      if (!context.mounted || !await showSourceUpdatesConfirmationDialog(context, updates!) || !context.mounted) return null;
      final selection = sourceCollectionSelection(updates!, {for (final item in updates!) item.plugin.id});
      if (selection == null) return null;
      return gateway.importArtifacts(selection.artifacts, forceUpgradePluginIds: selection.forceUpgradePluginIds);
    }, initialMessage: updates == null ? '正在检查数据源更新' : '正在准备数据源更新');
    if (context.mounted && results != null) {
      final connection = await ref.read(pluginRuntimeConnectionProvider.future);
      if (!context.mounted) return null;
      await showSourceCollectionImportResults(
        context,
        results,
        updates!,
        onlineRepository: true,
        updating: true,
        pendingPluginIds: {
          for (final plugin in connection.plugins)
            if (plugin.pendingVersion != null) plugin.id,
        },
      );
    }
  } on Object {
    return '数据源更新失败，请稍后重试。';
  }
  return failure;
}
