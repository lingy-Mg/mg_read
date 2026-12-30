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
import 'package:mg_read/features/profile/presentation/widgets/profile_panel.dart';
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
                  padding: EdgeInsets.zero,
                  children: <Widget>[
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: AppDetailMetrics.horizontalPadding),
                      child: FeedbackThanksBanner(),
                    ),
                    const SizedBox(height: AppDetailMetrics.feedbackCardTopGap),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: AppDetailMetrics.horizontalPadding),
                      child: _GithubFeedbackCard(),
                    ),
                    const SizedBox(height: 24),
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

class _GithubFeedbackCard extends StatelessWidget {
  const _GithubFeedbackCard();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return ProfilePanel(
      key: const Key('feedback-github-card'),
      padding: const EdgeInsets.all(AppSpacing.comfortable),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ProfileSectionHeading(
            icon: Icons.forum_outlined,
            title: '在 GitHub 上反馈',
            description: '请在 GitHub Issues 提交问题、功能建议或插件反馈。应用内无法直接提交。',
          ),
          const SizedBox(height: AppSpacing.comfortable),
          const ProfileNotice(icon: Icons.public_rounded, message: '反馈内容会公开显示，请勿填写账号、密码等个人信息。'),
          const SizedBox(height: AppSpacing.comfortable),
          Text('反馈地址', style: theme.textTheme.labelLarge?.copyWith(color: tokens.mutedText)),
          const SizedBox(height: 4),
          TextButton(
            key: const Key('feedback-github-link'),
            onPressed: () => _openGithubIssues(context),
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              alignment: Alignment.centerLeft,
              minimumSize: const Size(0, AppSpacing.minimumTouchTarget),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(githubFeedbackUrl, style: theme.textTheme.bodyMedium?.copyWith(color: tokens.accent)),
          ),
          const SizedBox(height: AppSpacing.compact),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('feedback-open-github'),
              onPressed: () => _openGithubIssues(context),
              icon: const Icon(Icons.open_in_new_rounded, size: 19),
              label: const Text('在外部浏览器打开'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(AppSpacing.minimumTouchTarget),
                backgroundColor: tokens.accent,
                foregroundColor: theme.colorScheme.onPrimary,
                shape: const RoundedRectangleBorder(borderRadius: AppRadii.detailControl),
              ),
            ),
          ),
        ],
      ),
    );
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
