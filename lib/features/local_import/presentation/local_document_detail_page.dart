/// Local document metadata, reparse and retention controls. All original-file
/// export and cover reads go through ContentLibrary streams, never disk paths.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/persistence/export_file.dart';
import 'package:mg_read/core/content_limits.dart';
import 'package:mg_read/shared/presentation/widgets/local_document_image.dart';
import '../application/local_import_controller.dart';
import '../data/local_import_ingress.dart';

class LocalDocumentDetailPage extends ConsumerStatefulWidget {
  const LocalDocumentDetailPage({
    required this.itemId,
    required this.importPageBuilder,
    this.onReaderRequested,
    this.onBackRequested,
    super.key,
  });
  final String itemId;
  final WidgetBuilder importPageBuilder;
  final VoidCallback? onBackRequested;
  final ValueChanged<String>? onReaderRequested;
  @override
  ConsumerState<LocalDocumentDetailPage> createState() => _LocalDocumentDetailPageState();
}

class _LocalDocumentDetailPageState extends ConsumerState<LocalDocumentDetailPage> {
  LocalDocumentDetails? _details;
  List<int>? _cover;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final library = await ref.read(localContentLibraryProvider)();
      if (!mounted) return;
      final id = LibraryItemId(widget.itemId);
      final details = await library.localDocumentDetails(id);
      if (details == null) throw const LocalDocumentException('item_missing');
      final cover = await library.readLocalDocumentCover(id);
      if (!mounted) return;
      setState(() {
        _details = details;
        _cover = cover;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = _documentError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _details;
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return MotionScaffold(
      appBar: MotionAppBarSurface(
        child: AppBar(
          title: const Text('本地书籍详情'),
          actions: <Widget>[
            MotionIconButtonSurface(
              child: IconButton(tooltip: '刷新', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
            ),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: MotionCircularProgressIndicator())
          : _error != null || detail == null
          ? Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error ?? '找不到这本书。', textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 12,
                      alignment: WrapAlignment.center,
                      children: [
                        if (widget.onBackRequested != null || Navigator.canPop(context))
                          TextButton(onPressed: _back, child: Text(Navigator.canPop(context) ? '返回' : '返回书架')),
                        FilledButton(autofocus: true, onPressed: _load, child: const Text('重新加载')),
                      ],
                    ),
                  ],
                ),
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: AppSpacing.detailContentMaxWidth),
                child: ListView(
                  padding: const EdgeInsets.all(AppSpacing.compactPagePadding),
                  children: <Widget>[
                    if (_cover?.isNotEmpty ?? false) ...[
                      Center(
                        child: LocalDocumentImage(_cover!, height: 220, fit: BoxFit.contain, fallback: const SizedBox.shrink()),
                      ),
                      const SizedBox(height: AppSpacing.comfortable),
                    ],
                    Text(detail.item.title, style: theme.textTheme.titleLarge),
                    const SizedBox(height: AppSpacing.unit),
                    Text(detail.item.author ?? '作者未知', style: theme.textTheme.bodyLarge),
                    const SizedBox(height: AppSpacing.compact),
                    Wrap(
                      spacing: AppSpacing.regular,
                      runSpacing: AppSpacing.unit,
                      children: <Widget>[
                        Text(detail.format.name.toUpperCase(), style: secondary),
                        Text('${detail.chapterCount} 章', style: secondary),
                        Text(_formatBytes(detail.originalBytes), style: secondary),
                        if (detail.encoding != null) Text(detail.encoding!, style: secondary),
                        if (detail.item.state == 'retained') Text('内容保留中', style: secondary?.copyWith(color: theme.colorScheme.primary)),
                      ],
                    ),
                    if (detail.warnings.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.compact),
                        child: Text('解析提示：${detail.warnings.join('、')}', style: theme.textTheme.bodyMedium),
                      ),
                    const SizedBox(height: AppSpacing.compactPagePadding),
                    FilledButton.icon(
                      onPressed: () => widget.onReaderRequested?.call(widget.itemId),
                      icon: const Icon(Icons.menu_book_outlined),
                      label: const Text('开始阅读'),
                    ),
                    const SizedBox(height: AppSpacing.comfortable),
                    MotionCard(
                      semanticContainer: false,
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          _DocumentAction(icon: Icons.edit_outlined, label: '编辑书名和作者', onTap: _editMetadata),
                          _DocumentAction(icon: Icons.image_outlined, label: '更换封面', onTap: _replaceCover),
                          const Divider(height: 1, indent: AppSpacing.comfortable, endIndent: AppSpacing.comfortable),
                          _DocumentAction(icon: Icons.refresh, label: '重新解析', onTap: _reparse),
                          _DocumentAction(icon: Icons.drive_file_rename_outline, label: '用新文件替换', onTap: _updateFile),
                          _DocumentAction(icon: Icons.history, label: '恢复上一版本', onTap: _restorePrevious),
                          _DocumentAction(icon: Icons.file_download_outlined, label: '导出原文件', onTap: _exportOriginal),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.comfortable),
                    MotionCard(
                      semanticContainer: false,
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          _DocumentAction(
                            icon: Icons.inventory_2_outlined,
                            label: '从书架移除并保留内容',
                            hint: '移出书架时可以保留正文，之后仍能从本地书库恢复阅读。',
                            onTap: _removeKeep,
                          ),
                          _DocumentAction(icon: Icons.delete_outline, label: '删除书籍和未引用的本地文件', destructive: true, onTap: _removeAll),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Future<void> _editMetadata() async {
    final detail = _details!;
    final metadata = await showDialog<({String title, String? author})>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: motionOverlayBuilder(context, (_) => _MetadataDialog(title: detail.item.title, author: detail.item.author)),
    );
    if (metadata == null || !mounted) return;
    try {
      await (await ref.read(
        localContentLibraryProvider,
      )()).updateLocalDocumentMetadata(LibraryItemId(widget.itemId), title: metadata.title, author: metadata.author);
      if (mounted) await _load();
      if (mounted) await ref.read(localImportControllerProvider).reload();
    } on Object catch (error) {
      _show(_documentError(error));
    }
  }

  Future<void> _reviewImport() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: widget.importPageBuilder));
    if (mounted) await _load();
  }

  Future<void> _reparse() async {
    try {
      final controller = ref.read(localImportControllerProvider);
      final lib = await ref.read(localContentLibraryProvider)();
      if (!mounted) return;
      final job = await lib.reparseLocalDocument(LibraryItemId(widget.itemId), _details!.options);
      await controller.reload();
      if (!mounted) return;
      _show(job.status == LocalImportStatus.awaitingConfirmation ? '新解析已就绪，请预览并确认后应用。' : '重新解析未能完成。');
      if (job.status == LocalImportStatus.awaitingConfirmation) {
        await _reviewImport();
      }
    } on Object catch (error) {
      _show(_documentError(error));
    }
  }

  Future<void> _replaceCover() async {
    final selected = await LocalImportIngress.instance.pickImages();
    if (selected.isEmpty) return;
    final input = selected.first;
    try {
      if (!mounted) return;
      final limit = ContentLimits.coverBytes;
      final tooLargeMessage = '封面最大支持 ${limit ~/ (1024 * 1024)} MiB';
      if ((input.bytes ?? 0) > limit) {
        _show(tooLargeMessage);
        return;
      }
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in input.openRead()) {
        if (buffer.length + chunk.length > limit) {
          _show(tooLargeMessage);
          return;
        }
        buffer.add(chunk);
      }
      final bytes = buffer.takeBytes();
      final mime = input.fileName.toLowerCase().endsWith('.png')
          ? 'image/png'
          : input.fileName.toLowerCase().endsWith('.webp')
          ? 'image/webp'
          : 'image/jpeg';
      if (!mounted) return;
      final library = await ref.read(localContentLibraryProvider)();
      if (!mounted) return;
      await library.updateLocalDocumentCover(LibraryItemId(widget.itemId), bytes: bytes, mimeType: mime);
      await _load();
      if (mounted) await ref.read(localImportControllerProvider).reload();
    } on Object catch (error) {
      _show(_documentError(error));
    } finally {
      for (final file in selected) {
        await LocalImportIngress.instance.releaseInput(file);
      }
    }
  }

  Future<void> _updateFile() async {
    final selected = await LocalImportIngress.instance.pickDocuments();
    if (selected.isEmpty) return;
    try {
      if (!mounted) return;
      final controller = ref.read(localImportControllerProvider);
      final library = await ref.read(localContentLibraryProvider)();
      if (!mounted) return;
      final job = await library.prepareLocalImport(selected.first, replaceItemId: LibraryItemId(widget.itemId), options: _details!.options);
      await controller.reload();
      if (!mounted) return;
      if (job.status == LocalImportStatus.awaitingConfirmation) {
        await _reviewImport();
      } else {
        _show(_documentErrorCode(job.errorCode));
      }
    } on Object catch (error) {
      _show(_documentError(error));
    } finally {
      for (final file in selected) {
        await LocalImportIngress.instance.releaseInput(file);
      }
    }
  }

  Future<void> _restorePrevious() async {
    try {
      final job = await (await ref.read(localContentLibraryProvider)()).restorePreviousLocalDocument(LibraryItemId(widget.itemId));
      await ref.read(localImportControllerProvider).reload();
      _show(job.status == LocalImportStatus.awaitingConfirmation ? '上一版本已准备好，请在任务卡片中预览并确认。' : '无法恢复上一版本。');
    } on Object catch (error) {
      _show(_documentError(error));
    }
  }

  Future<void> _exportOriginal() async {
    try {
      final detail = _details!;
      if (Platform.isAndroid) {
        final name = '${detail.item.title}.${detail.format.name}';
        final mimeType = detail.format == LocalDocumentFormat.epub ? 'application/epub+zip' : 'text/plain';
        final token = await LocalImportIngress.instance.createExport(fileName: name, mimeType: mimeType);
        if (token == null) return;
        var succeeded = false;
        try {
          if (!mounted) return;
          final library = await ref.read(localContentLibraryProvider)();
          await for (final chunk in library.openLocalDocumentOriginal(detail.item.id)) {
            var offset = 0;
            while (offset < chunk.length) {
              final end = (offset + 256 * 1024).clamp(0, chunk.length);
              await LocalImportIngress.instance.writeExportChunk(token, Uint8List.fromList(chunk.sublist(offset, end)));
              offset = end;
            }
          }
          succeeded = true;
        } finally {
          await LocalImportIngress.instance.finishExport(token, success: succeeded);
        }
        _show('原文件已导出。');
        return;
      }
      final destination = await getSaveLocation(suggestedName: '${detail.item.title}.${detail.format.name}');
      if (destination == null || !mounted) return;
      final library = await ref.read(localContentLibraryProvider)();
      await writeExportFile(destination.path, library.openLocalDocumentOriginal(detail.item.id));
      _show('原文件已导出。');
    } on Object catch (error) {
      _show(_documentError(error));
    }
  }

  void _back() {
    if (widget.onBackRequested case final onBack?) {
      onBack();
    } else {
      Navigator.maybePop(context);
    }
  }

  Future<void> _removeKeep() => _remove(LibraryRemovalPolicy.removeFromShelfKeepContent, '已从书架移除，正文仍保留在本地书库中。');
  Future<void> _removeAll() => _remove(LibraryRemovalPolicy.removeIncludingUnreferencedContent, '书籍和未引用的内容已删除。');
  Future<void> _remove(LibraryRemovalPolicy policy, String message) async {
    final keep = policy == LibraryRemovalPolicy.removeFromShelfKeepContent;
    final yes = await showDialog<bool>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: motionOverlayBuilder(
        context,
        (context) => MotionAlertDialog(
          scrollable: true,
          title: Text(keep ? '移出书架？' : '删除书籍和本地文件？'),
          content: Text(keep ? '原文件和阅读数据会保留，之后可以从本地书库恢复。' : '将移出书架并删除未被其他书籍引用的本地文件。此操作无法撤销。'),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
            FilledButton(
              style: keep
                  ? null
                  : FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(keep ? '移出' : '删除'),
            ),
          ],
        ),
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await (await ref.read(localContentLibraryProvider)()).removeLibraryItem(LibraryItemId(widget.itemId), policy);
      if (!mounted) return;
      await ref.read(localImportControllerProvider).reload();
      if (!mounted) return;
      _show(message);
      _back();
    } on Object catch (error) {
      _show(_documentError(error));
    }
  }

  void _show(String message) {
    if (mounted) ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(message)));
  }
}

class _DocumentAction extends StatelessWidget {
  const _DocumentAction({required this.icon, required this.label, required this.onTap, this.hint, this.destructive = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? hint;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final color = destructive ? Theme.of(context).colorScheme.error : null;
    return MotionListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable),
      horizontalTitleGap: AppSpacing.regular,
      minTileHeight: AppSpacing.minimumTouchTarget,
      visualDensity: VisualDensity.standard,
      leading: Icon(icon, size: 21),
      iconColor: color,
      textColor: color,
      title: Text(label),
      subtitle: hint == null ? null : Text(hint!, style: Theme.of(context).listTileTheme.subtitleTextStyle),
      onTap: onTap,
      internalAddSemanticForOnTap: true,
    );
  }
}

class _MetadataDialog extends StatefulWidget {
  const _MetadataDialog({required this.title, required this.author});
  final String title;
  final String? author;
  @override
  State<_MetadataDialog> createState() => _MetadataDialogState();
}

class _MetadataDialogState extends State<_MetadataDialog> {
  late final _title = TextEditingController(text: widget.title);
  late final _author = TextEditingController(text: widget.author);
  final _titleFocus = FocusNode();
  final _authorFocus = FocusNode();
  bool _validate = false;

  // 与 ContentLibrary.updateLocalDocumentMetadata 的 UTF-16 长度约定一致。
  String? get _titleError => _title.text.trim().isEmpty
      ? '请输入书名'
      : _title.text.length > 1024
      ? '书名过长'
      : null;
  String? get _authorError => _author.text.trim().length > 1024 ? '作者名称过长' : null;

  void _submit() {
    if (_titleError != null || _authorError != null) {
      setState(() => _validate = true);
      (_titleError != null ? _titleFocus : _authorFocus).requestFocus();
      return;
    }
    final author = _author.text.trim();
    Navigator.pop(context, (title: _title.text.trim(), author: author.isEmpty ? null : author));
  }

  @override
  void dispose() {
    // The route keeps the fields mounted until the reverse transition completes.
    _title.dispose();
    _author.dispose();
    _titleFocus.dispose();
    _authorFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MotionAlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.all(AppSpacing.comfortable),
    constraints: const BoxConstraints.tightFor(width: 440),
    title: const Text('编辑书籍信息'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MotionTextField(
          controller: _title,
          focusNode: _titleFocus,
          autofocus: true,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(labelText: '书名', errorText: _validate ? _titleError : null),
          onChanged: _validate ? (_) => setState(() {}) : null,
        ),
        const SizedBox(height: AppSpacing.comfortable),
        MotionTextField(
          controller: _author,
          focusNode: _authorFocus,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(labelText: '作者', hintText: '选填', errorText: _validate ? _authorError : null),
          onChanged: _validate ? (_) => setState(() {}) : null,
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
      FilledButton(onPressed: _submit, child: const Text('保存')),
    ],
  );
}

String _documentError(Object error) => _documentErrorCode(error is LocalDocumentException ? error.code : null);
String _documentErrorCode(String? code) => switch (code) {
  'item_missing' => '找不到这本书。请返回书架刷新后重试。',
  'previous_version_missing' || 'history_missing' => '没有可恢复的上一版本。',
  'encoding_required' || 'unsupported_encoding' || 'malformed_text' => '无法读取文本，请在本地导入任务中选择正确的编码后重试。',
  'unsupported_cover' => '不支持这种封面格式，请选择其他图片。',
  'cover_too_large' => '封面过大，请选择较小的图片。',
  'disk_full' => '存储空间不足，请释放空间后重试。',
  _ => '操作未完成，请检查文件是否可用后重试。',
};
String _formatBytes(int value) => value < 1024
    ? '$value B'
    : value < 1024 * 1024
    ? '${(value / 1024).toStringAsFixed(0)} KiB'
    : '${(value / (1024 * 1024)).toStringAsFixed(1)} MiB';
