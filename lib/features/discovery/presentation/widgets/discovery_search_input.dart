/// Source-declared inline discovery search, including URL resolution.
/// Owns transient input/results and cancels requests when edited or disposed;
/// content identity and opening remain with the normal source detail flow.
/// Clipboard is read only after the explicit paste action; stale reads are ignored.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/discovery_view_data.dart';

import 'discovery_content_list_item.dart';

import 'package:mg_read/shared/presentation/widgets/tv_text_input_navigation.dart';

class DiscoverySearchInput extends ConsumerStatefulWidget {
  const DiscoverySearchInput({
    required this.pluginId,
    required this.component,
    required this.onContentPressed,
    required this.isInBookshelf,
    super.key,
  });

  final String pluginId;
  final PluginDiscoverySearchInputComponent component;
  final ValueChanged<PluginContentSummary> onContentPressed;
  final bool Function(PluginContentSummary) isInBookshelf;

  @override
  ConsumerState<DiscoverySearchInput> createState() => _DiscoverySearchInputState();
}

class _DiscoverySearchInputState extends ConsumerState<DiscoverySearchInput> {
  final _input = TextEditingController();
  PluginInvocationCancellation? _request;
  List<PluginContentSummary>? _items;
  AppError? _error;
  bool _loading = false;

  void _clear() {
    _request?.cancel();
    _request = null;
    _items = null;
    _error = null;
    _loading = false;
  }

  @override
  void didUpdateWidget(covariant DiscoverySearchInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginId != widget.pluginId || oldWidget.component.id != widget.component.id) {
      _clear();
      _input.clear();
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    _input.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final source = widget.pluginId;
    final component = widget.component.id;
    final previousText = _input.text;
    try {
      final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted || widget.pluginId != source || widget.component.id != component || _input.text != previousText) return;
      final text = clipboard?.text?.trim() ?? '';
      if (text.isEmpty) {
        ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('剪贴板中没有可粘贴的文字')));
        return;
      }
      if (text.characters.length > 2000) {
        ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('内容过长，请只粘贴链接或关键词')));
        return;
      }
      setState(() {
        _clear();
        _input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      });
    } on PlatformException {
      if (mounted) ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('暂时无法读取剪贴板，可长按输入框粘贴')));
    }
  }

  Future<void> _submit() async {
    final query = _input.text.trim();
    if (query.isEmpty || _loading) return;
    final request = PluginInvocationCancellation();
    setState(() {
      _clear();
      _request = request;
      _loading = true;
    });
    try {
      final gateway = ref.read(sourceContentGatewayProvider);
      final result = await runCancellableSourceRequest(gateway, request, () => gateway.search(pluginId: widget.pluginId, query: query));
      if (!mounted || _request != request) return;
      setState(() {
        _items = result.items;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted || _request != request) return;
      setState(() {
        _error = AppError.fromUnknown(error);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final component = widget.component;
    final error = _error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TvTextInputNavigation(
                child: MotionTextField(
                  key: ValueKey('discovery-input-${component.id}'),
                  controller: _input,
                  textInputAction: TextInputAction.search,
                  maxLength: 2000,
                  onChanged: (_) => setState(_clear),
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: component.label,
                    hintText: component.placeholder,
                    counterText: '',
                    filled: true,
                    fillColor: AppThemeTokens.of(context).mutedSurface,
                    border: const OutlineInputBorder(borderRadius: AppRadii.control, borderSide: BorderSide.none),
                    enabledBorder: const OutlineInputBorder(borderRadius: AppRadii.control, borderSide: BorderSide.none),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_input.text.isNotEmpty)
                          MotionIconButtonSurface(
                            child: IconButton(
                              tooltip: '清空输入',
                              onPressed: () => setState(() {
                                _clear();
                                _input.clear();
                              }),
                              icon: const Icon(Icons.clear_rounded, size: 20),
                            ),
                          ),
                        IconButton(
                          key: ValueKey('discovery-input-paste-${component.id}'),
                          tooltip: '粘贴内容',
                          onPressed: _loading ? null : _paste,
                          icon: const Icon(Icons.content_paste_rounded, size: 20),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.compact),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .32),
              child: TextButton(
                key: ValueKey('discovery-input-submit-${component.id}'),
                onPressed: _loading || _input.text.trim().isEmpty ? null : _submit,
                child: _loading
                    ? Semantics(
                        label: '正在读取',
                        child: const SizedBox.square(dimension: 18, child: MotionCircularProgressIndicator(strokeWidth: 2)),
                      )
                    : Text(error == null ? component.submitLabel : '重试', textAlign: TextAlign.center),
              ),
            ),
          ],
        ),
        if (error != null) ...[
          const SizedBox(height: AppSpacing.compact),
          Text(
            '${_errorMessage(error)}\n${error.detail ?? error.code.wireValue}',
            key: ValueKey('discovery-input-error-${component.id}'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        if (_items?.isEmpty ?? false) const Text('没有找到内容，请检查输入后重试。'),
        for (final content in _items ?? const <PluginContentSummary>[]) ...[
          const SizedBox(height: AppSpacing.regular),
          DiscoveryContentListItem(
            item: PluginDiscoveryContentItem(content: content, rank: null, metric: null, recommendation: null),
            variant: DiscoveryCoverVariant.indigo,
            keyPrefix: 'discovery-input-result-${component.id}',
            isInBookshelf: widget.isInBookshelf(content),
            onPressed: () => widget.onContentPressed(content),
          ),
        ],
      ],
    );
  }
}

String _errorMessage(AppError error) => switch (error.code) {
  AppErrorCode.sourceAccessBlocked || AppErrorCode.interactionRequired => '网站拒绝了当前访问，请稍后重试。',
  AppErrorCode.pluginNotFound || AppErrorCode.pluginDisabled || AppErrorCode.pluginDamaged => '当前数据源不可用，请在数据源管理中检查。',
  AppErrorCode.timeout => '读取超时，请重试。',
  _ => '读取失败，请检查输入或稍后重试。',
};
