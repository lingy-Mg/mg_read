/// Android Node host selection. Persist via the Runtime's typed launch settings;
/// keep the active host unchanged until the user restarts the app process.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/core/lifecycle/app_restart.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_detail_list.dart';
import 'package:mg_read/features/profile/presentation/widgets/runtime_backend_option.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

final androidNodeRuntimeSettingsProvider = Provider<AndroidNodeRuntimeSettings>((ref) => AndroidNodeRuntimeSettings.instance);

class NodeRuntimeSettingsPage extends ConsumerStatefulWidget {
  const NodeRuntimeSettingsPage({required this.onBackRequested, super.key});

  final VoidCallback onBackRequested;

  @override
  ConsumerState<NodeRuntimeSettingsPage> createState() => _NodeRuntimeSettingsPageState();
}

class _NodeRuntimeSettingsPageState extends ConsumerState<NodeRuntimeSettingsPage> {
  bool _busy = false;
  String? _error;

  String _label(AndroidNodeBackend backend) => switch (backend) {
    AndroidNodeBackend.javet => 'Javet 内嵌运行时',
    AndroidNodeBackend.nodeProcess => 'Node.js 独立进程',
  };

  Future<void> _select(AndroidNodeBackend backend) async {
    final settings = ref.read(androidNodeRuntimeSettingsProvider);
    if (_busy || settings.selected == backend) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await settings.select(backend);
      if (!mounted) return;
      setState(() => _busy = false);
      if (!settings.restartRequired) return;
      final restart = await showRuntimeRestartPrompt(context, '已选择${_label(backend)}。重启 App 后启用，当前阅读、播放和下载会中断。');
      if (restart == true && mounted) await _restart();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '保存失败，请重试。';
        });
      }
    }
  }

  Future<void> _restart() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(appRestartProvider)();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '自动重启失败，请重试，或完全关闭 App 后重新打开。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(androidNodeRuntimeSettingsProvider);
    return MotionScaffold(
      body: SafeArea(
        child: AppSecondaryPageContent(
          child: Column(
            children: [
              AppSecondaryPageTopBar(title: 'Node.js 运行时', onBack: widget.onBackRequested),
              Expanded(
                child: ProfileDetailList(
                  padding: const EdgeInsets.symmetric(horizontal: AppDetailMetrics.horizontalPadding, vertical: AppSpacing.regular),
                  children: [
                    ProfilePanel(
                      padding: const EdgeInsets.all(AppSpacing.comfortable),
                      child: ProfileSectionHeading(
                        key: const Key('node-runtime-active'),
                        icon: Icons.memory_rounded,
                        title: '当前运行：${_label(settings.active)}',
                        description: settings.supportsJavet ? '可选择当前设备支持的运行时。切换将在重启后生效，已安装的数据源保留。' : '当前设备使用 Node.js 独立进程运行数据源。',
                      ),
                    ),
                    const SizedBox(height: AppSpacing.regular),
                    for (final backend in AndroidNodeBackend.values)
                      RuntimeBackendOption(
                        actionKey: Key('node-runtime-${backend.name}'),
                        title: _label(backend),
                        description: backend == AndroidNodeBackend.javet
                            ? settings.supportsJavet
                                  ? '在 App 进程内运行'
                                  : '当前设备不支持此运行时'
                            : settings.supportsNodeProcess
                            ? '在独立进程中运行'
                            : '当前安装包不包含此运行时',
                        selected: settings.selected == backend,
                        supported: backend == AndroidNodeBackend.javet ? settings.supportsJavet : settings.supportsNodeProcess,
                        busy: _busy,
                        onSelected: () => _select(backend),
                      ),
                    if (settings.restartRequired) ...[
                      const SizedBox(height: AppSpacing.regular),
                      ProfileNotice(
                        icon: Icons.restart_alt_rounded,
                        message: '待启用：${_label(settings.selected)}，重启后生效。',
                        key: const Key('node-runtime-pending'),
                      ),
                      const SizedBox(height: AppSpacing.regular),
                      FilledButton(onPressed: _busy ? null : _restart, child: const Text('立即重启')),
                    ],
                    if (_busy) const MotionLinearProgressIndicator(),
                    if (_error != null)
                      ProfileNotice(
                        icon: Icons.error_outline_rounded,
                        warning: true,
                        message: _error!,
                        key: const Key('node-runtime-error'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
