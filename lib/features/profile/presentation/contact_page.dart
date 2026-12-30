/// “关于我们”下的联系与反馈入口。
///
/// 职责：
/// - 告知用户当前可用的 GitHub 反馈渠道和反馈准备事项。
/// - 将用户带到反馈页面，由用户通过系统外部浏览器打开 GitHub Issues。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_detail_list.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_detail_chrome.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

class ContactPage extends StatelessWidget {
  const ContactPage({required this.onBackRequested, required this.onFeedbackRequested, required this.appVersion, super.key});

  final VoidCallback onBackRequested;
  final VoidCallback onFeedbackRequested;
  final String appVersion;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return MotionScaffold(
      body: SafeArea(
        bottom: false,
        child: AppSecondaryPageContent(
          child: Column(
            children: <Widget>[
              ProfileDetailTopBar(title: '联系我们', onBack: onBackRequested),
              Expanded(
                child: ProfileDetailList(
                  key: const Key('contact-page-content'),
                  padding: const EdgeInsets.fromLTRB(AppDetailMetrics.horizontalPadding, 24, AppDetailMetrics.horizontalPadding, 32),
                  children: <Widget>[
                    ListTile(
                      key: const Key('contact-open-feedback'),
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.forum_outlined, color: tokens.accent),
                      title: Text('GitHub Issues 反馈', style: theme.textTheme.titleMedium),
                      subtitle: Text('查看反馈地址和提交方式', style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText)),
                      trailing: Icon(Icons.chevron_right_rounded, color: tokens.mutedText),
                      onTap: onFeedbackRequested,
                    ),
                    Divider(height: AppSpacing.section, color: tokens.divider),
                    Semantics(header: true, child: Text('反馈前准备', style: theme.textTheme.bodyLarge)),
                    const SizedBox(height: AppSpacing.compact),
                    Text(
                      '遇到问题时，请说明操作步骤和实际结果。发送截图或日志前，请先隐藏个人信息。',
                      style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText, height: 1.6),
                    ),
                    const SizedBox(height: AppSpacing.regular),
                    SelectableText('统一阅读 · 版本 $appVersion', style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText)),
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
