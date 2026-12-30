/// 全局小说章节缓存任务状态。
///
/// 职责：
/// - 只维护一个跨路由存活的章节缓存任务及其有界并发、延迟和进度。
/// - 新任务替换旧任务；关闭浮条时停止调度后续章节并隐藏任务。
///
/// 注意：
/// - 具体网络和持久化由调用方传入的单章操作负责。
/// - 关闭或替换任务时撤销该任务的请求订阅。是否中止共享 IO 由调用方决定。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';

/// Process-wide controller watched by the root application shell.
final chapterCacheTaskControllerProvider = NotifierProvider<ChapterCacheTaskController, ChapterCacheTaskState?>(
  ChapterCacheTaskController.new,
);

/// Visible lifecycle of the single global cache task.
enum ChapterCacheTaskStatus { running, waitingForInteraction, completed }

enum ChapterVerificationWindow { idle, opening, failed }

typedef ChapterVerificationSource = ({String pluginId, String pluginName});

/// Result of one selected chapter before the scheduler applies its delay.
enum ChapterCacheItemResult {
  /// The task fetched or persisted this chapter and should respect the delay.
  downloaded,

  /// Durable content already existed, so the scheduler should continue now.
  alreadyCached,

  /// Retry this index only after the user has completed site interaction.
  interactionRequired,
}

/// Immutable projection rendered by the global floating task bar.
final class ChapterCacheTaskState {
  const ChapterCacheTaskState({
    required this.bookTitle,
    required this.total,
    required this.cached,
    required this.failed,
    required this.status,
    this.verificationSource,
    this.window = ChapterVerificationWindow.idle,
  });

  final String bookTitle;
  final int total;
  final int cached;
  final int failed;
  final ChapterCacheTaskStatus status;
  final ChapterVerificationSource? verificationSource;
  final ChapterVerificationWindow window;

  int get processed => cached + failed;

  double get progress => total <= 0 ? 1 : (processed / total).clamp(0, 1);

  ChapterCacheTaskState copyWith({int? cached, int? failed, ChapterCacheTaskStatus? status, ChapterVerificationWindow? window}) =>
      ChapterCacheTaskState(
        bookTitle: bookTitle,
        total: total,
        cached: cached ?? this.cached,
        failed: failed ?? this.failed,
        status: status ?? this.status,
        verificationSource: verificationSource,
        window: window ?? this.window,
      );
}

/// Schedules cache work without owning source or persistence implementations.
final class ChapterCacheTaskController extends Notifier<ChapterCacheTaskState?> {
  int _generation = 0;

  /// Distinguishes replacement jobs even if the same book is cached again.
  int get taskId => _generation;
  void Function()? _cancel;
  Completer<void>? _resume;

  void _stop() {
    _generation++;
    _resume?.complete();
    _resume = null;
    _cancel?.call();
    _cancel = null;
  }

  @override
  ChapterCacheTaskState? build() {
    ref.onDispose(_stop);
    return null;
  }

  /// Starts one task and returns as soon as its workers have been scheduled.
  void start({
    required String bookTitle,
    required int total,
    required int concurrency,
    required Duration delay,
    required Future<ChapterCacheItemResult> Function(int chapterIndex) cacheChapter,
    void Function()? onCancel,
    ChapterVerificationSource? verificationSource,
  }) {
    if (total < 0) throw ArgumentError.value(total, 'total');
    if (concurrency < 1) throw ArgumentError.value(concurrency, 'concurrency');
    if (delay.isNegative) throw ArgumentError.value(delay, 'delay');
    _stop();
    final int generation = _generation;
    if (total > 0) _cancel = onCancel;
    state = ChapterCacheTaskState(
      bookTitle: bookTitle,
      verificationSource: verificationSource,
      total: total,
      cached: 0,
      failed: 0,
      status: total == 0 ? ChapterCacheTaskStatus.completed : ChapterCacheTaskStatus.running,
    );
    if (total == 0) return;
    unawaited(
      _run(generation: generation, total: total, concurrency: concurrency.clamp(1, total), delay: delay, cacheChapter: cacheChapter),
    );
  }

  /// Stops future scheduling and removes the global floating task bar.
  void cancelAndDismiss() {
    _stop();
    state = null;
  }

  /// Only an explicit user action opens the window. Showing the current page
  /// does not pin it for debugging or restart a chapter while the user types.
  Future<void> showVerification() async {
    final waiting = _resume;
    final source = state?.verificationSource;
    if (waiting == null || source == null || state?.window == ChapterVerificationWindow.opening) return;
    state = state!.copyWith(window: ChapterVerificationWindow.opening);
    var result = ChapterVerificationWindow.idle;
    try {
      await ref
          .read(pluginRuntimeGatewayProvider)
          .controlSourceWebView(pluginId: source.pluginId, pluginName: source.pluginName, action: PluginWebViewDebugAction.show);
    } on AppError {
      result = ChapterVerificationWindow.failed;
    } finally {
      if (identical(_resume, waiting)) state = state!.copyWith(window: result);
    }
  }

  /// One explicit retry releases all workers, including those waiting for the
  /// next index. A second challenge pauses again instead of opening popups.
  void resumeAfterInteraction() {
    if (state?.status != ChapterCacheTaskStatus.waitingForInteraction) return;
    final waiting = _resume;
    _resume = null;
    state = state!.copyWith(status: ChapterCacheTaskStatus.running, window: ChapterVerificationWindow.idle);
    waiting?.complete();
  }

  Future<void> _run({
    required int generation,
    required int total,
    required int concurrency,
    required Duration delay,
    required Future<ChapterCacheItemResult> Function(int chapterIndex) cacheChapter,
  }) async {
    var nextIndex = 0;

    Future<void> worker() async {
      var delayBeforeNext = false;
      int? retryIndex;
      while (_isCurrent(generation)) {
        if (retryIndex == null && nextIndex >= total) return;
        if (delayBeforeNext && delay > Duration.zero) {
          await Future<void>.delayed(delay);
          if (!_isCurrent(generation)) return;
        }
        delayBeforeNext = false;
        if (_resume != null) {
          await _resume!.future;
          continue;
        }
        if (retryIndex == null && nextIndex >= total) return;
        final int index = retryIndex ?? nextIndex++;
        retryIndex = null;
        try {
          final result = await cacheChapter(index);
          if (!_isCurrent(generation)) return;
          if (result == ChapterCacheItemResult.interactionRequired) {
            retryIndex = index;
            if (_resume == null) {
              _resume = Completer<void>();
              state = state!.copyWith(status: ChapterCacheTaskStatus.waitingForInteraction);
            }
            continue;
          }
          delayBeforeNext = result == ChapterCacheItemResult.downloaded;
          final current = state!;
          state = current.copyWith(cached: current.cached + 1);
        } on Object {
          if (!_isCurrent(generation)) return;
          // A failure can only occur after attempting host work, so throttle
          // the next request just like a successful download.
          delayBeforeNext = true;
          final current = state!;
          state = current.copyWith(failed: current.failed + 1);
        }
      }
    }

    await Future.wait<void>(<Future<void>>[for (var workerIndex = 0; workerIndex < concurrency; workerIndex += 1) worker()]);
    if (!_isCurrent(generation)) return;
    _cancel = null;
    state = state!.copyWith(status: ChapterCacheTaskStatus.completed);
  }

  bool _isCurrent(int generation) => generation == _generation && state != null && state!.status != ChapterCacheTaskStatus.completed;
}
