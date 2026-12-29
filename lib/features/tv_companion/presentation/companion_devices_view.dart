/// Device workspace renders live endpoint projections and connection state.
/// The page owns sorting, expiry filtering, IO and discovery subscriptions.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';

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
            Expanded(
              child: Text(connected ? '其他电视' : '附近的电视', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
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
        if (error != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.info_outline_rounded, color: theme.colorScheme.error),
            title: Text(error!, style: theme.textTheme.bodyMedium),
          )
        else if (available.isEmpty && !connected && !pending)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Column(
              children: [
                Icon(Icons.tv_rounded, size: 36, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(height: AppSpacing.regular),
                Text(busy ? '正在寻找局域网中的 TV' : '还没有发现电视', style: theme.textTheme.titleMedium),
                const SizedBox(height: AppSpacing.compact),
                Text(
                  discovering ? '在同一网络的电视上打开 MgRead TV 模式' : '可刷新搜索，或输入电视地址',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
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
          title: const Text('连接帮助与工具'),
          tilePadding: EdgeInsets.zero,
          children: [
            const ListTile(title: Text('如果找不到电视，请确认两台设备在同一局域网，并关闭访客 Wi-Fi 的设备隔离。')),
            tools,
          ],
        ),
        const SizedBox(height: AppSpacing.compact),
      ],
    );
  }

  Widget _connection(BuildContext context, {required bool connected}) {
    final theme = Theme.of(context);
    return CompanionPanel(
      tonal: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: CompanionStatusBadge(
              label: !connected
                  ? status == CompanionConnectionStatus.reconnecting
                        ? '正在重新连接'
                        : '正在连接'
                  : stale
                  ? '状态更新延迟'
                  : '已连接',
              active: connected && !stale,
            ),
          ),
          const SizedBox(height: AppSpacing.comfortable),
          Row(
            children: [
              Icon(Icons.connected_tv_rounded, size: 42, color: theme.colorScheme.primary),
              const SizedBox(width: AppSpacing.regular),
              Expanded(
                child: Text(selectedLabel, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.regular),
          Text(
            !connected
                ? '连接建立后即可遥控和选片。'
                : stale
                ? '正在等待 TV 的最新状态，遥控操作暂时停用。'
                : playingTitle != null
                ? '当前视频 · $playingTitle'
                : 'TV 已就绪，可以遥控或挑选影片。',
            style: theme.textTheme.bodyMedium,
          ),
          if (connected) ...[
            const SizedBox(height: AppSpacing.comfortable),
            Wrap(
              spacing: AppSpacing.compact,
              runSpacing: AppSpacing.compact,
              children: [
                FilledButton.icon(onPressed: onRemote, icon: const Icon(Icons.settings_remote_outlined), label: const Text('打开遥控')),
                OutlinedButton.icon(onPressed: onCatalog, icon: const Icon(Icons.search_rounded), label: const Text('去 TV 找片')),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.compact),
          if (connected)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: busy ? null : onDisconnect, child: const Text('断开连接')),
            ),
          if (connected) Text('断开手机连接后，TV 仍会继续播放。', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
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
