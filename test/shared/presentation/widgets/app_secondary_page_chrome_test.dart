/// 二级页面共享内容壳测试。
///
/// 职责：
/// - 验证统一顶部节奏与窄宽/宽屏内容边界。
///
/// 注意：
/// - 仅验证确定性的组件几何，不替代页面或设备验收。
///
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

void main() {
  testWidgets('a wide source picker and back action both remain reachable beside the title', (tester) async {
    await _setViewport(tester, const Size(320, 540));
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: AppSecondaryPageTopBar(
              title: '搜索',
              onBack: () => taps.add('back'),
              backButtonKey: const Key('back'),
              actions: [
                SizedBox(
                  width: 124,
                  child: TextButton(onPressed: () => taps.add('source'), child: const Text('来源')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final title = tester.getRect(find.text('搜索'));
    expect(title.right, lessThanOrEqualTo(tester.getRect(find.byType(TextButton)).left - AppSpacing.compact));
    expect(title.left, greaterThan(tester.getRect(find.byKey(const Key('back'))).right));
    await tester.tap(find.text('来源'));
    await tester.tap(find.byKey(const Key('back')));
    expect(taps, ['source', 'back']);
  });

  testWidgets('keeps a long scaled title between back and trailing actions', (tester) async {
    await _setViewport(tester, const Size(320, 640));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
          child: Scaffold(
            body: AppSecondaryPageTopBar(
              title: '很长的数据源与阅读偏好设置标题',
              onBack: () {},
              backButtonKey: const Key('long-title-back'),
              actions: [
                AppSecondaryPageIconButton(key: const Key('long-title-action'), label: '更多', icon: Icons.more_horiz, onPressed: () {}),
              ],
            ),
          ),
        ),
      ),
    );
    final title = find.text('很长的数据源与阅读偏好设置标题');
    expect(tester.getRect(title).left, greaterThanOrEqualTo(tester.getRect(find.byKey(const Key('long-title-back'))).right));
    expect(tester.getRect(title).right, lessThanOrEqualTo(tester.getRect(find.byKey(const Key('long-title-action'))).left));
    expect(tester.takeException(), isNull);
  });

  testWidgets('uses compact and wide secondary-page content widths', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 900));
    await tester.pumpWidget(_host());
    expect(tester.getRect(find.byKey(_contentKey)), const Rect.fromLTRB(0, 0, 390, 900));

    await _setViewport(tester, const Size(1280, 900));
    await tester.pump();
    expect(
      tester.getRect(find.byKey(_contentKey)),
      Rect.fromLTRB((1280 - AppSpacing.contentMaxWidth) / 2, 0, (1280 + AppSpacing.contentMaxWidth) / 2, 900),
    );
  });

  testWidgets('uses only the system inset on Android', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 900));
    await tester.pumpWidget(_host(topInset: 24));

    expect(tester.getRect(find.byKey(_contentKey)).top, 24);
  });

  testWidgets('TV secondary pages use wide displays while regular pages keep their reading width', (tester) async {
    await _setViewport(tester, const Size(1920, 1080));
    await tester.pumpWidget(_host());
    expect(tester.getSize(find.byKey(_contentKey)).width, AppSpacing.contentMaxWidth);
    await tester.pumpWidget(TvModeScope(enabled: true, onChanged: (_) {}, child: _host()));
    await tester.pumpAndSettle();
    final bounds = tester.getRect(find.byKey(_contentKey));
    expect(bounds.width, greaterThan(1500));
    expect(bounds.center.dx, closeTo(960, .01));
    await _setViewport(tester, const Size(3840, 2160));
    expect(tester.getSize(find.byKey(_contentKey)).width, inInclusiveRange(bounds.width, 1920));
  });

  testWidgets('retains the eight-dp rhythm outside Android', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 900));
    await tester.pumpWidget(_host(platform: TargetPlatform.windows, topInset: 24));

    expect(tester.getRect(find.byKey(_contentKey)).top, 24 + AppSpacing.pageHeaderTopPadding);
  });
}

const Key _contentKey = Key('secondary-page-content-test');

Widget _host({TargetPlatform platform = TargetPlatform.android, double topInset = 0}) => MaterialApp(
  theme: AppTheme.light().copyWith(platform: platform),
  builder: (BuildContext context, Widget? child) {
    final MediaQueryData mediaQuery = MediaQuery.of(context);
    return MediaQuery(
      data: mediaQuery.copyWith(
        padding: EdgeInsets.only(top: topInset),
        viewPadding: EdgeInsets.only(top: topInset),
      ),
      child: child ?? const SizedBox.shrink(),
    );
  },
  home: Scaffold(
    body: SafeArea(
      bottom: false,
      child: AppSecondaryPageContent(child: const SizedBox.expand(key: _contentKey)),
    ),
  ),
);

Future<void> _setViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pump();
}
