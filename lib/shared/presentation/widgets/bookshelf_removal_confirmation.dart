/// 书架移除确认对话框。
///
/// 职责：
/// - 为首页、隐私书架和发现详情说明移出书架会保留的内容。
///
/// 注意：
/// - 只负责收集用户确认，不执行持久化或修改页面状态。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:flutter/material.dart';

Future<bool> showBookshelfRemovalConfirmation(BuildContext context, {String? title}) async {
  final normalizedTitle = title?.trim();
  return await showDialog<bool>(
        context: context,
        animationStyle: AppMotion.overlayStyle(context),
        builder: motionOverlayBuilder(
          context,
          (dialogContext) => MotionAlertDialog(
            key: const Key('bookshelf-removal-confirmation'),
            scrollable: true,
            title: Text('移出书架？', style: Theme.of(dialogContext).textTheme.titleLarge),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (normalizedTitle != null && normalizedTitle.isNotEmpty) ...[
                  Text(normalizedTitle, style: Theme.of(dialogContext).textTheme.bodyLarge),
                  const SizedBox(height: AppSpacing.compact),
                ],
                Text(
                  '已保存的内容和进度会保留。',
                  style: Theme.of(dialogContext).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(dialogContext).mutedText),
                ),
              ],
            ),
            actions: <Widget>[
              TextButton(autofocus: true, onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('取消')),
              FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('移出')),
            ],
          ),
        ),
      ) ??
      false;
}
