/// Selection and result dialogs for importing a Node source collection.
/// TV selection owns one scrollable list and a persistent confirmation footer.
/// This sheet owns transient type/R18 filters; only visible items are selectable.
/// Online R18 and unclassified legacy entries stay hidden until explicitly enabled.
/// Mobile headings scroll with filters on short screens; confirmation stays fixed.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/plugins/application/source_collection_import.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'source_management_tv.dart';

part 'source_collection_import_tv.dart';
part 'source_collection_report_tv.dart';
part 'source_collection_filters.dart';

Future<SourceCollectionSelection?> showSourceCollectionImportSheet(
  BuildContext context,
  List<SourceCollectionCandidate> candidates, {
  bool onlineRepository = false,
}) => showSourceManagementSheet<SourceCollectionSelection>(
  context: context,
  builder: (_) => _SourceCollectionSelector(candidates: candidates, onlineRepository: onlineRepository),
);

Future<bool> showSourceUpdatesConfirmationDialog(BuildContext context, List<SourceCollectionCandidate> updates) async {
  if (updates.isEmpty) return false;
  final confirmed = await showSourceManagementDialog<bool>(
    context: context,
    builder: (dialogContext) => TvModeScope.isEnabled(context)
        ? _TvSourceCollectionReview(
            title: '发现 ${updates.length} 个数据源更新',
            summary: '${updates.length} 项待更新',
            message: '确认后覆盖已安装版本。',
            icon: Icons.system_update_alt,
            rows: [
              for (final item in updates)
                (item.plugin.name, 'v${_displayVersion(item.plan.receiverVersion ?? '--')} → v${_displayVersion(item.plugin.version)}'),
            ],
            actions: [
              TvFocusable(autofocus: true, onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('暂不更新')),
              TvFocusable(
                key: const Key('source-updates-confirm-overwrite'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('确认覆盖更新'),
              ),
            ],
          )
        : SourceManagementDialog(
            title: Text('更新 ${updates.length} 个数据源？'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('确认后将覆盖已安装的版本。'),
                for (final update in updates)
                  _TransferRow(
                    name: update.plugin.name,
                    description: 'v${_displayVersion(update.plan.receiverVersion ?? '--')} → v${_displayVersion(update.plugin.version)}',
                  ),
              ],
            ),
            actions: <Widget>[
              TextButton(autofocus: true, onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('暂不更新')),
              FilledButton(
                key: const Key('source-updates-confirm-overwrite'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('确认覆盖更新'),
              ),
            ],
          ),
  );
  return confirmed == true;
}

Future<void> showSourceCollectionImportResults(
  BuildContext context,
  List<PluginTransferImportResult> results,
  List<SourceCollectionCandidate> candidates, {
  bool onlineRepository = false,
  bool updating = false,
  Set<String> pendingPluginIds = const {},
}) => showSourceManagementDialog<void>(
  context: context,
  builder: (dialogContext) {
    final failed = results.where((item) => item.status == PluginTransferImportStatus.failed).length;
    final names = <String, String>{for (final item in candidates) item.plugin.id: item.plugin.name};
    final operation = switch ((onlineRepository, updating)) {
      (true, true) => '数据源更新',
      (true, false) => '在线数据源安装',
      (false, _) => '合集导入',
    };
    final outcome = failed == 0
        ? '完成'
        : failed == results.length
        ? '失败'
        : '部分失败';
    final title = '$operation$outcome';
    if (TvModeScope.isEnabled(context)) {
      return _TvSourceCollectionReview(
        title: title,
        summary: '成功 ${results.length - failed} 项\n失败 $failed 项',
        message: pendingPluginIds.isEmpty ? '完成后可返回数据源列表。' : '部分更新已保存，重启后生效。',
        icon: failed == 0 ? Icons.check_circle_outline : Icons.error_outline,
        rows: [
          for (final result in results)
            (
              names[result.pluginId] ?? result.pluginId,
              'v${_displayVersion(result.version)} · ${result.status == PluginTransferImportStatus.installed ? (updating ? '已更新' : '已安装') : '失败或已隔离'}',
            ),
        ],
        actions: [
          TvFocusable(
            autofocus: true,
            key: const Key('tv-source-import-result-close'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('知道了'),
          ),
        ],
      );
    }
    return SourceManagementDialog(
      title: Text(title),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('成功 ${results.length - failed} 项，失败 $failed 项。'),
          if (pendingPluginIds.isNotEmpty) const Text('部分数据源已保存更新，重启后生效。'),
          for (final result in results)
            _TransferRow(
              name: names[result.pluginId] ?? result.pluginId,
              description: 'v${_displayVersion(result.version)}',
              status: result.status,
              updating: updating,
            ),
        ],
      ),
      actions: <Widget>[
        TextButton(autofocus: TvModeScope.isEnabled(context), onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('知道了')),
      ],
    );
  },
);

/// 名称单独占行，长版本号和结果可换行，操作由外层弹窗固定在底部。
class _TransferRow extends StatelessWidget {
  const _TransferRow({required this.name, required this.description, this.status, this.updating = false});

  final String name;
  final String description;
  final PluginTransferImportStatus? status;
  final bool updating;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final failed = status == PluginTransferImportStatus.failed;
    final label = switch (status) {
      PluginTransferImportStatus.installed => updating ? '已更新' : '已安装',
      PluginTransferImportStatus.failed => updating ? '更新失败或已隔离' : '安装失败或已隔离',
      null => null,
    };
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.comfortable),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.unit),
          Wrap(
            spacing: AppSpacing.compact,
            runSpacing: AppSpacing.unit,
            children: [
              Text(description, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              if (label != null)
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(color: failed ? theme.colorScheme.error : AppThemeTokens.of(context).success),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SourceCollectionSelector extends StatefulWidget {
  const _SourceCollectionSelector({required this.candidates, required this.onlineRepository});

  final List<SourceCollectionCandidate> candidates;
  final bool onlineRepository;

  @override
  State<_SourceCollectionSelector> createState() => _SourceCollectionSelectorState();
}

class _SourceCollectionSelectorState extends State<_SourceCollectionSelector> {
  _CollectionKind _kind = _CollectionKind.all;
  bool _showR18 = false;
  String _query = '';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  late final Set<String> _selectedIds = <String>{
    for (final candidate in widget.candidates)
      // 本地合集保留可导入项预选。在线安装由用户明确勾选，TV 沿用遥控器批量流程。
      if ((!widget.onlineRepository || TvModeScope.isEnabled(context)) &&
          candidate.canImport &&
          !candidate.requiresOverwriteChoice &&
          (!widget.onlineRepository || candidate.plugin.r18 == false))
        candidate.plugin.id,
  };

  List<SourceCollectionCandidate> get _visibleCandidates => widget.candidates
      .where(
        (item) =>
            (!widget.onlineRepository || _showR18 || item.plugin.r18 == false) &&
            (_kind == _CollectionKind.all || item.plugin.contentKinds.contains(_kind.name)) &&
            (_query.isEmpty || '${item.plugin.name} ${item.plugin.id}'.toLowerCase().contains(_query)),
      )
      .toList();

  void _changeFilters({_CollectionKind? kind, bool? showR18, String? query}) => setState(() {
    if (query != null) _query = query.trim().toLowerCase();
    _kind = kind ?? _kind;
    _showR18 = showR18 ?? _showR18;
    final visibleIds = _visibleCandidates.map((item) => item.plugin.id).toSet();
    _selectedIds.removeWhere((id) => !visibleIds.contains(id));
  });

  Set<String> get _importableIds => <String>{
    for (final item in _visibleCandidates)
      if (item.canImport) item.plugin.id,
  };

  @override
  Widget build(BuildContext context) {
    final visibleCandidates = _visibleCandidates;
    final filters = _CollectionFilters(
      kind: _kind,
      onKindChanged: (kind) => _changeFilters(kind: kind),
      online: widget.onlineRepository,
      showR18: _showR18,
      onR18Changed: (value) => _changeFilters(showR18: value),
    );
    if (TvModeScope.isEnabled(context)) {
      return _TvSourceCollectionSelector(
        candidates: visibleCandidates,
        online: widget.onlineRepository,
        filters: filters,
        selected: _selectedIds,
        onToggle: (id) => setState(() => _selectedIds.contains(id) ? _selectedIds.remove(id) : _selectedIds.add(id)),
        onSelectAll: _importableIds.isEmpty ? null : () => setState(() => _selectedIds.addAll(_importableIds)),
        onClear: _selectedIds.isEmpty ? null : () => setState(_selectedIds.clear),
        onSubmit: _selectedIds.isEmpty ? null : () => Navigator.of(context).pop(sourceCollectionSelection(visibleCandidates, _selectedIds)),
      );
    }
    final selectedInstalled = widget.candidates
        .where((item) => item.requiresOverwriteChoice && _selectedIds.contains(item.plugin.id))
        .length;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.comfortable,
          0,
          AppSpacing.comfortable,
          AppSpacing.comfortable + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.84),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: visibleCandidates.isEmpty ? 2 : visibleCandidates.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: AppSpacing.compact,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(widget.onlineRepository ? '在线插件仓库' : '导入数据源合集', style: Theme.of(context).textTheme.titleLarge),
                              Text(
                                '共 ${visibleCandidates.length} 项',
                                style: Theme.of(
                                  context,
                                ).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.compact),
                          if (widget.onlineRepository) ...[
                            MotionTextField(
                              key: const Key('source-collection-search'),
                              controller: _search,
                              onChanged: (value) => _changeFilters(query: value),
                              textInputAction: TextInputAction.search,
                              decoration: InputDecoration(
                                hintText: '按名称或标识搜索',
                                isDense: true,
                                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                                suffixIcon: _search.text.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: '清除搜索',
                                        onPressed: () {
                                          _search.clear();
                                          _changeFilters(query: '');
                                        },
                                        icon: const Icon(Icons.close_rounded, size: 18),
                                      ),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.compact),
                          ],
                          filters,
                          Wrap(
                            spacing: AppSpacing.compact,
                            children: [
                              TextButton(
                                onPressed: _importableIds.isEmpty ? null : () => setState(() => _selectedIds.addAll(_importableIds)),
                                child: const Text('全选可导入'),
                              ),
                              TextButton(
                                onPressed: _selectedIds.isEmpty ? null : () => setState(_selectedIds.clear),
                                child: const Text('全不选'),
                              ),
                            ],
                          ),
                          if (selectedInstalled > 0)
                            Container(
                              margin: const EdgeInsets.only(bottom: AppSpacing.compact),
                              padding: const EdgeInsets.all(AppSpacing.compact),
                              decoration: BoxDecoration(
                                color: AppThemeTokens.of(context).mutedSurface,
                                borderRadius: AppRadii.detailControl,
                              ),
                              child: Text('将覆盖 $selectedInstalled 个已安装来源。相同版本也会重新安装；低于当前版本的降级不可选择。'),
                            ),
                        ],
                      );
                    }
                    if (visibleCandidates.isEmpty) {
                      return const Padding(padding: EdgeInsets.all(AppSpacing.compact), child: Text('当前筛选下暂无数据源'));
                    }
                    final candidate = visibleCandidates[index - 1];
                    final plugin = candidate.plugin;
                    final checked = _selectedIds.contains(plugin.id);
                    final enabled = candidate.canImport;
                    final action = candidate.plan.action;
                    final statusColor = _statusColor(action, Theme.of(context).colorScheme);
                    final guidance = switch (action) {
                      PluginTransferPlanAction.upgrade =>
                        '本地 v${_displayVersion(candidate.plan.receiverVersion ?? '--')} → 最新 v${_displayVersion(plugin.version)}',
                      PluginTransferPlanAction.same =>
                        '本地 v${_displayVersion(candidate.plan.receiverVersion ?? '--')} · 已是最新版本\n勾选后重新安装此版本',
                      PluginTransferPlanAction.receiverNewer =>
                        '本地 v${_displayVersion(candidate.plan.receiverVersion ?? '--')} → 仓库 v${_displayVersion(plugin.version)}\n合集版本可能造成降级',
                      PluginTransferPlanAction.missing => '仓库版本 v${_displayVersion(plugin.version)}',
                      PluginTransferPlanAction.developmentConflict => '由开发目录管理，需先处理来源冲突',
                      PluginTransferPlanAction.unavailable => _blockedReason(action),
                    };
                    return Container(
                      key: Key('source-collection-card-${plugin.id}'),
                      margin: const EdgeInsets.only(bottom: AppSpacing.compact),
                      child: MotionMaterial(
                        color: checked ? AppThemeTokens.of(context).accentSoft : Colors.transparent,
                        shape: const RoundedRectangleBorder(borderRadius: AppRadii.control),
                        clipBehavior: Clip.antiAlias,
                        child: MotionCheckboxListTile(
                          key: Key('source-collection-${plugin.id}'),
                          value: checked,
                          onChanged: enabled
                              ? (value) => setState(() => value == true ? _selectedIds.add(plugin.id) : _selectedIds.remove(plugin.id))
                              : null,
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact, vertical: AppSpacing.unit),
                          visualDensity: VisualDensity.compact,
                          title: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: AppSpacing.compact,
                            runSpacing: AppSpacing.unit,
                            children: [
                              Text('${plugin.name}${plugin.r18 == true ? ' · R18' : ''}', style: Theme.of(context).textTheme.titleSmall),
                              _SourceStatusBadge(label: _statusLabel(action), color: statusColor),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.unit),
                            child: Text(
                              guidance,
                              style: Theme.of(
                                context,
                              ).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                            ),
                          ),
                          isThreeLine: action == PluginTransferPlanAction.same || action == PluginTransferPlanAction.receiverNewer,
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: AppSpacing.compact),
              Row(
                children: <Widget>[
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact, vertical: AppSpacing.unit),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: AppSpacing.compact),
                  Expanded(
                    child: FilledButton(
                      key: const Key('source-collection-import-selected'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact, vertical: AppSpacing.unit),
                      ),
                      onPressed: _selectedIds.isEmpty
                          ? null
                          : () {
                              try {
                                Navigator.of(context).pop(sourceCollectionSelection(visibleCandidates, _selectedIds));
                              } on SourceCollectionImportException catch (error) {
                                ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(error.message)));
                              }
                            },
                      child: Text(_selectedIds.isEmpty ? '请选择数据源' : '导入 ${_selectedIds.length} 项'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceStatusBadge extends StatelessWidget {
  const _SourceStatusBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: AppRadii.pill),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact, vertical: AppSpacing.unit / 2),
      child: Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color)),
    ),
  );
}

String _statusLabel(PluginTransferPlanAction action) => switch (action) {
  PluginTransferPlanAction.missing => '未安装',
  PluginTransferPlanAction.upgrade => '有更新',
  PluginTransferPlanAction.same => '已安装',
  PluginTransferPlanAction.receiverNewer => '不可降级',
  PluginTransferPlanAction.developmentConflict => '开发冲突',
  PluginTransferPlanAction.unavailable => '不可用',
};

Color _statusColor(PluginTransferPlanAction action, ColorScheme colorScheme) => switch (action) {
  PluginTransferPlanAction.missing || PluginTransferPlanAction.same => colorScheme.onSurfaceVariant,
  PluginTransferPlanAction.upgrade => colorScheme.primary,
  PluginTransferPlanAction.receiverNewer ||
  PluginTransferPlanAction.developmentConflict ||
  PluginTransferPlanAction.unavailable => colorScheme.error,
};

String _displayVersion(String version) {
  final buildMarker = version.indexOf('-devsync.');
  return buildMarker > 0 ? version.substring(0, buildMarker) : version;
}

String _blockedReason(PluginTransferPlanAction action) => switch (action) {
  PluginTransferPlanAction.receiverNewer => '当前已安装版本更新，合集版本可能造成降级。',
  PluginTransferPlanAction.developmentConflict => '当前来源由开发目录管理，需先处理开发来源冲突。',
  PluginTransferPlanAction.unavailable => 'Runtime 当前无法安装此来源。',
  _ => '当前不可导入。',
};
