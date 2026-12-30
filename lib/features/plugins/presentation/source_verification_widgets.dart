/// 检测页的状态摘要、实时阶段与可展开结果；只渲染会话快照，不持有 IO。
part of 'source_verification_page.dart';

class _VerificationOverview extends StatelessWidget {
  const _VerificationOverview({
    required this.running,
    required this.stopping,
    required this.progress,
    required this.report,
    required this.errorCode,
    this.control,
    this.active = false,
  });
  final bool running;
  final bool stopping;
  final SourceVerificationProgress? progress;
  final SourceVerificationReport? report;
  final String? errorCode;
  final Widget? control;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final results = report?.sources ?? progress?.completedSources ?? const <SourceVerificationSourceResult>[];
    final total = report?.totalSources ?? progress?.totalSources ?? results.length;
    final completed = results.where((source) => source.status != SourceVerificationResultStatus.cancelled).length;
    final passed = results.where((source) => source.status == SourceVerificationResultStatus.passed).length;
    final failed = results.where((source) => source.status == SourceVerificationResultStatus.failed).length;
    final interaction = results.where((source) => source.status == SourceVerificationResultStatus.interactionRequired).length;
    final title = stopping
        ? '正在中断检测'
        : running
        ? (total == 0 ? '正在准备检测' : '正在检测数据源')
        : report?.cancelled == true
        ? '检测已中断'
        : errorCode != null
        ? '检测未启动'
        : report?.isSuccessful == true
        ? '全部检测通过'
        : report != null
        ? '检测完成'
        : '准备检测';
    final message = stopping
        ? '正在取消当前请求，后续检测不会继续。'
        : running
        ? (total == 0 ? '正在获取已启用的数据源…' : '已完成 $completed / $total 个数据源')
        : report?.cancelled == true
        ? '已完成 $completed${total > 0 ? ' / $total' : ''} 个数据源'
        : report != null
        ? '共检测 $total 个数据源 · 用时 ${_durationLabel(report!.duration)}'
        : '请检查数据源状态或网络设置后重试。';
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final stopped = report?.cancelled == true || stopping;
    final passedAll = report?.isSuccessful == true;
    final hasIssues = failed + interaction > 0 || errorCode != null;
    final color = stopped
        ? tokens.mutedText
        : running
        ? tokens.accent
        : passedAll
        ? tokens.success
        : hasIssues
        ? tokens.warning
        : tokens.mutedText;
    final icon = stopped
        ? Icons.pause_circle_outline_rounded
        : running
        ? Icons.radar_rounded
        : passedAll
        ? Icons.check_circle_outline_rounded
        : Icons.fact_check_outlined;
    final current = progress;
    final heading = Row(
      children: [
        Icon(icon, size: 24, color: color),
        const SizedBox(width: AppSpacing.compact),
        Expanded(child: Text(title, style: text.titleMedium)),
      ],
    );
    return Container(
      key: const Key('source-verification-overview'),
      padding: const EdgeInsets.all(AppSpacing.comfortable),
      decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.detailCard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              if (control == null) return heading;
              if (constraints.maxWidth < MediaQuery.textScalerOf(context).scale(288)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    heading,
                    Align(alignment: Alignment.centerLeft, child: control!),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: heading),
                  control!,
                ],
              );
            },
          ),
          const SizedBox(height: AppSpacing.unit),
          Text(message, style: text.bodyMedium?.copyWith(color: tokens.mutedText)),
          if (running || (stopped && total > 0)) ...[
            const SizedBox(height: AppSpacing.regular),
            MotionLinearProgressIndicator(
              color: color,
              backgroundColor: tokens.divider,
              minHeight: 6,
              borderRadius: AppRadii.pill,
              value: total == 0 ? null : (completed / total).clamp(0.0, 1.0),
            ),
          ],
          if (results.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.regular),
            Wrap(
              spacing: AppSpacing.comfortable,
              runSpacing: AppSpacing.compact,
              children: [
                if (failed != 0) Text('失败 $failed', style: text.labelLarge?.copyWith(color: theme.colorScheme.error)),
                if (interaction != 0) Text('待处理 $interaction', style: text.labelLarge?.copyWith(color: tokens.warning)),
                if (passed != 0) Text('通过 $passed', style: text.labelLarge?.copyWith(color: tokens.success)),
                if (completed != results.length)
                  Text('已中断 ${results.length - completed}', style: text.labelLarge?.copyWith(color: tokens.mutedText)),
              ],
            ),
          ],
          if (active && current != null) ...[Divider(height: AppSpacing.section, color: tokens.divider), _ActiveSource(progress: current)],
        ],
      ),
    );
  }
}

class _ActiveSource extends StatelessWidget {
  const _ActiveSource({required this.progress});
  final SourceVerificationProgress progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final stage = progress.running ? _stageLabel(progress.stage) : '准备下一阶段';
    return MotionMaterial(
      key: ValueKey('source-verification-result-${progress.pluginId}'),
      color: Colors.transparent,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: EdgeInsets.zero,
        title: Text(progress.displayName, style: theme.textTheme.titleSmall),
        subtitle: Text('正在检测 · $stage', style: theme.textTheme.bodyMedium?.copyWith(color: tokens.accent)),
        children: [
          for (final stage in progress.stages) _StageRow(stage: stage),
          if (progress.stages.isEmpty) const Text('正在检查第一项…'),
        ],
      ),
    );
  }
}

class _SourceResultCard extends StatelessWidget {
  const _SourceResultCard({required this.source, this.onOpen, super.key});
  final SourceVerificationSourceResult source;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final tokens = AppThemeTokens.of(context);
    final (icon, color) = switch (source.status) {
      SourceVerificationResultStatus.passed => (Icons.check_circle_outline_rounded, tokens.success),
      SourceVerificationResultStatus.failed => (Icons.error_outline_rounded, theme.colorScheme.error),
      SourceVerificationResultStatus.interactionRequired => (Icons.touch_app_outlined, tokens.warning),
      SourceVerificationResultStatus.cancelled => (Icons.pause_circle_outline_rounded, tokens.mutedText),
    };
    final blocked = source.stages.where((stage) => stage.status == SourceVerificationStageStatus.failed).firstOrNull;
    final issue = _ResultFilter.issues.includes(source.status);
    final summary = blocked == null
        ? _sourceStatusLabel(source.status)
        : '${_stageLabel(blocked.stage)} · ${_sourceStatusLabel(source.status)}';
    return MotionMaterial(
      color: Colors.transparent,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: AppSpacing.unit, vertical: AppSpacing.unit),
        childrenPadding: const EdgeInsets.fromLTRB(AppSpacing.compact, 0, AppSpacing.compact, AppSpacing.regular),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        leading: Icon(icon, color: color, size: 22),
        title: Text(source.displayName, style: text.bodyLarge),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: AppSpacing.compact,
              children: [
                Text(summary, style: text.bodyMedium?.copyWith(color: color)),
                Text(_durationLabel(source.duration), style: text.bodyMedium?.copyWith(color: tokens.mutedText)),
              ],
            ),
            if (issue && blocked?.code != null)
              Text(_stageCodeLabel(blocked!.code!), style: text.bodyMedium?.copyWith(color: tokens.mutedText)),
          ],
        ),
        children: [
          if (source.version.isNotEmpty && source.version != 'unknown')
            Text('版本 ${source.version}', style: text.bodySmall?.copyWith(color: tokens.mutedText)),
          if (source.stages.isEmpty) const Text('本轮没有完成的检测阶段'),
          for (final stage in source.stages) _StageRow(stage: stage),
          if (onOpen != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: ValueKey('source-verification-manage-${source.pluginId}'),
                onPressed: onOpen,
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: const Text('管理数据源'),
              ),
            ),
        ],
      ),
    );
  }
}

class _StageRow extends StatelessWidget {
  const _StageRow({required this.stage});
  final SourceVerificationStageResult stage;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(_stageIcon(stage.status), size: 18, color: _stageColor(tokens, stage.status)),
          const SizedBox(width: AppSpacing.compact),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_stageLabel(stage.stage), style: text.bodyMedium),
                if (stage.code != null) Text(_stageCodeLabel(stage.code!), style: text.bodySmall?.copyWith(color: tokens.mutedText)),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.compact),
          Text(
            '${_stageStatusLabel(stage.status)}\n${_durationLabel(stage.duration)}',
            textAlign: TextAlign.right,
            style: text.bodySmall?.copyWith(color: tokens.mutedText),
          ),
        ],
      ),
    );
  }
}

String _durationLabel(Duration duration) => duration.inMilliseconds < 100
    ? '不足 0.1 秒'
    : duration.inSeconds < 60
    ? '${(duration.inMilliseconds / 1000).toStringAsFixed(1)} 秒'
    : '${duration.inMinutes} 分 ${duration.inSeconds % 60} 秒';

String _stageCodeLabel(String code) => switch (code) {
  'internal' => '检测异常，请重试或查看运行诊断',
  'cancelled' => '已中断当前请求',
  'timeout' => '请求超时，请检查网络后重试',
  'resource_not_declared' => '数据源未提供封面资源',
  'resource_not_required' => '此内容无需资源检查',
  'video_playback_probe_unavailable' => '本次未验证实际视频播放',
  'resource_unreachable' => '资源无法访问',
  'chapters_truncated' => '返回的目录数量不足',
  'discovery_empty' => '发现页未返回可检测内容',
  'source_input_required' => '该来源需要先输入作品链接或搜索词',
  'search_empty' => '搜索未返回内容',
  'content_interaction_required' || 'interaction_required' => '需要登录、验证或其他人工操作',
  _ => code,
};

class _VerificationMessage extends StatelessWidget {
  const _VerificationMessage({required this.icon, required this.title, required this.message, this.action, super.key});

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => AppStatusPanel(icon: icon, title: title, description: message, action: action);
}

String _stageLabel(String stage) {
  return switch (stage) {
    'runtime' => '引擎与数据源状态',
    'content.first' => '首章内容',
    'content.middle' => '中间章节内容',
    'content.last' => '末章内容',
    'playback.video' => '实际视频播放',
    'discover' => '发现',
    'search' => '搜索',
    'detail' => '详情',
    'chapters' => '完整目录',
    'content' => '首、中、末内容',
    'resource.cover' => '封面资源',
    'resource.content' => '正文或媒体资源',
    _ => '数据源检查',
  };
}

String _sourceStatusLabel(SourceVerificationResultStatus status) => switch (status) {
  SourceVerificationResultStatus.passed => '通过',
  SourceVerificationResultStatus.failed => '失败',
  SourceVerificationResultStatus.interactionRequired => '需要人工操作',
  SourceVerificationResultStatus.cancelled => '已中断',
};

String _stageStatusLabel(SourceVerificationStageStatus status) => switch (status) {
  SourceVerificationStageStatus.passed => '通过',
  SourceVerificationStageStatus.failed => '失败',
  SourceVerificationStageStatus.skipped => '跳过',
  SourceVerificationStageStatus.cancelled => '已中断',
};

IconData _stageIcon(SourceVerificationStageStatus status) => switch (status) {
  SourceVerificationStageStatus.passed => Icons.check_circle_outline,
  SourceVerificationStageStatus.failed => Icons.cancel_outlined,
  SourceVerificationStageStatus.skipped => Icons.remove_circle_outline,
  SourceVerificationStageStatus.cancelled => Icons.stop_circle_outlined,
};

Color _stageColor(AppThemeTokens tokens, SourceVerificationStageStatus status) => switch (status) {
  SourceVerificationStageStatus.passed => tokens.success,
  SourceVerificationStageStatus.failed => tokens.notification,
  SourceVerificationStageStatus.skipped || SourceVerificationStageStatus.cancelled => tokens.mutedText,
};

String _runErrorMessage(String code) => switch (code) {
  'runtime_timeout' => '启动检测超时，请检查运行诊断后重试。',
  'source_list_empty' => '请先返回数据源管理，启用要检测的数据源。',
  'source_not_found' => '该数据源未启用、未激活或已经移除。',
  _ => '自检引擎出现内部错误，请查看应用诊断后重试。',
};

void _ignore() {}
