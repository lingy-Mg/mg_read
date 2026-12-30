/// 阅读器设置面板状态库。
///
/// 职责：
/// - 维护设置面板的页面切换、预览与提交状态。
/// - 将字体、自动阅读与返回正文动作回调给阅读器会话。
///
/// 注意：
/// - 不在 build() 中加载字体、访问宿主数据或写持久化。
/// - 进度条预览在关闭时只提交最新值，不能破坏设置面板的滚动锁定语义。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/contracts.dart';
import '../../api/models.dart';
import '../../core/auto_reading_coordinator.dart';
import '../../platform/reader_platform.dart';
import '../reader_body_text.dart';
import '../reader_strings.dart';
import '../reader_theme.dart';
import '../fonts/reader_font_catalog.dart';
import 'reader_settings_controls.dart';
import 'reader_settings_font_size_control.dart';
import 'reader_settings_tokens.dart';

part 'reader_settings_coordinator.dart';
part 'reader_settings_entry.dart';
part 'reader_settings_main_sections.dart';
part 'reader_settings_layout_preview.dart';
part 'reader_settings_subpage_sections.dart';
part 'reader_settings_typography.dart';

const double _fontSizeMin = 16;
const double _fontSizeMax = 32;
const List<ReaderThemePreset> _themeOrder = <ReaderThemePreset>[
  ReaderThemePreset.day,
  ReaderThemePreset.parchment,
  ReaderThemePreset.eyeCare,
  ReaderThemePreset.mistBlue,
  ReaderThemePreset.lavenderMist,
  ReaderThemePreset.roseTea,
  ReaderThemePreset.seaGlass,
  ReaderThemePreset.night,
  ReaderThemePreset.deepNight,
  ReaderThemePreset.charcoal,
  ReaderThemePreset.midnight,
  ReaderThemePreset.forestNight,
  ReaderThemePreset.oled,
];
