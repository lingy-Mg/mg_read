/// 书架首页的提示、无进度与首次使用空状态。
///
/// 职责：
/// - 渲染书架壳内部的反馈横幅和空状态。
/// - 保持首次使用引导的语义、操作回调与视觉组成集中。
///
/// 注意：
/// - 本文件是 [LibraryHomeShell] 的私有 part，不持有页面状态或执行持久化。
/// - 所有操作意图由书架壳传入，不在展示组件内导航。
/// - 首次使用提供直接的发现与导入入口，内容高度随文字自然增长。
part of 'library_home_shell.dart';

class _ActionFeedbackBanner extends StatelessWidget {
  const _ActionFeedbackBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.accentSoft,
          border: Border.all(color: tokens.accent),
          borderRadius: AppRadii.control,
        ),
        child: Padding(
          padding: const EdgeInsets.only(
            left: AppSpacing.regular,
            top: AppSpacing.compact,
            right: AppSpacing.compact,
            bottom: AppSpacing.compact,
          ),
          child: Row(
            children: <Widget>[
              Icon(Icons.info_outline_rounded, color: tokens.accent),
              const SizedBox(width: AppSpacing.compact),
              Expanded(
                child: Text(message, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onPrimaryContainer)),
              ),
              MotionIconButtonSurface(
                child: IconButton(tooltip: '关闭提示', onPressed: onDismiss, icon: const Icon(Icons.close_rounded)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoReadingProgressCard extends StatelessWidget {
  const _NoReadingProgressCard();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.featureSurface,
        border: Border.all(color: tokens.divider),
        borderRadius: AppRadii.card,
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.section),
        child: Row(
          children: <Widget>[
            Icon(Icons.menu_book_outlined, color: tokens.accent),
            const SizedBox(width: AppSpacing.regular),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('从书架开始阅读', style: theme.textTheme.titleMedium),
                  const SizedBox(height: AppSpacing.compact),
                  Text('阅读进度接入本地资料后会显示在这里。', style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FirstRunWelcome extends StatelessWidget {
  const _FirstRunWelcome({required this.onDiscover, required this.onManageSources, this.onImportLocal});

  final VoidCallback onDiscover;
  final VoidCallback? onImportLocal;
  final VoidCallback onManageSources;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    const actionPadding = EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.regular);
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Semantics(
          key: const Key('library-first-run-welcome'),
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const _FirstRunHero(),
              const SizedBox(height: AppSpacing.section),
              FilledButton(
                key: const Key('first-run-discover-cta'),
                onPressed: onDiscover,
                style: FilledButton.styleFrom(padding: actionPadding),
                child: const _FirstRunActionLabel(icon: Icons.explore_outlined, title: '发现好书', detail: '浏览数据源提供的作品'),
              ),
              if (onImportLocal != null) ...[
                const SizedBox(height: AppSpacing.compact),
                OutlinedButton(
                  key: const Key('first-run-import-cta'),
                  onPressed: onImportLocal,
                  style: OutlinedButton.styleFrom(backgroundColor: tokens.surface, padding: actionPadding),
                  child: const _FirstRunActionLabel(icon: Icons.file_open_outlined, title: '导入本地书籍', detail: '支持 TXT 和 EPUB'),
                ),
              ],
              const SizedBox(height: AppSpacing.compact),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const Key('first-run-manage-sources'),
                  onPressed: onManageSources,
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: const Text('管理数据源'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FirstRunHero extends StatelessWidget {
  const _FirstRunHero();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.centerStart,
          end: AlignmentDirectional.centerEnd,
          colors: [tokens.accentSoft, tokens.featureSurface],
        ),
        borderRadius: AppRadii.card,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 320 || MediaQuery.sizeOf(context).height < 640;
          final verticalPadding = compact ? AppSpacing.section : AppSpacing.page;
          final imageWidth = (constraints.maxWidth * (compact ? 0.44 : 0.49)).clamp(0.0, 224.0);
          return Padding(
            padding: EdgeInsetsDirectional.fromSTEB(AppSpacing.comfortable, verticalPadding, AppSpacing.compact, verticalPadding),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          '添加你的\n第一本书',
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontSize: compact ? 24 : 29,
                            fontWeight: FontWeight.w700,
                            height: 1.18,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.compact),
                      Text('阅读进度会自动保存', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
                    ],
                  ),
                ),
                SizedBox(
                  width: imageWidth,
                  child: AspectRatio(
                    aspectRatio: 1.5,
                    child: Image.asset('assets/illustrations/home/first_book.webp', excludeFromSemantics: true),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _FirstRunActionLabel extends StatelessWidget {
  const _FirstRunActionLabel({required this.icon, required this.title, required this.detail});

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final foreground = DefaultTextStyle.of(context).style.color;
    return Row(
      children: [
        Icon(icon, size: 23),
        const SizedBox(width: AppSpacing.regular),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: text.titleSmall?.copyWith(color: foreground, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: AppSpacing.unit),
              Text(
                detail,
                style: text.bodySmall?.copyWith(color: foreground, fontWeight: FontWeight.w400),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.compact),
        const Icon(Icons.chevron_right_rounded, size: 21),
      ],
    );
  }
}

class _NoMatchingBooks extends StatelessWidget {
  const _NoMatchingBooks({required this.tokens});

  final AppThemeTokens tokens;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.section),
        child: Text('没有符合当前筛选条件的书籍', style: theme.textTheme.bodyLarge?.copyWith(color: tokens.mutedText)),
      ),
    );
  }
}
