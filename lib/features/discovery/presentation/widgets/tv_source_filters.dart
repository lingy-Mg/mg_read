/// TV 来源类型筛选只作用于已加载的来源，切换分类不改变正在使用的数据源。
library;

import 'package:flutter/material.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

extension TvSourceKind on PluginContentKind {
  String get label => switch (this) {
    PluginContentKind.novel => '小说',
    PluginContentKind.manga => '漫画',
    PluginContentKind.audio => '音频',
    PluginContentKind.video => '视频',
  };

  IconData get icon => switch (this) {
    PluginContentKind.novel => Icons.menu_book_rounded,
    PluginContentKind.manga => Icons.palette_rounded,
    PluginContentKind.audio => Icons.headphones_rounded,
    PluginContentKind.video => Icons.movie_rounded,
  };
}

class TvSourceFilters extends StatelessWidget {
  const TvSourceFilters({required this.sources, required this.selected, required this.onChanged, super.key});

  final List<PluginSourceDescriptor> sources;
  final PluginContentKind? selected;
  final ValueChanged<PluginContentKind?> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    Widget tab(PluginContentKind? kind) {
      final active = selected == kind;
      final count = kind == null ? sources.length : sources.where((source) => source.contentKinds.contains(kind)).length;
      final color = active ? tokens.accent : tokens.mutedText;
      return TvFocusable(
        key: ValueKey('tv-source-filter-${kind?.code ?? 'all'}'),
        selected: active,
        backgroundColor: active ? tokens.accentSoft : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        onPressed: () => onChanged(kind),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(kind?.icon ?? Icons.grid_view_rounded, size: 21, color: color),
            const SizedBox(width: 8),
            Text(kind?.label ?? '全部', style: theme.textTheme.titleMedium?.copyWith(color: color)),
            const SizedBox(width: 8),
            Text('$count', style: theme.textTheme.bodyMedium?.copyWith(color: color)),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: AppSpacing.compact,
        children: [
          tab(null),
          tab(PluginContentKind.novel),
          tab(PluginContentKind.manga),
          tab(PluginContentKind.audio),
          tab(PluginContentKind.video),
        ],
      ),
    );
  }
}
