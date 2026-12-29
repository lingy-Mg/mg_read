/// TV 发现网格与全屏选择器共用的数据源信息，焦点与操作由外层按钮管理。
library;

import 'package:flutter/material.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/shared/presentation/source_branding.dart';

import 'tv_source_filters.dart';

class TvSourceSummary extends StatelessWidget {
  const TvSourceSummary({required this.source, required this.selected, this.compact = false, super.key});

  final PluginSourceDescriptor source;
  final bool selected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final kinds = source.contentKinds.toSet();
    final tint = kinds.isEmpty ? tokens.accent : _kindColor(kinds.first, tokens);
    final description = source.description?.trim();
    final size = compact ? 52.0 : 64.0;
    final body = theme.textTheme.bodyMedium!;
    final subtitle = description == null || description.isEmpty
        ? SourceBranding.fallbackDescription(source.id, displayName: source.displayName) ?? '--'
        : description;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SourceIcon(
              sourceId: source.id,
              displayName: source.displayName,
              iconUrl: source.iconUrl,
              size: size,
              borderRadius: 15,
              fallback: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: tint.withValues(alpha: .14), borderRadius: AppRadii.card),
                child: Text(
                  source.displayName.characters.firstOrNull ?? '源',
                  textScaler: TextScaler.noScaling,
                  style: theme.textTheme.headlineSmall?.copyWith(color: tint, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(source.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge),
                      ),
                      if (selected) ...[const SizedBox(width: 6), Icon(Icons.check_circle_rounded, size: 22, color: tokens.accent)],
                    ],
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: compact ? 0 : 2 * MediaQuery.textScalerOf(context).scale(body.fontSize!) * (body.height ?? 1),
                    ),
                    child: Text(
                      subtitle,
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: body.copyWith(color: tokens.mutedText),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: compact ? 10 : 16),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final kind in kinds) _SourceTag(kind: kind),
            if (source.r18) const _SourceTag(),
          ],
        ),
      ],
    );
    if (compact) return content;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: AppRadii.detailControl,
        border: Border.all(color: selected ? tokens.accent.withValues(alpha: .68) : theme.colorScheme.onSurface.withValues(alpha: .09)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tint.withValues(alpha: .10), tokens.surface.withValues(alpha: .08)],
        ),
      ),
      child: content,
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
  const _SourceTag({this.kind});
  final PluginContentKind? kind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final kind = this.kind;
    final color = kind == null ? tokens.notification : _kindColor(kind, tokens);
    final style = theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: color, height: 1.25);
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
      null => '',
    };
    return Container(
      decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: AppRadii.discoveryTile),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: kind == null
          ? Text('R18', style: style)
          : emojiFont != null
          ? Text('$emoji ${kind.label}', style: style?.copyWith(fontFamilyFallback: [emojiFont]))
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(kind.icon, size: MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 16), color: color),
                const SizedBox(width: 6),
                Flexible(child: Text(kind.label, style: style)),
              ],
            ),
    );
  }
}
