/// Discovery forms keep their values inside one route, outside discovery history.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/discovery/application/discovery_page_controller.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/source_account/application/source_account.dart';
import 'package:mg_read/features/media/application/source_audio_playback_service.dart';

typedef InvokeSourceDialog = Future<PluginDialogReply> Function(SourceDialogInvocation, PluginInvocationCancellation);

final sourceDialogInvokeProvider = Provider<InvokeSourceDialog>((ref) {
  final runtime = ref.watch(pluginRuntimeFacadeProvider);
  return (request, cancellation) => runtime.invoke(request, cancellation: cancellation);
});

/// Only the current account page needs to reload for an in-place action.
/// A login, logout or switch still invalidates every view of the old identity.
class AccountActionScope extends InheritedWidget {
  const AccountActionScope({required this.refresh, required this.loading, required super.child, super.key});
  final VoidCallback refresh;
  final bool loading;

  static AccountActionScope? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AccountActionScope>();

  @override
  bool updateShouldNotify(AccountActionScope oldWidget) => loading != oldWidget.loading || refresh != oldWidget.refresh;
}

class DiscoveryFormDialog extends ConsumerStatefulWidget {
  const DiscoveryFormDialog({
    super.key,
    required this.pluginId,
    required this.component,
    this.onDone,
    this.triggerBuilder,
    this.inline = false,
    this.leading,
    this.supporting,
  });
  final String pluginId;
  final PluginDiscoveryFormDialogComponent component;
  final VoidCallback? onDone;
  final bool inline;
  final IconData? leading;
  final String? supporting;

  /// Keeps form ownership and cancellation in this widget even when triggered by a menu.
  final Widget Function(VoidCallback open)? triggerBuilder;

  @override
  ConsumerState<DiscoveryFormDialog> createState() => _DiscoveryFormDialogState();
}

class _DiscoveryFormDialogState extends ConsumerState<DiscoveryFormDialog> {
  String? _inlineReply;
  Timer? _feedback;
  DialogRoute<PluginDialogReply>? _route;
  PluginInvocationCancellation? _cancellation;

  @override
  void dispose() {
    _feedback?.cancel();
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
    if (_cancellation != null || AccountActionScope.of(context)?.loading == true) return;
    final invoke = ref.read(sourceDialogInvokeProvider);
    final pluginId = widget.pluginId;
    final component = widget.component;
    final cancel = _cancellation = PluginInvocationCancellation();
    if (component.direct && component.fields.isEmpty) {
      _feedback?.cancel();
      setState(() => _inlineReply = null);
      try {
        final done = await invoke(SourceDialogInvocation(pluginId: pluginId, id: component.id, action: PluginDialogAction.submit), cancel);
        if (!mounted || cancel.isCancelled) return;
        if (done.state == PluginDialogState.done) {
          await _completed(done);
        } else if (done.state == PluginDialogState.stay &&
            ref.read(sourceAccountProvider.exists) &&
            ref.read(sourceAccountProvider.notifier).waitForForm(pluginId, done.message)) {
          return;
        } else {
          ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(done.message)));
        }
      } on Object {
        if (mounted && !cancel.isCancelled) {
          ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('操作未完成，请重试。')));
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
      animationStyle: AppMotion.overlayStyle(context),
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
    if (done.accountChanged && ref.read(sourceAudioPlaybackServiceProvider.exists)) {
      final playback = ref.read(sourceAudioPlaybackServiceProvider);
      if (playback.request?.detail.pluginId == pluginId) {
        await ref.read(sourceAudioPlaybackServiceProvider.notifier).stop(sessionId: playback.sessionId);
        if (!mounted) return;
      }
    }
    if (widget.inline && !done.accountChanged) {
      setState(() => _inlineReply = done.message);
      _feedback = Timer(const Duration(seconds: 3), () => setState(() => _inlineReply = null));
    } else {
      ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(done.message)));
    }
    final page = AccountActionScope.of(context);
    if (widget.onDone case final callback?) {
      callback();
    } else if (!done.accountChanged && page != null) {
      page.refresh();
      if (widget.component.toggleValue != null) await ref.read(sourceAccountProvider.notifier).recheckForm(pluginId);
    } else {
      final gateway = ref.read(sourceContentGatewayProvider);
      if (gateway is MgReadSourceContentGateway) gateway.invalidateSourceGroups(pluginId);
      final account = ref.read(sourceAccountProvider);
      if (account?.source.id == pluginId && account?.source.account?.usesForm == true) ref.invalidate(sourceAccountProvider);
      if (!ref.read(discoveryPageControllerProvider.exists)) return;
      final controller = ref.read(discoveryPageControllerProvider.notifier);
      if (done.accountChanged) {
        await controller.reloadAfterAccountChange(pluginId);
      } else if (ref.read(discoveryPageControllerProvider).selectedSourceId == pluginId) {
        await controller.refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final component = widget.component;
    final busy = _cancellation != null && component.direct;
    if (widget.triggerBuilder case final builder?) {
      if (busy) return const Center(child: MotionCircularProgressIndicator(semanticsLabel: '正在打开网页'));
      return builder(_open);
    }
    if (component.direct && component.toggleValue == null && !widget.inline && ref.read(sourceAccountProvider.exists)) {
      final account = ref.watch(sourceAccountProvider);
      if (account != null && account.source.id == widget.pluginId && account.waiting && account.source.account!.usesForm) {
        return DiscoveryActionRow(
          title: '我已完成登录',
          description: account.message,
          onTap: ref.read(sourceAccountProvider.notifier).refresh,
          icon: Icons.refresh_rounded,
        );
      }
    }
    final onTap = busy || AccountActionScope.of(context)?.loading == true ? null : _open;
    if (widget.inline) {
      final tokens = AppThemeTokens.of(context);
      return Semantics(
        liveRegion: true,
        value: _inlineReply,
        child: TextButton.icon(
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: tokens.accent,
            disabledForegroundColor: tokens.mutedText,
            backgroundColor: tokens.surface,
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable),
          ),
          icon: Icon(_inlineReply == null ? Icons.refresh_rounded : Icons.check_rounded, size: 16),
          label: Text(busy ? '处理中…' : component.label),
        ),
      );
    }
    final toggle = component.toggleValue;
    final description =
        widget.supporting ??
        (toggle != null && !component.direct
            ? component.description?.split('\n').first
            : component.direct
            ? component.description
            : null);
    final icon =
        widget.leading ??
        switch (component.fields.firstOrNull?.kind) {
          PluginDialogFieldKind.phone => Icons.phone_android_rounded,
          PluginDialogFieldKind.password => Icons.key_rounded,
          _ => null,
        };
    return DiscoveryActionRow(
      icon: icon,
      title: component.label,
      description: description,
      onTap: onTap,
      busy: busy,
      toggle: toggle,
      direct: component.direct,
    );
  }
}

/// The whole row is a single keyboard and accessibility target. The switch
/// also accepts drag gestures and waits for the source's new value.
class DiscoveryActionRow extends StatelessWidget {
  const DiscoveryActionRow({
    required this.title,
    required this.onTap,
    this.icon,
    this.description,
    this.busy = false,
    this.toggle,
    this.expanded,
    this.direct = false,
    super.key,
  });
  final IconData? icon;
  final String title;
  final String? description;
  final VoidCallback? onTap;
  final bool busy;
  final bool? toggle;
  final bool? expanded;
  final bool direct;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return MergeSemantics(
      child: Semantics(
        toggled: toggle,
        expanded: expanded,
        button: toggle == null,
        enabled: onTap != null,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadii.surface,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: icon == null ? AppSpacing.comfortable : AppSpacing.unit,
                vertical: icon == null ? AppSpacing.regular : AppSpacing.comfortable,
              ),
              child: Row(
                children: [
                  if (icon != null) ...[
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: AppRadii.surface),
                      child: Icon(icon, color: scheme.onSurfaceVariant, size: 22),
                    ),
                    const SizedBox(width: AppSpacing.regular),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: icon == null ? theme.textTheme.bodyLarge : theme.textTheme.titleMedium),
                        if (description != null) ...[
                          const SizedBox(height: AppSpacing.unit),
                          Text(
                            description!,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontWeight: AppTypography.regular,
                              letterSpacing: 0,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.compact),
                  if (busy)
                    const SizedBox.square(dimension: 18, child: MotionCircularProgressIndicator(strokeWidth: 2))
                  else if (toggle case final value?)
                    ExcludeSemantics(
                      child: ExcludeFocus(
                        child: MotionSwitch(value: value, onChanged: onTap == null ? null : (_) => onTap!()),
                      ),
                    )
                  else
                    Icon(
                      expanded == true
                          ? Icons.expand_less_rounded
                          : expanded == false
                          ? Icons.expand_more_rounded
                          : direct
                          ? Icons.arrow_forward_rounded
                          : Icons.chevron_right_rounded,
                      color: scheme.onSurfaceVariant,
                      size: 22,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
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
  late final _focus = {for (final field in widget.component.fields) field.id: FocusNode()};
  final _feedbackKey = GlobalKey();
  String? _missingField;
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
    for (final node in _focus.values) {
      node.dispose();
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

  // A short viewport can hide the result below the keyboard or the last field.
  void _revealFeedback() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final feedback = _feedbackKey.currentContext;
      if (feedback != null && ModalRoute.isCurrentOf(feedback) == true) {
        Scrollable.ensureVisible(feedback, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      }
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
        _focus[field.id]!.requestFocus();
        setState(() {
          _missingField = field.id;
          _message = null;
        });
        return;
      }
      values[field.id] = value;
    }
    setState(() {
      _busy = action;
      _missingField = null;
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
      if (request && !_error) {
        final code = fields.where((field) => field.kind == PluginDialogFieldKind.code).firstOrNull;
        if (code != null) _focus[code.id]!.requestFocus();
      } else {
        _revealFeedback();
      }
    } on Object {
      if (mounted && !widget.cancel.isCancelled) {
        setState(() {
          _busy = null;
          _error = true;
          _message = '操作未完成，请重试。';
        });
        _revealFeedback();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final component = widget.component;
    final theme = Theme.of(context);
    return MotionAlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.section),
      title: Text(component.title, style: theme.textTheme.titleLarge),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('数据源 · ${widget.pluginId}', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            if (component.description case final description?)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.regular),
                child: Text(description, style: theme.textTheme.bodyLarge),
              ),
            for (final (index, field) in component.fields.indexed) ...[
              const SizedBox(height: 16),
              TextField(
                key: ValueKey(field.id),
                controller: _inputs[field.id],
                focusNode: _focus[field.id],
                readOnly: _busy != null,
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
                // The code request button is a Tab stop, but not a text input.
                onEditingComplete: field == component.fields.last ? null : () => _focus[component.fields[index + 1].id]!.requestFocus(),
                onSubmitted: field == component.fields.last ? (_) => _send(PluginDialogAction.submit) : null,
                onChanged: (value) {
                  if (_missingField == field.id && value.isNotEmpty) setState(() => _missingField = null);
                },
                decoration: InputDecoration(
                  labelText: field.label,
                  counterText: '',
                  error: _missingField == field.id ? Text('请输入${field.label}') : null,
                  border: const OutlineInputBorder(borderRadius: AppRadii.surface),
                ),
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
            if (_busy != null) const Padding(padding: EdgeInsets.only(top: 14), child: MotionLinearProgressIndicator()),
            if (_message case final message?)
              Padding(
                key: _feedbackKey,
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: theme.textTheme.bodyMedium?.copyWith(color: _error ? theme.colorScheme.error : theme.colorScheme.primary),
                  ),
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
