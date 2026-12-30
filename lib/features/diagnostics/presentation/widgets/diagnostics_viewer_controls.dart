/// Recording controls for the diagnostics page.
/// The page owns asynchronous changes, file admission and capture lifetime;
/// these controls keep detailed collection separate from explicit file saving.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';

class DiagnosticsViewerRecordingPanel extends StatelessWidget {
  const DiagnosticsViewerRecordingPanel({
    required this.detailed,
    required this.saving,
    required this.busy,
    required this.onDetailedChanged,
    required this.onSavingChanged,
    required this.debugPanel,
    this.onCheck,
    this.onHealth,
    this.errorCode,
    super.key,
  });

  final bool detailed;
  final bool saving;
  final bool busy;
  final ValueChanged<bool> onDetailedChanged;
  final ValueChanged<bool> onSavingChanged;
  final VoidCallback? onCheck;
  final VoidCallback? onHealth;
  final Widget debugPanel;
  final String? errorCode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final secondary = theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText);
    final divider = Divider(height: 1, thickness: .5, indent: 64, endIndent: AppSpacing.comfortable, color: tokens.divider);
    Widget symbol(IconData icon, {bool active = false}) => Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(color: active ? tokens.accentSoft : tokens.mutedSurface, borderRadius: AppRadii.control),
      child: Icon(icon, size: 20, color: active ? tokens.accent : tokens.mutedText),
    );

    Widget link(IconData icon, String title, String hint, VoidCallback action) => ListTile(
      leading: symbol(icon),
      title: Text(title),
      subtitle: Text(hint),
      trailing: const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: action,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('排查工具', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppSpacing.regular),
        MotionMaterial(
          color: tokens.surface,
          borderRadius: AppRadii.detailCard,
          clipBehavior: Clip.antiAlias,
          child: ListTileTheme(
            data: ListTileThemeData(
              titleTextStyle: theme.textTheme.titleSmall,
              subtitleTextStyle: secondary,
              iconColor: tokens.mutedText,
              horizontalTitleGap: AppSpacing.regular,
              minVerticalPadding: AppSpacing.regular,
              contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (onCheck != null) ...[link(Icons.troubleshoot_rounded, '数据源自检', '检查已启用的数据源能否使用', onCheck!), divider],
                if (onHealth != null) ...[link(Icons.monitor_heart_outlined, '运行状态', '查看数据源引擎和启用情况', onHealth!), divider],
                ExpansionTile(
                  key: const PageStorageKey('diagnostics-recording-options'),
                  leading: symbol(Icons.manage_search_rounded, active: detailed || saving),
                  title: Text(detailed ? '正在记录排查过程' : '记录设置'),
                  subtitle: Text(
                    [detailed ? '15 分钟后自动停止详细记录' : '仅记录警告与错误', saving ? '文件保存已开启' : '仅本次运行'].join(' · '),
                    style: secondary?.copyWith(color: detailed || saving ? tokens.accent : null),
                  ),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  children: [
                    MotionSwitchListTile.adaptive(
                      key: const Key('diagnostics-detail-switch'),
                      title: const Text('详细记录'),
                      subtitle: Text('开启后回到出问题的页面再试一次。离开此页仍会记录操作过程，15 分钟后自动停止。', style: secondary),
                      value: detailed,
                      onChanged: busy ? null : onDetailedChanged,
                    ),
                    MotionSwitchListTile.adaptive(
                      key: const Key('diagnostics-master-switch'),
                      title: const Text('保存到文件'),
                      subtitle: Text(saving ? '可在历史记录中导出，关闭后立即停止写入。' : '需要重启后回看或导出时开启，不会同时开启详细记录。', style: secondary),
                      value: saving,
                      onChanged: busy ? null : onSavingChanged,
                    ),
                    if (busy) const LinearProgressIndicator(minHeight: 2),
                    if (errorCode != null)
                      Padding(
                        padding: const EdgeInsets.all(AppSpacing.regular),
                        child: Text(
                          '未能更改记录设置，请稍后重试。',
                          key: const Key('diagnostics-capture-message'),
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                        ),
                      ),
                  ],
                ),
                divider,
                ExpansionTile(
                  key: const PageStorageKey('diagnostics-remote-inspector'),
                  leading: symbol(Icons.devices_rounded),
                  title: const Text('使用浏览器排查'),
                  subtitle: Text('仅在可信网络中开启', style: secondary),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  children: [debugPanel],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.regular),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.lock_outline_rounded, size: 16, color: tokens.mutedText),
            const SizedBox(width: AppSpacing.compact),
            Expanded(child: Text(saving ? '记录文件可能包含访问地址和请求内容。分享前请检查个人信息。' : '记录仅保留在内存中，退出应用后清除。', style: secondary)),
          ],
        ),
      ],
    );
  }
}
