/// Edits the shared BT session limits as one validated settings transaction.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/media/application/source_video_cache.dart';
import 'package:mg_read/features/media/application/torrent_tracker_service.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

part 'torrent_tracker_settings.dart';

Future<void> showTorrentNetworkSettings(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  final tvMode = TvModeScope.isEnabled(context);
  return showDialog<void>(
    context: context,
    animationStyle: AppMotion.overlayStyle(context),
    builder: motionOverlayBuilder(
      context,
      (_) => TvRemoteShortcuts(
        enabled: tvMode,
        child: _TorrentNetworkSettings(
          settings: container.read(appSettingsProvider),
          apply: () => container.read(sourceVideoCacheProvider).applyTorrentNetworkSettings(),
          openTrackers: (context) => _showTrackerSettings(context, container.read(torrentTrackerServiceProvider), tvMode),
        ),
      ),
    ),
  );
}

const _limits = [
  (AppSettingKeys.torrentDownKiB, '下载限速', '请输入 0 至 1048576 的整数'),
  (AppSettingKeys.torrentUpKiB, '上传限速', '请输入 0 至 1048576 的整数'),
  (AppSettingKeys.torrentPeers, '连接节点上限', '请输入 0 或 16 至 256 的整数'),
];

final class _TorrentNetworkSettings extends StatefulWidget {
  const _TorrentNetworkSettings({required this.settings, required this.apply, required this.openTrackers});

  final AppSettingsManager settings;
  final VoidCallback apply;
  final void Function(BuildContext context) openTrackers;

  @override
  State<_TorrentNetworkSettings> createState() => _TorrentNetworkSettingsState();
}

final class _TorrentNetworkSettingsState extends State<_TorrentNetworkSettings> {
  late final _fields = {for (final (key, _, _) in _limits) key: TextEditingController(text: widget.settings.get(key).toString())};
  late int _parallel = widget.settings.get(AppSettingKeys.torrentParallel);
  final _fieldKeys = {for (final (key, _, _) in _limits) key: GlobalKey()};
  final _focus = {for (final (key, _, _) in _limits) key: FocusNode()};
  SettingKey<int>? _invalid;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    for (final node in _focus.values) {
      node.dispose();
    }
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final values = {AppSettingKeys.torrentParallel: _parallel};
    for (final (key, _, _) in _limits) {
      try {
        final value = int.parse(_fields[key]!.text.trim(), radix: 10);
        key.validator(value);
        values[key] = value;
      } on Object {
        setState(() => _invalid = key);
        _focus[key]!.requestFocus();
        // The error may add several lines. Scroll the complete field after it has been laid out.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _invalid != key) return;
          final field = _fieldKeys[key]?.currentContext;
          if (field != null) Scrollable.ensureVisible(field, alignment: .35);
        });
        return;
      }
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _invalid = null;
      _error = null;
    });
    final settings = widget.settings;
    final apply = widget.apply;
    try {
      await settings.transaction((editor) {
        values.forEach((key, value) => editor.set(key, value));
      });
      if (!(await settings.flush()).persisted) throw StateError('BT network settings were not persisted.');
      apply();
      if (mounted) Navigator.pop(context);
    } on Object {
      if (mounted) setState(() => _error = '网络设置保存失败，请重试。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return MotionAlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(AppSpacing.regular),
      title: const Text('BT 网络设置'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MotionListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('公共 Tracker 管理'),
              subtitle: Text('每日更新、订阅与测速', style: secondary),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _saving
                  ? null
                  : () {
                      FocusScope.of(context).unfocus();
                      widget.openTrackers(context);
                    },
            ),
            const Divider(height: AppSpacing.page),
            Text('每个 BT 会话单独限速，0 表示不限速。优先缓冲播放位置，同时向其他节点上传已校验分片。', style: secondary),
            for (final (key, label, message) in _limits) ...[
              const SizedBox(height: AppSpacing.regular),
              MotionTextField(
                key: _fieldKeys[key],
                controller: _fields[key],
                focusNode: _focus[key],
                enabled: !_saving,
                keyboardType: TextInputType.number,
                textInputAction: key == AppSettingKeys.torrentPeers ? TextInputAction.done : TextInputAction.next,
                onChanged: (_) {
                  if (_invalid == key) setState(() => _invalid = null);
                },
                decoration: InputDecoration(
                  labelText: label,
                  suffixText: key == AppSettingKeys.torrentPeers ? null : 'KiB/s',
                  helperText: key == AppSettingKeys.torrentPeers ? '0 为自动，手动可设 16 至 256' : null,
                  helperMaxLines: 3,
                  errorText: _invalid == key ? message : null,
                  errorMaxLines: 4,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.comfortable),
            Text('同时下载的 BT 任务数', style: theme.textTheme.titleSmall),
            const SizedBox(height: AppSpacing.unit),
            Wrap(
              spacing: AppSpacing.compact,
              runSpacing: AppSpacing.unit,
              children: [
                for (var count = 1; count <= 4; count++)
                  MotionChoiceChip(
                    label: Text('$count'),
                    selected: _parallel == count,
                    chipAnimationStyle: motionChipAnimationStyle(context),
                    showCheckmark: true,
                    onSelected: _saving ? null : (_) => setState(() => _parallel = count),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.unit),
            Text('调低并发数后，正在下载的任务仍会继续。', style: secondary),
            if (_error case final error?) Text(error, style: secondary?.copyWith(color: theme.colorScheme.error)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? '正在保存…' : '保存')),
      ],
    );
  }
}
