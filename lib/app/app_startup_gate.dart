/// 应用首次展示遮罩。
///
/// 真实路由始终保留在同一棵树中并正常布局、绘制和解码；遮罩隔离触摸与语义。
/// 首页报告首次可见内容就绪后撤下遮罩，不重新挂载路由。失败提供重试和诊断入口。
library;

import 'package:mg_read_motion/mg_read_motion.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/app/app_router.dart';
import 'package:mg_read/app/app_startup.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/library/application/library_page_controller.dart';

class AppStartupGate extends ConsumerStatefulWidget {
  const AppStartupGate({required this.child, this.waitWarningDelay = const Duration(seconds: 30), super.key});

  final Widget child;
  final Duration waitWarningDelay;

  @override
  ConsumerState<AppStartupGate> createState() => _AppStartupGateState();
}

class _AppStartupGateState extends ConsumerState<AppStartupGate> {
  AppStartupStatus? _lastStatus;
  bool _shellFrameScheduled = false;
  bool _loadingArmed = false;
  bool _showDiagnostics = false;
  bool _waitWarning = false;
  bool _wasBlocked = true;
  final FocusScopeNode _contentFocus = FocusScopeNode(debugLabel: 'startup-content');
  Timer? _waitDeadline;

  void _armWaitDeadline(AppStartupController startup) {
    _waitDeadline ??= Timer(widget.waitWarningDelay, () {
      if (!mounted || startup.isClosed || startup.isInteractive) return;
      startup.recordStage(startup.activePhase.name, resultState: 'timeout', errorCode: 'startup_wait_timeout');
      setState(() => _waitWarning = true);
    });
  }

  @override
  void dispose() {
    _waitDeadline?.cancel();
    _contentFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final startup = ref.watch(appStartupControllerProvider);
    return ValueListenableBuilder<AppStartupState>(
      valueListenable: startup,
      builder: (context, state, child) {
        final previous = _lastStatus;
        _lastStatus = state.status;
        if (state.isBooting && previous == AppStartupStatus.retryableFailure) {
          _showDiagnostics = false;
          _waitWarning = false;
          _waitDeadline?.cancel();
          _waitDeadline = null;
          _shellFrameScheduled = false;
          _loadingArmed = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            ref.invalidate(libraryPageControllerProvider);
            ref.invalidate(privateLibraryPageControllerProvider);
          });
        }
        if (!_shellFrameScheduled) {
          _shellFrameScheduled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || startup.isClosed) return;
            startup.recordShellFirstFrame(resultState: state.status.name);
            if (!startup.isInteractive) setState(() => _loadingArmed = true);
          });
        }
        final blocked = !startup.isInteractive && !_showDiagnostics;
        if (_wasBlocked && !blocked) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_wasBlocked) _contentFocus.nextFocus();
          });
        }
        _wasBlocked = blocked;
        if (blocked && state.status != AppStartupStatus.retryableFailure) {
          _armWaitDeadline(startup);
        } else {
          _waitDeadline?.cancel();
          _waitDeadline = null;
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              ignoring: blocked,
              child: ExcludeSemantics(
                excluding: blocked,
                child: FocusScope(
                  node: _contentFocus,
                  child: ExcludeFocus(
                    excluding: blocked,
                    // Route animations must progress while waiting for their frame.
                    child: RepaintBoundary(child: widget.child),
                  ),
                ),
              ),
            ),
            if (blocked)
              Positioned.fill(
                child: ColoredBox(
                  key: const Key('app-startup-mask'),
                  color: AppThemeTokens.of(context).pageBackground,
                  child: state.status == AppStartupStatus.retryableFailure || _waitWarning ? _notice(startup, state) : _loading(startup),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _loading(AppStartupController startup) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      label: startup.activePhase.label,
      excludeSemantics: true,
      child: _StartupContent(
        children: [
          Icon(Icons.auto_stories_rounded, size: 44, color: theme.colorScheme.primary),
          const SizedBox(height: AppSpacing.regular),
          Text('MgRead', style: theme.textTheme.headlineSmall),
          const SizedBox(height: AppSpacing.section),
          SizedBox.square(dimension: 24, child: _loadingArmed ? const MotionCircularProgressIndicator(strokeWidth: 2) : null),
          const SizedBox(height: AppSpacing.regular),
          Text(
            startup.activePhase.label,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Future<void> _openDiagnostics() async {
    if (_showDiagnostics) return;
    // 遮罩位于 MaterialApp.builder，外层 context 没有 GoRouter。保留原路由，
    // 诊断页返回时由启动状态决定是否仍需遮罩，避免绕过失败后的重试。
    setState(() => _showDiagnostics = true);
    try {
      await ref.read(appRouterProvider).push<void>(const DiagnosticsRoute().location);
    } finally {
      if (mounted) setState(() => _showDiagnostics = false);
    }
  }

  void _continueWaiting(AppStartupController startup) {
    setState(() => _waitWarning = false);
    _waitDeadline = null;
    _armWaitDeadline(startup);
  }

  Widget _notice(AppStartupController startup, AppStartupState state) {
    final theme = Theme.of(context);
    final failed = state.status == AppStartupStatus.retryableFailure;
    final description = switch (startup.activePhase) {
      AppStartupPhase.persistence => '暂时无法打开本地书架',
      AppStartupPhase.library => '暂时无法加载书架数据',
      AppStartupPhase.settings => '暂时无法读取应用设置',
      AppStartupPhase.firstFrame => '暂时无法显示书架',
    };
    return _StartupContent(
      children: [
        if (MediaQuery.sizeOf(context).height >= 400) ...[
          Icon(
            failed ? Icons.error_outline_rounded : Icons.hourglass_top_rounded,
            color: failed ? theme.colorScheme.error : theme.colorScheme.primary,
            size: 36,
          ),
          const SizedBox(height: AppSpacing.comfortable),
        ],
        Semantics(
          liveRegion: true,
          header: true,
          child: Text(failed ? '启动失败' : '启动耗时较长', style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
        ),
        const SizedBox(height: AppSpacing.compact),
        Text(failed ? description : startup.activePhase.label, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
        if (failed) ...[
          const SizedBox(height: AppSpacing.unit),
          Text(
            '诊断代码：${state.errorCode ?? 'startup_failed'}',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: AppSpacing.comfortable),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppSpacing.regular,
          runSpacing: AppSpacing.unit,
          children: [
            FilledButton(
              autofocus: true,
              key: failed ? const Key('startup-retry') : const Key('startup-continue-waiting'),
              onPressed: failed ? startup.retry : () => _continueWaiting(startup),
              child: Text(failed ? '重试' : '继续等待'),
            ),
            TextButton(key: const Key('startup-diagnostics'), onPressed: _openDiagnostics, child: const Text('查看诊断')),
          ],
        ),
      ],
    );
  }
}

class _StartupContent extends StatelessWidget {
  const _StartupContent({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return MotionMaterial(
      color: Colors.transparent,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.compact),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      ),
    );
  }
}
