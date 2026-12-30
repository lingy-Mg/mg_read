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
                    Icon(Icons.headset_mic_outlined, color: tokens.accent, size: 44),
                    const SizedBox(height: AppSpacing.regular),
                    Text('我们重视每一条反馈', textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
                    const SizedBox(height: AppSpacing.compact),
                    Text(
                      '遇到功能问题或有改进建议时，可通过 GitHub Issues 告诉我们。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText, height: 1.6),
                    ),
                    const SizedBox(height: AppSpacing.page),
                    const _ContactSection(
                      icon: Icons.edit_note_outlined,
                      title: 'GitHub Issues 反馈',
                      body: '反馈页面会提供项目 GitHub Issues 地址，并使用系统外部浏览器打开，不在应用内收集反馈内容。',
                    ),
                    const Divider(height: AppSpacing.page),
                    const _ContactSection(
                      icon: Icons.fact_check_outlined,
                      title: '反馈前建议',
                      body: '请尽量说明出现问题的页面、操作步骤、期望结果和实际结果；如包含日志或截图，请先检查其中是否有敏感信息。',
                    ),
                    const SizedBox(height: AppSpacing.section),
                    FilledButton.icon(
                      key: const Key('contact-open-feedback'),
                      onPressed: onFeedbackRequested,
                      icon: const Icon(Icons.arrow_forward_rounded, size: 20),
                      label: const Text('打开 GitHub 反馈'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(AppSpacing.minimumTouchTarget),
                        backgroundColor: tokens.accent,
                        foregroundColor: theme.colorScheme.onPrimary,
                        shape: const RoundedRectangleBorder(borderRadius: AppRadii.detailControl),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      '统一阅读 · 版本 $appVersion',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                    ),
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

class _ContactSection extends StatelessWidget {
  const _ContactSection({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Icon(icon, color: tokens.mutedText, size: 21),
            const SizedBox(width: AppSpacing.compact),
            Expanded(
              child: Semantics(header: true, child: Text(title, style: theme.textTheme.titleMedium)),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.compact),
        Text(body, style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText, height: 1.65)),
      ],
    );
  }
}
