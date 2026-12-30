/// Import confirmation and local-library management UI. It consumes only the
/// path-free ContentLibrary facade and an app-scoped queue controller.
/// Returning from details reloads the library after metadata or removal changes.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/widgets/app_action_row.dart';
import 'package:mg_read/shared/presentation/widgets/app_status_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/widgets/local_document_image.dart';
import '../application/local_import_controller.dart';
import '../data/local_import_ingress.dart';
import 'local_document_detail_page.dart';

class LocalImportPage extends ConsumerWidget {
  const LocalImportPage({this.onReaderRequested, super.key});
  final ValueChanged<String>? onReaderRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(localImportControllerProvider);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final secondary = theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant);
    return MotionScaffold(
      appBar: MotionAppBarSurface(child: AppBar(centerTitle: true, title: const Text('本地书籍'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpacing.readableContentMaxWidth),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.compactPagePadding),
            children: <Widget>[
              _LocalImportHeader(onPick: controller.loading ? null : controller.pickFiles),
              if (controller.selected.isNotEmpty || controller.readyCount > 0 || Platform.isWindows)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.compact),
                  child: Wrap(
                    spacing: AppSpacing.compact,
                    runSpacing: AppSpacing.compact,
                    children: <Widget>[
                      if (controller.selected.isNotEmpty)
                        FilledButton.tonalIcon(
                          onPressed: controller.batchTotal > 0 ? null : controller.importSelected,
                          icon: const Icon(Icons.file_download_outlined),
                          label: Text('导入所选（${controller.selected.length}）'),
                        ),
                      if (controller.readyCount > 0)
                        FilledButton.tonalIcon(
                          onPressed: controller.commitReadyJobs,
                          icon: const Icon(Icons.done_all),
                          label: Text('按预览资料批量导入（${controller.readyCount}）'),
                        ),
                      if (Platform.isWindows)
                        TextButton.icon(
                          style: TextButton.styleFrom(foregroundColor: colors.onSurfaceVariant),
                          onPressed: () async {
                            try {
                              final added = await LocalImportIngress.instance.registerOpenWith();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showMotionSnackBar(
                                  context,
                                  SnackBar(content: Text(added ? 'MgRead 已添加到 TXT 和 EPUB 的“打开方式”。' : '无法更新当前 Windows 用户的“打开方式”。')),
                                );
                              }
                            } on Object catch (error) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text('注册失败：$error')));
                              }
                            }
                          },
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('添加到“打开方式”'),
                        ),
                    ],
                  ),
                ),
              if (controller.batchTotal > 0) ...<Widget>[
                const SizedBox(height: 12),
                MotionLinearProgressIndicator(value: controller.batchCurrent / controller.batchTotal),
                Text('正在处理 ${controller.batchCurrent}/${controller.batchTotal}'),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: controller.stopRemainingBatch,
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('停止本批后续文件'),
                  ),
                ),
              ],
              for (final input in controller.selected)
                MotionListTile(
                  key: ValueKey<String>('selected-${input.fileName}-${identityHashCode(input)}'),
                  leading: const Icon(Icons.description_outlined),
                  title: Text(input.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(input.bytes == null ? '大小将在读取时确认' : _formatBytes(input.bytes!), style: secondary),
                  trailing: MotionIconButtonSurface(
                    child: IconButton(tooltip: '移除', onPressed: () => controller.removeSelected(input), icon: const Icon(Icons.close)),
                  ),
                ),
              for (final error in controller.errors.entries)
                MotionCard(
                  margin: const EdgeInsets.only(top: AppSpacing.compact),
                  child: MotionListTile(
                    leading: Icon(Icons.error_outline, color: colors.error),
                    title: Text(error.value),
                    subtitle: Text(error.key, style: secondary, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              const Divider(height: AppSpacing.page),
              Row(
                children: <Widget>[
                  Expanded(child: Text('导入任务', style: theme.textTheme.titleLarge)),
                  MotionIconButtonSurface(
                    child: IconButton(tooltip: '刷新', onPressed: controller.reload, icon: const Icon(Icons.refresh)),
                  ),
                ],
              ),
              if (controller.loading)
                const MotionLinearProgressIndicator()
              else if (controller.jobs.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
                  child: Text('选择文件后，可以在这里检查书名、作者和正文预览。', style: secondary),
                ),
              for (final job in controller.jobs.take(100))
                _ImportJobCard(key: ValueKey(job.id), controller: controller, job: job, onReaderRequested: onReaderRequested),
              const Divider(height: AppSpacing.page),
              Row(
                children: <Widget>[
                  Expanded(child: Text('书库', style: theme.textTheme.titleLarge)),
                  Expanded(
                    child: Text('占用 ${_formatBytes(controller.usageBytes)}', textAlign: TextAlign.end, style: secondary),
                  ),
                  MotionIconButtonSurface(
                    child: IconButton(
                      tooltip: '清理未引用的本地文件',
                      onPressed: controller.loading
                          ? null
                          : () async {
                              try {
                                final freed = await controller.collectGarbage();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showMotionSnackBar(
                                    context,
                                    SnackBar(content: Text(freed == 0 ? '没有可清理的文件。' : '已清理 ${_formatBytes(freed)} 未引用文件。')),
                                  );
                                }
                              } on Object catch (error) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text('清理失败：$error')));
                                }
                              }
                            },
                      icon: const Icon(Icons.cleaning_services_outlined),
                    ),
                  ),
                ],
              ),
              if (controller.documents.isEmpty && !controller.loading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
                  child: Text('导入的书籍会保存在这里，也会加入首页书架。', style: secondary),
                ),
              for (final item in controller.documents)
                AppActionRow(
                  key: ValueKey<String>('local-${item.id.value}'),
                  icon: Icons.menu_book_rounded,
                  title: item.title,
                  description:
                      '${item.author ?? '作者未知'} · ${item.source.isLocal ? '本地书籍' : '其他来源'}${item.state == 'retained' ? ' · 已从书架移除，内容保留' : ''}',
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => LocalDocumentDetailPage(
                          itemId: item.id.value,
                          onReaderRequested: onReaderRequested,
                          importPageBuilder: (_) => LocalImportPage(onReaderRequested: onReaderRequested),
                        ),
                      ),
                    );
                    if (context.mounted) await controller.reload();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocalImportHeader extends StatelessWidget {
  const _LocalImportHeader({required this.onPick});
  final VoidCallback? onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final showMark =
        MediaQuery.sizeOf(context).width >= AppSpacing.compactLayoutBreakpoint ||
        MediaQuery.textScalerOf(context).scale(AppTypography.sectionTitle) <= AppTypography.pageTitle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: AppRadii.card,
            gradient: LinearGradient(
              colors: [colors.primaryContainer, Color.alphaBlend(colors.primary.withValues(alpha: .04), colors.surface)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.comfortable),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('导入 TXT 或 EPUB', style: theme.textTheme.titleLarge),
                          const SizedBox(height: AppSpacing.compact),
                          Text(
                            '每批最多 100 个文件，单个文件不超过 256 MiB。',
                            style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (showMark) ...[const SizedBox(width: AppSpacing.compact), const AppPaperMark(icon: Icons.upload_file_rounded)],
                  ],
                ),
                const SizedBox(height: AppSpacing.comfortable),
                FilledButton.icon(onPressed: onPick, icon: const Icon(Icons.folder_open_rounded, size: 20), label: const Text('选择文件')),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.regular),
        Text(
          'TXT 支持 UTF-8、GB18030 等常见编码。EPUB 纯文字用小说阅读器打开，纯图片用漫画阅读器打开，暂不支持图文混排。',
          style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _ImportJobCard extends StatefulWidget {
  const _ImportJobCard({required this.controller, required this.job, this.onReaderRequested, super.key});
  final LocalImportController controller;
  final LocalImportSnapshot job;
  final ValueChanged<String>? onReaderRequested;
  @override
  State<_ImportJobCard> createState() => _ImportJobCardState();
}

class _ImportJobCardState extends State<_ImportJobCard> {
  // A scrolled-out card can be recreated. A cleared author is also a draft.
  late final _draft = widget.controller.metadataFor(widget.job.id);
  late final _title = TextEditingController(text: _draft?.title ?? widget.job.title ?? _titleFromName(widget.job.fileName));
  late final _author = TextEditingController(text: _draft == null ? widget.job.author : _draft.author);
  @override
  void dispose() {
    _title.dispose();
    _author.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final controller = widget.controller;
    final preview = controller.previews[job.id];
    final cover = controller.covers[job.id];
    final options = controller.options[job.id] ?? job.options;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final secondary = theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant);
    final status = switch (job.status) {
      LocalImportStatus.queued ||
      LocalImportStatus.acquiring ||
      LocalImportStatus.inspecting ||
      LocalImportStatus.parsing ||
      LocalImportStatus.validating ||
      LocalImportStatus.committing => '处理中',
      LocalImportStatus.awaitingConfirmation => '等待确认',
      LocalImportStatus.succeeded => '已完成',
      LocalImportStatus.cancelled => '已取消',
      LocalImportStatus.interrupted => '中断，可重试',
      LocalImportStatus.needsAction => '需要处理',
      LocalImportStatus.failed => '失败',
    };
    final statusColor = switch (job.status) {
      LocalImportStatus.failed || LocalImportStatus.interrupted || LocalImportStatus.needsAction => colors.error,
      LocalImportStatus.awaitingConfirmation => colors.primary,
      _ => colors.onSurfaceVariant,
    };
    return MotionCard(
      margin: const EdgeInsets.only(top: AppSpacing.regular),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.comfortable),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Tooltip(
              message: job.fileName,
              child: Text(job.fileName, style: theme.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(height: AppSpacing.unit),
            Wrap(
              spacing: AppSpacing.regular,
              children: [
                Text(status, style: secondary?.copyWith(color: statusColor)),
                if (job.totalBytes case final total?)
                  Text(
                    job.completedBytes == total ? _formatBytes(total) : '${_formatBytes(job.completedBytes)} / ${_formatBytes(total)}',
                    style: secondary,
                  ),
              ],
            ),
            if (job.workTotal case final int total when total > 0) ...<Widget>[
              const SizedBox(height: 8),
              MotionLinearProgressIndicator(value: ((job.workCompleted ?? 0) / total).clamp(0.0, 1.0).toDouble()),
              const SizedBox(height: AppSpacing.unit),
              Text('${_workStageLabel(job.workStage)} · ${job.workCompleted ?? 0} / $total', style: secondary),
            ],
            if (job.status == LocalImportStatus.awaitingConfirmation) ...<Widget>[
              const SizedBox(height: AppSpacing.comfortable),
              MotionTextField(
                controller: _title,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: '书名', isDense: true),
                onChanged: (value) =>
                    controller.updateMetadata(job.id, title: value, author: _author.text.trim().isEmpty ? null : _author.text.trim()),
              ),
              const SizedBox(height: AppSpacing.comfortable),
              MotionTextField(
                controller: _author,
                decoration: const InputDecoration(labelText: '作者（可选）', isDense: true),
                onChanged: (value) =>
                    controller.updateMetadata(job.id, title: _title.text, author: value.trim().isEmpty ? null : value.trim()),
              ),
            ],
            if (job.format == LocalDocumentFormat.txt &&
                (job.status == LocalImportStatus.awaitingConfirmation ||
                    ((job.status == LocalImportStatus.needsAction || job.status == LocalImportStatus.failed) &&
                        const {'encoding_required', 'unsupported_encoding', 'malformed_text'}.contains(job.errorCode)))) ...<Widget>[
              const SizedBox(height: AppSpacing.compact),
              _ParseOptionMenu(
                label: 'TXT 编码',
                value: options.encoding ?? 'auto',
                choices: const {
                  'auto': '自动识别',
                  'utf-8': 'UTF-8',
                  'gb18030': 'GB18030 / GBK',
                  'utf-16le': 'UTF-16 LE',
                  'utf-16be': 'UTF-16 BE',
                },
                onChanged: (value) {
                  final old = controller.options[job.id] ?? job.options;
                  controller.setOptions(
                    job.id,
                    LocalDocumentParseOptions(
                      encoding: value == 'auto' ? null : value,
                      chapterRule: old.chapterRule,
                      allowMalformed: old.allowMalformed,
                    ),
                  );
                },
              ),
              _ParseOptionMenu(
                label: '章节识别',
                value: options.chapterRule,
                choices: const {'auto': '自动识别', 'chinese': '中文章节', 'english': '英文章节', 'none': '整书一章'},
                onChanged: (value) {
                  final old = controller.options[job.id] ?? job.options;
                  controller.setOptions(
                    job.id,
                    LocalDocumentParseOptions(encoding: old.encoding, chapterRule: value, allowMalformed: old.allowMalformed),
                  );
                },
              ),
            ],
            if (job.format == LocalDocumentFormat.txt &&
                (job.status == LocalImportStatus.awaitingConfirmation ||
                    job.status == LocalImportStatus.failed ||
                    job.status == LocalImportStatus.needsAction))
              MotionCheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('替换损坏字符', style: theme.textTheme.bodyLarge),
                subtitle: Text('仅在更换编码无效时启用，启用后请检查预览。', style: secondary),
                value: options.allowMalformed,
                onChanged: (value) {
                  if (value == null) return;
                  final old = controller.options[job.id] ?? job.options;
                  controller.setOptions(
                    job.id,
                    LocalDocumentParseOptions(encoding: old.encoding, chapterRule: old.chapterRule, allowMalformed: value),
                  );
                },
              ),
            if (job.status == LocalImportStatus.awaitingConfirmation) ...<Widget>[
              if (preview == null)
                TextButton.icon(
                  onPressed: controller.previewLoading(job.id) ? null : () => controller.requestPreview(job.id),
                  icon: const Icon(Icons.preview_outlined),
                  label: Text(controller.previewLoading(job.id) ? '正在加载预览…' : '加载预览'),
                ),
              if (cover != null && cover.isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                Center(
                  child: LocalDocumentImage(cover, height: 160, fit: BoxFit.contain, fallback: const Text('封面无法预览')),
                ),
              ],
              for (final (i, sample) in (preview ?? const <String>[]).indexed)
                ExpansionTile(
                  title: Text('正文预览 ${i + 1}'),
                  children: <Widget>[Padding(padding: const EdgeInsets.all(12), child: SelectableText(sample, maxLines: 14))],
                ),
              Wrap(
                spacing: 8,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: () => controller.commit(job.id, title: _title.text, author: _author.text),
                    icon: const Icon(Icons.check),
                    label: const Text('确认导入'),
                  ),
                  TextButton(onPressed: () => controller.cancel(job.id), child: const Text('取消')),
                ],
              ),
            ],

            if (job.status == LocalImportStatus.succeeded && job.itemId != null) ...[
              const SizedBox(height: AppSpacing.regular),
              FilledButton.tonalIcon(
                onPressed: () => widget.onReaderRequested?.call(job.itemId!.value),
                icon: const Icon(Icons.menu_book),
                label: const Text('立即阅读'),
              ),
            ],
            if (job.status == LocalImportStatus.failed ||
                job.status == LocalImportStatus.interrupted ||
                job.status == LocalImportStatus.needsAction)
              TextButton.icon(onPressed: () => controller.retry(job.id), icon: const Icon(Icons.refresh), label: const Text('重试')),
            if (controller.errors[job.id] != null ||
                ((job.status == LocalImportStatus.failed ||
                        job.status == LocalImportStatus.needsAction ||
                        job.status == LocalImportStatus.interrupted) &&
                    job.errorCode != null))
              Text(
                controller.errors[job.id] ?? controller.errorLabel(job),
                style: theme.textTheme.bodyMedium?.copyWith(color: colors.error),
              ),
            if (job.warnings.isNotEmpty) Text('提示：${job.warnings.join('、')}', style: secondary),
          ],
        ),
      ),
    );
  }
}

class _ParseOptionMenu extends StatelessWidget {
  const _ParseOptionMenu({required this.label, required this.value, required this.choices, required this.onChanged});
  final String label;
  final String value;
  final Map<String, String> choices;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return MotionPopupMenuSurface(
      child: PopupMenuButton<String>(
        tooltip: label,
        popUpAnimationStyle: AppMotion.overlayStyle(context),
        onSelected: (selected) {
          if (selected != value) onChanged(selected);
        },
        itemBuilder: (_) => [
          for (final option in choices.entries)
            PopupMenuItem(
              value: option.key,
              child: Semantics(
                selected: option.key == value,
                child: Row(
                  children: [
                    Expanded(child: Text(option.value)),
                    if (option.key == value) Icon(Icons.check_rounded, color: theme.colorScheme.primary, size: 20),
                  ],
                ),
              ),
            ),
        ],
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpacing.regular,
                    runSpacing: AppSpacing.unit,
                    children: [
                      Text(label, style: theme.textTheme.bodyLarge),
                      Text(choices[value] ?? value, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.compact),
              Icon(Icons.expand_more_rounded, color: muted, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

String _titleFromName(String name) => name.replaceFirst(RegExp(r'\.(txt|epub)$', caseSensitive: false), '');
String _formatBytes(int value) =>
    value < 1024 * 1024 ? '${(value / 1024).toStringAsFixed(0)} KiB' : '${(value / (1024 * 1024)).toStringAsFixed(1)} MiB';

String _workStageLabel(String? stage) => switch (stage) {
  'chapters' => '读取章节',
  'resources' => '读取资源',
  'validating' => '校验正文',
  'committing' => '写入书库',
  _ => '解析中',
};
