/// 发现页内容状态展示。
///
/// 职责：
/// - 渲染稳定的加载、空态和失败态。
/// - 在等待期间保留页面层级，不伪造进度或持续脉冲。
/// - 失败详情左对齐并支持文本选择和一键复制。
///
/// 注意：
/// - 只接收展示状态和显式重试回调，不发起 IO。
/// - 外层页面负责入场/返回过渡和无障碍 reduce motion。
///
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/motion/app_content_transition.dart';
import 'package:mg_read/shared/presentation/widgets/app_loading_state.dart';
import 'package:mg_read/shared/presentation/widgets/app_status_panel.dart';

typedef DiscoveryFailureCopy = Future<void> Function(String payload);

class DiscoveryContentState extends StatelessWidget {
  const DiscoveryContentState({
    required this.isLoading,
    required this.isEmpty,
    required this.onRetry,
    this.failureMessage,
    this.failureDetail,
    this.failureCode,
    this.failureCopyPayload,
    this.onCopy = _copyToClipboard,
    super.key,
  });

  final bool isLoading;
  final bool isEmpty;
  final String? failureMessage;
  final String? failureDetail;
  final String? failureCode;
  final String? failureCopyPayload;
  final DiscoveryFailureCopy onCopy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return AppContentTransition(child: _buildState(context));
  }

  Widget _buildState(BuildContext context) {
    if (isLoading) {
      return const AppLoadingState(key: Key('discovery-loading-content'), label: '正在加载发现内容', message: '正在获取分类与推荐。');
    }
    if (isEmpty) {
      return AppStatusPanel(
        key: const Key('discovery-empty'),
        icon: Icons.explore_outlined,
        title: failureMessage ?? '当前来源没有发现内容。',
        description: '可以稍后刷新，或切换到其他数据源。',
        action: FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('刷新')),
      );
    }
    final failureMessageText = failureMessage ?? '当前来源没有发现内容。';
    final copyPayloadParts = <String>[failureMessageText];
    if (failureDetail case final detail?) copyPayloadParts.add(detail);
    if (failureCode case final code?) copyPayloadParts.add('稳定错误码：$code');
    final copyPayload = failureCopyPayload ?? copyPayloadParts.join('\n');

    return SelectionArea(
      key: const ValueKey('discovery-content-failure'),
      child: Column(
        key: const Key('discovery-failure'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          AppPaperMark(icon: Icons.error_outline_rounded, color: Theme.of(context).colorScheme.error),
          const SizedBox(height: AppSpacing.regular),
          Text(failureMessageText, textAlign: TextAlign.left, style: Theme.of(context).textTheme.titleMedium),
          if (failureDetail case final detail?) ...<Widget>[
            const SizedBox(height: AppSpacing.compact),
            SelectableText(
              detail,
              key: const Key('discovery-failure-detail'),
              textAlign: TextAlign.left,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppThemeTokens.of(context).mutedText),
            ),
          ],
          if (failureCode case final code?) ...<Widget>[
            const SizedBox(height: AppSpacing.unit),
            SelectableText(
              '稳定错误码：$code',
              key: const Key('discovery-failure-code'),
              textAlign: TextAlign.left,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: AppSpacing.regular),
          Wrap(
            spacing: AppSpacing.compact,
            children: <Widget>[
              FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('刷新')),
              TextButton.icon(
                key: const Key('discovery-failure-copy'),
                onPressed: () => unawaited(_copySafely(copyPayload)),
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('复制诊断信息'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _copySafely(String payload) async {
    try {
      await onCopy(payload);
    } catch (_) {
      // Clipboard availability must not prevent retrying the discovery request.
    }
  }
}

Future<void> _copyToClipboard(String payload) => Clipboard.setData(ClipboardData(text: payload));
