/// 首页书架分区与状态筛选控件。
///
/// 职责：
/// - 在同一视觉节奏中呈现最近阅读、书架和状态筛选。
/// - 通过显式回调更新首页局部选择，不拥有书架数据。
///
/// 注意：
/// - 窄屏状态筛选保持单行横向滚动，不压缩或换行。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/library/presentation/library_home_view_data.dart';

/// Two-section navigation for recently updated and shelf views.
class LibrarySectionNavigation extends StatelessWidget {
  /// Creates the section control with an explicit selected value.
  const LibrarySectionNavigation({required this.selected, required this.onSelected, super.key});

  final LibraryHomeSection selected;
  final ValueChanged<LibraryHomeSection> onSelected;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return Stack(
      children: [
        Positioned.fill(
          top: AppSpacing.unit,
          bottom: AppSpacing.unit,
          child: DecoratedBox(
            decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.pill),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _SectionButton(label: '最近阅读', section: LibraryHomeSection.recentUpdates, selected: selected, onSelected: onSelected),
            _SectionButton(label: '书架', section: LibraryHomeSection.shelf, selected: selected, onSelected: onSelected),
          ],
        ),
      ],
    );
  }
}

class _SectionButton extends StatelessWidget {
  const _SectionButton({required this.label, required this.section, required this.selected, required this.onSelected});

  final String label;
  final LibraryHomeSection section;
  final LibraryHomeSection selected;
  final ValueChanged<LibraryHomeSection> onSelected;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final bool isSelected = section == selected;

    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: MotionMaterial(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => onSelected(section),
          borderRadius: AppRadii.pill,
          child: AnimatedContainer(
            duration: AppMotion.effectiveDuration(context, AppMotion.navigationSelection),
            margin: const EdgeInsets.symmetric(vertical: AppSpacing.compact, horizontal: AppSpacing.unit),
            constraints: const BoxConstraints(
              minWidth: AppSpacing.minimumTouchTarget - AppSpacing.compact,
              minHeight: AppSpacing.sectionControlHeight,
            ),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
            decoration: BoxDecoration(
              color: isSelected ? tokens.surface : Colors.transparent,
              borderRadius: AppRadii.pill,
              boxShadow: isSelected
                  ? <BoxShadow>[BoxShadow(color: tokens.shadow.withValues(alpha: 0.07), blurRadius: 2, offset: const Offset(0, 1))]
                  : null,
            ),
            child: Center(
              widthFactor: 1,
              child: ExcludeSemantics(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: isSelected ? AppTypography.medium : AppTypography.regular,
                    color: isSelected ? tokens.accent : tokens.mutedText,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Horizontally scrollable status filters with touch-safe hit targets.
class LibraryStatusFilterBar extends StatelessWidget {
  /// Creates the status filter control with a single selected filter.
  const LibraryStatusFilterBar({required this.selected, required this.onSelected, super.key});

  final LibraryStatusFilter selected;
  final ValueChanged<LibraryStatusFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '书籍状态筛选',
      child: ConstrainedBox(
        key: const Key('library-status-filter-bar'),
        constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (final LibraryStatusFilter filter in LibraryStatusFilter.values)
                        _FilterChip(filter: filter, selected: filter == selected, onSelected: onSelected),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.filter, required this.selected, required this.onSelected});

  final LibraryStatusFilter filter;
  final bool selected;
  final ValueChanged<LibraryStatusFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final String label = _labelFor(filter);

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      key: ValueKey<String>('library-filter-${filter.name}'),
      child: MotionMaterial(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => onSelected(filter),
          borderRadius: AppRadii.pill,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: AppSpacing.minimumTouchTarget, minHeight: AppSpacing.minimumTouchTarget),
            child: Center(
              widthFactor: 1,
              child: Ink(
                decoration: BoxDecoration(color: selected ? tokens.accentSoft : Colors.transparent, borderRadius: AppRadii.pill),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact, vertical: AppSpacing.unit),
                child: ExcludeSemantics(
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: selected ? AppTypography.medium : AppTypography.regular,
                      color: selected ? tokens.accent : tokens.mutedText,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _labelFor(LibraryStatusFilter filter) {
    return switch (filter) {
      LibraryStatusFilter.all => '全部',
      LibraryStatusFilter.ongoing => '连载',
      LibraryStatusFilter.completed => '完结',
      LibraryStatusFilter.local => '本地',
    };
  }
}
