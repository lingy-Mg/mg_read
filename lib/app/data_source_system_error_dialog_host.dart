import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:mg_read/app/app_router.dart';
import 'package:mg_read/shared/presentation/motion/app_motion.dart';
import 'package:mg_read/shared/presentation/widgets/app_error_report_dialog.dart';
import 'package:mg_read/app/data_source_system_error_reporter.dart';

typedef DataSourceDiagnosticCopy = Future<void> Function(String payload);

/// Shows one copyable, non-fatal data-source recovery dialog at a time.
final class DataSourceSystemErrorDialogHost extends StatefulWidget {
  const DataSourceSystemErrorDialogHost({required this.reporter, required this.child, this.copyReport = _copyToClipboard, super.key});

  final DataSourceSystemErrorReporter reporter;
  final Widget child;
  final DataSourceDiagnosticCopy copyReport;

  static Future<void> _copyToClipboard(String payload) => Clipboard.setData(ClipboardData(text: payload));

  @override
  State<DataSourceSystemErrorDialogHost> createState() => _DataSourceSystemErrorDialogHostState();
}

final class _DataSourceSystemErrorDialogHostState extends State<DataSourceSystemErrorDialogHost> {
  StreamSubscription<DataSourceSystemDiagnosticReport>? _subscription;
  var _displaying = false;
  var _scheduled = false;

  @override
  void initState() {
    super.initState();
    _subscription = widget.reporter.reports.listen(_enqueue);
    _scheduleDisplay();
  }

  @override
  void didUpdateWidget(covariant DataSourceSystemErrorDialogHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.reporter, widget.reporter)) return;
    unawaited(_subscription?.cancel());
    _subscription = widget.reporter.reports.listen(_enqueue);
    _scheduleDisplay();
  }

  void _enqueue(DataSourceSystemDiagnosticReport _) {
    if (mounted) _scheduleDisplay();
  }

  void _scheduleDisplay() {
    if (_scheduled || _displaying || !widget.reporter.hasPendingReports) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) unawaited(_displayNext());
    });
  }

  Future<void> _displayNext() async {
    if (_displaying) return;
    final navigator = appRootNavigatorKey.currentState;
    if (navigator == null || !navigator.mounted) {
      _scheduleDisplay();
      return;
    }
    final report = widget.reporter.takeNextReport();
    if (report == null) return;
    _displaying = true;
    try {
      await showDialog<void>(
        context: navigator.context,
        animationStyle: AppMotion.overlayStyle(navigator.context),
        barrierDismissible: false,
        builder: motionOverlayBuilder(
          navigator.context,
          (BuildContext context) => AppErrorReportDialog(
            title: '数据源系统异常',
            message: report.isDevelopmentReload
                ? '开发数据源构建失败，当前运行版本保持不变。'
                : report.quarantinedCount > 0
                ? '发现无法加载的数据源，已自动隔离。其他数据源可以继续使用。'
                : '数据源加载失败，其他数据源可以继续使用。',
            details: report.dialogPayload,
            copyKey: const Key('data-source-error-copy'),
            closeKey: const Key('data-source-error-close'),
            onCopy: () => widget.copyReport(report.copyPayload),
          ),
        ),
      );
    } catch (_) {
      // The overlay is optional and must not affect source isolation.
    } finally {
      _displaying = false;
      if (mounted) _scheduleDisplay();
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
