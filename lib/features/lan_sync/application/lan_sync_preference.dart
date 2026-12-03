/// 本机同步开关的持久化与实时通知，供配对、传输和页面共同使用。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/core/settings/settings.dart';

final lanSyncSettingsProvider = Provider<AppSettingsManager?>((ref) => null);
final lanSyncEnabledProvider = NotifierProvider<LanSyncPreference, bool>(LanSyncPreference.new);

final class LanSyncPreference extends Notifier<bool> {
  @override
  bool build() {
    const key = AppSettingKeys.lanSyncEnabled;
    final settings = ref.watch(lanSyncSettingsProvider);
    if (settings == null || !settings.supports(key)) return key.defaultValue;
    final subscription = settings.changes.listen((snapshot) => state = snapshot.get(key));
    ref.onDispose(() => unawaited(subscription.cancel()));
    return settings.get(key);
  }

  Future<void> setEnabled(bool enabled) async {
    final settings = ref.read(lanSyncSettingsProvider);
    const key = AppSettingKeys.lanSyncEnabled;
    if (settings != null && settings.supports(key)) await settings.set(key, enabled);
  }
}
