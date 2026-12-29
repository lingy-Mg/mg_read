/// A section of form actions with an optional closing explanation. Keeps
/// status on the relevant row and exposes the full instructions on demand.
library;

import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import '../discovery_semantic_icons.dart';
import 'discovery_form_dialog.dart';

class DiscoveryActionSection extends StatefulWidget {
  const DiscoveryActionSection({required this.pluginId, required this.section, super.key});
  final String pluginId;
  final PluginDiscoverySectionComponent section;

  static bool supports(PluginDiscoverySectionComponent section) {
    final children = section.children;
    return children.isNotEmpty &&
        children.first is PluginDiscoveryFormDialogComponent &&
        children.take(children.length - 1).every((child) => child is PluginDiscoveryFormDialogComponent) &&
        (children.last is PluginDiscoveryFormDialogComponent || children.last is PluginDiscoveryTextComponent);
  }

  @override
  State<DiscoveryActionSection> createState() => _DiscoveryActionSectionState();
}

class _DiscoveryActionSectionState extends State<DiscoveryActionSection> {
  bool _expanded = false;

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (!_expanded) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_expanded) return;
      Scrollable.ensureVisible(
        context,
        duration: AppMotion.effectiveDuration(context, AppMotion.contentChange),
        curve: AppMotion.standardCurve,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    final forms = section.children.whereType<PluginDiscoveryFormDialogComponent>().toList(growable: false);
    final note = section.children.whereType<PluginDiscoveryTextComponent>().firstOrNull;
    final management =
        section.icon == PluginDiscoveryIcon.system &&
        forms.any((form) => form.fields.isNotEmpty) &&
        forms.any((form) => form.fields.isEmpty);
    Widget action(PluginDiscoveryFormDialogComponent form, {IconData? icon, String? supporting}) => DiscoveryFormDialog(
      key: ValueKey((widget.pluginId, form.id)),
      pluginId: widget.pluginId,
      component: form,
      leading: icon,
      supporting: supporting,
    );
    final divider = Divider(height: 1, indent: 58, color: tokens.divider.withValues(alpha: .6));
    return MotionMaterial(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (management) ...[
            Divider(height: 1, color: tokens.divider.withValues(alpha: .75)),
            const SizedBox(height: AppSpacing.compact),
            DiscoveryActionRow(
              title: section.title,
              icon: Icons.manage_accounts_outlined,
              description: section.subtitle,
              expanded: _expanded,
              onTap: _toggle,
            ),
            if (_expanded) ...[
              for (final form in forms) ...[divider, action(form)],
              if (note != null) Text(note.text, style: theme.textTheme.bodyMedium),
            ],
          ] else ...[
            Row(
              children: [
                const SizedBox(width: AppSpacing.unit),
                Expanded(
                  child: Semantics(header: true, child: Text(section.title, style: theme.textTheme.titleLarge)),
                ),
                if (note != null)
                  Semantics(
                    expanded: _expanded,
                    child: TextButton.icon(
                      onPressed: _toggle,
                      icon: Icon(_expanded ? Icons.expand_less_rounded : Icons.info_outline_rounded, size: 16),
                      label: Text(_expanded ? '收起说明' : '查看说明', style: theme.textTheme.bodyMedium?.copyWith(color: tokens.accent)),
                    ),
                  ),
              ],
            ),
            if (note != null && _expanded)
              Container(
                padding: const EdgeInsets.all(AppSpacing.comfortable),
                decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.surface),
                child: Text(note.text, style: theme.textTheme.bodyLarge),
              ),
            for (final form in forms) ...[
              if (form != forms.first) divider,
              action(
                form,
                icon: form.toggleValue != null
                    ? Icons.autorenew_rounded
                    : form.fields.isEmpty
                    ? discoverySemanticIcon(section.icon, fallback: Icons.touch_app_outlined)
                    : null,
                supporting: form == forms.first ? section.subtitle : null,
              ),
            ],
          ],
        ],
      ),
    );
  }
}
