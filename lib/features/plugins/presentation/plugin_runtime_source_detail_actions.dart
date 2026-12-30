/// 单源详情的启停、验证、文件与卸载操作组件。
/// 仅展示明确的管理意图；操作互斥和 IO 由页面及应用端口负责。
part of 'plugin_runtime_source_detail_page.dart';

class _RemoveSourceButton extends StatelessWidget {
  const _RemoveSourceButton({required this.isRemoving, required this.onPressed});

  final bool isRemoving;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        key: const Key('data-source-detail-remove'),
        onPressed: onPressed,
        icon: isRemoving
            ? const SizedBox(width: 18, height: 18, child: MotionCircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.delete_outline),
        label: Text(isRemoving ? '正在卸载…' : '卸载数据源'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          foregroundColor: tokens.notification,
          side: BorderSide.none,
        ),
      ),
    );
  }
}

class _DetailActions extends StatelessWidget {
  const _DetailActions({
    required this.busy,
    required this.enabledControl,
    required this.isDesktop,
    required this.isDevelopment,
    required this.isWindows,
    required this.opensArchive,
    required this.opening,
    required this.packaging,
    required this.removing,
    required this.canVerify,
    required this.onVerify,
    required this.onDiscover,
    required this.onSearch,
    required this.canBrowse,
    required this.onWebsite,
    required this.onOpenDirectory,
    required this.onPackage,
    required this.onRemove,
  });

  final bool busy;
  final Widget enabledControl;
  final bool isDesktop;
  final bool isDevelopment;
  final bool isWindows;
  final bool opensArchive;
  final bool opening;
  final bool packaging;
  final bool removing;
  final bool canVerify;
  final VoidCallback? onVerify;
  final VoidCallback? onDiscover;
  final VoidCallback? onSearch;
  final bool canBrowse;
  final VoidCallback? onWebsite;
  final VoidCallback onOpenDirectory;
  final VoidCallback onPackage;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          enabledControl,
          const SizedBox(height: 12),
          if (onDiscover != null) _tvAction('discover', Icons.explore_outlined, '浏览内容', canBrowse ? onDiscover : null),
          if (onSearch != null) _tvAction('search', Icons.search_rounded, '站内搜索', canBrowse ? onSearch : null),
          if (isDesktop) _tvAction('verify', Icons.fact_check_outlined, '检测数据源', canVerify ? onVerify : null),
          if (onWebsite != null) _tvAction('website', Icons.open_in_new_rounded, '打开来源网站', busy ? null : onWebsite),
          if (!isDesktop) const Padding(padding: EdgeInsets.all(12), child: Text('全链路检测需在电脑运行')),
          if (isDevelopment && isWindows)
            _tvAction('package', Icons.inventory_2_outlined, packaging ? '正在打包…' : '打包数据源', busy ? null : onPackage),
          if (isDesktop)
            _tvAction(
              'open-directory',
              Icons.folder_open_outlined,
              opening
                  ? '正在打开…'
                  : opensArchive
                  ? '打开安装包目录'
                  : '打开代码目录',
              busy ? null : onOpenDirectory,
            ),
          if (!isDevelopment) _tvAction('remove', Icons.delete_outline, removing ? '正在处理…' : '卸载数据源', busy ? null : onRemove),
        ],
      );
    }
    final tokens = AppThemeTokens.of(context);
    final preview = [
      if (onDiscover != null)
        FilledButton.icon(
          key: const Key('data-source-detail-discover'),
          onPressed: canBrowse ? onDiscover : null,
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
          ),
          icon: const Icon(Icons.explore_outlined, size: 20),
          label: const Text('浏览内容'),
        ),
      if (onSearch != null)
        FilledButton.tonalIcon(
          key: const Key('data-source-detail-search'),
          onPressed: canBrowse ? onSearch : null,
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
          ),
          icon: const Icon(Icons.search_rounded, size: 20),
          label: const Text('站内搜索'),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (preview.isNotEmpty) ...[
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < MediaQuery.textScalerOf(context).scale(240)) {
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: AppSpacing.compact, children: preview);
              }
              return Row(
                spacing: AppSpacing.regular,
                children: [for (final action in preview) Expanded(child: action)],
              );
            },
          ),
          const SizedBox(height: AppSpacing.comfortable),
        ],
        if (isDesktop)
          _SourceCommand(
            key: const Key('data-source-detail-verify'),
            icon: Icons.fact_check_outlined,
            label: '检测数据源',
            semanticsLabel: '检测搜索、发现与阅读链路',
            onPressed: canVerify ? onVerify : null,
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
            child: Text('完整检测可在电脑版中运行。', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.mutedText)),
          ),
        if (onWebsite != null)
          _SourceCommand(
            key: const Key('data-source-detail-website'),
            icon: Icons.language_rounded,
            label: '打开来源网站',
            external: true,
            onPressed: busy ? null : onWebsite,
          ),
        if (isDevelopment && isWindows)
          _SourceCommand(
            key: const Key('data-source-detail-package-development'),
            icon: Icons.inventory_2_outlined,
            label: packaging ? '正在打包…' : '打包数据源插件',
            onPressed: busy ? null : onPackage,
          ),
        if (isDesktop)
          _SourceCommand(
            key: const Key('data-source-detail-open-directory'),
            icon: Icons.folder_open_outlined,
            label: opening
                ? '正在打开…'
                : isDevelopment
                ? '打开开发项目文件夹'
                : opensArchive
                ? '打开原始安装包文件夹'
                : '打开安装目录',
            onPressed: busy ? null : onOpenDirectory,
          ),
      ],
    );
  }

  Widget _tvAction(String id, IconData icon, String label, VoidCallback? callback) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TvFocusable(
      key: Key('data-source-detail-$id'),
      onPressed: callback,
      child: Row(
        children: [
          Icon(icon),
          const SizedBox(width: 12),
          Expanded(child: Text(label)),
        ],
      ),
    ),
  );
}

class _SourceCommand extends StatelessWidget {
  const _SourceCommand({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.semanticsLabel,
    this.external = false,
    super.key,
  });

  final IconData icon;
  final String label;
  final String? semanticsLabel;
  final VoidCallback? onPressed;
  final bool external;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppThemeTokens.of(context);
    final iconColor = onPressed == null ? theme.disabledColor : colors.mutedText;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: semanticsLabel ?? label,
      onTap: onPressed,
      excludeSemantics: true,
      child: MotionMaterial(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: AppRadii.control,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 54),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact, vertical: AppSpacing.regular),
              child: Row(
                children: [
                  Icon(icon, color: iconColor, size: 22),
                  const SizedBox(width: AppSpacing.comfortable),
                  Expanded(
                    child: Text(label, style: theme.textTheme.bodyLarge?.copyWith(color: onPressed == null ? theme.disabledColor : null)),
                  ),
                  const SizedBox(width: AppSpacing.compact),
                  Icon(external ? Icons.open_in_new_rounded : Icons.chevron_right_rounded, size: 19, color: iconColor),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceEnabledControl extends ConsumerWidget {
  const _SourceEnabledControl({required this.source, required this.busy});
  final PluginRuntimePlugin source;
  final bool busy;

  Future<void> _toggle(BuildContext context, WidgetRef ref) async {
    if (ref.read(pluginRuntimeSourceManagementBusyProvider)) return;
    try {
      await ref.read(pluginRuntimeSourceActionProvider.notifier).setEnabled(pluginId: source.id, enabled: !source.enabled);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showMotionSnackBar(context, SnackBar(content: Text('已${source.enabled ? '停用' : '启用'}“${source.displayName}”。')));
      }
    } on Object {
      if (context.mounted) ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('数据源状态更新失败，请稍后重试。')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final development = source.status == 'development';
    final description = development
        ? '开发数据源由开发目录管理，即时生效。'
        : busy
        ? '正在处理数据源，请稍候。'
        : source.enabled
        ? '停用后仍保留本地数据'
        : !source.canDiscoverAndSearch || source.activeVersion == null
        ? '已保留本地数据'
        : '启用后可使用浏览和搜索';
    if (TvModeScope.isEnabled(context)) {
      return TvFocusable(
        key: const Key('data-source-detail-enabled'),
        onPressed: busy || development ? null : () => _toggle(context, ref),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              development
                  ? '开发数据源'
                  : source.enabled
                  ? '已启用 · 确认停用'
                  : '已停用 · 确认启用',
            ),
            Text(description, style: Theme.of(context).textTheme.bodyMedium),
          ],
        ),
      );
    }
    return MotionMaterial(
      color: AppThemeTokens.of(context).mutedSurface,
      borderRadius: AppRadii.control,
      clipBehavior: Clip.antiAlias,
      child: MotionSwitchListTile.adaptive(
        key: const Key('data-source-detail-enabled'),
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable),
        title: Text(
          development
              ? '开发数据源'
              : source.enabled
              ? '已启用'
              : '已停用',
        ),
        subtitle: Text(description, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppThemeTokens.of(context).mutedText)),
        value: source.enabled,
        onChanged: busy || development ? null : (_) => _toggle(context, ref),
      ),
    );
  }
}
