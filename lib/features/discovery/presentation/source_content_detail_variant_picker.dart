/// 内容来源版本选择；TV 使用完整页面，确认后调用原路由切换回调。
/// 不拥有搜索或详情状态，退出和选择当前版本都不会启动新的请求。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';

import 'package:mg_read/features/discovery/application/batch_search.dart';

/// Opens the source-version selector used by the content detail sheet.
Future<void> showSourceContentVariantPicker(
  BuildContext context, {
  required List<SourceSearchHit> variants,
  required String selectedPluginId,
  required String selectedContentId,
  required Future<void> Function(SourceSearchHit variant) onSelected,
}) async {
  final tv = TvModeScope.isEnabled(context);
  final selected = tv
      ? await Navigator.of(context).push<SourceSearchHit>(
          MaterialPageRoute(
            builder: (context) => TvFocusRegion(
              child: MotionScaffold(
                appBar: MotionAppBarSurface(child: AppBar(title: const Text('切换来源'))),
                body: SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 960),
                      child: ListView(
                        padding: const EdgeInsets.all(24),
                        children: [
                          for (final variant in variants)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: TvFocusable(
                                key: ValueKey('tv-source-variant-${variant.pluginId}-${variant.content.id}'),
                                autofocus: variant.content.id == selectedContentId && variant.pluginId == selectedPluginId,
                                selected: variant.content.id == selectedContentId && variant.pluginId == selectedPluginId,
                                onPressed: () => Navigator.pop(context, variant),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Text(variant.source.displayName, style: Theme.of(context).textTheme.titleLarge),
                                    const SizedBox(height: 8),
                                    Text(variant.content.title),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        )
      : await showModalBottomSheet<SourceSearchHit>(
          enableDrag: !motionDisabled(context),
          context: context,
          sheetAnimationStyle: AppMotion.overlayStyle(context),
          showDragHandle: true,
          builder: motionOverlayBuilder(
            context,
            (context) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.page, 0, AppSpacing.page, AppSpacing.compact),
                    child: Semantics(header: true, child: Text('切换来源', style: Theme.of(context).textTheme.titleMedium)),
                  ),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: variants.length,
                      itemBuilder: (context, index) {
                        final variant = variants[index];
                        final active = variant.content.id == selectedContentId && variant.pluginId == selectedPluginId;
                        final theme = Theme.of(context);
                        return MotionListTile(
                          key: ValueKey('source-variant-${variant.pluginId}-${variant.content.id}'),
                          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.page),
                          title: Text(variant.source.displayName),
                          titleTextStyle: theme.textTheme.bodyLarge,
                          subtitle: Text(variant.content.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(color: AppThemeTokens.of(context).mutedText),
                          selected: active,
                          trailing: active ? const Icon(Icons.check_rounded, semanticLabel: '当前来源') : null,
                          onTap: () => Navigator.of(context).pop(variant),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
  if (selected == null || (selected.pluginId == selectedPluginId && selected.content.id == selectedContentId)) return;
  await onSelected(selected);
}
