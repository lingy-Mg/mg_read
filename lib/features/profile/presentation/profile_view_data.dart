import 'package:flutter/foundation.dart';

import 'package:mg_read/features/profile/domain/profile_reading_stats.dart';
import 'package:mg_read/features/profile/domain/profile_identity.dart';

/// 个人概览只展示本地资料和阅读统计。数据尚未载入时不能用示例值代替。
@immutable
final class ProfileViewData {
  ProfileViewData(ProfileIdentity identity, ProfileReadingStats? totals, {bool hasSourceAccount = false})
    : displayName = identity.displayName,
      motto = identity.motto,
      stats = [
        ProfileStatViewData(label: '阅读时长', value: totals == null ? '--' : _readingDurationText(totals.totalReadingSeconds)),
        ProfileStatViewData(label: '阅读书籍', value: totals == null ? '--' : '${totals.readBookCount} 本'),
        ProfileStatViewData(label: hasSourceAccount ? '本地书架' : '书架收藏', value: totals == null ? '--' : '${totals.shelfBookCount} 本'),
      ];

  final String displayName;
  final String motto;
  final List<ProfileStatViewData> stats;
}

String _readingDurationText(int totalSeconds) {
  final duration = Duration(seconds: totalSeconds);
  if (duration.inHours > 0) return '${duration.inHours} 小时';
  return '${duration.inMinutes} 分钟';
}

/// One compact profile statistic shown in the summary card.
@immutable
final class ProfileStatViewData {
  /// Creates a text-only display statistic.
  const ProfileStatViewData({required this.label, required this.value}) : assert(label != ''), assert(value != '');

  final String label;
  final String value;
}

/// A single settings or about row in the profile presentation.
@immutable
final class ProfileSettingsItemViewData {
  /// Creates one display-ready settings row.
  const ProfileSettingsItemViewData({
    required this.id,
    required this.title,
    required this.description,
    required this.icon,
    this.trailingLabel,
    this.isAccentTrailingLabel = false,
  }) : assert(id != ''),
       assert(title != ''),
       assert(description != '');

  final String id;
  final String title;
  final String description;
  final ProfileSettingsIcon icon;
  final String? trailingLabel;
  final bool isAccentTrailingLabel;
}

/// Symbol choices that keep the profile data independent from Material UI.
enum ProfileSettingsIcon {
  reading,
  audio,
  video,
  sources,
  networkProxy,
  download,
  appearance,
  importExport,
  backup,
  diagnostics,
  about,
  feedback,
  devices,
  advanced,
  display,
  bookshelf,
  update,
  profile,
}
