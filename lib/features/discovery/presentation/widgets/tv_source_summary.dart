/// TV 发现网格与全屏选择器共用的数据源信息，焦点与操作由外层按钮管理。
library;

import 'package:flutter/material.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/shared/presentation/source_branding.dart';

class TvSourceSummary extends StatelessWidget {
  const TvSourceSummary({required this.source, required this.selected, super.key});

  final PluginSourceDescriptor source;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final description = source.description?.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            SourceIcon(sourceId: source.id, displayName: source.displayName, iconUrl: source.iconUrl, size: 52, borderRadius: 12),
            const SizedBox(width: AppSpacing.regular),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(source.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge),
                      ),
                      if (selected) ...[
                        const SizedBox(width: AppSpacing.unit),
                        Icon(Icons.check_circle_rounded, size: 20, color: tokens.accent),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpacing.unit),
                  Wrap(
                    spacing: AppSpacing.compact,
                    runSpacing: AppSpacing.unit,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (source.r18)
                        DecoratedBox(
                          decoration: BoxDecoration(color: theme.colorScheme.errorContainer, borderRadius: AppRadii.discoveryCover),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            child: Text('R18', style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onErrorContainer)),
                          ),
                        ),
                      for (final kind in source.contentKinds.toSet()) _SourceKindLabel(kind),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.compact),
        Text(
          description == null || description.isEmpty
              ? SourceBranding.fallbackDescription(source.id, displayName: source.displayName) ?? '--'
              : description,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
        ),
      ],
    );
  }
}

class _SourceKindLabel extends StatelessWidget {
  const _SourceKindLabel(this.kind);

  final PluginContentKind kind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final (label, emoji, icon, color) = switch (kind) {
      PluginContentKind.novel => ('小说', '📖', Icons.menu_book_rounded, tokens.dataSourceAccent),
      PluginContentKind.manga => ('漫画', '🎨', Icons.palette_rounded, tokens.warning),
      PluginContentKind.audio => ('音频', '🎧', Icons.headphones_rounded, tokens.success),
      PluginContentKind.video => ('视频', '🎬', Icons.movie_rounded, tokens.notification),
    };
    // 部分电视固件没有表情字体，用应用随附的图标保留类型提示。
    final emojiFont = switch (theme.platform) {
      TargetPlatform.windows => 'Segoe UI Emoji',
      TargetPlatform.iOS || TargetPlatform.macOS => 'Apple Color Emoji',
      _ => null,
    };
    final style = theme.textTheme.bodyMedium;
    if (emojiFont != null) {
      return Text('$emoji $label', style: style?.copyWith(fontFamilyFallback: [emojiFont]));
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 16), color: color),
        const SizedBox(width: AppSpacing.unit),
        Flexible(child: Text(label, style: style)),
      ],
    );
  }
}
