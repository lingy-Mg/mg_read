/// Group-first episode selector for package-owned video chrome.
///
/// Responsibilities:
/// - Select a generic host-defined group before listing its episodes.
/// - Return both identifiers so duplicate episode IDs across groups stay safe.
///
/// Notes:
/// - Group titles scroll horizontally and are never interpreted as seasons/lines.
/// - Episode rows bound long labels for narrow windows and large system text.
library;

// Cross-file UI helpers are intentionally package-private despite Dart naming.
// ignore_for_file: public_member_api_docs

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

import '../api/controller.dart';
import '../api/models.dart';
import 'video_player_visuals.dart';
import 'video_player_modal.dart';
import 'video_player_tv_style.dart';
import 'video_tv_shortcuts.dart';

typedef VideoEpisodeChoice = ({String groupId, String episodeId});

Future<VideoEpisodeChoice?> showVideoEpisodeSheet({
  required BuildContext context,
  required List<VideoEpisodeGroup> groups,
  required VideoPlayerController controller,
  required ValueListenable<VideoPlaybackBackendState> playbackState,
  Future<VideoEpisodeGroup> Function(String groupId)? loadGroup,
  bool tvMode = false,
}) => showVideoPlayerModal<VideoEpisodeChoice>(
  context: context,
  maxWidth: tvMode ? 880 : 760,
  tvMode: tvMode,
  builder: (_) => VideoTvShortcuts(
    enabled: tvMode,
    // Resolve the header's default text style inside the player theme. The
    // route's Material can still carry the host's light palette and font.
    child: MotionMaterial(
      type: MaterialType.transparency,
      child: _VideoEpisodeSheet(
        tvMode: tvMode,
        groups: groups,
        controller: controller,
        playbackState: playbackState,
        loadGroup: loadGroup,
      ),
    ),
  ),
);

final class _VideoEpisodeSheet extends StatefulWidget {
  const _VideoEpisodeSheet({
    required this.groups,
    required this.controller,
    required this.playbackState,
    this.tvMode = false,
    this.loadGroup,
  });

  final List<VideoEpisodeGroup> groups;
  final VideoPlayerController controller;
  final ValueListenable<VideoPlaybackBackendState> playbackState;
  final bool tvMode;
  final Future<VideoEpisodeGroup> Function(String groupId)? loadGroup;

  @override
  State<_VideoEpisodeSheet> createState() => _VideoEpisodeSheetState();
}

final class _VideoEpisodeSheetState extends State<_VideoEpisodeSheet> {
  late String? _groupId = _initialGroupId();
  final _loaded = <String, VideoEpisodeGroup>{};
  final _loading = <String>{};
  final _failed = <String>{};

  Future<void> _selectGroup(String id) async {
    setState(() => _groupId = id);
    if (_group?.deferred != true || !_loading.add(id)) return;
    // A retry replaces its own button with the loading state. Keep focus on
    // the group while waiting, including when a user moves to another tab.
    if (widget.tvMode && _failed.contains(id)) _groupFocus[id]?.requestFocus();
    setState(() => _failed.remove(id));
    try {
      final loader = widget.loadGroup;
      if (loader == null) throw StateError('Group loader unavailable.');
      final group = await loader(id);
      if (!mounted) return;
      setState(() => _loaded[id] = group);
    } on Object {
      if (mounted) setState(() => _failed.add(id));
    } finally {
      if (mounted) setState(() => _loading.remove(id));
    }
  }

  final _activeGroupKey = GlobalKey();
  final _entryFocus = FocusNode(debugLabel: 'video-episode-entry');
  final _groupFocus = <String, FocusNode>{};
  late final _traversal = _EpisodeTraversal(
    () => _groupFocus[_groupId],
    _entryFocus,
  );
  late var _active = _selection;
  int _locate = 0;

  ({String? groupId, String? episodeId}) get _selection {
    final snapshot = widget.controller.snapshot;
    return (
      groupId: snapshot.activeGroupId,
      episodeId: snapshot.activeEpisodeId,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_followPlayback);
    _revealActiveGroup();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_followPlayback);
    _entryFocus.dispose();
    for (final node in _groupFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  // Natural advancement can happen while the user is browsing another group.
  // Move only the playing marker. Do not pull the list or focus out from under them.
  void _followPlayback() {
    if (_active != _selection) setState(() => _active = _selection);
  }

  void _revealActiveGroup({bool focus = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_activeGroupKey.currentContext case final context?) {
        Scrollable.ensureVisible(context, alignment: .5);
      }
      if (focus && _entryFocus.context?.mounted == true) {
        _entryFocus.requestFocus();
      }
    });
  }

  void _locatePlaying() {
    setState(() {
      _groupId = _active.groupId;
      _locate++;
    });
    _revealActiveGroup(focus: widget.tvMode);
  }

  String? _initialGroupId() {
    for (final group in widget.groups) {
      if (group.id == _active.groupId) return group.id;
    }
    return widget.groups.firstOrNull?.id;
  }

  VideoEpisodeGroup? get _group {
    if (_loaded[_groupId] case final VideoEpisodeGroup group) return group;
    for (final group in widget.groups) {
      if (group.id == _groupId) return group;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    final media = MediaQuery.of(context);
    final tv = widget.tvMode;
    final touch = !tv && !videoPlayerUsesPointerControls(context);
    final multipleGroups = widget.groups.length > 1;
    final count = group?.episodes.length ?? 0;
    final showLocate =
        _active.groupId != null && (_groupId != _active.groupId || count > 6);
    final compact = media.size.height < 420;
    final panel = VideoPlayerGlassPanel(
      key: const Key('video-player-episode-sheet'),
      borderRadius: BorderRadius.circular(tv ? 16 : 12),
      showBorder: !touch,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: media.size.height * (compact ? .93 : .82),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (touch && !motionDisabled(context))
                Center(
                  child: Container(
                    width: 28,
                    height: 3,
                    margin: const EdgeInsets.only(top: 8),
                    decoration: BoxDecoration(
                      color: Colors.white30,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  tv ? 20 : 16,
                  compact ? 6 : 8,
                  8,
                  compact ? 2 : 8,
                ),
                child: Row(
                  children: [
                    Text(
                      '选集',
                      style: TextStyle(
                        color: videoPlayerForeground,
                        fontSize: tv ? 24 : 16,
                        fontWeight: videoPlayerMedium,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        [
                          if (!multipleGroups && group != null) group.title,
                          if (group?.deferred == true)
                            _loading.contains(group!.id) ? '加载中' : '待加载'
                          else
                            '$count 集',
                          if (tv &&
                              multipleGroups &&
                              count > 6 &&
                              media.size.width >= 800 &&
                              media.textScaler.scale(18) <= 26)
                            '首列按左键选择分组',
                        ].join('   ·   '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: tv ? 18 : 13,
                          color: videoPlayerSecondary,
                        ),
                      ),
                    ),
                    if (showLocate)
                      IconButton(
                        key: const Key('video-player-locate-episode'),
                        tooltip: '定位当前集',
                        style: tv
                            ? videoPlayerTvButtonStyle(context, compact: true)
                            : null,
                        onPressed: _locatePlaying,
                        icon: Icon(
                          Icons.my_location_rounded,
                          size: tv ? 26 : 20,
                        ),
                      ),
                    MotionIconButtonSurface(
                      child: IconButton(
                        key: const Key('video-player-episodes-close'),
                        tooltip: '关闭选集',
                        style: tv
                            ? videoPlayerTvButtonStyle(context, compact: true)
                            : null,
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(Icons.close_rounded, size: tv ? 28 : 22),
                      ),
                    ),
                  ],
                ),
              ),
              if (multipleGroups)
                SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    tv ? 16 : 12,
                    0,
                    12,
                    compact ? 4 : 8,
                  ),
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final item in widget.groups)
                        _GroupChip(
                          key: item.id == _active.groupId
                              ? _activeGroupKey
                              : null,
                          tv: tv,
                          focusNode: tv
                              ? _groupFocus.putIfAbsent(item.id, FocusNode.new)
                              : null,
                          group: item,
                          selected: item.id == _groupId,
                          onSelected: () => _selectGroup(item.id),
                        ),
                    ],
                  ),
                ),
              const Divider(height: 1),
              Flexible(
                child: Padding(
                  padding: tv
                      ? EdgeInsets.all(compact ? 8 : 16)
                      : const EdgeInsets.symmetric(vertical: 6),
                  child: group?.deferred == true
                      ? SizedBox(
                          height: 84,
                          child: Center(
                            child: _loading.contains(group!.id)
                                ? const MotionCircularProgressIndicator()
                                : TextButton(
                                    style: tv ? _tvButtonStyle(context) : null,
                                    onPressed: () => _selectGroup(group.id),
                                    child: Text(
                                      _failed.contains(group.id)
                                          ? (tv ? '加载失败，按确认重试' : '加载失败，点击重试')
                                          : '加载该分组',
                                      style: TextStyle(fontSize: tv ? 20 : 14),
                                    ),
                                  ),
                          ),
                        )
                      : group == null || group.episodes.isEmpty
                      ? SizedBox(
                          height: 84,
                          child: Center(
                            child: Text(
                              '该分组暂无可播放选集',
                              style: TextStyle(
                                color: videoPlayerSecondary,
                                fontSize: tv ? 20 : 14,
                              ),
                            ),
                          ),
                        )
                      : _episodes(group, media),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return tv && multipleGroups
        ? FocusTraversalGroup(policy: _traversal, child: panel)
        : panel;
  }

  Widget _episodes(
    VideoEpisodeGroup group,
    MediaQueryData media,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final tv = widget.tvMode;
      final fontSize = tv ? 21.0 : 15.0;
      final scale = media.textScaler.scale(fontSize);
      final columns = constraints.maxWidth >= 720 && scale <= fontSize * 1.35
          ? 2
          : 1;
      final extent = math.max(tv ? 72.0 : 52.0, scale * 1.5 + (tv ? 28 : 18));
      final active = group.id == _active.groupId
          ? group.episodes.indexWhere((e) => e.id == _active.episodeId)
          : -1;
      final height = ((group.episodes.length / columns).ceil() * extent);
      final viewport = math.min(height, constraints.maxHeight);
      final offset = ((active ~/ columns + .5) * extent - viewport / 2).clamp(
        0.0,
        height - viewport,
      );
      return SizedBox(
        height: viewport,
        child: _EpisodeList(
          key: ValueKey((group.id, columns, extent, _locate)),
          initialOffset: offset,
          columns: columns,
          extent: extent,
          count: group.episodes.length,
          itemBuilder: (context, index) => _EpisodeTile(
            tvMode: tv,
            group: group,
            episode: group.episodes[index],
            selected: index == active,
            firstColumn: index % columns == 0,
            focusNode: tv && index == math.max(0, active) ? _entryFocus : null,
            showDuration: constraints.maxWidth / columns >= scale * 15,
            playbackState: widget.playbackState,
          ),
        ),
      );
    },
  );
}

// Each group owns its own fixed-extent list. Starting at the active row avoids
// building all preceding episodes, including for very long restored catalogs.
final class _EpisodeList extends StatefulWidget {
  const _EpisodeList({
    required this.initialOffset,
    required this.columns,
    required this.extent,
    required this.count,
    required this.itemBuilder,
    super.key,
  });
  final double initialOffset;
  final int columns;
  final double extent;
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_EpisodeList> createState() => _EpisodeListState();
}

final class _EpisodeListState extends State<_EpisodeList> {
  late final _scroll = ScrollController(
    initialScrollOffset: widget.initialOffset,
    keepScrollOffset: false,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.columns == 1
      ? ListView.builder(
          controller: _scroll,
          padding: EdgeInsets.zero,
          itemCount: widget.count,
          itemExtent: widget.extent,
          itemBuilder: widget.itemBuilder,
        )
      : GridView.builder(
          controller: _scroll,
          padding: EdgeInsets.zero,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: widget.columns,
            mainAxisExtent: widget.extent,
          ),
          itemCount: widget.count,
          itemBuilder: widget.itemBuilder,
        );
}

final class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({
    required this.group,
    required this.episode,
    required this.selected,
    required this.playbackState,
    required this.showDuration,
    required this.firstColumn,
    required this.tvMode,
    required this.focusNode,
  });

  final VideoEpisodeGroup group;
  final VideoEpisode episode;
  final bool selected;
  final ValueListenable<VideoPlaybackBackendState> playbackState;
  final bool tvMode;
  final bool showDuration;
  final bool firstColumn;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final key = Key('video-player-episode-${group.id}-${episode.id}');
    void choose() =>
        Navigator.of(context).pop((groupId: group.id, episodeId: episode.id));
    final duration = episode.durationHint;
    final hasDuration =
        showDuration && duration != null && duration > Duration.zero;
    final trailing = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (selected)
          _VideoEpisodePlayingIndicator(
            playbackState: playbackState,
            // TV focus turns the selected tile white.
            color: tvMode ? videoPlayerAccent : videoPlayerSelectionMark,
          ),
        if (selected && hasDuration) const SizedBox(width: 12),
        if (hasDuration)
          Text(
            videoPlayerTime(duration),
            style: TextStyle(
              fontSize: tvMode ? 18 : 13,
              color: tvMode ? null : videoPlayerSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
    if (tvMode) {
      return Padding(
        padding: const EdgeInsets.all(4),
        child: Semantics(
          selected: selected,
          child: TextButton(
            key: key,
            autofocus: selected,
            focusNode: focusNode,
            style: _tvButtonStyle(context, selected: selected),
            onPressed: choose,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    episode.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: selected
                          ? videoPlayerMedium
                          : videoPlayerRegular,
                    ),
                  ),
                ),
                if (selected || hasDuration) ...[
                  const SizedBox(width: 8),
                  trailing,
                ],
              ],
            ),
          ),
        ),
      );
    }
    return MotionMaterial(
      color: Colors.transparent,
      child: MotionListTile(
        key: key,
        dense: true,
        minLeadingWidth: 22,
        minVerticalPadding: 6,
        tileColor: Colors.transparent,
        selectedTileColor: const Color(0xFF303030),
        selected: selected,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        leading: Icon(
          selected
              ? Icons.play_circle_fill_rounded
              : Icons.play_circle_outline_rounded,
          size: 21,
          color: selected ? videoPlayerSelectionMark : videoPlayerSecondary,
        ),
        title: Text(
          episode.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? videoPlayerForeground : videoPlayerSecondary,
            fontSize: 15,
            fontWeight: selected ? videoPlayerMedium : videoPlayerRegular,
          ),
        ),
        trailing: selected || hasDuration ? trailing : null,
        onTap: choose,
      ),
    );
  }
}

final class _VideoEpisodePlayingIndicator extends StatefulWidget {
  const _VideoEpisodePlayingIndicator({
    required this.playbackState,
    required this.color,
  });

  final ValueListenable<VideoPlaybackBackendState> playbackState;
  final Color color;

  @override
  State<_VideoEpisodePlayingIndicator> createState() =>
      _VideoEpisodePlayingIndicatorState();
}

final class _VideoEpisodePlayingIndicatorState
    extends State<_VideoEpisodePlayingIndicator>
    with SingleTickerProviderStateMixin {
  static const _barLevels = <List<double>>[
    <double>[.18, .76, .42, .94, .31, .63, .24],
    <double>[.58, .22, .84, .37, .69, .16, .91, .46, .28],
    <double>[.33, .88, .19, .56, .97, .41],
    <double>[.81, .35, .62, .14, .73, .27, .92, .48],
    <double>[.26, .67, .39, .86, .18, .52, .95, .32, .71, .21],
  ];
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1160),
    value: .08,
  );
  late bool _playing;
  bool _disableAnimations = false;

  @override
  void initState() {
    super.initState();
    _playing = widget.playbackState.value.playing;
    widget.playbackState.addListener(_handlePlaybackStateChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _VideoEpisodePlayingIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playbackState == widget.playbackState) return;
    oldWidget.playbackState.removeListener(_handlePlaybackStateChanged);
    widget.playbackState.addListener(_handlePlaybackStateChanged);
    _playing = widget.playbackState.value.playing;
    _syncAnimation();
  }

  @override
  void dispose() {
    widget.playbackState.removeListener(_handlePlaybackStateChanged);
    _animation.dispose();
    super.dispose();
  }

  void _handlePlaybackStateChanged() {
    final playing = widget.playbackState.value.playing;
    if (playing == _playing) return;
    setState(() => _playing = playing);
    _syncAnimation();
  }

  void _syncAnimation() {
    if (_playing && !_disableAnimations) {
      _animation.repeat();
      return;
    }
    _animation.stop();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: _playing ? '正在播放' : '当前选集',
    child: SizedBox(
      key: const Key('video-player-episode-playing-indicator'),
      width: 22,
      height: 18,
      child: AnimatedBuilder(
        animation: _animation,
        builder: (context, child) => Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: List<Widget>.generate(_barLevels.length, (index) {
            final height = 4 + _irregularBarAmount(index) * 12;
            return SizedBox(
              key: Key('video-player-episode-playing-bar-$index'),
              width: 2.4,
              height: height,
              child: child,
            );
          }),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: widget.color,
            borderRadius: const BorderRadius.all(Radius.circular(2)),
          ),
        ),
      ),
    ),
  );

  double _irregularBarAmount(int index) {
    final levels = _barLevels[index];
    final position = _animation.value * levels.length;
    final current = position.floor() % levels.length;
    final next = (current + 1) % levels.length;
    final eased = Curves.easeInOutCubic.transform(position - position.floor());
    return levels[current] + (levels[next] - levels[current]) * eased;
  }
}

ButtonStyle _tvButtonStyle(BuildContext context, {bool selected = false}) =>
    videoPlayerTvButtonStyle(context, selected: selected).copyWith(
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      ),
    );

// A restored episode can be hundreds of rows below the group tabs. Flutter
// routes both directional keys and FocusNode.focusInDirection through this
// policy, so a left-edge shortcut works the same for phone and TV remotes.
final class _EpisodeTraversal extends ReadingOrderTraversalPolicy {
  _EpisodeTraversal(this.group, this.entry);

  final FocusNode? Function() group;
  final FocusNode entry;

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final tab = group();
    if (tab != null && tab.context?.mounted == true) {
      final tile = currentNode.context
          ?.findAncestorWidgetOfExactType<_EpisodeTile>();
      if (direction == TraversalDirection.left && tile?.firstColumn == true) {
        requestFocusCallback(tab);
        return true;
      }
      if (direction == TraversalDirection.down &&
          currentNode == tab &&
          entry.context?.mounted == true &&
          entry.parent != null) {
        requestFocusCallback(entry);
        return true;
      }
    }
    return super.inDirection(currentNode, direction);
  }
}

final class _GroupChip extends StatelessWidget {
  const _GroupChip({
    required this.group,
    required this.tv,
    required this.focusNode,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final VideoEpisodeGroup group;
  final bool tv;
  final FocusNode? focusNode;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final pointer = videoPlayerUsesPointerControls(context);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Semantics(
        selected: selected,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.min(340, MediaQuery.sizeOf(context).width * .72),
          ),
          child: TextButton(
            key: Key('video-player-group-${group.id}'),
            focusNode: focusNode,
            onPressed: onSelected,
            style: tv
                ? _tvButtonStyle(context, selected: selected)
                : TextButton.styleFrom(
                    minimumSize: Size(44, pointer ? 34 : 40),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    foregroundColor: selected
                        ? videoPlayerForeground
                        : videoPlayerSecondary,
                    backgroundColor: selected
                        ? videoPlayerSelectedSurface
                        : videoPlayerControlSurface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  Icon(
                    Icons.check_rounded,
                    size: tv ? 21 : 16,
                    color: tv ? videoPlayerAccent : videoPlayerSelectionMark,
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    group.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: tv ? 19 : 14,
                      fontWeight: selected
                          ? videoPlayerMedium
                          : videoPlayerRegular,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
