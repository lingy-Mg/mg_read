/// 意见反馈页面。
///
/// 职责：
/// - 说明当前版本不提供应用内反馈提交。
/// - 提供 GitHub Issues 入口，并始终交给系统外部浏览器打开。
///
/// 注意：
/// - 页面不收集、上传或持久化反馈内容。
/// - 标题栏固定在内容滚动区域之外，并由安全区和共享页面壳统一定位。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_detail_list.dart';
import 'package:mg_read/features/profile/presentation/widgets/feedback_thanks_banner.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_detail_chrome.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

const String githubFeedbackUrl = 'https://github.com/lingy-Mg/mg_read/issues';

class FeedbackPage extends StatelessWidget {
  const FeedbackPage({required this.onBackRequested, required this.onDestinationRequested, super.key});

  final VoidCallback onBackRequested;

  /// 保留详情页公共导航边界，供既有路由调用方使用。
  final ValueChanged<AppNavigationDestination> onDestinationRequested;

  @override
  Widget build(BuildContext context) {
    return MotionScaffold(
      body: SafeArea(
        bottom: false,
        child: AppSecondaryPageContent(
          child: Column(
            children: <Widget>[
              ProfileDetailTopBar(title: '意见反馈', onBack: onBackRequested),
              Expanded(
                child: ProfileDetailList(
                  key: const Key('feedback-page-content'),
                  padding: const EdgeInsets.symmetric(horizontal: AppDetailMetrics.horizontalPadding, vertical: AppSpacing.section),
                  children: const [
                    FeedbackThanksBanner(),
                    SizedBox(height: AppSpacing.section),
                    _FeedbackActions(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeedbackActions extends StatelessWidget {
  const _FeedbackActions();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final tokens = AppThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.public_rounded, size: 19, color: tokens.mutedText),
            const SizedBox(width: AppSpacing.compact),
            Expanded(child: Text('反馈内容会公开，请勿填写账号、密码等隐私信息。', style: text.bodyMedium?.copyWith(height: 1.5))),
          ],
        ),
        const SizedBox(height: AppSpacing.regular),
        Row(
          children: [
            Expanded(
              child: InkWell(
                key: const Key('feedback-open-github'),
                borderRadius: AppRadii.detailControl,
                onTap: () => _openGithubIssues(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.regular),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text('在浏览器打开 GitHub Issues', style: text.bodyLarge?.copyWith(color: tokens.accent)),
                          ),
                          const SizedBox(width: AppSpacing.compact),
                          Icon(Icons.open_in_new_rounded, size: 17, color: tokens.accent),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.unit),
                      Text(githubFeedbackUrl, style: text.bodySmall?.copyWith(color: tokens.mutedText)),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              key: const Key('feedback-copy-address'),
              tooltip: '复制反馈地址',
              onPressed: () => _copyAddress(context),
              icon: Icon(Icons.content_copy_rounded, size: 20, color: tokens.mutedText),
            ),
          ],
        ),
        Divider(height: AppSpacing.section, color: tokens.divider),
        ExpansionTile(
          key: const Key('feedback-preparation'),
          tilePadding: EdgeInsets.zero,
          shape: const Border(),
          collapsedShape: const Border(),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          title: Text('反馈时写什么？', style: text.bodyLarge),
          children: [
            Text(
              '报告问题时，请写明应用版本、操作步骤、预期和实际结果。提出建议时，可以说明使用场景和想解决的问题。',
              style: text.bodyMedium?.copyWith(color: tokens.mutedText, height: 1.6),
            ),
            const SizedBox(height: AppSpacing.compact),
            Text('附上截图或日志前，请先隐藏个人信息。', style: text.bodyMedium?.copyWith(color: tokens.mutedText, height: 1.6)),
          ],
        ),
      ],
    );
  }

  Future<void> _copyAddress(BuildContext context) async {
    String message;
    try {
      await Clipboard.setData(const ClipboardData(text: githubFeedbackUrl));
      message = '已复制反馈地址。';
    } on Object {
      message = '无法复制反馈地址。';
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showMotionSnackBar(context, SnackBar(content: Text(message)));
  }
}

Future<void> _openGithubIssues(BuildContext context) async {
  try {
    final bool launched = await launchUrl(Uri.parse(githubFeedbackUrl), mode: LaunchMode.externalApplication);
    if (!launched && context.mounted) _showLaunchFailure(context);
  } catch (_) {
    if (context.mounted) _showLaunchFailure(context);
  }
}

void _showLaunchFailure(BuildContext context) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showMotionSnackBar(context, const SnackBar(content: Text('无法调用系统浏览器打开 GitHub 反馈地址。')));
}
