/// 小说宿主正文请求的超时、瞬时失败退避与 Runtime 取消边界。
///
/// 每次最多请求三次；超时先取消该次 Runtime 调用，迟到结果不进入正文缓存。
/// 调用方仍拥有持久化与请求去重，失败后必须释放共享 Future 以允许手动重试。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/content_limits.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';

/// A shared reader Future changes priority in place when a prefetch becomes
/// the active chapter. Only this subscriber is released when the view leaves.
Future<T> runReaderChapterLoad<T>(
  ValueListenable<ReaderChapterPriority?> priority,
  Future<T> Function(PluginInvocationCancellation) operation,
) async {
  PluginInvocationPriority level() => switch (priority.value) {
    ReaderChapterPriority.foreground => PluginInvocationPriority.foreground,
    ReaderChapterPriority.adjacent => PluginInvocationPriority.adjacent,
    ReaderChapterPriority.prefetch => PluginInvocationPriority.prefetch,
    null => throw cancelledChapterRequest,
  };
  final scope = PluginInvocationCancellation(priority: level());
  void changed() {
    if (priority.value == null) {
      scope.cancel();
    } else {
      scope.promote(level());
    }
  }

  priority.addListener(changed);
  try {
    return await operation(scope);
  } finally {
    priority.removeListener(changed);
  }
}

const cancelledChapterRequest = PluginRuntimeException('cancelled', 'The chapter request was cancelled.');

bool chapterNeedsInteraction(Object error) => switch (error) {
  AppError(code: AppErrorCode.interactionRequired) || PluginRuntimeException(code: 'interaction_required') => true,
  _ => false,
};

Future<T> requestNovelChapter<T>(Future<T> Function() request, {SourceContentGateway? gateway, PluginInvocationCancellation? owner}) async {
  for (var attempt = 0; ; attempt++) {
    if (owner?.isCancelled == true) throw cancelledChapterRequest;
    final cancellation = PluginInvocationCancellation(priority: owner?.priority ?? PluginInvocationPriority.foreground);
    final stop = Completer<T>();
    final stopListening = owner?.onCancel(() {
      cancellation.cancel();
      stop.completeError(cancelledChapterRequest);
    });
    final stopPromoting = owner?.onPromote(() => cancellation.promote(owner.priority));
    try {
      final pending = Future<T>.sync(
        () => gateway is CancellableSourceContentGateway
            ? (gateway as CancellableSourceContentGateway).runCancellable(cancellation, request)
            : request(),
      );
      return await Future.any([pending, stop.future]).timeout(
        const Duration(seconds: ContentLimits.novelAttemptSeconds),
        onTimeout: () {
          cancellation.cancel();
          throw TimeoutException('小说章节请求超时，请重试。');
        },
      );
    } on Object catch (error) {
      if (owner?.isCancelled == true ||
          owner?.priority == PluginInvocationPriority.prefetch ||
          owner?.priority == PluginInvocationPriority.download ||
          attempt >= 2 ||
          !_isTransient(error)) {
        rethrow;
      }
    } finally {
      stopListening?.call();
      stopPromoting?.call();
    }
    await Future<void>.delayed(Duration(milliseconds: attempt == 0 ? 500 : 1000));
  }
}

bool _isTransient(Object error) => switch (error) {
  TimeoutException() || SocketException() => true,
  AppError(:final code, :final retryable) =>
    code == AppErrorCode.timeout ||
        code == AppErrorCode.transportDisconnected ||
        (retryable &&
            code != AppErrorCode.sourceAccessBlocked &&
            code != AppErrorCode.interactionRequired &&
            code != AppErrorCode.cancelled),
  PluginRuntimeException(:final code) => const <String>{
    'timeout',
    'transport_disconnected',
    'runtime_not_ready',
    'rate_limited',
    'overloaded',
  }.contains(code),
  _ => false,
};
