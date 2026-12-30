/// 阅读记录和隐私书架共用的本页筛选。选择不写入首页偏好，最后一本移走时自动回到全部。
library;

import 'package:flutter/material.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/library/presentation/library_book_list_view_data.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';

class LibraryCollectionFilter extends StatefulWidget {
  const LibraryCollectionFilter({required this.books, required this.builder, super.key});

  final List<LibraryBookListItemViewData> books;
  final Widget Function(List<LibraryBookListItemViewData>) builder;

  @override
  State<LibraryCollectionFilter> createState() => _LibraryCollectionFilterState();
}

class _LibraryCollectionFilterState extends State<LibraryCollectionFilter> {
  ContentKind? _selected;

  @override
  void didUpdateWidget(LibraryCollectionFilter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selected != null && !widget.books.any((book) => book.contentKind == _selected)) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final kinds = {for (final book in widget.books) book.contentKind: book.contentKindLabel};
    final tokens = AppThemeTokens.of(context);
    final visible = _selected == null ? widget.books : widget.books.where((book) => book.contentKind == _selected).toList();
    Widget tab(ContentKind? kind, String label) {
      final selected = kind == _selected;
      return Expanded(
        child: Semantics(
          selected: selected,
          button: true,
          child: InkWell(
            key: ValueKey('collection-${kind?.name ?? 'all'}'),
            onTap: () {
              if (!selected) setState(() => _selected = kind);
            },
            borderRadius: AppRadii.control,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(height: AppSpacing.compact),
                  Text(label, style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: selected ? tokens.accent : tokens.mutedText)),
                  const SizedBox(height: AppSpacing.unit),
                  Container(
                    width: 18,
                    height: 2,
                    decoration: BoxDecoration(color: selected ? tokens.accent : Colors.transparent, borderRadius: AppRadii.pill),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        if (kinds.length > 1)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
            child: Row(
              children: [
                tab(null, '全部'),
                for (final kind in const [ContentKind.novel, ContentKind.manga, ContentKind.audio, ContentKind.video])
                  if (kinds[kind] case final label?) tab(kind, label),
              ],
            ),
          ),
        Expanded(
          child: KeyedSubtree(key: ValueKey(_selected), child: widget.builder(visible)),
        ),
      ],
    );
  }
}
