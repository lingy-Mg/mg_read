/// 书架书籍列表操作。
///
/// 职责：
/// - 描述由书架页面提供的单一书籍操作。
/// - 让菜单、侧滑面板和底部详情弹层共享同一操作身份。
///
/// 注意：
/// - 此类型只描述展示动作，不执行持久化或导航。
///
library;

import 'package:flutter/foundation.dart';

import 'package:mg_read/features/library/presentation/library_book_list_view_data.dart';

/// One explicit book-list action supplied by the owning library surface.
@immutable
final class LibraryBookListAction {
  const LibraryBookListAction({required this.id, required this.label, this.labelBuilder, this.menuLabel})
    : assert(id != ''),
      assert(label != '');

  final String id;
  final String label;
  final String Function(LibraryBookListItemViewData book)? labelBuilder;

  /// 菜单能展示完整操作，侧滑按钮保留短文案。未指定时沿用书籍当前状态对应的文案。
  final String? menuLabel;

  String labelFor(LibraryBookListItemViewData book) => labelBuilder?.call(book) ?? label;
}
