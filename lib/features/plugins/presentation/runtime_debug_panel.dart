/// Runtime Debug inspector controls shared by the debug center and source help.
///
/// The Runtime owns listener state and returned endpoints. This widget only
/// renders that projection and provides explicit copy/open actions.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_debug_http.dart';

typedef RuntimeDebugEndpointLauncher = Future<bool> Function(Uri endpoint);

class RuntimeDebugPanel extends ConsumerWidget {
  const RuntimeDebugPanel({this.endpointLauncher, this.embedded = false, super.key});

  final RuntimeDebugEndpointLauncher? endpointLauncher;
  final bool embedded;

  Future<void> _copyEndpoint(BuildContext context, String endpoint) async {
    try {
      await Clipboard.setData(ClipboardData(text: endpoint));
    } on Object {
      if (context.mounted) ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('地址复制失败，请稍后重试。')));
      return;
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('调试地址已复制。')));
  }

  Future<void> _openEndpoint(BuildContext context, String endpoint) async {
    final uri = Uri.tryParse(endpoint);
    var launched = false;
    if (uri != null && uri.scheme == 'http' && uri.path == '/__debug') {
      try {
        launched = await (endpointLauncher ?? _launchRuntimeDebugEndpoint)(uri);
      } on Object {
        launched = false;
      }
    }
    if (!context.mounted || launched) return;
    ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('无法调用系统浏览器打开调试页面。')));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(pluginRuntimeDebugHttpProvider);
    final value = switch (state) {
      AsyncData<PluginRuntimeDebugHttp>(:final value) => value,
      _ => const PluginRuntimeDebugHttp.disabled(),
    };
    final temporaryPort = value.endpoints.isEmpty ? null : Uri.tryParse(value.endpoints.first)?.port;
    final tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: tokens.surface, borderRadius: AppRadii.detailCard),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.comfortable,
          embedded ? 0 : AppSpacing.comfortable,
          AppSpacing.comfortable,
          AppSpacing.regular,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (!embedded)
              Row(
                children: <Widget>[
                  Icon(Icons.devices_rounded, color: tokens.mutedText, size: 22),
                  const SizedBox(width: AppSpacing.compact),
                  Expanded(child: Text('浏览器调试', style: Theme.of(context).textTheme.titleMedium)),
                  if (state.isLoading) const SizedBox.square(dimension: 18, child: MotionCircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
            if (!embedded) const SizedBox(height: AppSpacing.compact),
            Text(
              '开启后，能访问此地址的设备可查看数据源请求、网址、查询参数、运行日志和最近错误。仅在可信网络开启，排查完成后请关闭。',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
            ),
            const SizedBox(height: AppSpacing.compact),
            if (TvModeScope.isEnabled(context))
              TvFocusable(
                key: const Key('runtime-debug-http-toggle'),
                selected: value.configuredEnabled,
                onPressed: state.isLoading
                    ? null
                    : () => ref.read(pluginRuntimeDebugHttpProvider.notifier).setEnabled(!value.configuredEnabled),
                child: Text(value.configuredEnabled ? '关闭浏览器调试' : '开启浏览器调试'),
              )
            else
              MotionMaterial(
                type: MaterialType.transparency,
                child: MotionSwitchListTile.adaptive(
                  key: const Key('runtime-debug-http-toggle'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('允许浏览器访问'),
                  subtitle: Text(value.enabled ? '在浏览器中打开下方地址。' : '开启后将在本机提供访问地址。'),
                  value: value.configuredEnabled,
                  onChanged: state.isLoading ? null : (enabled) => ref.read(pluginRuntimeDebugHttpProvider.notifier).setEnabled(enabled),
                ),
              ),
            if (state.hasError)
              Text('无法读取调试状态，请检查数据源引擎是否正常运行。', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.warning)),
            if (value.configuredEnabled && !value.enabled)
              Text('调试服务暂不可用。开启设置已保留，下次启动时将重试。', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.warning)),
            if (value.usingTemporaryPort)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.unit),
                child: Text(
                  '固定端口 52173 当前不可用，已临时使用端口 ${temporaryPort ?? '--'}。下次启动仍会优先尝试 52173。',
                  key: const Key('runtime-debug-http-temporary-port'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.warning),
                ),
              ),
            if (value.endpoints.isNotEmpty) ...<Widget>[
              const SizedBox(height: AppSpacing.compact),
              Text('可访问 IP 地址（${value.endpoints.length}）', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: AppSpacing.unit),
              for (final endpoint in value.endpoints)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.unit),
                  child: _RuntimeDebugEndpointCard(
                    endpoint: endpoint,
                    onCopy: () => unawaited(_copyEndpoint(context, endpoint)),
                    onOpen: () => unawaited(_openEndpoint(context, endpoint)),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<bool> _launchRuntimeDebugEndpoint(Uri endpoint) => launchUrl(endpoint, mode: LaunchMode.externalApplication);

class _RuntimeDebugEndpointCard extends StatelessWidget {
  const _RuntimeDebugEndpointCard({required this.endpoint, required this.onCopy, required this.onOpen});

  final String endpoint;
  final VoidCallback onCopy;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final uri = Uri.tryParse(endpoint);
    final host = uri?.host ?? '--';
    final port = uri?.port.toString() ?? '--';
    final scope = host == '127.0.0.1' ? '本机 IP' : '局域网 IP';
    return Container(
      key: Key('runtime-debug-http-endpoint-$endpoint'),
      padding: const EdgeInsets.all(AppSpacing.regular),
      decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.surface),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(child: Text('$scope：$host', style: Theme.of(context).textTheme.labelMedium)),
              Text('端口：$port', style: Theme.of(context).textTheme.labelMedium?.copyWith(color: tokens.mutedText)),
            ],
          ),
          const SizedBox(height: AppSpacing.unit),
          SelectableText(endpoint, key: Key('runtime-debug-http-url-$endpoint'), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: AppSpacing.compact),
          Wrap(
            spacing: AppSpacing.unit,
            runSpacing: AppSpacing.unit,
            children: <Widget>[
              OutlinedButton.icon(
                key: Key('runtime-debug-http-copy-$endpoint'),
                onPressed: onCopy,
                icon: const Icon(Icons.copy_outlined),
                label: const Text('复制'),
              ),
              FilledButton.tonalIcon(
                key: Key('runtime-debug-http-open-$endpoint'),
                onPressed: onOpen,
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('打开'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
