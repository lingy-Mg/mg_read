/// 运行时发现页。
///
/// 职责：
/// - 渲染来源提供的发现内容、分类和内容列表。
/// - 转发分类、搜索、详情和导航操作。
/// - 将递归组件树编排为封面网格、横向书架、紧凑榜单和自适应组合容器。
/// - 统一递归 section 的主标题、副标题、语义图标和内容间距。
/// - 将来源资料卡渲染为适配主题的身份摘要，并在头像加载失败时回退。
/// - 将旧 ranking 布局兼容映射到标准紧凑榜单，避免来源选择宿主尺寸。
/// - 将加载/空/失败状态交给独立展示组件，保持页面容器聚焦。
///
/// 注意：
/// - 页面只渲染已由 application 层准备好的数据，不在 build() 中执行 IO。
/// - 分类列表标签需与复用的发现内容列表项保持一致的视觉规格。
/// - 根发现页的返回交给应用；只有本地层级拦截 Escape。
/// - TV 页面使用独立焦点域；内容过渡中的旧页面不参与遥控遍历。
/// - TV 首页和二级分类使用屏幕可用宽度，二级分类固定返回、刷新、搜索栏。普通模式保留阅读宽度限制。
/// - TV 一级标签由共享外栏显示；内容页只保留二级分类与筛选，按一级标签保存滚动位置。
/// - TV 当前标签的重复标题隐藏，刷新由外栏标签的确认操作触发。
/// - TV 列表接近集合末尾自动分页；分页保持内容焦点，失败只提供重试。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';

import 'source_preview_page.dart';
import '../application/tv_discovery_session.dart';
import 'widgets/discovery_filters.dart';
import 'widgets/discovery_action_section.dart';
import 'widgets/discovery_form_dialog.dart';
import 'widgets/discovery_tv_pagination.dart';

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/motion/app_content_transition.dart';
import 'package:flutter/services.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_theme_mode_scope.dart';
import 'package:mg_read/features/discovery/presentation/discovery_page.dart';
import 'package:mg_read/features/discovery/presentation/discovery_composite_components.dart';
import 'package:mg_read/features/discovery/presentation/discovery_content_state.dart';
import 'package:mg_read/features/discovery/presentation/discovery_semantic_icons.dart';
import 'package:mg_read/features/discovery/presentation/discovery_view_data.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_content_list_item.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_drag_scroll_behavior.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_landscape_cover_collection.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_profile_card.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_search_input.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/tv_source_navigation_scope.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';
import 'package:mg_read/shared/presentation/widgets/async_book_cover_loader.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';
import 'package:mg_read/shared/presentation/widgets/tv_search_shortcuts.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

/// Host-controlled, lossless renderer for a validated source discovery tree.
class RuntimeDiscoveryPage extends StatelessWidget {
  const RuntimeDiscoveryPage({
    required this.result,
    required this.onDestinationRequested,
    this.onSearchRequested,
    required this.onSourcePressed,
    required this.onTabSelected,
    this.onFilterDialogSelected,
    required this.onCategorySelected,
    required this.onContentPressed,
    required this.onRefreshRequested,
    required this.onLoadMore,
    this.isInBookshelf = _neverInBookshelf,
    required this.canNavigateBack,
    required this.onBackRequested,
    required this.loadingCollectionId,
    this.allowsRoutePop = false,
    this.navigationDepth = 0,
    this.sourceName,
    this.sourceIcon,
    this.accountTitle,
    this.siteSessionAction,
    this.isContentLoading = false,
    this.contentIsEmpty = false,
    this.contentFailureMessage,
    this.contentFailureDetail,
    this.contentFailureCode,
    this.contentFailureCopyPayload,
    this.onCopyFailure = _copyDiscoveryFailure,
    this.tvNavigation,
    this.tvPrimaryTarget,
    this.paginationIdentity,
    super.key,
  });

  final PluginDiscoveryDocumentResult? result;
  final ValueChanged<AppNavigationDestination> onDestinationRequested;
  final VoidCallback? onSearchRequested;
  final VoidCallback onSourcePressed;
  final ValueChanged<String> onTabSelected;
  // The dialog owns a separate route. Its page can reject stale tab events
  // while still accepting choices from the foreground dialog.
  final ValueChanged<String>? onFilterDialogSelected;
  final ValueChanged<String> onCategorySelected;
  final ValueChanged<PluginContentSummary> onContentPressed;
  final VoidCallback onRefreshRequested;
  final ValueChanged<PluginDiscoveryContentCollectionComponent> onLoadMore;
  final bool Function(PluginContentSummary content) isInBookshelf;
  final bool canNavigateBack;
  final VoidCallback onBackRequested;
  final String? loadingCollectionId;
  final bool allowsRoutePop;
  final int navigationDepth;
  final String? sourceName;
  final Widget? sourceIcon;
  final String? accountTitle;
  final Widget? siteSessionAction;
  final bool isContentLoading;
  final bool contentIsEmpty;
  final String? contentFailureMessage;
  final String? contentFailureDetail;
  final String? contentFailureCode;
  final String? contentFailureCopyPayload;
  final DiscoveryFailureCopy onCopyFailure;
  final TvDiscoveryNavigation? tvNavigation;
  final String? tvPrimaryTarget;
  final Object? paginationIdentity;

  @override
  Widget build(BuildContext context) {
    final result = this.result;
    final components = tvNavigation != null && result != null
        ? tvNavigation!.contentFor(result)
        : result?.document.components ?? const <PluginDiscoveryComponent>[];
    final resolvedSourceName = sourceName ?? result?.sourceName ?? '当前来源';
    final isNestedPage = navigationDepth > 0;
    final tv = TvModeScope.isEnabled(context);
    // A leading filter bar belongs to the current category. Its first
    // section title already appears next to Back on the phone.
    final headingIndex = isNestedPage && !tv
        ? components.indexWhere((component) => component is! PluginDiscoveryFiltersComponent && component is! PluginDiscoveryTabsComponent)
        : 0;
    final outer = TvSourceNavigationScope.maybeOf(context);
    final tvContent = tv && outer?.showContent == true;
    final activeTvTitle = outer?.entries.where((entry) => entry.target == outer.target).firstOrNull?.label;
    final accountPage = accountTitle != null;
    final page = BookCoverSourceScope(
      pluginId: result?.pluginId ?? 'unavailable',
      child: TvFocusRegion(
        child: CallbackShortcuts(
          // Discovery owns an in-page navigation stack. Keep Escape on the same
          // callback as the visible back button and PopScope; do not pop the
          // outer GoRouter destination while a category stack still exists.
          bindings: <ShortcutActivator, VoidCallback>{
            if (canNavigateBack || allowsRoutePop) const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): onBackRequested,
          },
          child: Focus(
            autofocus: !TvModeScope.isEnabled(context),
            canRequestFocus: !TvModeScope.isEnabled(context),
            child: PopScope(
              canPop: allowsRoutePop || !canNavigateBack,
              onPopInvokedWithResult: (didPop, _) {
                if (!allowsRoutePop && !didPop) onBackRequested();
              },
              child: MotionScaffold(
                extendBody: !tv && !accountPage,
                appBar: tv && !isNestedPage && !SourcePreviewScope.active(context)
                    ? AppBottomNavigation(selected: AppNavigationDestination.discover, onSelected: onDestinationRequested)
                    : tv && isNestedPage
                    ? MotionAppBarSurface(
                        child: AppBar(
                          automaticallyImplyLeading: false,
                          toolbarHeight: 76,
                          title: Row(
                            key: const Key('runtime-discovery-nested-header'),
                            children: [
                              TvFocusable(
                                key: const Key('runtime-discovery-back'),
                                label: '返回上一级',
                                onPressed: onBackRequested,
                                child: const Icon(Icons.arrow_back_rounded),
                              ),
                              const SizedBox(width: 16),
                              Expanded(child: Text(_nestedPageTitle(components) ?? '发现', maxLines: 1, overflow: TextOverflow.ellipsis)),
                              TvFocusable(
                                key: const Key('discovery-refresh-action'),
                                label: '刷新',
                                onPressed: onRefreshRequested,
                                child: const Icon(Icons.refresh_rounded),
                              ),
                              if (onSearchRequested != null) ...[
                                const SizedBox(width: 12),
                                TvFocusable(
                                  key: const Key('discovery-search-action'),
                                  label: '搜索',
                                  onPressed: onSearchRequested,
                                  child: const Icon(Icons.search_rounded),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    : null,
                body: SafeArea(
                  bottom: false,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: LayoutBuilder(
                          builder: (BuildContext context, BoxConstraints constraints) {
                            final bool useWidePagePadding = constraints.maxWidth >= AppSpacing.compactLayoutBreakpoint;
                            final double pagePadding = useWidePagePadding ? AppSpacing.widePagePadding : AppSpacing.discoveryPagePadding;
                            return Align(
                              alignment: isNestedPage && !tv && !accountPage ? Alignment.topLeft : Alignment.topCenter,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: tv
                                      ? constraints.maxWidth
                                      : accountPage
                                      ? AppSpacing.readableContentMaxWidth
                                      : isNestedPage
                                      ? AppSpacing.discoveryListMaxWidth
                                      : AppSpacing.contentMaxWidth,
                                ),
                                child: AppContentTransition(
                                  child: KeyedSubtree(
                                    key: ValueKey<String>('runtime-discovery-page-$navigationDepth'),
                                    child: DiscoveryTvPaginationHost(
                                      enabled: tv && !SourcePreviewScope.active(context),
                                      identity: paginationIdentity ?? (result?.pluginId, tvPrimaryTarget, navigationDepth),
                                      replacingContent: isContentLoading,
                                      loadingCollectionId: loadingCollectionId,
                                      onLoadMore: onLoadMore,
                                      child: ListView(
                                        key: tvNavigation == null
                                            ? PageStorageKey<int>(navigationDepth)
                                            : PageStorageKey<(String, String?)>((tvNavigation!.home.pluginId, tvPrimaryTarget)),
                                        padding: EdgeInsets.fromLTRB(
                                          pagePadding,
                                          AppSpacing.pageHeaderTopPaddingFor(context),
                                          pagePadding,
                                          accountPage
                                              ? AppSpacing.comfortable + (isNestedPage || tv ? MediaQuery.viewPaddingOf(context).bottom : 0)
                                              : (tv ? 24 : AppSpacing.bottomNavigationContentBottomPadding) +
                                                    MediaQuery.viewPaddingOf(context).bottom,
                                        ),
                                        children: <Widget>[
                                          if ((!tvContent || isNestedPage) && !(tv && isNestedPage))
                                            DiscoveryTopBar(
                                              title: accountTitle ?? (isNestedPage ? _nestedPageTitle(components) ?? '发现' : '发现'),
                                              sourceName: resolvedSourceName,
                                              sourceIcon: sourceIcon,
                                              onSourcePressed: onSourcePressed,
                                              onSearchPressed: onSearchRequested,
                                              onToggleTheme: () =>
                                                  AppThemeModeScope.of(context).onToggleTheme(Theme.of(context).brightness),
                                              onRefreshPressed: onRefreshRequested,
                                              onBackPressed: isNestedPage ? onBackRequested : null,
                                              barKey: isNestedPage ? const Key('runtime-discovery-nested-header') : null,
                                              backButtonKey: isNestedPage ? const Key('runtime-discovery-back') : null,
                                              showSourceSelector: accountTitle == null && !isNestedPage && !tvContent,
                                              showSearchAction: !tvContent,
                                              showThemeToggle: false,
                                            ),
                                          if (!isNestedPage && siteSessionAction != null)
                                            Align(alignment: Alignment.centerRight, child: siteSessionAction),
                                          if (result != null && components.isNotEmpty && contentFailureMessage != null)
                                            DiscoveryContentState(
                                              isLoading: false,
                                              isEmpty: false,
                                              failureMessage: contentFailureMessage,
                                              failureDetail: contentFailureDetail,
                                              failureCode: contentFailureCode,
                                              failureCopyPayload: contentFailureCopyPayload,
                                              onCopy: onCopyFailure,
                                              onRetry: onRefreshRequested,
                                            ),
                                          if (result == null || components.isEmpty)
                                            Padding(
                                              padding: const EdgeInsets.only(top: AppSpacing.section),
                                              child: DiscoveryContentState(
                                                isLoading: isContentLoading,
                                                isEmpty:
                                                    contentIsEmpty ||
                                                    (!isContentLoading && contentFailureMessage == null && components.isEmpty),
                                                failureMessage: contentFailureMessage,
                                                failureDetail: contentFailureDetail,
                                                failureCode: contentFailureCode,
                                                failureCopyPayload: contentFailureCopyPayload,
                                                onCopy: onCopyFailure,
                                                onRetry: onRefreshRequested,
                                              ),
                                            )
                                          else ...[
                                            if (accountPage) const SizedBox(height: AppSpacing.compact),
                                            ..._discoveryBlocks(
                                              components,
                                              result.pluginId,
                                              accountPage ? AppSpacing.comfortable : AppSpacing.discoverySectionSpacing,
                                              (index) => _DiscoveryComponentRenderer(
                                                key: ValueKey(components[index].id),
                                                pluginId: result.pluginId,
                                                component: components[index],
                                                hideSectionTitle:
                                                    (!accountPage && isNestedPage && index == headingIndex) ||
                                                    (accountTitle != null &&
                                                        index == 0 &&
                                                        _repeatsSectionTitle(components[index], accountTitle)) ||
                                                    (tvContent && _repeatsSectionTitle(components[index], activeTvTitle)),
                                                onTabSelected: onTabSelected,
                                                onFilterDialogSelected: onFilterDialogSelected ?? onTabSelected,
                                                onCategorySelected: onCategorySelected,
                                                onContentPressed: onContentPressed,
                                                onLoadMore: onLoadMore,
                                                loadingCollectionId: loadingCollectionId,
                                                isInBookshelf: isInBookshelf,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      if (result != null && components.isNotEmpty && isContentLoading)
                        const Positioned(top: 0, left: 0, right: 0, child: IgnorePointer(child: MotionLinearProgressIndicator())),
                    ],
                  ),
                ),
                bottomNavigationBar: tv || isNestedPage || SourcePreviewScope.active(context)
                    ? null
                    : SafeArea(
                        top: false,
                        child: AppBottomNavigation(
                          selected: AppNavigationDestination.discover,
                          onSelected: (destination) {
                            if (accountTitle != null || destination != AppNavigationDestination.discover) {
                              onDestinationRequested(destination);
                            }
                          },
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    final loading = isContentLoading || loadingCollectionId != null;
    if (accountPage) return AccountActionScope(refresh: onRefreshRequested, loading: loading, child: page);
    return TvSearchShortcuts(onSearch: onSearchRequested, onRefresh: loading ? null : onRefreshRequested, child: page);
  }
}

/// Composition follows the public component shapes, never a particular source,
/// action ID or translated label. No action is reordered or auto-submitted.
Iterable<Widget> _discoveryBlocks(
  List<PluginDiscoveryComponent> components,
  String pluginId,
  double gap,
  Widget Function(int) render,
) sync* {
  for (var index = 0; index < components.length; index++) {
    if (index > 0) yield SizedBox(height: gap);
    final current = components[index];
    final next = index + 1 < components.length ? components[index + 1] : null;
    if (current is PluginDiscoveryProfileCardComponent &&
        current.details.length == 1 &&
        next is PluginDiscoveryFormDialogComponent &&
        next.direct &&
        next.toggleValue == null &&
        next.fields.isEmpty) {
      yield DiscoveryProfileCard(
        key: ValueKey('runtime-discovery-component-${current.id}'),
        profile: current,
        action: DiscoveryFormDialog(key: ValueKey((pluginId, next.id)), pluginId: pluginId, component: next, inline: true),
      );
      index++;
    } else if (current is PluginDiscoveryFormDialogComponent) {
      final actions = [render(index)];
      while (index + 1 < components.length && components[index + 1] is PluginDiscoveryFormDialogComponent) {
        actions.add(render(++index));
      }
      yield _ActionPanel(key: ValueKey(current.id), actions: actions);
    } else {
      yield render(index);
    }
  }
}

class _ActionPanel extends StatelessWidget {
  const _ActionPanel({required this.actions, super.key});
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return MotionMaterial(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.discoveryPanel,
        side: BorderSide(color: tokens.divider.withValues(alpha: .8)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < actions.length; index++) ...[
            if (index > 0)
              Divider(
                height: 1,
                indent: AppSpacing.comfortable,
                endIndent: AppSpacing.comfortable,
                color: tokens.divider.withValues(alpha: .65),
              ),
            actions[index],
          ],
        ],
      ),
    );
  }
}

Future<void> _copyDiscoveryFailure(String payload) => Clipboard.setData(ClipboardData(text: payload));

bool _repeatsSectionTitle(PluginDiscoveryComponent component, String? title) =>
    title != null && component is PluginDiscoverySectionComponent && component.title == title;

bool _neverInBookshelf(PluginContentSummary _) => false;

class _DiscoveryComponentRenderer extends StatelessWidget {
  const _DiscoveryComponentRenderer({
    required this.pluginId,
    required this.component,
    required this.onTabSelected,
    required this.onFilterDialogSelected,
    required this.onCategorySelected,
    required this.onContentPressed,
    required this.onLoadMore,
    required this.loadingCollectionId,
    required this.isInBookshelf,
    this.hideSectionTitle = false,
    super.key,
  });

  final String pluginId;
  final PluginDiscoveryComponent component;
  final ValueChanged<String> onTabSelected;
  final ValueChanged<String> onFilterDialogSelected;
  final ValueChanged<String> onCategorySelected;
  final ValueChanged<PluginContentSummary> onContentPressed;
  final ValueChanged<PluginDiscoveryContentCollectionComponent> onLoadMore;
  final String? loadingCollectionId;
  final bool Function(PluginContentSummary content) isInBookshelf;
  final bool hideSectionTitle;

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: ValueKey<String>('runtime-discovery-component-${component.id}'),
    child: switch (component) {
      PluginDiscoveryFiltersComponent filters => DiscoveryFilters(
        component: filters,
        pluginId: pluginId,
        onSelected: onTabSelected,
        onDialogSelected: onFilterDialogSelected,
      ),
      PluginDiscoveryTabsComponent(:final tabs, :final selectedTabId) => _TabsComponent(
        component: PluginDiscoveryTabsComponent(id: component.id, tabs: tabs, selectedTabId: selectedTabId),
        onSelected: onTabSelected,
      ),
      PluginDiscoverySectionComponent section when !hideSectionTitle && DiscoveryActionSection.supports(section) => DiscoveryActionSection(
        key: ValueKey((pluginId, section.id)),
        pluginId: pluginId,
        section: section,
      ),
      PluginDiscoverySectionComponent(:final title, :final subtitle, :final children, :final icon) => _SectionComponent(
        component: PluginDiscoverySectionComponent(id: component.id, title: title, subtitle: subtitle, children: children, icon: icon),
        hideTitle: hideSectionTitle,
        child: _ChildrenComponent(children: children, renderer: this),
      ),
      PluginDiscoveryGroupComponent(:final layout, :final children) => _GroupComponent(
        component: PluginDiscoveryGroupComponent(id: component.id, layout: layout, children: children),
        renderer: this,
      ),
      PluginDiscoveryContentCollectionComponent(:final layout, :final items, :final continuation) => _ContentCollection(
        component: PluginDiscoveryContentCollectionComponent(id: component.id, layout: layout, items: items, continuation: continuation),
        onContentPressed: onContentPressed,
        onLoadMore: onLoadMore,
        isLoading: loadingCollectionId == component.id,
        isInBookshelf: isInBookshelf,
      ),
      PluginDiscoveryCategoryCollectionComponent(:final layout, :final categories) => _CategoryCollection(
        component: PluginDiscoveryCategoryCollectionComponent(id: component.id, layout: layout, categories: categories),
        onSelected: onCategorySelected,
      ),
      PluginDiscoveryFormDialogComponent form => DiscoveryFormDialog(
        key: ValueKey('$pluginId-${form.id}'),
        pluginId: pluginId,
        component: form,
      ),
      PluginDiscoverySearchInputComponent input => DiscoverySearchInput(
        key: ValueKey('$pluginId-${input.id}'),
        pluginId: pluginId,
        component: input,
        onContentPressed: onContentPressed,
        isInBookshelf: isInBookshelf,
      ),
      PluginDiscoveryTextComponent(:final text) => Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText),
      ),
      PluginDiscoveryProfileCardComponent profile => DiscoveryProfileCard(profile: profile),
      PluginDiscoveryDividerComponent() => const Divider(),
    },
  );
}

class _ChildrenComponent extends StatelessWidget {
  const _ChildrenComponent({required this.children, required this.renderer});

  final List<PluginDiscoveryComponent> children;
  final _DiscoveryComponentRenderer renderer;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: _discoveryBlocks(
      children,
      renderer.pluginId,
      AppSpacing.discoveryComponentGap,
      (index) => _DiscoveryComponentRenderer(
        key: ValueKey(children[index].id),
        pluginId: renderer.pluginId,
        component: children[index],
        onTabSelected: renderer.onTabSelected,
        onFilterDialogSelected: renderer.onFilterDialogSelected,
        onCategorySelected: renderer.onCategorySelected,
        onContentPressed: renderer.onContentPressed,
        onLoadMore: renderer.onLoadMore,
        loadingCollectionId: renderer.loadingCollectionId,
        isInBookshelf: renderer.isInBookshelf,
        hideSectionTitle: false,
      ),
    ).toList(growable: false),
  );
}

class _TabsComponent extends StatelessWidget {
  const _TabsComponent({required this.component, required this.onSelected});

  final PluginDiscoveryTabsComponent component;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const Key('runtime-discovery-tabs'),
    height: TvModeScope.isEnabled(context)
        ? MediaQuery.textScalerOf(context).scale(Theme.of(context).textTheme.bodyMedium?.fontSize ?? 16) * 1.5 + 32
        : AppSpacing.minimumTouchTarget,
    child: TvModeScope.isEnabled(context)
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final tab in component.tabs)
                  Padding(
                    key: ValueKey(tab.id),
                    padding: const EdgeInsets.only(right: AppSpacing.compact),
                    child: DiscoveryComponentChip(
                      key: ValueKey<String>('runtime-discovery-tab-${tab.id}'),
                      icon: tab.icon == null ? null : discoverySemanticIcon(tab.icon),
                      label: tab.label,
                      selected: tab.id == component.selectedTabId,
                      onPressed: () => onSelected(tab.target),
                    ),
                  ),
              ],
            ),
          )
        : ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: component.tabs.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.compact),
            itemBuilder: (_, index) {
              final tab = component.tabs[index];
              return DiscoveryComponentChip(
                key: ValueKey<String>('runtime-discovery-tab-${tab.id}'),
                icon: tab.icon == null ? null : discoverySemanticIcon(tab.icon),
                label: tab.label,
                selected: tab.id == component.selectedTabId,
                onPressed: () => onSelected(tab.target),
              );
            },
          ),
  );
}

class _SectionComponent extends StatelessWidget {
  const _SectionComponent({required this.component, required this.child, required this.hideTitle});

  final PluginDiscoverySectionComponent component;
  final Widget child;
  final bool hideTitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final hasActions = component.children.any((c) => c is PluginDiscoveryFormDialogComponent);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (!hideTitle)
          Semantics(
            header: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (component.icon != null) ...<Widget>[
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.unit / 2),
                    child: Icon(discoverySemanticIcon(component.icon), size: 20, color: tokens.accent),
                  ),
                  const SizedBox(width: AppSpacing.compact),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        component.title,
                        key: ValueKey<String>('runtime-discovery-section-title-${component.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: hasActions
                            ? theme.textTheme.titleMedium
                            : theme.textTheme.titleLarge?.copyWith(color: theme.colorScheme.onSurface),
                      ),
                      if (component.subtitle != null) ...<Widget>[
                        const SizedBox(height: AppSpacing.unit),
                        Text(
                          component.subtitle!,
                          key: ValueKey<String>('runtime-discovery-section-subtitle-${component.id}'),
                          maxLines: hasActions ? null : 2,
                          overflow: hasActions ? null : TextOverflow.ellipsis,
                          style: (hasActions ? theme.textTheme.bodyMedium : theme.textTheme.bodySmall)?.copyWith(color: tokens.mutedText),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          )
        else if (component.subtitle != null)
          Text(
            component.subtitle!,
            key: ValueKey<String>('runtime-discovery-section-subtitle-${component.id}'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
          ),
        if (!hideTitle || component.subtitle != null)
          SizedBox(height: hasActions ? AppSpacing.compact : AppSpacing.discoverySectionContentGap),
        child,
      ],
    );
  }
}

class _GroupComponent extends StatelessWidget {
  const _GroupComponent({required this.component, required this.renderer});

  final PluginDiscoveryGroupComponent component;
  final _DiscoveryComponentRenderer renderer;

  @override
  Widget build(BuildContext context) {
    final children = component.children
        .map(
          (child) => _DiscoveryComponentRenderer(
            key: ValueKey(child.id),
            pluginId: renderer.pluginId,
            component: child,
            onTabSelected: renderer.onTabSelected,
            onFilterDialogSelected: renderer.onFilterDialogSelected,
            onCategorySelected: renderer.onCategorySelected,
            onContentPressed: renderer.onContentPressed,
            onLoadMore: renderer.onLoadMore,
            loadingCollectionId: renderer.loadingCollectionId,
            isInBookshelf: renderer.isInBookshelf,
            hideSectionTitle: renderer.hideSectionTitle,
          ),
        )
        .toList(growable: false);
    return switch (component.layout) {
      PluginDiscoveryGroupLayout.vertical => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (var index = 0; index < children.length; index++) ...<Widget>[
            children[index],
            if (index != children.length - 1) const SizedBox(height: AppSpacing.discoverySectionSpacing),
          ],
        ],
      ),
      PluginDiscoveryGroupLayout.horizontal => ScrollConfiguration(
        behavior: discoveryDragScrollBehavior(context),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children
                .map(
                  (child) => Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.discoveryComponentGap),
                    child: SizedBox(width: AppSpacing.discoveryGroupCardWidth, child: child),
                  ),
                )
                .toList(growable: false),
          ),
        ),
      ),
      PluginDiscoveryGroupLayout.grid => LayoutBuilder(
        builder: (context, constraints) {
          final columnCount = constraints.maxWidth >= AppSpacing.compactLayoutBreakpoint ? 2 : 1;
          final width = (constraints.maxWidth - AppSpacing.discoveryComponentGap * (columnCount - 1)) / columnCount;
          return Wrap(
            spacing: AppSpacing.discoveryComponentGap,
            runSpacing: AppSpacing.discoveryComponentGap,
            children: children.map((child) => SizedBox(width: width, child: child)).toList(growable: false),
          );
        },
      ),
    };
  }
}

class _ContentCollection extends StatelessWidget {
  const _ContentCollection({
    required this.component,
    required this.onContentPressed,
    required this.onLoadMore,
    required this.isLoading,
    required this.isInBookshelf,
  });

  final PluginDiscoveryContentCollectionComponent component;
  final ValueChanged<PluginContentSummary> onContentPressed;
  final ValueChanged<PluginDiscoveryContentCollectionComponent> onLoadMore;
  final bool isLoading;
  final bool Function(PluginContentSummary content) isInBookshelf;

  @override
  Widget build(BuildContext context) {
    final heroItems = component.items.map(_heroData).toList(growable: false);
    final coverOrientations = component.items.map((item) => item.content.coverOrientation).toSet();
    final hasMixedCoverOrientations = coverOrientations.length > 1;
    final isLandscapeCollection = coverOrientations.length == 1 && coverOrientations.single == PluginCoverOrientation.landscape;
    final isSquareCollection = coverOrientations.length == 1 && coverOrientations.single == PluginCoverOrientation.square;
    final cards = component.items
        .map(
          (item) => DiscoveryContentListItem(
            item: item,
            variant: _coverVariant(item.content.id),
            onPressed: () => onContentPressed(item.content),
            keyPrefix: 'runtime-discovery-item',
            showRank: component.layout == PluginDiscoveryContentLayout.ranking || item.rank != null,
            isInBookshelf: isInBookshelf(item.content),
          ),
        )
        .toList(growable: false);
    final body = hasMixedCoverOrientations
        ? Column(children: cards)
        : switch (component.layout) {
            PluginDiscoveryContentLayout.featured =>
              isLandscapeCollection
                  ? DiscoveryLandscapeCoverGrid(items: component.items, onPressed: onContentPressed, isInBookshelf: isInBookshelf)
                  : Column(
                      children: <Widget>[
                        if (component.items.isNotEmpty)
                          DiscoveryHeroCard(
                            data: _heroData(component.items.first),
                            onPressed: () => onContentPressed(component.items.first.content),
                          ),
                        ...cards.skip(1),
                      ],
                    ),
            PluginDiscoveryContentLayout.carousel =>
              isLandscapeCollection
                  ? DiscoveryLandscapeCoverShelf(items: component.items, onPressed: onContentPressed, isInBookshelf: isInBookshelf)
                  : DiscoveryCarouselBooks(
                      books: heroItems,
                      onBookPressed: (book) {
                        final index = heroItems.indexOf(book);
                        if (index >= 0) onContentPressed(component.items[index].content);
                      },
                    ),
            PluginDiscoveryContentLayout.coverGrid =>
              isLandscapeCollection
                  ? DiscoveryLandscapeCoverGrid(items: component.items, onPressed: onContentPressed, isInBookshelf: isInBookshelf)
                  : DiscoveryCoverGrid(items: component.items, onPressed: onContentPressed, isInBookshelf: isInBookshelf),
            PluginDiscoveryContentLayout.shelf =>
              isLandscapeCollection
                  ? DiscoveryLandscapeCoverShelf(items: component.items, onPressed: onContentPressed, isInBookshelf: isInBookshelf)
                  : DiscoveryBookShelf(
                      items: component.items,
                      onPressed: onContentPressed,
                      isInBookshelf: isInBookshelf,
                      coverHeightRatio: isSquareCollection ? 1 : AppSpacing.discoveryCoverAspectRatio,
                    ),
            PluginDiscoveryContentLayout.compact || PluginDiscoveryContentLayout.ranking => DiscoveryCompactBookList(
              items: component.items,
              onPressed: onContentPressed,
              isInBookshelf: isInBookshelf,
              showRanks: component.layout == PluginDiscoveryContentLayout.ranking || component.items.any((item) => item.rank != null),
            ),
            PluginDiscoveryContentLayout.list => Column(children: cards),
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (component.items.isEmpty)
          Padding(
            key: ValueKey('runtime-discovery-empty-collection-${component.id}'),
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.regular),
            child: Text(
              component.continuation == null ? '当前列表暂无内容' : '当前页暂无内容，可以继续加载',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText),
            ),
          )
        else
          body,
        if (component.continuation != null) ...<Widget>[
          const SizedBox(height: AppSpacing.discoveryComponentGap),
          if (TvModeScope.isEnabled(context))
            DiscoveryTvPaginationFooter(collection: component)
          else
            OutlinedButton(
              key: ValueKey<String>('runtime-discovery-load-more-${component.id}'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(AppSpacing.discoveryLoadMoreHeight),
                shape: const RoundedRectangleBorder(borderRadius: AppRadii.discoveryButton),
              ),
              onPressed: isLoading ? null : () => onLoadMore(component),
              child: Text(isLoading ? '正在加载' : '加载更多'),
            ),
        ],
      ],
    );
  }
}

class _CategoryCollection extends StatelessWidget {
  const _CategoryCollection({required this.component, required this.onSelected});

  final PluginDiscoveryCategoryCollectionComponent component;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return DiscoveryCategoryCollection(categories: component.categories, layout: component.layout, onSelected: onSelected);
  }
}

DiscoveryHeroViewData _heroData(PluginDiscoveryContentItem item) => DiscoveryHeroViewData(
  title: item.content.title,
  category: item.content.categories.firstOrNull,
  description: item.recommendation ?? item.content.description,
  metadata: item.content.author,
  coverVariant: _coverVariant(item.content.id),
  coverOrientation: item.content.coverOrientation,
  coverBytes: item.content.coverBytes,
  remoteContentId: item.content.id,
  coverUrl: item.content.coverUrl,
  heat: item.metric == null ? null : '${item.metric!.label} ${item.metric!.value}',
);

String? _nestedPageTitle(List<PluginDiscoveryComponent> components) {
  for (final component in components) {
    final title = switch (component) {
      PluginDiscoverySectionComponent(:final title) => title,
      PluginDiscoveryGroupComponent(:final children) => _nestedPageTitle(children),
      _ => null,
    };
    if (title != null && title.trim().isNotEmpty) return title;
  }
  return null;
}

extension on List<String> {
  String? get firstOrNull => isEmpty ? null : first;
}

DiscoveryCoverVariant _coverVariant(String id) {
  final checksum = id.codeUnits.fold<int>(0, (value, unit) => value + unit);
  return DiscoveryCoverVariant.values[checksum % DiscoveryCoverVariant.values.length];
}
