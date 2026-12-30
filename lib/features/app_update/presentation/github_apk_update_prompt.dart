/// User confirmation surface for a newer Android APK.
///
/// The app shell owns when this prompt is shown; this file owns only the
/// release notes, link to this version's GitHub Release, and the user's
/// install-or-later choice. Its progress route shows download, verification,
/// and installer handoff; it owns and disposes the progress paint throttle.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/motion/app_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:mg_read/features/app_update/application/github_apk_update.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'github_apk_update_tv_prompt.dart';

Future<bool?> showGitHubApkUpdatePrompt(
  BuildContext context,
  GitHubApkRelease release, {
  Future<bool> Function(Uri uri)? openReleasePage,
}) => showDialog<bool>(
  context: context,
  animationStyle: AppMotion.overlayStyle(context),
  requestFocus: true,
  barrierDismissible: false,
  builder: motionOverlayBuilder(
    context,
    (context) => TvModeScope.isEnabled(context)
        ? GitHubApkUpdateTvPrompt(
            notes: _releaseNotesForPrompt(release.releaseNotes),
            onOpenRelease: () => unawaited((openReleasePage ?? _openReleasePage)(release.releaseUrl)),
            onLater: () => Navigator.of(context).pop(false),
            onInstall: () => Navigator.of(context).pop(true),
          )
        : MotionAlertDialog(
            key: const Key('github-apk-update-prompt'),
            title: const Text('发现新版本'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '更新内容',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    SelectableText(
                      _releaseNotesForPrompt(release.releaseNotes),
                      key: const Key('github-apk-update-release-notes'),
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 12),
                    TextButton.icon(
                      key: const Key('github-apk-update-release-link'),
                      onPressed: () async {
                        final open = openReleasePage ?? _openReleasePage;
                        await open(release.releaseUrl);
                      },
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: const Text('在 GitHub 查看此版本'),
                    ),
                  ],
                ),
              ),
            ),
            actions: <Widget>[
              TextButton(
                key: const Key('github-apk-update-later'),
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant),
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('稍后'),
              ),
              FilledButton(
                key: const Key('github-apk-update-install'),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('下载安装'),
              ),
            ],
          ),
  ),
);

String _releaseNotesForPrompt(String releaseNotes) {
  final lines = releaseNotes.trim().split(RegExp(r'\r?\n'));
  if (lines.isNotEmpty && lines.first.startsWith('MgRead ') && lines.first.endsWith('更新内容')) {
    lines.removeAt(0);
  }
  return lines.where((line) => !line.startsWith('完整提交范围：')).join('\n').trim();
}

Future<bool> _openReleasePage(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

Future<void> showGitHubApkUpdateInstallProgress(
  BuildContext context,
  Future<void> Function(GitHubApkDownloadProgressCallback onProgress) install,
) async {
  final result = await showDialog<_ApkUpdateProgressResult>(
    context: context,
    animationStyle: AppMotion.overlayStyle(context),
    barrierDismissible: false,
    builder: motionOverlayBuilder(context, (_) => _GitHubApkUpdateProgressDialog(install: install)),
  );
  if (result case _ApkUpdateProgressFailure(:final error, :final stackTrace)) {
    Error.throwWithStackTrace(error, stackTrace);
  }
}

sealed class _ApkUpdateProgressResult {
  const _ApkUpdateProgressResult();
}

final class _ApkUpdateProgressSuccess extends _ApkUpdateProgressResult {
  const _ApkUpdateProgressSuccess();
}

final class _ApkUpdateProgressFailure extends _ApkUpdateProgressResult {
  const _ApkUpdateProgressFailure(this.error, this.stackTrace);

  final Object error;
  final StackTrace stackTrace;
}

class _GitHubApkUpdateProgressDialog extends StatefulWidget {
  const _GitHubApkUpdateProgressDialog({required this.install});

  final Future<void> Function(GitHubApkDownloadProgressCallback onProgress) install;

  @override
  State<_GitHubApkUpdateProgressDialog> createState() => _GitHubApkUpdateProgressDialogState();
}

class _GitHubApkUpdateProgressDialogState extends State<_GitHubApkUpdateProgressDialog> {
  GitHubApkDownloadProgress? _progress;
  GitHubApkDownloadProgress? _pendingProgress;
  Timer? _progressTimer;
  DateTime? _lastPaintAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_install()));
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    super.dispose();
  }

  Future<void> _install() async {
    _ApkUpdateProgressResult result;
    try {
      await widget.install(_onProgress);
      result = const _ApkUpdateProgressSuccess();
    } on Object catch (error, stackTrace) {
      result = _ApkUpdateProgressFailure(error, stackTrace);
    }
    if (mounted) Navigator.of(context).pop(result);
  }

  void _onProgress(GitHubApkDownloadProgress progress) {
    if (!mounted) return;
    _pendingProgress = progress;
    final now = DateTime.now();
    final isComplete = progress.totalBytes > 0 && progress.receivedBytes >= progress.totalBytes;
    final stageChanged = progress.stage != _progress?.stage;
    if (_lastPaintAt == null || stageChanged || isComplete || now.difference(_lastPaintAt!) >= const Duration(milliseconds: 120)) {
      _progressTimer?.cancel();
      _progressTimer = null;
      setState(() {
        _progress = progress;
        _pendingProgress = null;
      });
      _lastPaintAt = now;
    } else {
      _progressTimer ??= Timer(const Duration(milliseconds: 120), () {
        if (!mounted || _pendingProgress == null) return;
        setState(() {
          _progress = _pendingProgress;
          _pendingProgress = null;
        });
        _lastPaintAt = DateTime.now();
        _progressTimer = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = _progress;
    final fraction = progress?.fraction;
    final stage = progress?.stage ?? GitHubApkUpdateStage.downloading;
    final downloading = stage == GitHubApkUpdateStage.downloading;
    final title = switch (stage) {
      GitHubApkUpdateStage.downloading => '正在下载更新',
      GitHubApkUpdateStage.verifying => '正在校验',
      GitHubApkUpdateStage.openingInstaller => '正在打开安装器',
    };
    final detail = switch (stage) {
      GitHubApkUpdateStage.verifying => '下载完成，正在检查安装包完整性…',
      GitHubApkUpdateStage.openingInstaller => '校验完成，正在打开系统安装器…',
      GitHubApkUpdateStage.downloading =>
        progress == null
            ? '正在连接 GitHub…'
            : fraction == null
            ? '已下载 ${_formatApkBytes(progress.receivedBytes)}'
            : '${(fraction * 100).round()}%  ·  ${_formatApkBytes(progress.receivedBytes)} / ${_formatApkBytes(progress.totalBytes)}',
    };
    return PopScope(
      canPop: false,
      child: MotionDialog.fullscreen(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Icon(
                      switch (stage) {
                        GitHubApkUpdateStage.downloading => Icons.downloading_rounded,
                        GitHubApkUpdateStage.verifying => Icons.verified_user_outlined,
                        GitHubApkUpdateStage.openingInstaller => Icons.install_mobile_rounded,
                      },
                      size: 40,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 16),
                    Text(title, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
                    const SizedBox(height: 24),
                    MotionLinearProgressIndicator(value: downloading ? fraction : null),
                    const SizedBox(height: 12),
                    Text(detail, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
                    const SizedBox(height: 16),
                    Text(
                      '校验完成后将在系统安装器中确认安装。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _formatApkBytes(int bytes) {
  const bytesPerMegabyte = 1024 * 1024;
  if (bytes < bytesPerMegabyte) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / bytesPerMegabyte).toStringAsFixed(1)} MB';
}
