/// 数据源安装流程：选择方式、预览覆盖、执行安装与统一结果反馈。
/// IO 通过应用层端口执行；异步返回需检查页面生命周期，TV 完成后恢复添加入口焦点。
part of 'plugin_runtime_status_page.dart';

extension _DataSourceImportFlow on _DataSourceContentState {
  Future<void> _importDataSource({bool online = false}) async {
    if (ref.read(pluginRuntimeSourceManagementBusyProvider)) return;
    if (!TvModeScope.isEnabled(context)) FocusScope.of(context).unfocus();
    final choice = online
        ? DataSourceImportChoice.onlineRepository
        : await showDataSourceImportSheet(context, localOnly: !TvModeScope.isEnabled(context));
    if (!mounted || choice == null || ref.read(pluginRuntimeSourceManagementBusyProvider)) {
      return;
    }
    try {
      while (mounted && !ref.read(pluginRuntimeSourceManagementBusyProvider)) {
        if (await _runImport(choice)) break;
      }
    } finally {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && TvModeScope.isEnabled(context) && ModalRoute.isCurrentOf(context) != false) requestTvFocus(_addFocus);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  // True closes the flow. False repeats the same import choice after an explicit retry.
  Future<bool> _runImport(DataSourceImportChoice choice) async {
    try {
      final useOnlineRepository = choice == DataSourceImportChoice.onlineRepository;
      if (choice == DataSourceImportChoice.collection || useOnlineRepository) {
        if (!supportsSourceCollectionImport) return true;
        List<SourceCollectionCandidate>? candidates;
        final results = await ref.read(pluginRuntimeSourceImportProvider.notifier).importSourceCollection(() async {
          final collection = useOnlineRepository
              ? await ref.read(onlineSourceCatalogServiceProvider).loadCatalog()
              : await ref.read(sourceCollectionImportServiceProvider).pickCollection();
          if (collection == null || !mounted) return null;
          final plan = await ref.read(sourcePluginTransferGatewayProvider).plan(<PluginTransferArtifact>[
            for (final item in collection.plugins) item.artifact,
          ]);
          final connection = await ref.read(pluginRuntimeConnectionProvider.future);
          candidates = planSourceCollection(collection: collection, plan: plan, installed: connection.plugins);
          if (!mounted) return null;
          final selection = await showSourceCollectionImportSheet(context, candidates!, onlineRepository: useOnlineRepository);
          if (selection == null || !mounted) return null;
          return ref
              .read(sourcePluginTransferGatewayProvider)
              .importArtifacts(selection.artifacts, forceUpgradePluginIds: selection.forceUpgradePluginIds);
        }, initialMessage: useOnlineRepository ? '正在获取在线数据源' : '正在准备数据源合集');
        if (!mounted || results == null) return true;
        await showSourceCollectionImportResults(
          context,
          results,
          candidates ?? const <SourceCollectionCandidate>[],
          onlineRepository: useOnlineRepository,
        );
      } else {
        final imported = await ref
            .read(pluginRuntimeSourceImportProvider.notifier)
            .importLocalPlugin(native: choice == DataSourceImportChoice.native);
        if (!mounted || !imported) return true;
        ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('数据源已添加。')));
      }
    } on Object catch (error) {
      if (!mounted) return true;
      if (choice == DataSourceImportChoice.collection || choice == DataSourceImportChoice.onlineRepository) {
        final retry = await showSourceManagementDialog<bool>(
          context: context,
          builder: (dialogContext) => SourceManagementDialog(
            title: Text(choice == DataSourceImportChoice.onlineRepository ? '暂时无法打开在线仓库' : '数据源合集无法导入'),
            content: SelectableText(
              error is SourceCollectionImportException
                  ? error.message
                  : choice == DataSourceImportChoice.onlineRepository
                  ? '请检查网络连接后重试。'
                  : '未能导入这份合集，请检查文件后重试。',
            ),
            actions: <Widget>[
              TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('关闭')),
              FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('重试')),
            ],
          ),
        );
        return retry != true;
      } else {
        await showPluginImportErrorDialog(context, error);
      }
    }
    return true;
  }
}
