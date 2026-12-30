/// Presentational building blocks for diagnostics lifecycle, files, events,
/// structured fields, and bounded text previews.
///
/// State, I/O, capture ownership, and refresh lifecycles remain in the parent
/// diagnostics viewer page; these widgets only render values and callbacks.
part of '../diagnostics_viewer_page.dart';

class _LogFilePicker extends StatelessWidget {
  const _LogFilePicker({
    required this.hasIssue,
    required this.files,
    required this.selectedFileId,
    required this.onSelected,
    required this.onDelete,
    required this.onExport,
  });
  final List<DiagnosticsViewerLogFile> files;
  final bool hasIssue;
  final String? selectedFileId;
  final ValueChanged<DiagnosticsViewerLogFile> onSelected;
  final VoidCallback onDelete;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final selected = files.where((file) => file.fileId == selectedFileId).firstOrNull;
    final history = files.where((file) => !file.isLive).toList();
    final live = selected?.isLive ?? true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(live ? (hasIssue ? '最近问题' : '最近记录') : '已保存的记录', style: theme.textTheme.titleMedium)),
            if (history.isNotEmpty)
              MotionPopupMenuSurface(
                child: PopupMenuButton<DiagnosticsViewerLogFile>(
                  popUpAnimationStyle: motionDisabled(context) ? AnimationStyle.noAnimation : null,
                  key: const Key('diagnostics-history'),
                  tooltip: '查看历史记录',
                  onSelected: onSelected,
                  itemBuilder: (context) => files
                      .map(
                        (file) => PopupMenuItem(
                          key: Key('diagnostics-log-${file.fileId}'),
                          value: file,
                          child: _LogFileLabel(file: file, selected: file.fileId == selectedFileId),
                        ),
                      )
                      .toList(),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.history_rounded, size: 20, color: tokens.mutedText),
                          const SizedBox(width: AppSpacing.unit),
                          Text('历史记录', style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (selected != null && !live) ...[
          Text(
            '${_formatFileDate(selected.startedAtUtcMicros)} · ${formatTransferBytes(selected.storedBytes)}',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
          ),
          const SizedBox(height: AppSpacing.unit),
          Text('导出文件可能包含请求内容，分享前请检查个人信息。', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
          Wrap(
            spacing: AppSpacing.compact,
            children: [
              TextButton.icon(onPressed: onExport, icon: const Icon(Icons.ios_share_rounded), label: const Text('导出文件')),
              if (!selected.isCurrent)
                TextButton.icon(
                  onPressed: onDelete,
                  style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('删除文件'),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _LogFileLabel extends StatelessWidget {
  const _LogFileLabel({required this.file, required this.selected});

  final DiagnosticsViewerLogFile file;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return Semantics(
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(file.isLive ? '本次运行' : _formatFileDate(file.startedAtUtcMicros), style: theme.textTheme.bodyLarge),
                  if (!file.isLive)
                    Text(
                      '${formatTransferBytes(file.storedBytes)}${file.isCurrent ? ' · 当前文件' : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                    ),
                ],
              ),
            ),
            if (selected) ...[const SizedBox(width: AppSpacing.compact), Icon(Icons.check_rounded, size: 20, color: tokens.accent)],
          ],
        ),
      ),
    );
  }
}

String _formatFileDate(int micros) {
  final date = DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true).toLocal();
  return '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')} ${_formatTimestamp(micros).substring(0, 8)}';
}

class _EventCard extends StatelessWidget {
  const _EventCard({
    required this.event,
    required this.featured,
    required this.expanded,
    required this.loadingDetails,
    required this.previews,
    required this.loadingPreviews,
    required this.onToggle,
    required this.onPreview,
    this.onCheck,
    this.onHealth,
    this.details,
    this.detailError,
  });

  final String? detailError;
  final DiagnosticsViewerEventDetails? details;
  final DiagnosticsViewerEvent event;
  final bool expanded;
  final bool featured;
  final bool loadingDetails;
  final Set<String> loadingPreviews;
  final ValueChanged<DiagnosticsViewerAttachment> onPreview;
  final VoidCallback onToggle;
  final VoidCallback? onCheck;
  final VoidCallback? onHealth;
  final Map<String, String> previews;

  Future<void> _copySummary(BuildContext context) async {
    // Only the operation metadata belongs on the clipboard. Raw fields,
    // captured requests and event summaries can contain personal data.
    final text = [
      _eventTitle(event),
      _formatFileDate(event.occurredAtUtcMicros),
      event.eventName,
      '${event.component} · ${event.severity}',
      if (event.durationMicros != null) '耗时 ${event.durationMicros} µs',
    ].join('\n');
    var message = '已复制诊断摘要，不含请求和附件内容';
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } on Object {
      message = '复制失败，请稍后重试';
    }
    if (context.mounted) ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final tone = _severityColor(context, event.severity);
    final issue = _isIssue(event);
    final hint = _eventAdvice(event, canCheck: onCheck != null);
    final subtitle = theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText);
    final toggleLabel = expanded ? '收起详情' : '查看详情';
    return MotionMaterial(
      color: tokens.surface,
      borderRadius: AppRadii.detailCard,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            hint: toggleLabel,
            child: InkWell(
              key: ValueKey<String>('diagnostic-event-${event.identity}'),
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.comfortable),
                child: Row(
                  children: [
                    Container(
                      width: featured ? 42 : 36,
                      height: featured ? 42 : 36,
                      decoration: BoxDecoration(color: tone.withValues(alpha: .10), borderRadius: AppRadii.control),
                      child: Icon(
                        issue
                            ? (event.severity == 'warn' ? Icons.warning_amber_rounded : Icons.error_outline_rounded)
                            : Icons.info_outline_rounded,
                        color: tone,
                        size: featured ? 24 : 20,
                        semanticLabel: switch (event.severity) {
                          'error' => '错误',
                          'fatal' => '严重错误',
                          'warn' => '警告',
                          _ => '信息',
                        },
                      ),
                    ),
                    const SizedBox(width: AppSpacing.regular),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_eventTitle(event), style: featured ? theme.textTheme.titleMedium : theme.textTheme.titleSmall),
                          const SizedBox(height: AppSpacing.unit),
                          Text(_formatFileDate(event.occurredAtUtcMicros), style: subtitle),
                        ],
                      ),
                    ),
                    if (!featured) Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: tokens.mutedText),
                  ],
                ),
              ),
            ),
          ),
          if (featured || expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.comfortable, 0, AppSpacing.comfortable, AppSpacing.compact),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hint != null) ...[
                    Text(hint, style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText, height: 1.55)),
                    const SizedBox(height: AppSpacing.regular),
                  ],
                  if (featured)
                    Wrap(
                      spacing: AppSpacing.regular,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (onCheck != null || onHealth != null)
                          FilledButton.icon(
                            key: Key(onCheck != null ? 'diagnostics-check-source' : 'diagnostics-view-health'),
                            onPressed: onCheck ?? onHealth,
                            icon: Icon(onCheck != null ? Icons.troubleshoot_rounded : Icons.monitor_heart_outlined, size: 18),
                            label: Text(onCheck != null ? '数据源自检' : '查看运行状态'),
                          ),
                        TextButton.icon(
                          onPressed: onToggle,
                          iconAlignment: IconAlignment.end,
                          icon: Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
                          label: Text(toggleLabel),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          if (expanded) ...[
            Divider(height: 1, thickness: .5, color: tokens.divider, indent: AppSpacing.comfortable, endIndent: AppSpacing.comfortable),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.comfortable),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpacing.regular,
                    children: [
                      Text('技术详情', style: theme.textTheme.titleSmall),
                      TextButton.icon(
                        onPressed: () => _copySummary(context),
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('复制摘要'),
                      ),
                    ],
                  ),
                  SelectableText(event.eventName, style: theme.textTheme.bodyMedium),
                  Text(event.summary, style: subtitle),
                  const SizedBox(height: AppSpacing.regular),
                  _EventDetails(
                    details: details,
                    loading: loadingDetails,
                    errorCode: detailError,
                    previews: previews,
                    loadingPreviews: loadingPreviews,
                    onPreview: onPreview,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EventDetails extends StatelessWidget {
  const _EventDetails({
    required this.loading,
    required this.previews,
    required this.loadingPreviews,
    required this.onPreview,
    this.details,
    this.errorCode,
  });

  final DiagnosticsViewerEventDetails? details;
  final String? errorCode;
  final bool loading;
  final Set<String> loadingPreviews;
  final ValueChanged<DiagnosticsViewerAttachment> onPreview;
  final Map<String, String> previews;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    if (loading) {
      return const Center(child: MotionCircularProgressIndicator(strokeWidth: 2));
    }
    if (errorCode != null) return Text('详情读取失败：$errorCode', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error));
    final value = details;
    if (value == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('记录内容', style: theme.textTheme.titleSmall),
        Text('可能包含访问地址或个人信息，分享前请检查。', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
        const SizedBox(height: AppSpacing.compact),
        _PlainTextPreview(text: value.attributesText),
        if (value.attachments.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppSpacing.regular),
          Text('详情附件', style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.compact),
          ...value.attachments.map((attachment) {
            final preview = previews[attachment.identity];
            final loadingPreview = loadingPreviews.contains(attachment.identity);
            return Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.compact),
              child: DecoratedBox(
                decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.control),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.compact),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(child: Text('${attachment.kind} · ${attachment.mediaType}', style: theme.textTheme.labelLarge)),
                          Text(
                            formatTransferBytes(attachment.storedByteLength),
                            style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.unit),
                      Text(
                        '状态 ${attachment.captureState}'
                        '${attachment.truncationReason == null ? '' : ' · ${attachment.truncationReason}'}',
                        style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                      ),
                      const SizedBox(height: AppSpacing.compact),
                      OutlinedButton.icon(
                        onPressed: loadingPreview || attachment.storedByteLength == 0 ? null : () => onPreview(attachment),
                        icon: loadingPreview
                            ? const SizedBox.square(dimension: 14, child: MotionCircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.visibility_outlined),
                        label: const Text('纯文本预览前 32 KiB'),
                      ),
                      if (preview != null) ...<Widget>[const SizedBox(height: AppSpacing.compact), _PlainTextPreview(text: preview)],
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ],
    );
  }
}

class _PlainTextPreview extends StatelessWidget {
  const _PlainTextPreview({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Container(
      constraints: const BoxConstraints(maxHeight: 320),
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.compact),
      decoration: BoxDecoration(
        color: tokens.mutedSurface,
        borderRadius: AppRadii.control,
        border: Border.all(color: tokens.divider),
      ),
      child: SingleChildScrollView(child: SelectableText(text, style: Theme.of(context).textTheme.bodySmall)),
    );
  }
}

class _LoadFailure extends StatelessWidget {
  const _LoadFailure({required this.errorCode, required this.onRetry});

  final String errorCode;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.page),
      child: Column(
        children: <Widget>[
          const Icon(Icons.error_outline_rounded, size: 40),
          const SizedBox(height: AppSpacing.compact),
          Text(errorCode == 'timeout' ? '读取记录超时，请稍后重试。' : '暂时无法读取记录，请稍后重试。'),
          const SizedBox(height: AppSpacing.compact),
          FilledButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

class _EmptyEvents extends StatelessWidget {
  const _EmptyEvents({required this.isLive});

  final bool isLive;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    return Container(
      key: const Key('diagnostics-viewer-empty'),
      padding: const EdgeInsets.all(AppSpacing.section),
      decoration: BoxDecoration(color: tokens.surface, borderRadius: AppRadii.detailCard),
      child: Column(
        children: [
          Icon(
            isLive ? Icons.check_circle_outline_rounded : Icons.description_outlined,
            size: 32,
            color: isLive ? tokens.success : tokens.mutedText,
          ),
          const SizedBox(height: AppSpacing.regular),
          Text(isLive ? '暂未发现异常' : '这份记录没有内容', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.compact),
          Text(
            isLive ? '如果仍然遇到问题，可以在记录设置中开启详细记录，再回到原页面试一次。' : '请在历史记录中选择其他文件。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
          ),
        ],
      ),
    );
  }
}

bool _isIssue(DiagnosticsViewerEvent event) =>
    const {'warn', 'error', 'fatal'}.contains(event.severity) || const {'error', 'timeout'}.contains(event.outcome);

bool _isSourceEvent(DiagnosticsViewerEvent event) => event.component == 'feature.plugins' || event.eventName.startsWith('runtime.');

String _eventTitle(DiagnosticsViewerEvent event) {
  final name = event.eventName;
  if (name == 'performance.slow') return '操作耗时较长';
  if (name == 'app.error.unhandled') return '应用发生异常';
  if (name == 'audio.playback.failure') return '音频播放失败';
  final operation = switch (name.split('.').first) {
    'runtime' => '数据源请求',
    'video' => '视频播放',
    'audio' => '音频播放',
    'library' => '书架操作',
    'reader' => name.startsWith('reader.launch') ? '打开阅读器' : '章节加载',
    'discovery' => '发现页加载',
    'settings' => '设置更新',
    'persistence' => '本地存储操作',
    'diagnostics' => '诊断记录',
    'lan' => '局域网同步',
    'app' when name.startsWith('app.bootstrap') || name.startsWith('app.startup') => '应用启动',
    'app' when name.startsWith('app.route') => '页面切换',
    _ => _isSourceEvent(event) ? '数据源请求' : '应用操作',
  };
  return '$operation${switch (event.outcome) {
    'error' => '失败',
    'timeout' => '超时',
    'success' => '完成',
    'cancelled' => '已取消',
    _ when _isIssue(event) => '异常',
    _ => '记录',
  }}';
}

String? _eventAdvice(DiagnosticsViewerEvent event, {required bool canCheck}) {
  if (!_isIssue(event)) return null;
  if (_isSourceEvent(event)) {
    return canCheck ? '先检查网络，再试一次。如果只有部分内容打不开，可通过自检找出异常的数据源。' : '先检查网络，再试一次。如果仍然无法加载，请查看数据源引擎是否正常运行。';
  }
  final name = event.eventName;
  if (name == 'performance.slow') return '等待当前操作完成。如果经常卡顿，可以查看运行状态。';
  if (name.startsWith('reader.')) return '回到书架重新打开这本书。如果只有部分章节无法加载，可以尝试切换数据源。';
  if (name.startsWith('persistence.')) return '请检查设备剩余空间，再重试刚才的操作。';
  if (name.startsWith('lan.')) return '确认两台设备连接到同一个局域网，再尝试同步。';
  if (name.startsWith('video.') || name.startsWith('audio.')) return '检查网络后重新播放，或尝试切换线路。';
  return '请重试刚才的操作。如果问题反复出现，可以开启详细记录，再操作一次。';
}

Color _severityColor(BuildContext context, String severity) {
  final tokens = AppThemeTokens.of(context);
  return switch (severity) {
    'fatal' || 'error' => Theme.of(context).colorScheme.error,
    'warn' => tokens.warning,
    'info' => tokens.success,
    _ => tokens.mutedText,
  };
}

String _formatTimestamp(int micros) {
  final value = DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true).toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  String three(int number) => number.toString().padLeft(3, '0');
  return '${two(value.hour)}:${two(value.minute)}:${two(value.second)}.'
      '${three(value.millisecond)}';
}

String _viewerErrorCode(Object error) {
  if (error is DiagnosticsViewerException) return error.code;
  if (error is StateError) return 'invalid_state';
  if (error is TimeoutException) return 'timeout';
  return 'operation_failed';
}
