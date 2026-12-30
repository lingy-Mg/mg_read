import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/local_import/application/local_import_controller.dart';
import 'package:mg_read/features/local_import/data/local_import_ingress.dart';
import 'package:mg_read/features/local_import/presentation/local_import_page.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('narrow TXT import keeps the draft and options across keyboard navigation, menu selection and dismissal', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    const id = '带有很长文件名的长篇小说第一部（全本珍藏版）';
    final controller = _QueueController()..stage(id, format: LocalDocumentFormat.txt);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localImportControllerProvider.overrideWith((_) => controller)],
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.85)),
            child: child!,
          ),
          home: const LocalImportPage(),
        ),
      ),
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, -560));
    await tester.pumpAndSettle();
    final fields = find.byType(EditableText);
    await tester.enterText(fields.first, '书名草稿');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(fields.last).focusNode.hasFocus, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final entry = find.text(label);
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
    }

    await tap('TXT 编码');
    await tap('GB18030 / GBK');
    expect(controller.options[id]?.encoding, 'gb18030');
    await tap('章节识别');
    await tap('中文章节');
    expect(controller.options[id]?.chapterRule, 'chinese');
    expect(controller.options[id]?.encoding, 'gb18030');
    await tap('TXT 编码');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.options[id]?.encoding, 'gb18030');
    expect(controller.metadataFor(id)?.title, '书名草稿');
    expect(tester.takeException(), isNull);
  });

  testWidgets('an unpreviewed pending import offers an explicit preview without discarding edits', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1200);
    addTearDown(tester.view.reset);
    final controller = _QueueController()..stage('甲');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localImportControllerProvider.overrideWith((_) => controller)],
        child: const MaterialApp(home: LocalImportPage()),
      ),
    );
    expect(controller.requested, isNull);
    await tester.enterText(find.byType(EditableText).first, '书名草稿');
    await tester.tap(find.text('加载预览'));
    await tester.pump();
    expect(controller.requested, '甲');
    expect(find.text('正文预览 1'), findsOneWidget);
    expect(find.text('书名草稿'), findsOneWidget);
    expect(find.text('加载预览'), findsNothing);
  });

  testWidgets('draft title and author follow their import when another job is inserted and the page reopens', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 2400);
    addTearDown(tester.view.reset);
    final controller = _QueueController()..stage('甲');
    final container = ProviderContainer(overrides: [localImportControllerProvider.overrideWith((_) => controller)]);
    addTearDown(container.dispose);
    final page = UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: LocalImportPage()),
    );
    await tester.pumpWidget(page);
    final fields = find.byType(EditableText);
    await tester.enterText(fields.first, '修改后的甲');
    await tester.enterText(fields.last, '作者甲');
    controller.stage('乙');
    await tester.pump();
    void checkFields() {
      expect(controller.jobs.map((job) => job.fileName), ['乙.txt', '甲.txt']);
      expect(tester.widgetList<EditableText>(fields).map((field) => field.controller.text), ['乙', '', '修改后的甲', '作者甲']);
    }

    checkFields();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(page);
    checkFields();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('shows file names delivered by a fake desktop open-with ingress', (tester) async {
    // Queue before the app controller subscribes to exercise launch-time
    // buffering; no file is read until the user starts the import.
    LocalImportIngress.instance.queuePaths(<String>[r'C:\fixtures\real-sample.txt']);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(localImportControllerProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: LocalImportPage()),
      ),
    );
    await tester.pump();

    expect(controller.selected, hasLength(1));
    expect(find.text('real-sample.txt'), findsOneWidget);
    expect(find.text('选择文件'), findsOneWidget);
    expect(find.text('导入所选（1）'), findsOneWidget);
  });
}

// Keep the real controller's draft ownership and notifications. No file I/O is
// needed to move a newly staged task to the head of the visible queue.
class _QueueController extends LocalImportController {
  _QueueController() : super(() => throw StateError('No library required'));

  @override
  Future<void> reload() async {}

  @override
  final List<LocalImportSnapshot> jobs = [];

  String? requested;

  @override
  Future<void> requestPreview(String id) async {
    requested = id;
    notifyListeners();
  }

  @override
  Map<String, List<String>> get previews => {
    ?requested: ['样本'],
  };

  @override
  final options = <String, LocalDocumentParseOptions>{};

  @override
  Future<void> setOptions(String id, LocalDocumentParseOptions value) async {
    options[id] = value;
    notifyListeners();
  }

  void stage(String name, {LocalDocumentFormat? format}) {
    jobs.insert(
      0,
      LocalImportSnapshot(
        id: name,
        fileName: '$name.txt',
        format: format,
        status: LocalImportStatus.awaitingConfirmation,
        updatedAt: DateTime.utc(2026),
      ),
    );
    notifyListeners();
  }
}
