/// Device workspace renders live endpoint projections and connection state.
/// The page owns sorting, expiry filtering, IO and discovery subscriptions.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/widgets/app_status_panel.dart';

import '../domain/companion_models.dart';
import 'companion_widgets.dart';

class CompanionDevicesView extends StatelessWidget {
  const CompanionDevicesView({
    required this.endpoints,
    required this.status,
    required this.selectedId,
    required this.selectedLabel,
    required this.stale,
    required this.busy,
    required this.discovering,
    required this.onRefresh,
    required this.onManual,
    required this.onConnect,
    required this.onDisconnect,
    required this.onRemote,
    required this.onCatalog,
    required this.tools,
    this.error,
    this.playingTitle,
    super.key,
  });

  final List<CompanionEndpoint> endpoints;
  final CompanionConnectionStatus status;
  final String? selectedId, error, playingTitle;
  final String selectedLabel;
  final bool stale, busy, discovering;
  final VoidCallback onRefresh, onManual, onDisconnect, onRemote, onCatalog;
  final ValueChanged<CompanionEndpoint> onConnect;
  final Widget tools;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connected = status == CompanionConnectionStatus.connected;
    final pending = status == CompanionConnectionStatus.connecting || status == CompanionConnectionStatus.reconnecting;
    final available = endpoints.where((e) => !connected || e.deviceId != selectedId).toList();
    return ListView(
      key: const PageStorageKey('companion-devices-scroll'),
      padding: const EdgeInsets.all(AppSpacing.compactPagePadding),
      children: [
        if (connected || pending) ...[_connection(context, connected: connected), const SizedBox(height: AppSpacing.section)],
        Row(
          children: [
            Expanded(child: Text(connected ? '其他电视' : '附近的电视', style: theme.textTheme.titleMedium)),
            if (available.isNotEmpty) Text('${available.length} 台', style: theme.textTheme.labelMedium),
            MotionIconButtonSurface(
              child: IconButton(
                key: const Key('companion-refresh'),
                tooltip: '重新搜索',
                onPressed: busy ? null : onRefresh,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ),
          ],
        ),
        if (error != null && (connected || available.isNotEmpty))
          Semantics(
            liveRegion: true,
            child: Text(error!, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          )
        else if (error != null)
          AppStatusPanel(
            icon: Icons.wifi_off_rounded,
            title: '连接未完成',
            description: error,
            action: TextButton.icon(onPressed: busy ? null : onRefresh, icon: const Icon(Icons.refresh_rounded), label: const Text('重新搜索')),
          )
        else if (available.isEmpty && !connected && !pending)
          AppStatusPanel(
            icon: Icons.tv_rounded,
            title: busy ? '正在寻找局域网中的 TV' : '还没有发现电视',
            description: discovering ? '让电视和手机连到同一网络，在电视上打开 MgRead TV 模式。' : '可刷新搜索，或输入电视地址。',
          )
        else if (available.isEmpty && connected)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.compact),
            child: Text('暂未发现其他电视', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
        for (final endpoint in available) _device(context, endpoint),
        const SizedBox(height: AppSpacing.regular),
        OutlinedButton.icon(
          key: const Key('companion-manual'),
          onPressed: busy ? null : onManual,
          icon: const Icon(Icons.add_link_rounded),
          label: const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.unit),
            child: Text('手动输入 TV 地址'),
          ),
        ),
        const SizedBox(height: AppSpacing.section),
        ExpansionTile(
          title: Text('连接帮助与工具', style: theme.textTheme.bodyMedium),
          leading: const Icon(Icons.help_outline_rounded, size: 20),
          shape: const Border(),
          tilePadding: EdgeInsets.zero,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.regular),
              child: Text(
                '如果找不到电视，请确认两台设备在同一局域网，并关闭访客 Wi-Fi 的设备隔离。',
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            tools,
          ],
        ),
        const SizedBox(height: AppSpacing.compact),
      ],
    );
  }

  Widget _connection(BuildContext context, {required bool connected}) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return CompanionPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.connected_tv_rounded, size: 22, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: AppSpacing.compact),
              Expanded(child: Text(selectedLabel, style: theme.textTheme.titleMedium)),
              const SizedBox(width: AppSpacing.compact),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: CompanionStatusBadge(
                    label: !connected
                        ? (status == CompanionConnectionStatus.reconnecting ? '正在重新连接' : '正在连接')
                        : stale
                        ? '状态更新延迟'
                        : '已连接',
                    active: connected && !stale,
                  ),
                ),
              ),
            ],
          ),
          if (stale || !connected || playingTitle != null) ...[
            const SizedBox(height: AppSpacing.regular),
            Text(
              !connected
                  ? '连接后即可遥控和选片。'
                  : stale
                  ? '正在等待 TV 的最新状态，遥控操作暂时停用。'
                  : '正在播放 · $playingTitle',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
          if (connected) ...[
            const SizedBox(height: AppSpacing.comfortable),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: onRemote,
                    icon: const Icon(Icons.settings_remote_outlined, size: 18),
                    label: const Text('打开遥控'),
                  ),
                ),
                const SizedBox(width: AppSpacing.compact),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onCatalog,
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: const Text('去 TV 找片'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.compact),
            Row(
              children: [
                Expanded(child: Text('断开后电视仍会继续播放', style: muted)),
                TextButton(onPressed: busy ? null : onDisconnect, child: const Text('断开连接')),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _device(BuildContext context, CompanionEndpoint endpoint) => ListTile(
    key: Key('companion-connect-${endpoint.deviceId}'),
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.tv_rounded),
    title: Text(endpoint.label),
    subtitle: Text('${endpoint.address}:${endpoint.port}'),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: busy ? null : () => onConnect(endpoint),
  );
}
