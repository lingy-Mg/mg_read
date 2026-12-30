/// System brightness is a read-only hint. Unavailable displays have no value.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/src/platform/reader_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('github.com/aaassseee/screen_brightness');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final platform = MethodChannelReaderPlatform();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'reads the system setting without changing the application override',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final methods = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        return methods.length == 1 ? .37 : 0;
      });
      expect(await platform.readSystemBrightness(), .37);
      expect(await platform.readSystemBrightness(), 0);
      expect(methods, [
        'getSystemScreenBrightness',
        'getSystemScreenBrightness',
      ]);
    },
  );

  test(
    'missing and invalid readings remain unknown rather than forcing a value',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: '-11'),
      );
      expect(await platform.readSystemBrightness(), isNull);
      messenger.setMockMethodCallHandler(channel, (_) async => double.nan);
      expect(await platform.readSystemBrightness(), isNull);
      messenger.setMockMethodCallHandler(channel, null);
      expect(await platform.readSystemBrightness(), isNull);
    },
  );

  test('unsupported platforms skip the brightness channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async => ++calls);
    expect(await platform.readSystemBrightness(), isNull);
    expect(calls, 0);
  });
}
