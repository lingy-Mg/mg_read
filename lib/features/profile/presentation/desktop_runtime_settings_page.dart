/// Desktop JavaScript host choice. Saves through Runtime-owned launch settings;
/// active/selected stay distinct until a full process restart. Node remains
/// available as a compatibility option and shares installed sources with Bun.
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

final desktopRuntimeSettingsProvider = Provider<DesktopRuntimeSettings>((ref) => DesktopRuntimeSettings.instance);

class DesktopRuntimeSettingsPage extends ConsumerStatefulWidget {
  const DesktopRuntimeSettingsPage({required this.onBackRequested, super.key});
  final VoidCallback onBackRequested;

  @override
  ConsumerState<DesktopRuntimeSettingsPage> createState() => _DesktopRuntimeSettingsPageState();
}

class _DesktopRuntimeSettingsPageState extends ConsumerState<DesktopRuntimeSettingsPage> {
  bool _busy = false;
  String? _error;

  String _label(DesktopRuntimeBackend backend) => backend == DesktopRuntimeBackend.bun ? 'Bun' : 'Node.js';

  Future<void> _select(DesktopRuntimeBackend backend) async {
    final settings = ref.read(desktopRuntimeSettingsProvider);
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
      final restart = await showRuntimeRestartPrompt(context, '已选择 ${_label(backend)}。重启后启用，已安装的数据源保留。当前阅读、播放和下载会中断。');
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
          _error = '自动重启失败，请重试，或完全退出 App 后重新打开。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(desktopRuntimeSettingsProvider);
    return MotionScaffold(
      body: SafeArea(
        child: AppSecondaryPageContent(
          child: Column(
            children: [
              AppSecondaryPageTopBar(title: 'JavaScript 运行时', onBack: widget.onBackRequested),
              Expanded(
                child: ProfileDetailList(
                  padding: const EdgeInsets.symmetric(horizontal: AppDetailMetrics.horizontalPadding, vertical: AppSpacing.regular),
                  children: [
                    ProfilePanel(
                      padding: const EdgeInsets.all(AppSpacing.comfortable),
                      child: ProfileSectionHeading(
                        key: const Key('desktop-runtime-active'),
                        icon: Icons.memory_rounded,
                        title: '当前运行：${_label(settings.active)}',
                        description: '两种运行时共用已安装的数据源和配置，切换后无需重新导入。每次只运行所选的一种；遇到数据源兼容问题时，可切回 Node.js。',
                      ),
                    ),
                    const SizedBox(height: AppSpacing.regular),
                    for (final backend in DesktopRuntimeBackend.values)
                      RuntimeBackendOption(
                        actionKey: Key('desktop-runtime-${backend.name}'),
                        title: _label(backend),
                        description: backend == DesktopRuntimeBackend.node
                            ? '26.10.0 · 默认运行时'
                            : settings.supportsBun
                            ? '${DesktopRuntimeSettings.bunVersion} · 随 App 内置'
                            : '当前安装包缺少 Bun，请重新安装完整版本',
                        selected: settings.selected == backend,
                        supported: backend != DesktopRuntimeBackend.bun || settings.supportsBun,
                        busy: _busy,
                        onSelected: () => _select(backend),
                      ),
                    if (settings.restartRequired) ...[
                      const SizedBox(height: AppSpacing.regular),
                      ProfileNotice(
                        icon: Icons.restart_alt_rounded,
                        message: '待启用：${_label(settings.selected)}，重启后生效。',
                        key: const Key('desktop-runtime-pending'),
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
                        key: const Key('desktop-runtime-error'),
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
