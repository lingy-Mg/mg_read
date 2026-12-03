/// Phone/TV network policy. Ethernet is valid for companion services while the
/// existing Android file-sync Wi-Fi policy remains independent. Profile
/// discovery checks the existing grant without prompting.
library;

import 'dart:io';
import 'package:flutter/services.dart';
import 'package:mg_read/features/lan_sync/data/lan_sync_transport.dart';

class CompanionNetwork {
  const CompanionNetwork();
  static const _channel = MethodChannel('mgread/network_environment');

  Future<void> setReceiverServiceActive(bool active) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setTvReceiverActive', {'active': active});
    } on PlatformException {
      // Android can reject a foreground-service start during a Home transition.
      // The visible activity retries on resume; its LAN listener stays usable.
    }
  }

  Future<bool> available() async {
    try {
      return (await addresses()).isNotEmpty;
    } on Object {
      return false;
    }
  }

  Future<bool> ensurePermission() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('requestLocalNetworkPermission') ?? false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> hasPermission() async => !Platform.isAndroid || await _channel.invokeMethod<bool>('hasLocalNetworkPermission') == true;

  Future<List<String>> addresses() async {
    if (!Platform.isAndroid) return eligibleLanSyncAddresses();
    return await _channel.invokeListMethod<String>('lanAddresses') ?? const [];
  }
}
