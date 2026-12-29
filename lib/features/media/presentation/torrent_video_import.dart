/// User-initiated BT playback. The dialog owns a resolving session until a
/// selection is handed to the player. Cancelling also interrupts metadata IO.
part of 'source_video_downloads_page.dart';

const _maxTorrentBytes = 8 * 1024 * 1024;

Future<bool> _usesMeteredNetwork() async {
  if (!Platform.isAndroid) return false;
  try {
    return await const MethodChannel(
          'mgread/device_profile',
        ).invokeMethod<bool>('isActiveNetworkMetered').timeout(const Duration(seconds: 2)) ??
        true;
  } on Object {
    // When the network cannot be determined, ask before connecting.
    return true;
  }
}

Future<void> showTorrentVideoImport(
  BuildContext context, {
  required SourceTorrentVideoPlay onPlay,
  ({String magnet, String title})? source,
  TorrentVideoSession Function()? createSession,
  Future<LocalImportInput?> Function()? pickTorrent,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  bool hasVideoProxy() => container.read(networkProxySettingsProvider).isEnabled(NetworkProxyTraffic.video);
  if (hasVideoProxy()) {
    _showMessage(context, 'BT 暂不支持已启用的视频代理，未发起连接。');
    return;
  }
  TorrentVideoSession? session;
  try {
    final file = await showDialog<TorrentVideoFile>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: _downloadDialogBuilder(
        context,
        (_) => _TorrentVideoImport(
          source: source,
          settings: container.read(appSettingsProvider),
          createSession: (trackers) =>
              session = createSession?.call() ?? (trackers ? TorrentVideoSession.withPublicTrackers() : TorrentVideoSession()),
          pickTorrent: pickTorrent ?? LocalImportIngress.instance.pickTorrent,
          hasVideoProxy: hasVideoProxy,
        ),
      ),
    );
    if (file == null || !context.mounted) return;
    await onPlay(context, session!, file);
  } on TorrentVideoException catch (error) {
    if (context.mounted) _showMessage(context, error.message);
  } on Object {
    if (context.mounted) _showMessage(context, '暂时无法打开 BT 视频，请重试。');
  } finally {
    await session?.close();
  }
}

final class _TorrentVideoImport extends StatefulWidget {
  const _TorrentVideoImport({
    required this.createSession,
    required this.pickTorrent,
    required this.hasVideoProxy,
    required this.source,
    required this.settings,
  });

  final AppSettingsManager settings;
  final TorrentVideoSession Function(bool trackers) createSession;
  final ({String magnet, String title})? source;
  final Future<LocalImportInput?> Function() pickTorrent;
  final bool Function() hasVideoProxy;

  @override
  State<_TorrentVideoImport> createState() => _TorrentVideoImportState();
}

final class _TorrentVideoImportState extends State<_TorrentVideoImport> {
  final _magnet = TextEditingController();
  ({String name, Uint8List bytes})? _torrent;
  TorrentVideoSession? _resolved;
  TorrentVideoSession? _lookingUp;
  String? _busy;
  String? _error;
  bool _confirmMetered = false;
  bool _trackers = true;
  bool _savingSetting = false;
  late bool _autoDownload = widget.settings.get(AppSettingKeys.videoTorrentAutoDownload);

  Future<void> _changeAutoDownload(bool value) async {
    setState(() {
      _autoDownload = value;
      _savingSetting = true;
      _error = null;
    });
    try {
      await widget.settings.set(AppSettingKeys.videoTorrentAutoDownload, value);
      if (!(await widget.settings.flush()).persisted) throw StateError('Save failed');
    } on Object {
      if (mounted) {
        _autoDownload = widget.settings.get(AppSettingKeys.videoTorrentAutoDownload);
        _error = '自动保存设置未能写入，请重试。';
      }
    } finally {
      if (mounted) setState(() => _savingSetting = false);
    }
  }

  // A dismissed route can still be mounted while its exit animation runs.
  bool get _active => mounted && ModalRoute.of(context)?.isCurrent == true;

  @override
  void dispose() {
    _magnet.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
      if (!_active || _busy != null || _torrent != null) return;
      if (text.isEmpty) {
        setState(() => _error = '剪贴板里没有文字。');
        return;
      }
      _magnet.text = text;
      setState(() => _error = null);
    } on Object {
      if (_active) setState(() => _error = '无法读取剪贴板，请手动粘贴。');
    }
  }

  Future<void> _pick() async {
    if (_busy != null) return;
    setState(() {
      _busy = '正在读取种子文件…';
      _error = null;
    });
    LocalImportInput? input;
    try {
      input = await widget.pickTorrent();
      if (input == null || !_active) return;
      if (!input.fileName.toLowerCase().endsWith('.torrent')) {
        _error = '请选择扩展名为 .torrent 的 BT 种子文件。';
        return;
      }
      if ((input.bytes ?? 0) > _maxTorrentBytes) {
        _error = '种子文件不能超过 8 MB。';
        return;
      }
      // Some Android document providers omit or under-report the size.
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in input.openRead()) {
        if (!_active) return;
        if (bytes.length + chunk.length > _maxTorrentBytes) {
          _error = '种子文件不能超过 8 MB。';
          return;
        }
        bytes.add(chunk);
      }
      if (!_active) return;
      if (bytes.isEmpty) {
        _error = '种子文件为空，请重新选择。';
        return;
      }
      _torrent = (name: input.fileName, bytes: bytes.takeBytes());
      _magnet.clear();
    } on Object {
      _error = '无法读取种子文件，请检查文件和访问权限。';
    } finally {
      if (input != null) await LocalImportIngress.instance.releaseInput(input);
      if (_active) setState(() => _busy = null);
    }
  }

  Future<void> _open() async {
    if (_busy != null) return;
    final magnet = widget.source?.magnet ?? _magnet.text.trim();
    final torrent = _torrent;
    if (torrent == null && !magnet.toLowerCase().startsWith('magnet:?')) {
      setState(() => _error = '请粘贴 magnet: 链接，或选择 .torrent 文件。');
      return;
    }
    FocusScope.of(context).unfocus();
    final navigator = Navigator.of(context);
    if (!_confirmMetered) {
      setState(() => _busy = '正在检查网络…');
      final metered = await _usesMeteredNetwork();
      if (!_active) return;
      if (metered) {
        setState(() {
          _busy = null;
          _confirmMetered = true;
        });
        return;
      }
    }
    _confirmMetered = false;
    if (widget.hasVideoProxy()) {
      _busy = null;
      setState(() => _error = 'BT 暂不支持已启用的视频代理，未发起连接。');
      return;
    }
    setState(() {
      _busy = torrent == null ? '正在查找节点，获取视频列表…' : '正在解析种子文件…';
      _error = null;
    });
    TorrentVideoSession? session;
    try {
      session = widget.createSession(_trackers);
      if (torrent == null) {
        _lookingUp = session;
        await session.openMagnet(magnet);
      } else {
        await session.openTorrent(torrent.bytes);
      }
      if (!_active) return;
      if (session.files.length == 1 && widget.source == null) {
        navigator.pop(session.files.single);
        return;
      }
      if (session.files.isNotEmpty) {
        setState(() {
          _busy = null;
          _resolved = session;
        });
        return;
      }
      _error = '种子中没有可播放的视频。';
    } on TorrentVideoException catch (error) {
      _error = error.message;
    } on Object {
      _error = '无法获取视频列表，请检查资源或网络后重试。';
    } finally {
      _lookingUp = null;
    }
    if (!_active) return;
    await session?.close();
    if (_active) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cancel = TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消'));
    if (_confirmMetered) {
      return MotionAlertDialog(
        scrollable: true,
        title: const Text('允许使用移动流量？'),
        content: const Text('当前网络可能按流量计费。BT 会持续下载和上传数据，可能产生额外费用。'),
        actions: [
          cancel,
          FilledButton(onPressed: _open, child: const Text('继续连接')),
        ],
      );
    }
    final session = _resolved;
    if (session != null) {
      final files = session.files;
      return MotionAlertDialog(
        title: Text('选择视频（${files.length}）'),
        content: SizedBox(
          width: 460,
          height: (files.length * 76.0).clamp(0.0, 400.0),
          child: ListView.builder(
            itemCount: files.length,
            itemBuilder: (context, index) {
              final file = files[index];
              final parent = file.path.substring(0, file.path.length - file.name.length);
              return MotionListTile(
                autofocus: index == 0,
                contentPadding: EdgeInsets.zero,
                title: Text(file.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text('${formatVideoBytes(file.size)}  $parent', maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.play_arrow_rounded),
                onTap: () => Navigator.pop(context, file),
              );
            },
          ),
        ),
        actions: [cancel],
      );
    }
    final busy = _busy;
    return MotionAlertDialog(
      scrollable: true,
      title: const Text('BT 边下边播'),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy != null) ...[
              const MotionLinearProgressIndicator(),
              const SizedBox(height: AppSpacing.regular),
              if (_lookingUp case final lookup?)
                ValueListenableBuilder<TorrentVideoStats>(
                  valueListenable: lookup.stats,
                  builder: (_, stats, _) => Text(stats.peers == 0 ? busy : '已连接 ${stats.peers} 个节点，正在获取视频列表…'),
                )
              else
                Text(busy),
            ] else ...[
              if (widget.source case final source?)
                Text(source.title, maxLines: 4, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall)
              else if (_torrent case final torrent?)
                MotionListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.description_outlined),
                  title: Text(torrent.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(formatVideoBytes(torrent.bytes.length)),
                  trailing: IconButton(
                    tooltip: '移除种子',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() {
                      _torrent = null;
                      _error = null;
                    }),
                  ),
                )
              else
                MotionTextField(
                  controller: _magnet,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  maxLines: 2,
                  minLines: 1,
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: InputDecoration(
                    labelText: '磁力链接',
                    hintText: 'magnet:?xt=…',
                    suffixIcon: IconButton(tooltip: '粘贴', onPressed: _paste, icon: const Icon(Icons.content_paste_rounded)),
                  ),
                ),
              const SizedBox(height: AppSpacing.regular),
              if (widget.source == null)
                OutlinedButton.icon(
                  onPressed: _pick,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: Text(_torrent == null ? '选择 .torrent 文件' : '重新选择文件'),
                ),
              const SizedBox(height: AppSpacing.regular),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _trackers,
                onChanged: (value) => setState(() => _trackers = value ?? false),
                title: const Text('使用公共 Tracker 加速'),
                subtitle: const Text('无自带 Tracker 时会向公共服务器发送 IP 和种子哈希。私有磁链请关闭。'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _autoDownload,
                onChanged: _savingSetting ? null : _changeAutoDownload,
                title: const Text('自动保存完整视频'),
                subtitle: const Text('记住此设置。仅下载选中播放的视频，退出播放器后继续下载，可在「视频下载」中管理。'),
              ),
              Text('BT 会直连其他节点，对方可看到你的 IP 地址。传输时可能上传已下载的分片，并消耗流量和存储空间。', style: theme.textTheme.bodySmall),
              if (_error case final error?) ...[
                const SizedBox(height: AppSpacing.compact),
                Text(error, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
              ],
            ],
          ],
        ),
      ),
      actions: [
        cancel,
        if (busy == null) FilledButton(onPressed: _savingSetting ? null : _open, child: Text(_error == null ? '同意并打开' : '重试')),
      ],
    );
  }
}
