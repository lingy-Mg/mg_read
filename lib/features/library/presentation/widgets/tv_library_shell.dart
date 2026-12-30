/// TV library surface: local filters, stable focus, remote actions and dialogs.
/// Data, playback and mutation are owned by the caller.
/// Refresh keeps the mounted shelf; destructive actions require confirmation.
/// Slivers decode covers only near the viewport and retain keyed focus on refresh.
/// Navigation selects on focus; Search and content commands require OK.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/features/library/presentation/library_book_list_view_data.dart';
import 'package:mg_read/features/library/presentation/library_home_view_data.dart';
import 'package:mg_read/features/library/presentation/tv_library_data.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';
import 'package:mg_read/shared/presentation/widgets/tv_search_shortcuts.dart';
import 'package:mg_read/shared/presentation/widgets/tv_top_navigation.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'tv_library_cards.dart';

class TvLibraryShell extends StatefulWidget {
  const TvLibraryShell({
    required this.data,
    required this.callbacks,
    required this.onPlay,
    required this.onDetail,
    required this.onRefresh,
    this.errorNotice,
    super.key,
  });
  final TvLibraryData data;
  final LibraryHomeCallbacks callbacks;
  final Future<void> Function(LibraryBookListItemViewData) onPlay;
  final Future<void> Function(LibraryBookListItemViewData) onDetail;
  final Future<void> Function() onRefresh;
  final Widget? errorNotice;

  @override
  State<TvLibraryShell> createState() => _TvLibraryShellState();
}

enum _ShelfInput { remote, keyboard, mouse, touch, trackpad }

class _TvLibraryShellState extends State<TvLibraryShell> {
  TvLibraryFilter _filter = TvLibraryFilter.all;
  bool _busy = false;
  bool _dialogOpen = false;
  final ScrollController _scroll = ScrollController();
  final FocusNode _homeFocus = FocusNode();
  final _input = ValueNotifier<_ShelfInput?>(null);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_observeKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_observeKey);
    _input.dispose();
    _scroll.dispose();
    _homeFocus.dispose();
    super.dispose();
  }

  // Cards handle OK before it can bubble up. Observe only this shelf's
  // focused descendants, without claiming keys from them or from dialogs.
  KeyEventResult _observeKey(KeyEvent event) {
    if (event is KeyDownEvent && FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<_TvLibraryShellState>() == this) {
      _input.value = switch (event.logicalKey) {
        LogicalKeyboardKey.tab ||
        LogicalKeyboardKey.enter ||
        LogicalKeyboardKey.numpadEnter ||
        LogicalKeyboardKey.escape ||
        LogicalKeyboardKey.f5 ||
        LogicalKeyboardKey.keyF => _ShelfInput.keyboard,
        _ => _ShelfInput.remote,
      };
    }
    return KeyEventResult.ignored;
  }

  void _observePointer(PointerEvent event) {
    _input.value = switch (event.kind) {
      PointerDeviceKind.mouse => _ShelfInput.mouse,
      PointerDeviceKind.trackpad => _ShelfInput.trackpad,
      _ => _ShelfInput.touch,
    };
  }

  String _hint(_ShelfInput? input, double width) {
    final desktop = switch (defaultTargetPlatform) {
      TargetPlatform.windows || TargetPlatform.macOS || TargetPlatform.linux => true,
      _ => false,
    };
    final searchKey = defaultTargetPlatform == TargetPlatform.macOS ? '⌘F' : 'Ctrl+F';
    final source = input ?? (desktop ? _ShelfInput.keyboard : _ShelfInput.remote);
    final compact = width < 560;
    return switch (source) {
      _ShelfInput.touch => compact ? '轻触打开    长按更多' : '轻触打开    长按更多    左右滑动切换栏目',
      _ShelfInput.trackpad => compact ? '双指横滑切换栏目' : '点按打开    双指上下滚动    双指横滑切换栏目',
      _ShelfInput.mouse => compact ? '单击打开    右键更多' : '单击打开    右键更多    滚轮浏览    拖动顶部分类栏',
      _ShelfInput.keyboard when width >= 1100 =>
        '单击 / Enter 打开    右键 / 菜单键 更多    方向键 移动    '
            '${widget.callbacks.onSearch == null ? '' : '$searchKey 搜索    '}F5 刷新    Esc 返回',
      _ShelfInput.keyboard => compact ? 'Enter 打开    Esc 返回' : 'Enter 打开    Ctrl+Tab 切换栏目    F5 刷新    Esc 返回',
      _ShelfInput.remote => compact ? 'OK 打开    长按 OK 更多' : '方向键 移动    OK 打开    长按 OK / 菜单键 更多    返回键 返回',
    };
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on Object {
      if (mounted) ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('操作失败，请重试')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _select(TvLibraryFilter filter) {
    if (_filter == filter) return;
    setState(() => _filter = filter);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _more(TvLibraryEntry entry) async {
    if (_dialogOpen || _busy) return;
    _dialogOpen = true;
    final book = entry.book;
    try {
      final action = await showDialog<String>(
        context: context,
        animationStyle: AppMotion.overlayStyle(context),
        builder: motionOverlayBuilder(
          context,
          (context) => MotionAlertDialog(
            scrollable: true,
            title: Text(book.title),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _dialogAction(context, entry.actionLabel, 'play', autofocus: true),
                  _dialogAction(context, '查看详情', 'detail'),
                  if (widget.callbacks.onRefreshBook != null) _dialogAction(context, '刷新内容', 'refresh'),
                  if (widget.callbacks.onDeleteBook != null) _dialogAction(context, '移除收藏', 'remove'),
                  _dialogAction(context, '取消', 'cancel'),
                ],
              ),
            ),
          ),
        ),
      );
      if (!mounted) return;
      switch (action) {
        case 'play':
          await _run(() => widget.onPlay(book));
        case 'detail':
          await _run(() => widget.onDetail(book));
        case 'refresh':
          await _run(() => widget.callbacks.onRefreshBook!(book));
        case 'remove':
          final confirmed = await showDialog<bool>(
            context: context,
            animationStyle: AppMotion.overlayStyle(context),
            builder: motionOverlayBuilder(
              context,
              (context) => MotionAlertDialog(
                scrollable: true,
                title: const Text('移除收藏？'),
                content: Text('将《${book.title}》从收藏中移除。'),
                actions: [
                  TextButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    ),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('移除'),
                  ),
                ],
              ),
            ),
          );
          if (confirmed == true && mounted) await _run(() => widget.callbacks.onDeleteBook!(book));
        default:
          break;
      }
    } finally {
      _dialogOpen = false;
    }
  }

  Widget _dialogAction(BuildContext context, String label, String value, {bool autofocus = false}) => Padding(
    // Compact text actions already leave space inside their touch targets.
    padding: EdgeInsets.only(bottom: 10 * (1 - TvLayout.of(context).compactness)),
    child: TvFocusable(
      autofocus: autofocus,
      onPressed: () => Navigator.pop(context, value),
      child: Text(
        label,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          fontWeight: AppTypography.medium,
          color: value == 'remove' ? Theme.of(context).colorScheme.error : null,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final entries = widget.data.filtered(_filter);
    final hero = _filter == TvLibraryFilter.all ? widget.data.resume ?? entries.firstOrNull : null;
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final page = PopScope<void>(
      canPop: _filter == TvLibraryFilter.all,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _homeFocus.requestFocus();
          _select(TvLibraryFilter.all);
        }
      },
      child: TvFocusRegion(
        child: MotionScaffold(
          key: const Key('tv-library-home'),
          backgroundColor: tokens.pageBackground,
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final short = constraints.maxHeight < 450;
                final layout = TvLayout.of(context);
                final compactness = layout.compactness;
                final margin = constraints.maxWidth >= 900 ? 40 - 24 * compactness : 16 * layout.insetFactor;
                final hintWidth = constraints.maxWidth * 16 / MediaQuery.textScalerOf(context).scale(16);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: layout.navigationHeight,
                      child: TvTopNavigation(
                        selected: AppNavigationDestination.home,
                        homeFocusNode: _homeFocus,
                        homeSelected: _filter == TvLibraryFilter.all,
                        autofocus: hero == null,
                        onHomeSelected: () => _select(TvLibraryFilter.all),
                        onHomeReselected: () => _run(widget.onRefresh),
                        onSelected: (destination) => widget.callbacks.onNavigationSelected?.call(destination),
                      ),
                    ),
                    Expanded(
                      child: _transitionContent(
                        CustomScrollView(
                          controller: _scroll,
                          key: const PageStorageKey('tv-library-scroll'),
                          slivers: [
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                margin,
                                8 - 4 * compactness,
                                margin,
                                entries.isEmpty ? 24 : 24 * (1 - compactness),
                              ),
                              sliver: SliverList.list(
                                children: [
                                  ?widget.errorNotice,
                                  if (hero != null) ...[
                                    TvLibraryHero(
                                      entry: hero,
                                      onPlay: () => _run(() => widget.onPlay(hero.book)),
                                      onDetail: () => _run(() => widget.onDetail(hero.book)),
                                    ),
                                    SizedBox(height: 24 - 16 * compactness),
                                  ],
                                  Wrap(
                                    spacing: 16 - 10 * layout.compactness,
                                    runSpacing: 8 * layout.insetFactor,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text(switch (_filter) {
                                        TvLibraryFilter.all => '我的影视',
                                        TvLibraryFilter.movies => '电影收藏',
                                        TvLibraryFilter.series => '剧集收藏',
                                        TvLibraryFilter.reading => '阅读与听书',
                                      }, style: theme.textTheme.headlineSmall),
                                      _nav('全部影视', 'all', () => _select(TvLibraryFilter.all), selected: _filter == TvLibraryFilter.all),
                                      _nav(
                                        '阅读与听书',
                                        'reading',
                                        () => _select(TvLibraryFilter.reading),
                                        selected: _filter == TvLibraryFilter.reading,
                                      ),
                                      _nav(_busy ? '正在处理…' : '刷新收藏', 'refresh', () => _run(widget.onRefresh)),
                                      if (widget.callbacks.onManageSources != null)
                                        _nav('管理数据源', 'sources', widget.callbacks.onManageSources!),
                                      if (widget.callbacks.onReadingHistory != null)
                                        _nav('观看与阅读记录', 'history', widget.callbacks.onReadingHistory!),
                                    ],
                                  ),
                                  SizedBox(height: 18 - 10 * compactness),
                                  if (entries.isEmpty)
                                    Padding(
                                      padding: EdgeInsets.symmetric(vertical: short ? 4 : 40),
                                      child: Column(
                                        children: [
                                          if (!short) Icon(Icons.video_library_outlined, size: 56, color: tokens.mutedText),
                                          SizedBox(height: short ? 4 : 16),
                                          Text(
                                            '暂无${_filter == TvLibraryFilter.reading ? '阅读内容' : '对应的影视收藏'}',
                                            style: theme.textTheme.titleLarge,
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            _filter == TvLibraryFilter.movies || _filter == TvLibraryFilter.series
                                                ? '只按来源标注的分类筛选，未分类内容请到“全部影视”查看。'
                                                : '通过搜索或发现找到内容后，加入收藏。',
                                            textAlign: TextAlign.center,
                                          ),
                                          SizedBox(height: short ? 8 : 20),
                                          if (widget.callbacks.onSearch != null) _nav('搜索内容', 'empty-search', widget.callbacks.onSearch!),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (entries.isNotEmpty)
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(margin, 0, margin, 24),
                                sliver: SliverLayoutBuilder(
                                  builder: (context, shelf) {
                                    final spacing = 20 - 10 * compactness;
                                    final titleSize = theme.textTheme.titleLarge!.fontSize!;
                                    final scale = math.max(1.0, MediaQuery.textScalerOf(context).scale(titleSize) / titleSize);
                                    final details = TvLibraryCard.detailsHeight(context, layout, scale);
                                    final targetWidth =
                                        (280 - 88 * compactness) * (1 + (math.min(scale, 1.6) - 1) * (1 - .75 * compactness));
                                    final available = shelf.crossAxisExtent + spacing;
                                    // The sliver viewport already excludes the navigation, hints and safe area.
                                    // Keep the 16:9 image and both actions together without shrinking the font.
                                    final fitWidth = math.max(148.0, (shelf.viewportMainAxisExtent - details) * 16 / 9 + 12);
                                    final columns = math.max(
                                      (available / (targetWidth + spacing)).round(),
                                      compactness > 0 ? (available / (fitWidth + spacing)).ceil() : 1,
                                    );
                                    final width = (shelf.crossAxisExtent - (columns - 1) * spacing) / columns;
                                    final indices = {for (var i = 0; i < entries.length; i++) entries[i].book.id: i};
                                    return SliverGrid.builder(
                                      itemCount: entries.length,
                                      findChildIndexCallback: (key) => key is ValueKey<String> ? indices[key.value] : null,
                                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: columns,
                                        crossAxisSpacing: spacing,
                                        mainAxisSpacing: 24 - 14 * compactness,
                                        mainAxisExtent: (width - 12) * 9 / 16 + details,
                                      ),
                                      itemBuilder: (context, index) {
                                        final entry = entries[index];
                                        return TvLibraryCard(
                                          key: ValueKey(entry.book.id),
                                          entry: entry,
                                          width: width,
                                          onOpen: () => _run(() => widget.onDetail(entry.book)),
                                          onMore: () => _more(entry),
                                        );
                                      },
                                    );
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12 - 7 * layout.compactness),
                      child: ValueListenableBuilder<_ShelfInput?>(
                        valueListenable: _input,
                        builder: (_, input, _) => Text(
                          _hint(input, hintWidth),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyLarge?.copyWith(color: tokens.mutedText),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    return Listener(
      onPointerDown: _observePointer,
      onPointerHover: _observePointer,
      onPointerSignal: _observePointer,
      onPointerPanZoomStart: _observePointer,
      child: TvSearchShortcuts(onSearch: widget.callbacks.onSearch, onRefresh: () => _run(widget.onRefresh), child: page),
    );
  }

  Widget _transitionContent(Widget child) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: AppMotion.effectiveDuration(context, AppMotion.contentChange),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (_, value, child) => Opacity(
      opacity: value,
      child: Transform.translate(offset: Offset(0, 12 * (1 - value)), child: child),
    ),
  );

  Widget _nav(String text, String id, VoidCallback action, {bool selected = false, bool autofocus = false, bool activateOnFocus = false}) {
    return TvFocusable(
      key: Key('tv-nav-$id'),
      focusNode: id == 'home' ? _homeFocus : null,
      selected: selected,
      autofocus: autofocus,
      activateOnFocus: activateOnFocus,
      onPressed: action,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
  }
}
