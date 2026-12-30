/// The import route owns the resolving session until the player exits or
/// the selected download is accepted by the app queue.
part of 'source_video_downloads_page.dart';

const _maxTorrentBytes = 8 * 1024 * 1024;

typedef _TorrentSelection = ({TorrentVideoFile file, bool cacheOnly});

Future<bool> _usesMeteredNetwork() async {
  if (!Platform.isAndroid) return false;
  try {
    return await const MethodChannel('mgread/device_profile')
            .invokeMethod<bool>('isActiveNetworkMetered')
            .timeout(const Duration(seconds: 2)) ??
        true;
  } on Object {
    // When the network cannot be determined, ask before connecting.
    return true;
  }
}

Future<void> showTorrentVideoImport(
  BuildContext context, {
  required SourceTorrentVideoPlay onPlay,
  Future<void> Function(SourceVideoCache, TorrentVideoSession, TorrentVideoFile) onCache = cacheTorrentVideo,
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
    final selection = await showDialog<_TorrentSelection>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: _downloadDialogBuilder(
        context,
        (_) => _TorrentVideoImport(
          source: source,
          settings: container.read(appSettingsProvider),
          createSession: (trackers) {
            final cache = container.read(sourceVideoCacheProvider);
            final active = session = createSession?.call() ?? cache.createTorrentSession(trackers);
            // Apply the limits before the worker starts fetching magnet metadata.
            cache.configureTorrentSession(active);
            return active;
          },
          pickTorrent: pickTorrent ?? LocalImportIngress.instance.pickTorrent,
          hasVideoProxy: hasVideoProxy,
        ),
      ),
    );
    if (selection == null || !context.mounted) return;
    if (selection.cacheOnly) {
      await onCache(container.read(sourceVideoCacheProvider), session!, selection.file);
      if (context.mounted) _showMessage(context, '已加入「视频下载」，可随时继续观看。');
    } else {
      await onPlay(context, session!, selection.file);
    }
  } on SourceVideoCacheException catch (error) {
    if (context.mounted) _showMessage(context, error.message);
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
  final _inputFocus = FocusNode();
  int _pasteRequest = 0;
  bool _connectionFailed = false;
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
    _inputFocus.dispose();
    _magnet.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final request = ++_pasteRequest;
    final original = _magnet.text;
    // A clipboard request may outlive edits, the picker or a connection attempt.
    bool current() => _active && request == _pasteRequest && _magnet.text == original && _busy == null && _torrent == null;
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
      if (!current()) return;
      if (text.isEmpty) {
        setState(() => _error = '剪贴板里没有文字。');
        return;
      }
      _magnet.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _connectionFailed = false;
      setState(() => _error = null);
    } on Object {
      if (current()) setState(() => _error = '无法读取剪贴板，请手动粘贴。');
    }
  }

  Future<void> _pick() async {
    if (_busy != null) return;
    _pasteRequest++;
    _inputFocus.unfocus();
    _connectionFailed = false;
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
    if (_busy != null || _savingSetting || !_active) return;
    _pasteRequest++;
    final magnet = widget.source?.magnet ?? _magnet.text.trim();
    final torrent = _torrent;
    if (torrent == null && !magnet.toLowerCase().startsWith('magnet:?')) {
      setState(() => _error = '请粘贴 magnet: 链接，或选择 .torrent 文件。');
      if (widget.source == null) _inputFocus.requestFocus();
      return;
    }
    FocusScope.of(context).unfocus();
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
      // Even a single-file torrent must allow caching without starting playback.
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
    if (_active) {
      setState(() {
        _busy = null;
        _connectionFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cancel = TextButton(
      onPressed: () {
        if (_active) Navigator.pop(context);
      },
      child: const Text('取消'),
    );
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    if (_confirmMetered) {
      return MotionAlertDialog(
        scrollable: true,
        title: const Text('允许使用移动流量？'),
        content: const Text('当前网络可能按流量计费。BT 下载、上传及下次启动后的自动续传都可能产生额外费用。'),
        actions: [
          TextButton(onPressed: () => setState(() => _confirmMetered = false), child: const Text('返回修改')),
          FilledButton(onPressed: _open, child: const Text('继续连接')),
        ],
      );
    }
    final session = _resolved;
    if (session != null) {
      return _TorrentFilePicker(session: session);
    }
    final busy = _busy;
    return MotionAlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(AppSpacing.compactPagePadding),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
      title: Text('BT 边下边播', style: theme.textTheme.titleLarge),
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
                  subtitle: Text(formatStorageBytes(torrent.bytes.length)),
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
                  focusNode: _inputFocus,
                  autocorrect: false,
                  textInputAction: TextInputAction.done,
                  keyboardType: TextInputType.url,
                  maxLines: 2,
                  minLines: 1,
                  onChanged: (_) {
                    _pasteRequest++;
                    _connectionFailed = false;
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: InputDecoration(
                    labelText: '磁力链接',
                    hintText: 'magnet:?xt=…',
                    suffixIcon: IconButton(tooltip: '粘贴', onPressed: _paste, icon: const Icon(Icons.content_paste_rounded)),
                  ),
                ),
              if (_error case final error?) ...[
                const SizedBox(height: AppSpacing.compact),
                Semantics(
                  liveRegion: true,
                  child: Text(error, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error)),
                ),
              ],
              if (widget.source == null)
                TextButton.icon(
                  onPressed: _pick,
                  icon: const Icon(Icons.folder_open_rounded, size: 19),
                  label: Text(_torrent == null ? '选择 .torrent 文件' : '重新选择文件'),
                ),
              const Divider(height: AppSpacing.comfortable),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _trackers,
                onChanged: (value) => setState(() => _trackers = value),
                title: Text('使用公共 Tracker 加速', style: theme.textTheme.bodyLarge),
              ),
              if (_trackers) Text('私有磁链请先关闭此项。识别私有属性前，公共 Tracker 可能已收到你的 IP 和种子哈希。', style: muted),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _autoDownload,
                onChanged: _savingSetting ? null : _changeAutoDownload,
                title: Text('自动保存完整视频', style: theme.textTheme.bodyLarge),
              ),
              Text(_autoDownload ? '播放时下载所选视频，之后打开 BT 视频也会自动保存。' : '仅在选片时点下载图标缓存。此设置会保留。', style: muted),
              const Divider(height: AppSpacing.section),
              Text('BT 节点可见你的 IP 地址。连接可能自动打洞、临时映射端口并上传已校验分片。未完成的下载下次启动时会自动续传，消耗流量和存储空间。', style: muted),
            ],
          ],
        ),
      ),
      actions: [
        cancel,
        if (busy == null) FilledButton(onPressed: _savingSetting ? null : _open, child: Text(_connectionFailed ? '重试' : '同意并打开')),
      ],
    );
  }
}

/// Filtering never changes the torrent's original file indices.
class _TorrentFilePicker extends StatefulWidget {
  const _TorrentFilePicker({required this.session});
  final TorrentVideoSession session;

  @override
  State<_TorrentFilePicker> createState() => _TorrentFilePickerState();
}

class _TorrentFilePickerState extends State<_TorrentFilePicker> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _choose(TorrentVideoFile file, {required bool cacheOnly}) {
    if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context, (file: file, cacheOnly: cacheOnly));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final files = widget.session.files;
    final searchable = files.length > 8;
    final visible = _query.isEmpty ? files : files.where((item) => item.name.toLowerCase().contains(_query)).toList();
    return MotionAlertDialog(
      insetPadding: const EdgeInsets.all(AppSpacing.comfortable),
      title: Text('选择视频（${files.length}）', style: theme.textTheme.titleLarge),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (searchable)
              MotionTextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  hintText: '查找文件名',
                  suffixIcon: SizedBox.square(
                    dimension: AppSpacing.minimumTouchTarget,
                    child: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空搜索',
                            icon: const Icon(Icons.clear_rounded),
                            onPressed: () {
                              _search.clear();
                              setState(() => _query = '');
                            },
                          ),
                  ),
                ),
                onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
              ),
            Flexible(
              child: ConstrainedBox(
                // 搜索时保持输入框位置，键盘弹起仍由 Flexible 让出可用高度。
                constraints: BoxConstraints(minHeight: searchable ? 440 : 0, maxHeight: 440),
                child: visible.isEmpty
                    ? const SingleChildScrollView(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: AppSpacing.section),
                          child: Text('没有匹配的视频', textAlign: TextAlign.center),
                        ),
                      )
                    : ListView.separated(
                        key: ValueKey(_query),
                        shrinkWrap: !searchable,
                        itemCount: visible.length,
                        separatorBuilder: (_, _) => const Divider(height: 1, thickness: .5),
                        itemBuilder: (context, index) {
                          final file = visible[index];
                          final parent = file.path.substring(0, file.path.length - file.name.length);
                          return MotionListTile(
                            key: ValueKey(file.index),
                            autofocus: !searchable && index == 0,
                            contentPadding: const EdgeInsetsDirectional.only(start: AppSpacing.unit),
                            minVerticalPadding: AppSpacing.regular,
                            horizontalTitleGap: AppSpacing.compact,
                            minLeadingWidth: 22,
                            leading: Icon(Icons.play_circle_outline_rounded, size: 21, color: theme.colorScheme.primary),
                            title: Text(file.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
                            subtitle: Text(
                              '${formatStorageBytes(file.size)}  $parent',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                            onTap: () => _choose(file, cacheOnly: false),
                            trailing: IconButton(
                              tooltip: '提前缓存',
                              onPressed: () => _choose(file, cacheOnly: true),
                              icon: const Icon(Icons.download_outlined, size: 22),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context);
          },
          child: const Text('取消'),
        ),
      ],
    );
  }
}
