/// Tracker subscriptions persist independently of the transfer-limit form.
/// The shared service owns network work even after this dialog is dismissed.
part of 'torrent_network_settings.dart';

Future<void> _showTrackerSettings(BuildContext context, TorrentTrackerService service, bool tvMode) {
  final ready = service.ready;
  return showDialog<void>(
    context: context,
    animationStyle: AppMotion.overlayStyle(context),
    builder: motionOverlayBuilder(
      context,
      (_) => TvRemoteShortcuts(
        enabled: tvMode,
        child: FutureBuilder<void>(
          future: ready,
          builder: (context, snapshot) {
            if (!snapshot.hasError && snapshot.connectionState == ConnectionState.done) {
              return _TrackerSettings(service: service);
            }
            return MotionAlertDialog(
              scrollable: true,
              title: const Text('公共 Tracker 管理'),
              content: snapshot.hasError ? const Text('无法读取 Tracker 设置，请稍后重试。') : const MotionLinearProgressIndicator(),
              actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭'))],
            );
          },
        ),
      ),
    ),
  );
}

// Never echo subscription queries, credentials or private announce paths in
// diagnostics. Only the editable subscription field needs the actual URLs.
String _trackerMessage(String message, String fallback) =>
    message.contains('://') || message.toLowerCase().contains('%3a%2f%2f') ? fallback : message;

String _trackerEndpoint(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty || !const {'udp', 'http', 'https'}.contains(uri.scheme)) return '未知节点';
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  return '${uri.scheme.toUpperCase()}  $host${uri.hasPort ? ':${uri.port}' : ''}';
}

String _trackerTime(DateTime date) {
  final local = date.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
}

final class _TrackerSettings extends StatefulWidget {
  const _TrackerSettings({required this.service});

  final TorrentTrackerService service;

  @override
  State<_TrackerSettings> createState() => _TrackerSettingsState();
}

final class _TrackerSettingsState extends State<_TrackerSettings> {
  late bool _auto = widget.service.autoUpdate;
  late final _urls = TextEditingController(text: widget.service.subscriptions);
  final _field = GlobalKey();
  String? _invalid;
  String? _error;
  bool _saved = false;
  bool _saving = false;
  bool _refreshing = false;

  bool get _dirty => _auto != widget.service.autoUpdate || _urls.text.trim() != widget.service.subscriptions.trim();

  @override
  void dispose() {
    _urls.dispose();
    super.dispose();
  }

  void _edited() {
    setState(() {
      _invalid = null;
      _error = null;
      _saved = false;
    });
  }

  Future<void> _save() async {
    if (_saving || !_dirty) return;
    final value = _urls.text.trim();
    final invalid = validateTrackerSubscriptions(value);
    if (invalid != null) {
      setState(() => _invalid = _trackerMessage(invalid, '请填写 1 至 5 个有效的 HTTPS 地址，每行一个。'));
      final field = _field.currentContext;
      if (field != null) await Scrollable.ensureVisible(field, alignment: .35);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.service.configure(autoUpdate: _auto, subscriptions: value);
      if (!mounted) return;
      _urls.text = widget.service.subscriptions;
      _auto = widget.service.autoUpdate;
      _saved = true;
    } on Object {
      _error = '无法保存 Tracker 设置，请重试。';
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _refresh() async {
    if (_saving || _dirty || _refreshing || widget.service.updating) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saved = false;
      _refreshing = true;
      _error = null;
    });
    try {
      await widget.service.refresh();
    } on Object {
      _error = '更新或测速失败，请检查网络后重试。';
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final busy = service.updating || _refreshing;
        final last = service.lastSuccess;
        final selected = service.selected;
        final dirty = _dirty;
        return MotionAlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.all(AppSpacing.regular),
          title: const Text('公共 Tracker 管理'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MotionSwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('每日自动更新'),
                  value: _auto,
                  onChanged: _saving
                      ? null
                      : (value) {
                          _auto = value;
                          _edited();
                        },
                ),
                Text('仅为没有自带 Tracker 的资源补充 HTTP、UDP 节点。按实测延迟保留最多 10 个，延迟接近时优先国内常用节点。', style: secondary),
                const SizedBox(height: AppSpacing.regular),
                MotionTextField(
                  key: _field,
                  controller: _urls,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  autocorrect: false,
                  minLines: 2,
                  maxLines: 5,
                  enabled: !_saving,
                  style: theme.textTheme.bodyMedium,
                  onChanged: (_) => _edited(),
                  decoration: InputDecoration(
                    labelText: '订阅地址',
                    hintText: 'https://…',
                    alignLabelWithHint: true,
                    errorText: _invalid,
                    errorMaxLines: 3,
                  ),
                ),
                const SizedBox(height: AppSpacing.compact),
                Text('每行一个公网 HTTPS 地址，最多 5 个。自定义订阅会替换默认列表，留空恢复 XIU2。', style: secondary),
                if (_urls.text.isNotEmpty)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _saving
                          ? null
                          : () {
                              _urls.clear();
                              _edited();
                            },
                      child: const Text('恢复默认订阅'),
                    ),
                  ),
                const SizedBox(height: AppSpacing.compact),
                if (dirty)
                  Text('请先保存修改，再手动更新。', style: secondary)
                else if (_saved)
                  Text(_auto ? '已保存 Tracker 设置。' : '已保存。自动更新已关闭，请手动更新并测速。', style: secondary),
                OutlinedButton.icon(
                  onPressed: busy || _saving || dirty ? null : _refresh,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(busy ? '正在更新并测速…' : '手动更新并测速'),
                ),
                if (busy) const MotionLinearProgressIndicator(),
                if (_error case final error?)
                  Text(error, style: secondary?.copyWith(color: theme.colorScheme.error))
                else if (service.message case final message? when message.isNotEmpty)
                  Text(_trackerMessage(message, '暂时无法获取测速结果，请稍后重试。'), style: secondary),
                const SizedBox(height: AppSpacing.regular),
                Text(last == null ? '尚未成功更新' : '上次更新  ${_trackerTime(last)}', style: secondary),
                const SizedBox(height: AppSpacing.compact),
                if (selected.isEmpty)
                  const Text('当前使用内置备用列表')
                else ...[
                  Text('已选节点（${selected.length}）', style: theme.textTheme.titleSmall),
                  for (final node in selected)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.compact),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: Text(_trackerEndpoint(node.url), style: secondary)),
                          const SizedBox(width: AppSpacing.compact),
                          Text('${node.milliseconds} ms', style: theme.textTheme.labelMedium),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(dirty ? '取消' : '关闭')),
            FilledButton(onPressed: _saving || !dirty ? null : _save, child: Text(_saving ? '正在保存…' : '保存设置')),
          ],
        );
      },
    );
  }
}
