import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/profile/domain/profile_identity.dart';
import 'package:mg_read/features/profile/presentation/edit_profile_page.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

import '../../../core/settings/settings_testkit.dart';

void main() {
  testWidgets('failed persistence reveals the error and leaves the draft available to retry', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 360);
    addTearDown(tester.view.reset);
    final store = FakeSettingsStore();
    final settings = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    var saves = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(settings)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: EditProfilePage(onBackRequested: () => saves++),
        ),
      ),
    );
    await tester.enterText(find.byKey(const Key('edit-profile-display-name')), '新昵称');
    store.failWrites = 4;
    final save = find.byKey(const Key('edit-profile-save'));
    await tester.tap(save);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.text('资料保存失败，请稍后重试。').hitTestable(), findsOneWidget);
    expect(saves, 0);
    store.failWrites = 0;
    await tester.tap(save);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(saves, 1);
    expect(ProfileIdentity.fromSettingValue(settings.get(AppSettingKeys.profileIdentity)).displayName, '新昵称');
  });

  testWidgets('opens a saved profile directly and keeps the draft across a short keyboard viewport', (tester) async {
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    const identity = ProfileIdentity(displayName: '纸间旅人', motto: '写在下一页');
    await settings.set(AppSettingKeys.profileIdentity, identity.toSettingValue());
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 320);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(settings)],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: EditProfilePage(onBackRequested: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    EditableText editor(String key) =>
        tester.widget<EditableText>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(EditableText)));
    expect(editor('edit-profile-display-name').controller.text, identity.displayName);
    expect(editor('edit-profile-motto').controller.text, identity.motto);
    final name = find.byKey(const Key('edit-profile-display-name'));
    await tester.enterText(name, ' ');
    await tester.enterText(find.byKey(const Key('edit-profile-motto')), '草稿');
    tester.view.viewInsets = const FakeViewPadding(bottom: 216);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('edit-profile-save')));
    await tester.pumpAndSettle();
    expect(editor('edit-profile-display-name').focusNode.hasFocus, isTrue);
    expect(editor('edit-profile-motto').controller.text, '草稿');
    expect(find.text('昵称不能为空'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV keyboard save waits for the IME to finish and preserves form validation', (tester) async {
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    var saves = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(settings)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TvModeScope(
            enabled: true,
            onChanged: (_) {},
            child: EditProfilePage(onBackRequested: () => saves++),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> save() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    final name = find.byKey(const Key('edit-profile-display-name'));
    await tester.enterText(name, '   ');
    await save();
    expect(find.text('昵称不能为空'), findsOneWidget);
    await tester.showKeyboard(name);
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: 'zi', composing: TextRange(start: 0, end: 2)));
    await tester.pump();
    await save();
    expect(saves, 0);
    await tester.enterText(name, '子夜');
    await save();
    expect(saves, 1);
    expect(ProfileIdentity.fromSettingValue(settings.get(AppSettingKeys.profileIdentity)).displayName, '子夜');
  });

  testWidgets('TV editor moves from IME Done to Save and reveals the first invalid field on remote OK', (tester) async {
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    var saves = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(settings)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TvModeScope(
            enabled: true,
            onChanged: (_) {},
            child: EditProfilePage(onBackRequested: () => saves++),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final name = find.byKey(const Key('edit-profile-display-name'));
    final motto = find.byKey(const Key('edit-profile-motto'));
    await tester.enterText(name, ' ');
    await tester.enterText(motto, '读一本书');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.text('保存资料'))).hasFocus, isTrue);
    expect(saves, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(saves, 0);
    expect(find.text('昵称不能为空'), findsOneWidget);
    final editor = find.descendant(of: name, matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
    expect(editor.hitTestable(), findsOneWidget);
  });

  testWidgets('loads, edits, and durably saves the local profile', (WidgetTester tester) async {
    final store = FakeSettingsStore();
    final settings = AppSettingsManager(
      store: store,
      registry: AppSettingKeys.registry,
      policy: const SettingsPersistencePolicy(debounce: Duration.zero),
    );
    await settings.initialize();
    addTearDown(settings.close);
    var backRequests = 0;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(settings)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: EditProfilePage(onBackRequested: () => backRequests++),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('仅当前设备可见'), findsOneWidget);
    final preview = find.byKey(const Key('edit-profile-local-header'));
    expect(find.descendant(of: preview, matching: find.text('书海行者')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('edit-profile-display-name')), '纸间旅人');
    await tester.enterText(find.byKey(const Key('edit-profile-motto')), '在每一页里遇见新的世界。');
    await tester.pump();
    expect(find.descendant(of: preview, matching: find.text('纸间旅人')), findsOneWidget);
    expect(find.descendant(of: preview, matching: find.text('在每一页里遇见新的世界。')), findsOneWidget);
    await tester.tap(find.byKey(const Key('edit-profile-save')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(backRequests, 1);
    expect(
      ProfileIdentity.fromSettingValue(settings.get(AppSettingKeys.profileIdentity)),
      const ProfileIdentity(displayName: '纸间旅人', motto: '在每一页里遇见新的世界。'),
    );
    expect(store.documents[AppSettingKeys.profileDocument.kind], isNotNull);
  });

  testWidgets('keeps the page open when required fields are blank', (WidgetTester tester) async {
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    var backRequests = 0;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(settings)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: EditProfilePage(onBackRequested: () => backRequests++),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('edit-profile-display-name')), '   ');
    await tester.tap(find.byKey(const Key('edit-profile-save')));
    await tester.pump();

    expect(find.text('昵称不能为空'), findsOneWidget);
    expect(backRequests, 0);
  });
}
