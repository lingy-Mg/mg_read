/// Phone IME editing with serialized full-text revisions. Composing text stays
/// local. Cancel restores the original TV draft; local TV edits fence this token.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../application/companion_controller.dart';
import '../domain/companion_command.dart';
import '../domain/companion_models.dart';
import 'companion_messages.dart';

Future<void> showCompanionTextDialog(BuildContext context, CompanionController service) async {
  final interaction = await service.beginInteraction();
  final receipt = await service.interactionCommand(interaction, CompanionCommandType.beginTextInput);
  if (receipt.phase != CompanionCommandPhase.applied) throw CompanionFailure(receipt.code ?? 'text_context_changed');
  if (!context.mounted) {
    service
        .interactionCommand(
          interaction,
          CompanionCommandType.cancelTextInput,
          arguments: {'sessionId': receipt.details['sessionId'], 'generation': receipt.details['generation']},
        )
        .ignore();
    return;
  }
  await showDialog<void>(
    context: context,
    animationStyle: AppMotion.overlayStyle(context),
    barrierDismissible: false,
    builder: motionOverlayBuilder(
      context,
      (_) => _CompanionTextDialog(service: service, interaction: interaction, session: receipt.details),
    ),
  );
}

class _CompanionTextDialog extends StatefulWidget {
  const _CompanionTextDialog({required this.service, required this.interaction, required this.session});
  final CompanionController service;
  final CompanionInteraction interaction;
  final Map<String, Object?> session;
  @override
  State<_CompanionTextDialog> createState() => _CompanionTextDialogState();
}

class _CompanionTextDialogState extends State<_CompanionTextDialog> {
  late final TextEditingController _editor;
  Timer? _debounce;
  Future<void> _tail = Future.value();
  int _revision = 0;
  bool _busy = false, _finished = false, _expired = false;
  String? _error;
  String _sent = '';
  Map<String, Object?> get _session => {'sessionId': widget.session['sessionId'], 'generation': widget.session['generation']};
  @override
  void initState() {
    super.initState();
    _editor = TextEditingController(text: widget.session['text'] as String? ?? '');
    _sent = _editor.text;
    _editor.addListener(_changed);
  }

  void _changed() {
    _debounce?.cancel();
    if (_busy || _expired || _finished || !_editor.value.composing.isCollapsed) return;
    _debounce = Timer(const Duration(milliseconds: 250), () => _update(_editor.text).ignore());
  }

  void _reportError(Object error) {
    if (!mounted || _finished) return;
    final code = error is CompanionFailure ? error.code : 'operation_failed';
    setState(() {
      _error = companionErrorText(code);
      if (code == 'text_context_changed' || code == 'interaction_changed') {
        _debounce?.cancel();
        _expired = true;
      }
    });
  }

  Future<CompanionReceipt> _command(CompanionCommandType type, Map<String, Object?> args) =>
      widget.service.interactionCommand(widget.interaction, type, arguments: args);
  Future<void> _update(String text) {
    final task = _tail.then((_) async {
      if (_finished || _expired || text == _sent) return;
      final result = await _command(CompanionCommandType.updateTextInput, {..._session, 'revision': ++_revision, 'text': text});
      if (result.phase != CompanionCommandPhase.applied) throw CompanionFailure(result.code ?? 'text_context_changed');
      _sent = text;
      if (mounted && _error != null) setState(() => _error = null);
    });
    _tail = task.catchError(_reportError);
    return task;
  }

  Future<void> _submit() async {
    if (_busy || _finished || _expired || !_editor.value.composing.isCollapsed) return;
    setState(() => _busy = true);
    _debounce?.cancel();
    try {
      await _update(_editor.text);
      if (!mounted || _expired) return;
      final result = await _command(CompanionCommandType.submitTextInput, _session);
      if (result.phase != CompanionCommandPhase.applied) throw CompanionFailure(result.code ?? 'text_context_changed');
      _finished = true;
      if (mounted) Navigator.pop(context);
    } on Object catch (error) {
      _reportError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    if (_busy || _finished) return;
    if (_expired) {
      Navigator.pop(context);
      return;
    }
    setState(() => _busy = true);
    _debounce?.cancel();
    try {
      await _tail;
      await _command(CompanionCommandType.cancelTextInput, _session).timeout(const Duration(seconds: 3));
    } on Object {
      /* A disconnected receiver restores its own session independently. */
    } finally {
      _finished = true;
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _editor.removeListener(_changed);
    _editor.dispose();
    if (!_finished && !_expired) {
      _command(CompanionCommandType.cancelTextInput, _session).ignore();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: _finished || _expired,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_cancel());
    },
    child: MotionAlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(AppSpacing.comfortable),
      title: Text('电视搜索', style: Theme.of(context).textTheme.titleMedium),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MotionTextField(
              controller: _editor,
              autofocus: true,
              maxLength: 256,
              enabled: !_busy && !_expired,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded, size: 20), hintText: '电影、剧集或搜索词', counterText: ''),
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: AppSpacing.regular),
            if (_error == null)
              ValueListenableBuilder(
                valueListenable: _editor,
                builder: (context, value, _) => Text(
                  !value.composing.isCollapsed
                      ? '请先完成选字，再提交搜索。'
                      : value.text.runes.length >= 220
                      ? '已输入 ${value.text.runes.length} / 256 字符'
                      : '选字后同步到电视，提交后才搜索。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              )
            else
              Semantics(
                liveRegion: true,
                child: Text(_error!, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
              ),
            if (_busy) const MotionLinearProgressIndicator(),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : _cancel, child: Text(_expired ? '关闭' : '取消并恢复')),
        if (!_expired)
          ValueListenableBuilder(
            valueListenable: _editor,
            builder: (context, value, _) =>
                FilledButton(onPressed: _busy || !value.composing.isCollapsed ? null : _submit, child: const Text('提交搜索')),
          ),
      ],
    ),
  );
}
