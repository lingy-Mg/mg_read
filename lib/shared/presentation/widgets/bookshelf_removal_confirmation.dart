/// 书架移除确认对话框。
///
/// 职责：
/// - 为首页、隐私书架和发现详情提供一致的危险操作确认。
///
/// 注意：
/// - 只负责收集用户确认，不执行持久化或修改页面状态。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/motion/app_motion.dart';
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
            icon: Icon(Icons.delete_outline_rounded, color: Theme.of(dialogContext).colorScheme.error),
            title: const Text('删除书籍'),
            content: Text(normalizedTitle == null || normalizedTitle.isEmpty ? '确定要从书架移除这本书吗？' : '确定要从书架移除《$normalizedTitle》吗？'),
            actions: <Widget>[
              TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('取消')),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(dialogContext).colorScheme.error,
                  foregroundColor: Theme.of(dialogContext).colorScheme.onError,
                ),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('删除'),
              ),
            ],
          ),
        ),
      ) ??
      false;
}
