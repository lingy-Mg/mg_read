/// 阅读器入场承载层。
///
/// 职责：
/// - 以稳定封面载体遮蔽正文首帧前的异步准备与排版。
/// - 消费阅读器公开的文本首帧或漫画首图及失败通知，完成可打断的视觉交接。
/// - 封面阶段由宿主处理返回，TV 正文阶段由阅读器先收起工具栏，再通过 Observer 退出。
/// - 首帧交接前临时持有沉浸式系统栏，交接后仍由阅读偏好接管。
///
/// 注意：
/// - 不持有书籍正文、Repository、Runtime DTO 或可持久化状态。
/// - 已传入的封面首帧即铺满承载层，并在整个会话中复用同一个图片提供器；动画帧不得重新复制封面字节。
/// - 减少动态效果、路由销毁和重试都会立即停止并释放动画 Controller。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/widgets/app_cover_image.dart';
import 'package:flutter/services.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/presentation/reader_host_page.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/default_content_cover_artwork.dart';

const SystemUiOverlayStyle _readerEntrySystemUiStyle = SystemUiOverlayStyle(
  // The immersive request is asynchronous. Keep the system-bar fallback
  // aligned with the black letterbox around the entry artwork while Android
  // is still showing the bars during that transition.
  statusBarColor: Colors.black,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.black,
  systemNavigationBarDividerColor: Colors.black,
  systemNavigationBarIconBrightness: Brightness.light,
  systemStatusBarContrastEnforced: false,
  systemNavigationBarContrastEnforced: false,
);

final class _ReaderEntryImmersiveLease {
  final Object _holder = Object();
  bool _released = false;

  void acquire() {
    unawaited(ScreenAwakeCoordinator.instance.acquire(_holder, keepScreenOn: false, immersiveMode: true).onError((_, _) {}));
  }

  void release() {
    if (_released) return;
    _released = true;
    unawaited(ScreenAwakeCoordinator.instance.release(_holder).onError((_, _) {}));
  }
}

/// Hosts a resolved reader behind a deterministic cover-to-reader handoff.
///
/// The reader remains mounted underneath the cover while it prepares its first
/// actual text frame or comic image. The cover is removed only after the public first-frame
/// callback, so no synthetic progress or intermediate blank surface is shown.
class ReaderEntryTransition extends StatefulWidget {
  const ReaderEntryTransition({
    required this.request,
    this.onFirstContentPresented,
    this.onFirstComicContentPresented,
    this.onInitialFailure,
    this.catalogRefreshToken = 0,
    super.key,
  });

  /// Resolved app-owned inputs for the embedded reader session.
  final ReaderLaunchRequest request;

  /// Receives the plugin's one-time real first-frame notification.
  final ValueChanged<ReaderFirstContentPresentation>? onFirstContentPresented;

  /// Receives the plugin's one-time real first-image notification.
  final ValueChanged<ComicFirstContentPresentation>? onFirstComicContentPresented;

  /// Receives a recoverable failure before readable content is shown.
  final ValueChanged<ReaderFailure>? onInitialFailure;
  final int catalogRefreshToken;

  @override
  State<ReaderEntryTransition> createState() => _ReaderEntryTransitionState();
}

/// Renders the same visual carrier while a route resolves its reader request.
///
/// This covers launch mapping failures before [ReaderEntryTransition] can mount
/// the plugin, keeping retry and return in the same stable reading surface.
class ReaderEntryPreparationSurface extends StatefulWidget {
  const ReaderEntryPreparationSurface({required this.failed, required this.onRetry, required this.onExit, super.key});

  /// Whether route-level preparation has reached a recoverable failure.
  final bool failed;

  /// Repeats the route-owned request resolution after a failure.
  final VoidCallback? onRetry;

  /// Leaves the route immediately without waiting for a visual reverse pass.
  final VoidCallback onExit;

  @override
  State<ReaderEntryPreparationSurface> createState() => _ReaderEntryPreparationSurfaceState();
}

class _ReaderEntryPreparationSurfaceState extends State<ReaderEntryPreparationSurface> with TickerProviderStateMixin {
  late final AnimationController _entryController;
  final _ReaderEntryImmersiveLease _immersiveLease = _ReaderEntryImmersiveLease();

  bool get _reduceMotion => MediaQuery.of(context).disableAnimations;

  @override
  void initState() {
    super.initState();
    _immersiveLease.acquire();
    _entryController = AnimationController(vsync: this, duration: _ReaderEntryTransitionState._entryDuration)
      ..addListener(() {
        if (mounted) setState(() {});
      });
    _entryController.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduceMotion) _entryController.value = 1;
  }

  @override
  void dispose() {
    _immersiveLease.release();
    _entryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double progress = Curves.easeOutCubic.transform(_entryController.value);
    return Theme(
      data: AppTheme.novelReader(),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: _readerEntrySystemUiStyle,
        child: PopScope<void>(
          canPop: false,
          onPopInvokedWithResult: (bool didPop, void result) {
            if (!didPop) widget.onExit();
          },
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              _ReaderEntryBackdrop(progress: progress),
              _ReaderEntryCover(
                progress: progress,
                disappearance: 0,
                kind: DefaultCoverKind.novel,
                coverImage: null,
                failed: widget.failed ? const ReaderFailure(ReaderFailureKind.data, 'route_failure') : null,
                onRetry: widget.onRetry,
                onExit: widget.onExit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReaderEntryTransitionState extends State<ReaderEntryTransition> with TickerProviderStateMixin {
  static const Duration _entryDuration = Duration(milliseconds: 360);
  static const Duration _handoffDuration = Duration(milliseconds: 72);
  static const double _coverAspectRatio = .68;

  late final AnimationController _entryController;
  late final AnimationController _handoffController;
  late final ReaderLaunchRequest _boundRequest;
  late final MemoryImage? _entryCoverImage;
  final _ReaderEntryImmersiveLease _immersiveLease = _ReaderEntryImmersiveLease();
  ReaderFailure? _failure;
  bool _firstContentPresented = false;
  bool _handoffComplete = false;
  bool _comicChapterReady = false;
  int _readerEpoch = 0;

  bool get _reduceMotion => MediaQuery.of(context).disableAnimations;

  @override
  void initState() {
    super.initState();
    _immersiveLease.acquire();
    _entryController = AnimationController(vsync: this, duration: _entryDuration, value: 1)..addListener(_rebuildForAnimation);
    _handoffController = AnimationController(vsync: this, duration: _handoffDuration)
      ..addListener(_rebuildForAnimation)
      ..addStatusListener((AnimationStatus status) {
        if (status == AnimationStatus.completed && mounted) {
          _immersiveLease.release();
          setState(() => _handoffComplete = true);
        }
      });
    final coverBytes = widget.request.entryCoverBytes;
    _entryCoverImage = coverBytes == null || coverBytes.isEmpty ? null : MemoryImage(Uint8List.fromList(coverBytes));
    _boundRequest = switch (widget.request) {
      NovelReaderLaunchRequest request => request.withObserver(
        _ReaderEntryObserver(
          delegate: request.observer,
          exitHandler: _bindExit<ReaderProgress>(request.observer?.onExitRequested),
          firstContentHandler: _presentFirstContent,
          failureHandler: _presentInitialFailure,
        ),
      ),
      ComicReaderLaunchRequest request => request.withObserver(
        _ComicEntryObserver(
          delegate: request.observer,
          exitHandler: _bindExit<ComicReaderProgress>(request.observer?.onExitRequested),
          sessionStartedHandler: _handleComicSessionStarted,
          chapterReadyHandler: _markComicChapterReady,
          firstContentHandler: _presentComicContent,
          failureHandler: _presentInitialFailure,
          imageFailureHandler: _presentInitialComicImageFailure,
        ),
      ),
    };
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduceMotion && !_handoffComplete) {
      _entryController.value = 1;
      if (_firstContentPresented) {
        _handoffController.value = 1;
        _immersiveLease.release();
        _handoffComplete = true;
      }
    }
  }

  void _rebuildForAnimation() {
    if (mounted) setState(() {});
  }

  void _presentFirstContent(ReaderFirstContentPresentation presentation) {
    if (!mounted || _firstContentPresented) return;
    setState(() {
      _firstContentPresented = true;
      _failure = null;
    });
    widget.onFirstContentPresented?.call(presentation);
    if (_reduceMotion) {
      _entryController.value = 1;
      _handoffController.value = 1;
      _immersiveLease.release();
      setState(() => _handoffComplete = true);
      return;
    }
    unawaited(_finishHandoff());
  }

  void _presentComicContent(ComicFirstContentPresentation presentation) {
    if (!mounted || _firstContentPresented) return;
    setState(() {
      _firstContentPresented = true;
      _failure = null;
    });
    widget.onFirstComicContentPresented?.call(presentation);
    if (_handoffComplete) return;
    if (_reduceMotion) {
      _entryController.value = 1;
      _handoffController.value = 1;
      _immersiveLease.release();
      setState(() => _handoffComplete = true);
    } else {
      unawaited(_finishHandoff());
    }
  }

  void _markComicChapterReady() {
    if (mounted && !_comicChapterReady) {
      setState(() => _comicChapterReady = true);
    }
  }

  void _handleComicSessionStarted() {
    // An empty catalog has a usable empty state but will never present an image.
    if (mounted && !_comicChapterReady && _failure == null) {
      _openComicWhileLoading();
    }
  }

  void _openComicWhileLoading() {
    _entryController.value = 1;
    _handoffController.value = 1;
  }

  void _presentInitialComicImageFailure(ReaderFailure failure) {
    if (!mounted || _firstContentPresented) return;
    setState(() => _failure = failure);
    widget.onInitialFailure?.call(failure);
    if (_reduceMotion) {
      _entryController.value = 1;
      return;
    }
    unawaited(_entryController.animateTo(1, curve: Curves.easeOutCubic));
  }

  Future<void> _finishHandoff() async {
    await _entryController.animateTo(
      1,
      duration: _entryController.value < .92 ? const Duration(milliseconds: 120) : const Duration(milliseconds: 72),
      curve: Curves.easeOutCubic,
    );
    if (!mounted || !_firstContentPresented || _reduceMotion) return;
    await _handoffController.forward();
  }

  void _presentInitialFailure(ReaderFailure failure) {
    if (!mounted || _firstContentPresented || !_blocksInitialContent(failure)) return;
    setState(() => _failure = failure);
    widget.onInitialFailure?.call(failure);
    if (_reduceMotion) {
      _entryController.value = 1;
      return;
    }
    unawaited(_entryController.animateTo(1, curve: Curves.easeOutCubic));
  }

  bool _blocksInitialContent(ReaderFailure failure) => switch (failure.kind) {
    ReaderFailureKind.data || ReaderFailureKind.layout => true,
    ReaderFailureKind.image || ReaderFailureKind.persistence || ReaderFailureKind.platform || ReaderFailureKind.unknown => false,
  };

  void _retry() {
    if (_firstContentPresented) return;
    _entryController
      ..stop()
      ..value = 0;
    _handoffController
      ..stop()
      ..value = 0;
    setState(() {
      _failure = null;
      _handoffComplete = false;
      _comicChapterReady = false;
      _readerEpoch++;
    });
    if (_reduceMotion) {
      _entryController.value = 1;
    } else {
      _entryController.forward();
    }
  }

  // The cover, system back and reader controls share one in-flight request.
  // An observer can leave the reader open, so a later retry must still work.
  Future<void> Function(T?) _bindExit<T>(FutureOr<void> Function(T?)? notify) {
    var pending = false;
    return (progress) async {
      if (pending || notify == null || !mounted || ModalRoute.isCurrentOf(context) == false) return;
      pending = true;
      try {
        await notify(progress);
      } finally {
        pending = false;
      }
    };
  }

  void _requestExit() {
    switch (_boundRequest) {
      case NovelReaderLaunchRequest request:
        final observer = request.observer;
        if (observer != null) {
          unawaited(Future<void>.sync(() async => observer.onExitRequested(null)));
        }
      case ComicReaderLaunchRequest request:
        final observer = request.observer;
        if (observer != null) {
          unawaited(Future<void>.sync(() async => observer.onExitRequested(null)));
        }
    }
  }

  @override
  void dispose() {
    unawaited(_boundRequest.disposeDataSource());
    _immersiveLease.release();
    _entryController.dispose();
    _handoffController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double entryProgress = Curves.easeOutCubic.transform(_entryController.value);
    final double handoff = Curves.easeOutQuart.transform(_handoffController.value);
    final readerHandlesBack = _handoffComplete && TvModeScope.isEnabled(context);
    return Theme(
      data: AppTheme.novelReader(),
      child: PopScope<void>(
        canPop: readerHandlesBack,
        onPopInvokedWithResult: (bool didPop, void result) {
          if (!didPop && !readerHandlesBack) _requestExit();
        },
        child: Semantics(
          container: true,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              _ReaderEntryBackdrop(progress: entryProgress),
              Transform.translate(
                offset: Offset(0, (1 - handoff) * 7),
                child: Opacity(
                  opacity: _firstContentPresented || _handoffComplete ? handoff : 0,
                  child: KeyedSubtree(
                    key: ValueKey<int>(_readerEpoch),
                    child: MediaQuery(
                      data: MediaQuery.of(
                        context,
                      ).copyWith(navigationMode: readerHandlesBack ? NavigationMode.directional : NavigationMode.traditional),
                      child: ReaderHostPage(request: _boundRequest, catalogRefreshToken: widget.catalogRefreshToken),
                    ),
                  ),
                ),
              ),
              if (!_handoffComplete)
                AnnotatedRegion<SystemUiOverlayStyle>(
                  value: _readerEntrySystemUiStyle,
                  child: _ReaderEntryCover(
                    progress: entryProgress,
                    disappearance: handoff,
                    kind: switch (_boundRequest) {
                      NovelReaderLaunchRequest() => DefaultCoverKind.novel,
                      ComicReaderLaunchRequest() => DefaultCoverKind.manga,
                    },
                    coverImage: _entryCoverImage,
                    failed: _failure,
                    onRetry: _failure == null ? null : _retry,
                    onOpen: _comicChapterReady && !_firstContentPresented ? _openComicWhileLoading : null,
                    onExit: _requestExit,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReaderEntryBackdrop extends StatelessWidget {
  const _ReaderEntryBackdrop({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color.lerp(tokens.coverIndigoStart, tokens.pageBackground, progress)!,
            Color.lerp(tokens.coverOceanEnd, tokens.surface, progress)!,
          ],
        ),
      ),
    );
  }
}

class _ReaderEntryCover extends StatelessWidget {
  const _ReaderEntryCover({
    required this.progress,
    required this.disappearance,
    required this.kind,
    required this.failed,
    required this.coverImage,
    required this.onRetry,
    this.onOpen,
    required this.onExit,
  });

  final double progress;
  final double disappearance;
  final DefaultCoverKind kind;
  final ImageProvider<Object>? coverImage;
  final ReaderFailure? failed;
  final VoidCallback? onRetry;
  final VoidCallback? onOpen;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size size = constraints.biggest;
        final double coverWidth = (size.width * .48).clamp(148, 224).toDouble();
        final Rect initial = Rect.fromCenter(
          center: Offset(size.width / 2, size.height * .47),
          width: coverWidth,
          height: coverWidth / _ReaderEntryTransitionState._coverAspectRatio,
        );
        final Rect terminal = Offset.zero & size;
        final Rect rect = Rect.lerp(initial, terminal, progress)!;
        final BorderRadius radius = BorderRadius.lerp(BorderRadius.circular(22), BorderRadius.zero, progress)!;
        return IgnorePointer(
          ignoring: disappearance >= .98,
          child: Opacity(
            opacity: 1 - disappearance,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Positioned.fromRect(
                  rect: rect,
                  child: ClipRRect(
                    borderRadius: radius,
                    child: _ReaderEntryArtwork(
                      width: rect.width,
                      height: rect.height,
                      borderRadius: radius,
                      coverImage: coverImage,
                      kind: kind,
                    ),
                  ),
                ),
                SafeArea(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: MotionIconButtonSurface(
                      child: IconButton(
                        key: const Key('reader-entry-back'),
                        tooltip: '返回',
                        onPressed: onExit,
                        style: IconButton.styleFrom(backgroundColor: Colors.black45),
                        icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                      ),
                    ),
                  ),
                ),
                if (failed != null || onOpen != null) _ReaderEntryStatus(failed: failed, onRetry: onRetry, onOpen: onOpen),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ReaderEntryArtwork extends StatelessWidget {
  const _ReaderEntryArtwork({
    required this.width,
    required this.height,
    required this.borderRadius,
    required this.coverImage,
    required this.kind,
  });

  final double width;
  final double height;
  final BorderRadius borderRadius;
  final ImageProvider<Object>? coverImage;
  final DefaultCoverKind kind;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    if (coverImage == null) {
      return _entryFallback(tokens);
    }
    return ColoredBox(
      color: Colors.black,
      child: AppCoverImage(
        loadingBaseColor: Colors.black,
        image: coverImage!,
        label: '阅读器封面',
        placeholder: _entryFallback(tokens),
        fit: BoxFit.contain,
        alignment: Alignment.center,
        width: width,
        height: height,
      ),
    );
  }

  Widget _entryFallback(AppThemeTokens tokens) {
    return DefaultContentCoverArtwork(
      kind: kind,
      title: '',
      width: width,
      height: height,
      startColor: tokens.coverIndigoStart,
      endColor: tokens.coverOceanEnd,
      foregroundColor: tokens.surface.withValues(alpha: .96),
      borderRadius: borderRadius,
    );
  }
}

class _ReaderEntryStatus extends StatelessWidget {
  const _ReaderEntryStatus({required this.failed, required this.onRetry, required this.onOpen});

  final ReaderFailure? failed;
  final VoidCallback? onRetry;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final bool hasFailure = failed != null;
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(AppSpacing.regular, kToolbarHeight, AppSpacing.regular, AppSpacing.regular),
        alignment: const Alignment(0, .56),
        child: DecoratedBox(
          decoration: BoxDecoration(color: hasFailure ? Colors.black54 : null, borderRadius: AppRadii.detailControl),
          child: SingleChildScrollView(
            padding: hasFailure
                ? const EdgeInsets.symmetric(horizontal: AppSpacing.section, vertical: AppSpacing.regular)
                : EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasFailure) ...[
                  Semantics(
                    key: const Key('reader-entry-status'),
                    liveRegion: true,
                    child: Text(
                      '正文暂时无法打开',
                      semanticsLabel: '正文暂时无法打开：${failed!.message}',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Colors.white),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.compact),
                ],
                Wrap(
                  spacing: AppSpacing.compact,
                  runSpacing: AppSpacing.compact,
                  alignment: WrapAlignment.center,
                  children: <Widget>[
                    if (onRetry != null)
                      FilledButton.tonalIcon(
                        key: const Key('reader-entry-retry'),
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('重试'),
                      ),
                    if (onOpen != null)
                      FilledButton.tonal(key: const Key('reader-entry-open-comic'), onPressed: onOpen, child: const Text('进入阅读')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _ReaderEntryObserver extends ReaderObserver {
  const _ReaderEntryObserver({
    required this.delegate,
    required this.exitHandler,
    required this.firstContentHandler,
    required this.failureHandler,
  });

  final ReaderObserver? delegate;
  final Future<void> Function(ReaderProgress?) exitHandler;
  final void Function(ReaderFirstContentPresentation presentation) firstContentHandler;
  final void Function(ReaderFailure failure) failureHandler;

  @override
  Future<void> onSessionStarted(String bookId) async {
    await delegate?.onSessionStarted(bookId);
  }

  @override
  Future<void> onSessionEnded(String bookId, ReaderProgress? progress) async {
    await delegate?.onSessionEnded(bookId, progress);
  }

  @override
  Future<void> onLifecycleChanged(ReaderLifecycleState state, ReaderProgress? progress) async {
    await delegate?.onLifecycleChanged(state, progress);
  }

  @override
  Future<void> onChapterChanged(ReaderChapterInfo chapter) async {
    await delegate?.onChapterChanged(chapter);
  }

  @override
  Future<void> onFailure(ReaderFailure failure) async {
    failureHandler(failure);
    await delegate?.onFailure(failure);
  }

  @override
  Future<void> onFirstContentPresented(ReaderFirstContentPresentation presentation) async {
    firstContentHandler(presentation);
    await delegate?.onFirstContentPresented(presentation);
  }

  @override
  Future<void> onChapterPerformance(ReaderChapterPerformanceEvent event) async {
    await delegate?.onChapterPerformance(event);
  }

  @override
  Future<void> onExitRequested(ReaderProgress? progress) => exitHandler(progress);
}

final class _ComicEntryObserver extends ComicReaderObserver {
  const _ComicEntryObserver({
    required this.delegate,
    required this.exitHandler,
    required this.sessionStartedHandler,
    required this.chapterReadyHandler,
    required this.firstContentHandler,
    required this.failureHandler,
    required this.imageFailureHandler,
  });
  final ComicReaderObserver? delegate;
  final Future<void> Function(ComicReaderProgress?) exitHandler;
  final VoidCallback sessionStartedHandler;
  final VoidCallback chapterReadyHandler;
  final void Function(ComicFirstContentPresentation) firstContentHandler;
  final void Function(ReaderFailure) failureHandler;
  final ValueChanged<ReaderFailure> imageFailureHandler;
  @override
  Future<void> onSessionStarted(String bookId) async {
    sessionStartedHandler();
    await delegate?.onSessionStarted(bookId);
  }

  @override
  Future<void> onSessionEnded(String bookId, ComicReaderProgress? progress) async => delegate?.onSessionEnded(bookId, progress);
  @override
  Future<void> onLifecycleChanged(ReaderLifecycleState state, ComicReaderProgress? progress) async =>
      delegate?.onLifecycleChanged(state, progress);
  @override
  Future<void> onChapterChanged(ComicChapterInfo chapter) async {
    chapterReadyHandler();
    await delegate?.onChapterChanged(chapter);
  }

  @override
  Future<void> onFailure(ReaderFailure failure) async {
    if (failure.kind == ReaderFailureKind.image) {
      imageFailureHandler(failure);
    } else {
      failureHandler(failure);
    }
    await delegate?.onFailure(failure);
  }

  @override
  Future<void> onFirstContentPresented(ComicFirstContentPresentation presentation) async {
    firstContentHandler(presentation);
    await delegate?.onFirstContentPresented(presentation);
  }

  @override
  Future<void> onExitRequested(ComicReaderProgress? progress) => exitHandler(progress);
}
