/// 局域网 App 版本发现、制品描述和升级判定模型。
///
/// 职责：
/// - 只暴露可展示的版本、目标平台和经校验的制品元数据。
/// - 统一普通升级与显式强制安装的版本判定。
///
/// 注意：
/// - Windows 与 Android 制品不可交叉安装；Windows Debug 可额外提供工程内的 release APK。
/// - 路径、配对密钥和下载地址都不进入跨设备模型。
library;

import 'dart:ffi' show Abi;

import 'package:flutter/foundation.dart';

const int appUpdateMaxPackageBytes = 1536 * 1024 * 1024;

/// 本机进程对应的发布架构。未知架构只请求通用包，不能据此推断本机 APK 包含哪些库。
String? androidUpdateAbi() => switch (Abi.current()) {
  Abi.androidArm64 => 'arm64-v8a',
  Abi.androidArm => 'armeabi-v7a',
  _ => null,
};

const appUpdateAbiMismatchMessage = '安装包与本机架构不匹配。请在本机「关于」中检查更新，或让对方发送 Android 通用包。';

enum AppUpdatePlatform {
  android,
  windows,
  macos,
  unknown;

  static AppUpdatePlatform parse(Object? value) => switch (value) {
    'android' => AppUpdatePlatform.android,
    'windows' => AppUpdatePlatform.windows,
    'macos' => AppUpdatePlatform.macos,
    _ => AppUpdatePlatform.unknown,
  };
}

@immutable
final class AppVersionInfo {
  const AppVersionInfo({required this.platform, required this.version, required this.buildNumber});

  final AppUpdatePlatform platform;
  final String version;
  final int buildNumber;

  String get displayVersion => buildNumber > 0 ? '$version ($buildNumber)' : version;

  Map<String, Object?> toJson() => <String, Object?>{'platform': platform.name, 'version': version, 'buildNumber': buildNumber};

  factory AppVersionInfo.fromJson(Map<String, Object?> json) {
    final platform = AppUpdatePlatform.parse(json['platform']);
    final version = json['version'];
    final buildNumber = json['buildNumber'];
    if (platform == AppUpdatePlatform.unknown ||
        version is! String ||
        version.trim().isEmpty ||
        version.length > 128 ||
        buildNumber is! int ||
        buildNumber < 0 ||
        buildNumber > 2147483647) {
      throw const FormatException('invalid_app_version');
    }
    return AppVersionInfo(platform: platform, version: version.trim(), buildNumber: buildNumber);
  }
}

@immutable
final class AppPackageOffer {
  const AppPackageOffer({required this.version, required this.available, this.reason, this.apkAbi});

  final AppVersionInfo version;
  final bool available;
  final String? reason;

  /// 仅单架构 APK 声明。旧端没有该字段，接收后仍需验证文件里的实际架构。
  final String? apkAbi;

  bool supportsReceiver(Object? androidAbi) => apkAbi == null || apkAbi == androidAbi;

  Map<String, Object?> toJson() => <String, Object?>{
    ...version.toJson(),
    'available': available,
    if (reason != null) 'reason': reason,
    if (apkAbi != null) 'apkAbi': apkAbi,
  };

  factory AppPackageOffer.fromJson(Map<String, Object?> json) {
    final available = json['available'];
    final reason = json['reason'];
    if (available is! bool || (reason != null && (reason is! String || reason.length > 128))) {
      throw const FormatException('invalid_app_offer');
    }
    final version = AppVersionInfo.fromJson(json);
    final abi = json['apkAbi'];
    if (abi != null && (version.platform != AppUpdatePlatform.android || (abi != 'arm64-v8a' && abi != 'armeabi-v7a'))) {
      return AppPackageOffer(version: version, available: false, reason: 'app_update_abi_mismatch');
    }
    return AppPackageOffer(version: version, available: available, reason: reason as String?, apkAbi: abi as String?);
  }
}

@immutable
final class AppPackageDescriptor {
  const AppPackageDescriptor({required this.version, required this.bytes, required this.checksum, required this.fileName});

  final AppVersionInfo version;
  final int bytes;
  final String checksum;
  final String fileName;

  Map<String, Object?> toJson() => <String, Object?>{...version.toJson(), 'bytes': bytes, 'checksum': checksum, 'fileName': fileName};

  factory AppPackageDescriptor.fromJson(Map<String, Object?> json) {
    final bytes = json['bytes'];
    final checksum = json['checksum'];
    final fileName = json['fileName'];
    if (bytes is! int ||
        bytes <= 0 ||
        bytes > appUpdateMaxPackageBytes ||
        checksum is! String ||
        !RegExp(r'^[a-f0-9]{8}$').hasMatch(checksum) ||
        fileName is! String ||
        fileName.isEmpty ||
        fileName.length > 128 ||
        fileName.contains('/') ||
        fileName.contains(r'\')) {
      throw const FormatException('invalid_app_package');
    }
    return AppPackageDescriptor(version: AppVersionInfo.fromJson(json), bytes: bytes, checksum: checksum, fileName: fileName);
  }
}

bool isRemoteAppUpgrade(AppVersionInfo remote, AppVersionInfo local) {
  if (remote.platform != local.platform) return false;
  final versionComparison = _compareVersion(remote.version, local.version);
  return versionComparison > 0 || (versionComparison == 0 && remote.buildNumber > local.buildNumber);
}

int _compareVersion(String left, String right) {
  final leftParts = left.split(RegExp(r'[.+-]'));
  final rightParts = right.split(RegExp(r'[.+-]'));
  final count = leftParts.length > rightParts.length ? leftParts.length : rightParts.length;
  for (var index = 0; index < count; index++) {
    final a = index < leftParts.length ? leftParts[index] : '0';
    final b = index < rightParts.length ? rightParts[index] : '0';
    final aNumber = int.tryParse(a);
    final bNumber = int.tryParse(b);
    final comparison = aNumber != null && bNumber != null ? aNumber.compareTo(bNumber) : a.compareTo(b);
    if (comparison != 0) return comparison;
  }
  return 0;
}
