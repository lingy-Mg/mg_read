/// 发现页顶部操作按钮。
///
/// 职责：
/// - 统一发现顶栏的图标尺寸、触摸命中区与语义标签。
///
/// 注意：
/// - 只响应显式回调，不能访问页面状态或发起 IO。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

class DiscoveryTopAction extends StatelessWidget {
  const DiscoveryTopAction({required this.tooltip, required this.icon, required this.onPressed, super.key});

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (TvModeScope.isEnabled(context)) {
      return TvFocusable(label: tooltip, onPressed: onPressed, child: Icon(icon, size: 24));
    }
    return Semantics(
      button: true,
      label: tooltip,
      onTap: onPressed,
      child: MotionTooltip(
        message: tooltip,
        child: MotionMaterial(
          color: Colors.transparent,
          child: InkResponse(
            onTap: onPressed,
            excludeFromSemantics: true,
            radius: AppSpacing.topBarActionSize / 2,
            child: SizedBox.square(
              dimension: AppSpacing.topBarActionSize,
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: theme.colorScheme.surfaceContainer, shape: BoxShape.circle),
                  child: SizedBox.square(
                    dimension: AppSpacing.page,
                    child: Icon(icon, size: 20, color: theme.colorScheme.onSurface),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
