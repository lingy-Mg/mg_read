/// The first group stays within reach above the results. Phones open all
/// groups in a sheet, TV opens secondary groups in a remote-operated dialog.
/// Both read the latest source targets after each selection. No IO runs here.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import '../../application/discovery_page_controller.dart';
import '../../application/discovery_page_state.dart';
import 'discovery_drag_scroll_behavior.dart';

class DiscoveryFilters extends StatelessWidget {
  const DiscoveryFilters({required this.component, required this.pluginId, required this.onSelected, this.onDialogSelected, super.key});
  final PluginDiscoveryFiltersComponent component;
  final String pluginId;
  final ValueChanged<String> onSelected;
  final ValueChanged<String>? onDialogSelected;

  @override
  Widget build(BuildContext context) {
    final groups = component.groups;
    if (groups.isEmpty) return const SizedBox.shrink();
    if (!TvModeScope.isEnabled(context)) {
      return _FilterBar(component: component, pluginId: pluginId, onSelected: onSelected, onDialogSelected: onDialogSelected ?? onSelected);
    }

    final compact = _compactFilters(context);
    final summary = _summary(groups.skip(1));
    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep the actions outside the scrolling options. At large type sizes
        // give them a separate line without replacing the focused buttons.
        final inline = compact && constraints.maxWidth >= MediaQuery.textScalerOf(context).scale(420);
        return Flex(
          direction: inline ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: inline ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
          spacing: compact ? 4 : 8,
          children: [
            Expanded(
              flex: inline ? 1 : 0,
              child: _FilterRow(group: groups.first, onSelected: onSelected, activateOnFocus: true),
            ),
            if (groups.length > 1)
              Wrap(
                spacing: compact ? 8 : 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TvFocusable(
                    key: const Key('tv-open-filters'),
                    onPressed: () => showDialog<void>(
                      context: context,
                      animationStyle: AppMotion.overlayStyle(context),
                      builder: motionOverlayBuilder(
                        context,
                        (_) => _FilterDialog(initial: component, pluginId: pluginId, onSelected: onDialogSelected ?? onSelected),
                      ),
                    ),
                    child: const Text('筛选'),
                  ),
                  TvFocusable(
                    key: const Key('tv-reset-filters'),
                    onPressed: () => onSelected(component.resetTarget),
                    child: const Text('重置'),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: inline ? constraints.maxWidth * .2 : double.infinity),
                    child: Tooltip(
                      message: summary,
                      child: Text(
                        summary,
                        style: Theme.of(context).textTheme.bodyLarge,
                        maxLines: compact ? 1 : null,
                        overflow: compact ? TextOverflow.ellipsis : null,
                      ),
                    ),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}

bool _compactFilters(BuildContext context) => TvLayout.of(context).compactness > 0;

String _summary(Iterable<PluginDiscoveryFilterGroup> groups, {String empty = '全部条件'}) {
  final selected = <String>[];
  for (final group in groups) {
    final option = group.options.where((option) => option.id == group.selectedOptionId).firstOrNull;
    if (option != null && option.id != group.options.firstOrNull?.id) selected.add('${group.label}：${option.label}');
  }
  return selected.isEmpty ? empty : selected.join(' · ');
}

class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.group, required this.onSelected, this.activateOnFocus = false, this.autofocus = false, super.key});
  final PluginDiscoveryFilterGroup group;
  final ValueChanged<String> onSelected;
  final bool activateOnFocus;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final compact = _compactFilters(context);
    return Padding(
      padding: compact ? EdgeInsets.zero : const EdgeInsets.symmetric(vertical: 6),
      child: Flex(
        direction: compact ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: compact ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
        spacing: compact ? 8 : 6,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: compact ? 96 : double.infinity),
            child: Text(
              group.label,
              style: Theme.of(context).textTheme.titleMedium,
              maxLines: compact ? 2 : null,
              overflow: compact ? TextOverflow.ellipsis : null,
            ),
          ),
          Expanded(
            flex: compact ? 1 : 0,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final option in group.options)
                    Padding(
                      padding: EdgeInsets.only(right: compact ? 6 : 10),
                      child: TvFocusable(
                        key: ValueKey(('discovery-filter', group.id, option.id)),
                        selected: option.id == group.selectedOptionId,
                        autofocus: autofocus && option.id == group.selectedOptionId,
                        activateOnFocus: activateOnFocus,
                        onPressed: () => onSelected(option.target),
                        child: Text(option.label, style: Theme.of(context).textTheme.titleMedium),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterDialog extends ConsumerWidget {
  const _FilterDialog({required this.initial, required this.pluginId, required this.onSelected, this.sheet = false});
  final bool sheet;
  final PluginDiscoveryFiltersComponent initial;
  final String pluginId;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(discoveryPageControllerProvider);
    final document = state.result ?? state.previousResult ?? state.retainedParents.lastOrNull;
    final current = document?.pluginId == pluginId ? _findFilters(document!.document.components, initial.id) ?? initial : initial;
    final busy = state.status == DiscoveryPageStatus.loadingContent;
    void select(String target) {
      if (!busy && context.mounted && ModalRoute.isCurrentOf(context) == true) onSelected(target);
    }

    if (sheet) return _FilterSheet(component: current, busy: busy, failed: state.error != null, onSelected: select);
    final compact = _compactFilters(context);
    return MotionAlertDialog(
      key: const Key('tv-filter-dialog'),
      constraints: const BoxConstraints(maxWidth: 1100),
      insetPadding: compact
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
          : const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      titlePadding: compact ? const EdgeInsets.fromLTRB(16, 10, 16, 0) : null,
      contentPadding: compact ? const EdgeInsets.symmetric(horizontal: 16, vertical: 6) : null,
      actionsPadding: compact ? const EdgeInsets.fromLTRB(12, 0, 12, 8) : null,
      title: const Text('筛选'),
      content: SizedBox(
        width: 1000,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: compact ? 4 : 0,
            children: [
              if (busy) const MotionLinearProgressIndicator(),
              if (state.error != null) const Text('筛选加载失败，请重新选择或关闭后重试。'),
              for (var i = 1; i < current.groups.length; i++)
                _FilterRow(key: ValueKey(current.groups[i].id), group: current.groups[i], onSelected: select, autofocus: i == 1),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => select(current.resetTarget), child: const Text('重置全部')),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('完成')),
      ],
    );
  }
}

PluginDiscoveryFiltersComponent? _findFilters(List<PluginDiscoveryComponent> components, String id) {
  for (final component in components) {
    if (component is PluginDiscoveryFiltersComponent && component.id == id) return component;
    final children = switch (component) {
      PluginDiscoverySectionComponent(:final children) || PluginDiscoveryGroupComponent(:final children) => children,
      _ => const <PluginDiscoveryComponent>[],
    };
    final result = _findFilters(children, id);
    if (result != null) return result;
  }
  return null;
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.component, required this.pluginId, required this.onSelected, required this.onDialogSelected});
  final PluginDiscoveryFiltersComponent component;
  final String pluginId;
  final ValueChanged<String> onSelected;
  final ValueChanged<String> onDialogSelected;

  void _open(BuildContext context) {
    // A source preview may have a separate controller below the Navigator.
    // Standalone documents without a controller return one target per sheet.
    final container = context.findAncestorWidgetOfExactType<UncontrolledProviderScope>()?.container;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: AppMotion.overlayStyle(context),
      builder: motionOverlayBuilder(context, (context) {
        if (container != null && container.read(discoveryPageControllerProvider.exists)) {
          return UncontrolledProviderScope(
            container: container,
            child: _FilterDialog(initial: component, pluginId: pluginId, onSelected: onDialogSelected, sheet: true),
          );
        }
        return _FilterSheet(
          component: component,
          busy: false,
          failed: false,
          onSelected: (target) {
            Navigator.pop(context);
            onDialogSelected(target);
          },
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final group = component.groups.first;
    final summary = _summary(component.groups.skip(1), empty: '');
    final tokens = AppThemeTokens.of(context);
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                container: true,
                label: group.label,
                child: ScrollConfiguration(
                  behavior: discoveryDragScrollBehavior(context),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final option in group.options)
                          _FilterOption(group: group, option: option, onSelected: onSelected, inline: true),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Container(height: 16, width: 1, color: tokens.divider),
            TextButton.icon(
              key: const Key('discovery-open-filters'),
              onPressed: () => _open(context),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: summary.isEmpty ? tokens.mutedText : tokens.accent,
                padding: const EdgeInsets.only(left: 12, right: 4),
              ),
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text('筛选'),
            ),
          ],
        ),
        if (summary.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => _open(context),
                  child: Container(
                    alignment: Alignment.centerLeft,
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Text(
                      summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.accent),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: '重置筛选',
                onPressed: () => onSelected(component.resetTarget),
                icon: const Icon(Icons.restart_alt_rounded, size: 20),
              ),
            ],
          ),
      ],
    );
  }
}

class _FilterSheet extends StatelessWidget {
  const _FilterSheet({required this.component, required this.busy, required this.failed, required this.onSelected});
  final PluginDiscoveryFiltersComponent component;
  final bool busy;
  final bool failed;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        key: const Key('discovery-filter-sheet'),
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .76),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(header: true, child: Text('筛选', style: theme.textTheme.titleMedium)),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => onSelected(component.resetTarget),
                    style: TextButton.styleFrom(foregroundColor: tokens.mutedText, minimumSize: const Size(64, 48)),
                    child: const Text('重置全部'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
            SizedBox(height: 2, child: busy ? const MotionLinearProgressIndicator() : Divider(height: 1, color: tokens.divider)),
            if (failed)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Semantics(
                  liveRegion: true,
                  child: Text('筛选加载失败，请重新选择或关闭后重试。', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                children: [
                  for (final group in component.groups)
                    _FilterGroup(key: ValueKey(group.id), group: group, onSelected: busy ? null : onSelected),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterGroup extends StatefulWidget {
  const _FilterGroup({required this.group, required this.onSelected, super.key});
  final PluginDiscoveryFilterGroup group;
  final ValueChanged<String>? onSelected;
  @override
  State<_FilterGroup> createState() => _FilterGroupState();
}

class _FilterGroupState extends State<_FilterGroup> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final options = group.options;
    final selected = options.indexWhere((option) => option.id == group.selectedOptionId);
    // Keep long source vocabularies from pushing later groups off screen.
    const limit = 6;
    final collapsed = !expanded && options.length > limit;
    final visible = collapsed
        ? [...options.take(selected >= limit ? limit - 1 : limit), if (selected >= limit) options[selected]]
        : options;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 2),
          child: Semantics(header: true, child: Text(group.label, style: Theme.of(context).textTheme.bodyMedium)),
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final option in visible) _FilterOption(group: group, option: option, onSelected: widget.onSelected),
            if (options.length > limit)
              TextButton.icon(
                onPressed: () => setState(() => expanded = !expanded),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                icon: Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
                label: Text(expanded ? '收起' : '展开 ${options.length - limit} 项'),
              ),
          ],
        ),
      ],
    );
  }
}

class _FilterOption extends StatelessWidget {
  const _FilterOption({required this.group, required this.option, required this.onSelected, this.inline = false});
  final PluginDiscoveryFilterGroup group;
  final PluginDiscoveryTab option;
  final ValueChanged<String>? onSelected;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final selected = group.selectedOptionId == option.id;
    final tokens = AppThemeTokens.of(context);
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        key: ValueKey((inline ? 'quick-filter' : 'filter-option', group.id, option.id)),
        borderRadius: AppRadii.pill,
        onTap: onSelected == null ? null : () => onSelected!(option.target),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: selected ? BoxDecoration(color: tokens.accentSoft, borderRadius: AppRadii.pill) : null,
              child: Text(
                option.label,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: selected ? tokens.accent : tokens.mutedText),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
