/// 已安装列表的常用操作，各入口复用现有导入锁、更新确认和导入进度。
part of 'plugin_runtime_status_page.dart';

// 短屏减少装饰和行间距，保留字号、点击区域和长文本换行。
bool _shortSourcePage(BuildContext context) => MediaQuery.sizeOf(context).height < 640;

class _SourceQuickActions extends StatelessWidget {
  const _SourceQuickActions({required this.onOnline, required this.onLocal, required this.onUpdate, required this.showUpdate});

  final VoidCallback? onOnline;
  final VoidCallback? onLocal;
  final VoidCallback? onUpdate;
  final bool showUpdate;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final entries = [
      if (supportsSourceCollectionImport)
        _SourceShortcut(
          actionKey: const Key('data-source-online'),
          title: '在线安装',
          icon: Icons.cloud_rounded,
          badge: Icons.south_rounded,
          color: tokens.accent,
          onPressed: onOnline,
        ),
      _SourceShortcut(
        actionKey: const Key('data-source-add'),
        title: '本地导入',
        icon: Icons.folder_rounded,
        badge: Icons.add_rounded,
        color: dark ? const Color(0xff8dd4bc) : const Color(0xff358374),
        onPressed: onLocal,
      ),
      if (supportsSourceCollectionImport && showUpdate)
        _SourceShortcut(
          actionKey: const Key('data-source-update'),
          title: '检查更新',
          icon: Icons.library_books_rounded,
          badge: Icons.refresh_rounded,
          color: dark ? const Color(0xffbca9ed) : const Color(0xff6774b5),
          onPressed: onUpdate,
        ),
    ];
    return Padding(
      padding: _shortSourcePage(context)
          ? const EdgeInsets.only(top: AppSpacing.unit, bottom: AppSpacing.compact)
          : const EdgeInsets.only(top: AppSpacing.compact, bottom: AppSpacing.comfortable),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(tokens.accent.withValues(alpha: dark ? .065 : .045), colors.surface),
          borderRadius: AppRadii.card,
        ),
        child: Row(children: [for (final entry in entries) Expanded(child: entry)]),
      ),
    );
  }
}

class _SourceShortcut extends StatelessWidget {
  const _SourceShortcut({
    required this.actionKey,
    required this.title,
    required this.icon,
    required this.badge,
    required this.color,
    this.onPressed,
  });

  final Key actionKey;
  final String title;
  final IconData icon;
  final IconData badge;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final short = _shortSourcePage(context);
    final ink = onPressed == null ? theme.disabledColor : color;
    return FilledButton(
      key: actionKey,
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: Colors.transparent,
        disabledBackgroundColor: Colors.transparent,
        foregroundColor: theme.colorScheme.onSurface,
        padding: EdgeInsets.symmetric(horizontal: 4, vertical: short ? 7 : 12),
        textStyle: theme.textTheme.labelLarge,
        shape: const RoundedRectangleBorder(borderRadius: AppRadii.card),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: short ? 38 : 44,
            height: short ? 27 : 33,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, size: short ? 27 : 32, color: ink),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: theme.colorScheme.surface,
                      border: Border.all(color: ink, width: 1.3),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(1),
                      child: Icon(badge, size: short ? 12 : 14, color: ink),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: short ? 3 : 6),
          Text(title, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}
