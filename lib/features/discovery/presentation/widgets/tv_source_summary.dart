/// TV 发现网格与全屏选择器共用的数据源信息，焦点与操作由外层按钮管理。
library;

import 'package:flutter/material.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/shared/presentation/source_branding.dart';

import 'tv_source_filters.dart';

class TvSourceSummary extends StatelessWidget {
  const TvSourceSummary({required this.source, required this.selected, super.key});

  final PluginSourceDescriptor source;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final kinds = source.contentKinds.toSet();
    final tint = kinds.isEmpty ? tokens.accent : _kindColor(kinds.first, tokens);
    final description = source.description?.trim();
    const size = 42.0;
    final subtitle = description == null || description.isEmpty
        ? SourceBranding.fallbackDescription(source.id, displayName: source.displayName) ?? '--'
        : description;
    final scaled = MediaQuery.textScalerOf(context);
    final inline = kinds.length == 1 && scaled.scale(14) <= 18;
    final tags = Wrap(spacing: 6, runSpacing: 4, children: [for (final kind in kinds) _SourceTag(kind: kind)]);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            SourceIcon(
              sourceId: source.id,
              displayName: source.displayName,
              iconUrl: source.iconUrl,
              size: size,
              borderRadius: 10,
              fallback: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: tint.withValues(alpha: .14), borderRadius: AppRadii.discoveryButton),
                child: Text(
                  source.displayName.characters.firstOrNull ?? '源',
                  textScaler: TextScaler.noScaling,
                  style: theme.textTheme.titleLarge?.copyWith(color: tint, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(source.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                      ),
                      if (selected) ...[const SizedBox(width: 4), Icon(Icons.check_circle_rounded, size: 16, color: tokens.accent)],
                      if (inline) ...[const SizedBox(width: 6), tags],
                      if (source.r18) SizedBox(width: scaled.scale(34)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText, height: 1.3),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (!inline && kinds.isNotEmpty) ...[const SizedBox(height: 6), tags],
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppRadii.detailControl,
        border: Border.all(color: selected ? tokens.accent.withValues(alpha: .68) : theme.colorScheme.onSurface.withValues(alpha: .09)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tint.withValues(alpha: .10), tokens.surface.withValues(alpha: .08)],
        ),
      ),
      child: Stack(
        children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), child: content),
          if (source.r18) const Positioned(top: 1, right: 1, child: _RatingBadge()),
        ],
      ),
    );
  }
}

class _RatingBadge extends StatelessWidget {
  const _RatingBadge();

  @override
  Widget build(BuildContext context) {
    final color = AppThemeTokens.of(context).notification;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .18),
        borderRadius: const BorderRadius.only(topRight: Radius.circular(11), bottomLeft: Radius.circular(9)),
      ),
      child: Text(
        'R18',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700, height: 1.1),
      ),
    );
  }
}

Color _kindColor(PluginContentKind kind, AppThemeTokens tokens) => switch (kind) {
  PluginContentKind.novel => tokens.accent,
  PluginContentKind.manga => tokens.dataSourceAccent,
  PluginContentKind.audio => tokens.success,
  PluginContentKind.video => tokens.warning,
};

class _SourceTag extends StatelessWidget {
  const _SourceTag({required this.kind});
  final PluginContentKind kind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final color = _kindColor(kind, tokens);
    final style = theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: color, height: 1.25);
    // 部分电视固件没有表情字体，用应用随附的图标保留类型提示。
    final emojiFont = switch (theme.platform) {
      TargetPlatform.windows => 'Segoe UI Emoji',
      TargetPlatform.iOS || TargetPlatform.macOS => 'Apple Color Emoji',
      _ => null,
    };
    final emoji = switch (kind) {
      PluginContentKind.novel => '📖',
      PluginContentKind.manga => '🎨',
      PluginContentKind.audio => '🎧',
      PluginContentKind.video => '🎬',
    };
    return Container(
      decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: AppRadii.discoveryTile),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      child: emojiFont != null
          ? Text('$emoji ${kind.label}', style: style?.copyWith(fontFamilyFallback: [emojiFont]))
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(kind.icon, size: MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 16), color: color),
                const SizedBox(width: 3),
                Flexible(child: Text(kind.label, style: style)),
              ],
            ),
    );
  }
}
