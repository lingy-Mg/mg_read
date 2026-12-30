/// 软键盘压缩内容后，加载说明和静态等待标记都能完整显示。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/widgets/app_loading_state.dart';

void main() {
  testWidgets('loading remains readable above the keyboard at double text size', (tester) async {
    tester.view.physicalSize = const Size(500, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const progress = Key('progress');
    const message = '正在读取数据源信息。';
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const MediaQuery(
          data: MediaQueryData(
            size: Size(500, 320),
            viewInsets: EdgeInsets.only(bottom: 212),
            textScaler: TextScaler.linear(2),
            disableAnimations: true,
          ),
          child: Scaffold(
            body: AppLoadingState(label: '正在加载数据源详情', message: message, progressKey: progress),
          ),
        ),
      ),
    );
    expect(tester.getRect(find.byKey(progress)).top, greaterThanOrEqualTo(0));
    expect(tester.getRect(find.text(message)).bottom, lessThanOrEqualTo(108));
    expect(tester.takeException(), isNull);
  });
}
