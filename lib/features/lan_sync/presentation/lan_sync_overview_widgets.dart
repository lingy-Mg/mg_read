/// 局域网同步空闲态的主视觉、角色入口与使用提示。
///
/// 仅负责视觉和点击意图；网络状态与操作生命周期仍由页面控制器持有。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';

const String _transferTipsAsset = 'assets/illustrations/page_backdrops/lan_sync_transfer_tips.png';

class LanSyncOverviewCard extends StatelessWidget {
  const LanSyncOverviewCard({required this.enabled, required this.onChanged, super.key});

  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return MotionMaterial(
      key: const Key('lan-sync-overview'),
      color: tokens.mutedSurface,
      borderRadius: AppRadii.card,
      clipBehavior: Clip.antiAlias,
      child: MotionSwitchListTile.adaptive(
        key: const Key('lan-sync-enabled'),
        secondary: Icon(enabled ? Icons.wifi_rounded : Icons.wifi_off_rounded, color: tokens.mutedText),
        title: Text('启用局域网同步', style: Theme.of(context).textTheme.titleMedium),
        subtitle: Text('关闭后停止接收同步和发送同步广播，以节省电量', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.mutedText)),
        value: enabled,
        onChanged: onChanged,
      ),
    );
  }
}

class LanSyncRoleChooser extends StatelessWidget {
  const LanSyncRoleChooser({required this.onSend, required this.onReceive, super.key});

  final VoidCallback onSend;
  final VoidCallback onReceive;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints constraints) {
      final List<Widget> cards = <Widget>[
        LanSyncActionTile(
          key: const Key('lan-sync-send'),
          icon: Icons.file_upload_outlined,
          title: '发送数据',
          description: '将本机的数据源、书架和阅读进度发送到其他设备',
          onTap: onSend,
        ),
        LanSyncActionTile(
          key: const Key('lan-sync-receive'),
          icon: Icons.file_download_outlined,
          title: '接收数据',
          description: '从其他设备接收数据，预览版本与冲突后再导入',
          onTap: onReceive,
        ),
      ];
      if (constraints.maxWidth < 700) {
        return Column(
          children: <Widget>[
            for (int index = 0; index < cards.length; index++) ...<Widget>[
              if (index > 0) const SizedBox(height: AppSpacing.regular),
              cards[index],
            ],
          ],
        );
      }
      final double gap = AppSpacing.regular;
      final double cardWidth = (constraints.maxWidth - gap * (cards.length - 1)) / cards.length;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: cards.map((Widget card) => SizedBox(width: cardWidth, child: card)).toList(),
      );
    },
  );
}

class LanSyncSectionHeader extends StatelessWidget {
  const LanSyncSectionHeader({required this.title, required this.description, super.key});

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppSpacing.unit),
        Text(description, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.mutedText)),
      ],
    );
  }
}

class LanSyncActionTile extends StatelessWidget {
  const LanSyncActionTile({required this.icon, required this.title, required this.description, required this.onTap, super.key});

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return MotionMaterial(
      color: tokens.surface,
      borderRadius: AppRadii.card,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.comfortable),
            child: Row(
              children: <Widget>[
                Icon(icon, color: tokens.mutedText),
                const SizedBox(width: AppSpacing.regular),
                Expanded(
                  child: LanSyncSectionHeader(title: title, description: description),
                ),
                const SizedBox(width: AppSpacing.compact),
                if (onTap != null) Icon(Icons.chevron_right_rounded, color: tokens.mutedText),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class LanSyncTipsCard extends StatelessWidget {
  const LanSyncTipsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool wide = constraints.maxWidth >= 700;
        return DecoratedBox(
          decoration: BoxDecoration(color: tokens.surface, borderRadius: AppRadii.card),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.comfortable),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(Icons.tips_and_updates_outlined, color: tokens.mutedText, size: 20),
                          const SizedBox(width: AppSpacing.compact),
                          Expanded(child: Text('使用提示', style: Theme.of(context).textTheme.titleMedium)),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.regular),
                      const _TipLine(number: 1, text: '确保所有设备连接到同一 Wi-Fi 或私有局域网'),
                      const _TipLine(number: 2, text: '已配对设备使用认证连接，不会上传云端'),
                      const _TipLine(number: 3, text: '传输期间请保持应用在前台，并等待完成提示'),
                      const _TipLine(number: 4, text: '临时传输不加密，请仅在可信网络内使用'),
                    ],
                  ),
                ),
                if (wide) ...<Widget>[
                  const SizedBox(width: AppSpacing.section),
                  SizedBox(
                    width: 260,
                    height: 180,
                    child: Image.asset(_transferTipsAsset, fit: BoxFit.contain, filterQuality: FilterQuality.high),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TipLine extends StatelessWidget {
  const _TipLine({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.mutedText);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.compact),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 20,
            child: Text('$number.', textAlign: TextAlign.center, style: style),
          ),
          const SizedBox(width: AppSpacing.compact),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}
