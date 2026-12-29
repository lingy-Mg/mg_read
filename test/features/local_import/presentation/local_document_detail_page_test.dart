/// Exercises the real metadata dialog and the local library without a platform file picker.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/local_import/application/local_import_controller.dart';
import 'package:mg_read/features/local_import/presentation/local_document_detail_page.dart';

void main() {
  testWidgets('cancel keeps the original title through the dialog exit transition', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    final root = (await tester.runAsync(() => Directory.systemTemp.createTemp('mgread-book-')))!;
    addTearDown(() => root.delete(recursive: true));
    final library = (await tester.runAsync(() => ContentLibrary.open(dataRoot: root)))!;
    addTearDown(library.close);
    final bytes = utf8.encode('第一章 出发\n回家的路。');
    final id = (await tester.runAsync(() async {
      final job = await library.prepareLocalImport(
        LocalImportInput(fileName: '海岸.txt', bytes: bytes.length, openRead: () => Stream.value(bytes)),
      );
      return (await library.commitLocalImport(job.id)).itemId!;
    }))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localContentLibraryProvider.overrideWithValue(() async => library)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: LocalDocumentDetailPage(itemId: id.value, importPageBuilder: (_) => const SizedBox.shrink()),
        ),
      ),
    );
    final edit = find.text('编辑书名和作者');
    // The database uses real asynchronous I/O outside the widget clock.
    for (var i = 0; i < 100 && edit.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('${bytes.length} B'), findsOneWidget);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final fields = find.byType(EditableText);
    expect(tester.getTopLeft(fields.last).dy, greaterThan(tester.getBottomLeft(fields.first).dy));
    await tester.enterText(fields.first, '临时书名');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('编辑书籍信息'), findsNothing);
    expect(find.text('临时书名'), findsNothing);
    expect(find.text('海岸'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
