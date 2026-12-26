/// 只向移动端底栏投影当前源的入口。切换来源后旧页面不再拥有导航权。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_navigation_extras.dart';
import '../application/source_account.dart';

IconData accountIcon(String icon) => switch (icon) {
  'star' => Icons.star_outline_rounded,
  'history' => Icons.history_rounded,
  'book' => Icons.menu_book_rounded,
  'audio' => Icons.headphones_rounded,
  'video' => Icons.movie_outlined,
  _ => Icons.library_books_outlined,
};

void openAccountDestination(BuildContext context, String source, String id) {
  final path = '/source-account/${Uri.encodeComponent(source)}/${Uri.encodeComponent(id)}';
  if (AccountShortcut.isChild(id)) {
    context.push<void>(path);
  } else {
    context.go(path);
  }
}

class SourceAccountNavigation extends ConsumerWidget {
  const SourceAccountNavigation({required this.child, this.selectedId, this.selectedSource, super.key});
  final Widget child;
  final String? selectedSource;
  final String? selectedId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(sourceAccountProvider);
    if (account == null) return AppNavigationExtras(items: const [], child: child);
    final source = account.source;
    AppNavigationExtra project(PluginAccountDestination item) => AppNavigationExtra(
      id: '${source.id}-${item.id}',
      label: item.label,
      icon: accountIcon(item.icon),
      before: item.beforeDiscover ? AppNavigationDestination.discover : AppNavigationDestination.profile,
      selected: selectedSource == source.id && selectedId == item.id,
      onTap: () {
        if (selectedSource == source.id && selectedId == item.id) return;
        if (identical(ref.read(sourceAccountProvider)?.source, source)) openAccountDestination(context, source.id, item.id);
      },
    );
    return AppNavigationExtras(items: account.destinations.map(project).toList(growable: false), child: child);
  }
}
