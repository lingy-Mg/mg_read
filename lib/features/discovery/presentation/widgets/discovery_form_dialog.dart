/// Discovery forms keep their values inside one route, outside discovery history.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/features/discovery/application/discovery_page_controller.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/source_account/application/source_account.dart';
import 'package:mg_read/features/media/application/source_audio_playback_service.dart';

typedef InvokeSourceDialog = Future<PluginDialogReply> Function(SourceDialogInvocation, PluginInvocationCancellation);

final sourceDialogInvokeProvider = Provider<InvokeSourceDialog>((ref) {
  final runtime = ref.watch(pluginRuntimeFacadeProvider);
  return (request, cancellation) => runtime.invoke(request, cancellation: cancellation);
});

class DiscoveryFormDialog extends ConsumerStatefulWidget {
  const DiscoveryFormDialog({super.key, required this.pluginId, required this.component, this.onDone, this.triggerBuilder});
  final String pluginId;
  final PluginDiscoveryFormDialogComponent component;
  final VoidCallback? onDone;

  /// Keeps form ownership and cancellation in this widget even when triggered by a menu.
  final Widget Function(VoidCallback open)? triggerBuilder;

  @override
  ConsumerState<DiscoveryFormDialog> createState() => _DiscoveryFormDialogState();
}

class _DiscoveryFormDialogState extends ConsumerState<DiscoveryFormDialog> {
  DialogRoute<PluginDialogReply>? _route;
  PluginInvocationCancellation? _cancellation;

  @override
  void dispose() {
    _cancellation?.cancel();
    final route = _route;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    super.dispose();
  }

  Future<void> _open() async {
    if (_cancellation != null) return;
    final invoke = ref.read(sourceDialogInvokeProvider);
    final pluginId = widget.pluginId;
    final component = widget.component;
    final cancel = _cancellation = PluginInvocationCancellation();
    if (component.direct && component.fields.isEmpty) {
      setState(() {});
      try {
        final done = await invoke(SourceDialogInvocation(pluginId: pluginId, id: component.id, action: PluginDialogAction.submit), cancel);
        if (!mounted || cancel.isCancelled) return;
        if (done.state == PluginDialogState.done) {
          await _completed(done);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done.message)));
        }
      } on Object {
        if (mounted && !cancel.isCancelled) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('操作未完成，请重试。')));
        }
      } finally {
        cancel.cancel();
        if (mounted) setState(() => _cancellation = null);
      }
      return;
    }
    final route = _route = DialogRoute<PluginDialogReply>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _FormSheet(component: component, pluginId: pluginId, invoke: invoke, cancel: cancel),
    );
    final done = await Navigator.of(context, rootNavigator: true).push(route);
    _route = null;
    _cancellation = null;
    cancel.cancel();
    if (done == null) {
      invoke(
        SourceDialogInvocation(pluginId: pluginId, id: component.id, action: PluginDialogAction.cancel),
        PluginInvocationCancellation(),
      ).ignore();
      return;
    }
    if (!mounted) return;
    await _completed(done);
  }

  Future<void> _completed(PluginDialogReply done) async {
    final pluginId = widget.pluginId;
    if (done.accountChanged && ref.exists(sourceAudioPlaybackServiceProvider)) {
      final playback = ref.read(sourceAudioPlaybackServiceProvider);
      if (playback.request?.detail.pluginId == pluginId) {
        await ref.read(sourceAudioPlaybackServiceProvider.notifier).stop(sessionId: playback.sessionId);
        if (!mounted) return;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done.message)));
    if (widget.onDone case final callback?) {
      callback();
    } else {
      final gateway = ref.read(sourceContentGatewayProvider);
      if (gateway is MgReadSourceContentGateway) gateway.invalidateSourceGroups(pluginId);
      final account = ref.read(sourceAccountProvider);
      if (account?.source.id == pluginId && account?.source.account?.usesForm == true) ref.invalidate(sourceAccountProvider);
      if (!ref.exists(discoveryPageControllerProvider)) return;
      final selected = ref.read(discoveryPageControllerProvider).selectedSourceId;
      if (selected == pluginId) await ref.read(discoveryPageControllerProvider.notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.triggerBuilder case final builder?) return builder(_open);
    final component = widget.component;
    final busy = _cancellation != null && component.direct;
    if (component.toggleValue case final enabled?) {
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: enabled,
        title: Text(component.label),
        subtitle: component.description == null ? null : Text(component.description!),
        onChanged: busy ? null : (_) => _open(),
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: FilledButton.tonal(onPressed: busy ? null : _open, child: Text(busy ? '处理中…' : component.label)),
    );
  }
}

class _FormSheet extends StatefulWidget {
  const _FormSheet({required this.component, required this.pluginId, required this.invoke, required this.cancel});
  final PluginDiscoveryFormDialogComponent component;
  final String pluginId;
  final InvokeSourceDialog invoke;
  final PluginInvocationCancellation cancel;

  @override
  State<_FormSheet> createState() => _FormSheetState();
}

class _FormSheetState extends State<_FormSheet> {
  late final _inputs = {for (final field in widget.component.fields) field.id: TextEditingController()};
  Timer? _timer;
  int _remaining = 0;
  PluginDialogAction? _busy;
  String? _message;
  bool _error = false;

  @override
  void dispose() {
    _timer?.cancel();
    for (final input in _inputs.values) {
      input.dispose();
    }
    super.dispose();
  }

  void _countdown(int seconds) {
    if (seconds == 0) return;
    _timer?.cancel();
    _remaining = seconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _remaining = (seconds - timer.tick).clamp(0, seconds));
      if (_remaining == 0) timer.cancel();
    });
  }

  Future<void> _send(PluginDialogAction action) async {
    if (_busy != null || widget.cancel.isCancelled) return;
    final request = action == PluginDialogAction.request;
    if (request && _remaining > 0) return;
    final fields = widget.component.fields;
    final values = <String, String>{};
    for (final field in request ? fields.take(1) : fields) {
      final value = _inputs[field.id]!.text;
      if (value.isEmpty) {
        setState(() {
          _message = '请输入${field.label}';
          _error = true;
        });
        return;
      }
      values[field.id] = value;
    }
    setState(() {
      _busy = action;
      _message = null;
    });
    try {
      final result = await widget.invoke(
        SourceDialogInvocation(pluginId: widget.pluginId, id: widget.component.id, action: action, values: values),
        widget.cancel,
      );
      if (!mounted || widget.cancel.isCancelled || ModalRoute.of(context)?.isCurrent != true) return;
      if (result.state == PluginDialogState.done) {
        Navigator.pop(context, result);
        return;
      }
      setState(() {
        _busy = null;
        _error = result.state == PluginDialogState.error;
        _message = result.message;
        _countdown(result.retryAfterSeconds);
        if (request && !_error) {
          for (final field in fields.where((field) => field.kind == PluginDialogFieldKind.code)) {
            _inputs[field.id]?.clear();
          }
        }
      });
    } on Object {
      if (mounted && !widget.cancel.isCancelled) {
        setState(() {
          _busy = null;
          _error = true;
          _message = '操作未完成，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final component = widget.component;
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(component.title),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('数据源 · ${widget.pluginId}', style: theme.textTheme.bodySmall),
            if (component.description case final description?) Padding(padding: const EdgeInsets.only(top: 8), child: Text(description)),
            for (final field in component.fields) ...[
              const SizedBox(height: 16),
              TextField(
                key: ValueKey(field.id),
                controller: _inputs[field.id],
                enabled: _busy == null,
                autofocus: field == component.fields.first,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                obscureText: field.kind == PluginDialogFieldKind.password,
                maxLength: field.maxLength,
                keyboardType: switch (field.kind) {
                  PluginDialogFieldKind.phone => TextInputType.phone,
                  PluginDialogFieldKind.code => TextInputType.number,
                  _ => TextInputType.text,
                },
                textInputAction: field == component.fields.last ? TextInputAction.done : TextInputAction.next,
                onSubmitted: field == component.fields.last ? (_) => _send(PluginDialogAction.submit) : null,
                decoration: InputDecoration(labelText: field.label, counterText: '', border: const OutlineInputBorder()),
              ),
              if (field == component.fields.first && component.requestLabel != null)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: _busy != null || _remaining > 0 ? null : () => _send(PluginDialogAction.request),
                    child: Text(_remaining > 0 ? '$_remaining 秒后重试' : component.requestLabel!),
                  ),
                ),
            ],
            if (_busy != null) const Padding(padding: EdgeInsets.only(top: 14), child: LinearProgressIndicator()),
            if (_message case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(message, style: TextStyle(color: _error ? theme.colorScheme.error : theme.colorScheme.primary)),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: _busy != null ? null : () => _send(PluginDialogAction.submit), child: Text(component.submitLabel)),
      ],
    );
  }
}
