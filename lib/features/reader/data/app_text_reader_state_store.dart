/// 小说阅读偏好由应用设置统一管理，进度和书签由各入口按书籍或会话管理。
library;

import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/settings/settings.dart';

/// Shelf, local and discovery readers all use the same app settings snapshot.
abstract base class AppTextReaderStateStore implements TextReaderStateStore {
  AppTextReaderStateStore({this.settings});

  final AppSettingsManager? settings;

  // Standalone readers without an app settings manager keep changes in memory.
  TextReaderPreferences? _sessionPreferences;

  @override
  Future<TextReaderPreferences?> loadPreferences() async {
    final manager = settings;
    if (manager == null) return _sessionPreferences;
    final raw = manager.get(AppSettingKeys.readerPreferences);
    return raw.isEmpty ? null : _preferencesFromMap(raw);
  }

  @override
  Future<void> savePreferences(TextReaderPreferences preferences) async {
    final normalized = preferences.normalized();
    final manager = settings;
    if (manager == null) {
      _sessionPreferences = normalized;
      return;
    }
    await manager.set(AppSettingKeys.readerPreferences, _preferencesToMap(normalized));
    await manager.flush();
  }
}

Map<String, Object?> _preferencesToMap(TextReaderPreferences value) => <String, Object?>{
  'theme': value.theme.name,
  'lastNonNightTheme': value.lastNonNightTheme.name,
  'lastNightTheme': value.lastNightTheme.name,
  'background': value.background.name,
  'font': value.font.name,
  'customFontId': value.customFontId,
  'fontSize': value.fontSize,
  'fontWeight': value.fontWeight,
  'letterSpacing': value.letterSpacing,
  'lineHeight': value.lineHeight,
  'paragraphSpacing': value.paragraphSpacing,
  'firstLineIndent': value.firstLineIndent,
  'horizontalPadding': value.horizontalPadding,
  'topPadding': value.topPadding,
  'bottomPadding': value.bottomPadding,
  'brightness': value.brightness,
  'brightnessMode': value.brightnessMode.name,
  'navigationMode': value.navigationMode.name,
  'singleHandMode': value.singleHandMode,
  'pageTurnShortcuts': value.pageTurnShortcuts,
  'keepScreenOn': value.keepScreenOn,
  'pageAnimation': value.pageAnimation.name,
  'immersiveMode': value.immersiveMode,
  'showBookComments': value.showBookComments,
  'showChapterComments': value.showChapterComments,
  'showParagraphComments': value.showParagraphComments,
};

TextReaderPreferences _preferencesFromMap(Map<String, Object?> raw) {
  final defaults = TextReaderPreferences.defaults;
  T enumValue<T extends Enum>(List<T> values, Object? value, T fallback) {
    for (final candidate in values) {
      if (candidate.name == value) return candidate;
    }
    return fallback;
  }

  num number(String key, num fallback) => raw[key] is num ? raw[key]! as num : fallback;
  bool boolean(String key, bool fallback) => raw[key] is bool ? raw[key]! as bool : fallback;
  final customFontId = raw['customFontId'];
  return TextReaderPreferences(
    theme: enumValue(ReaderThemePreset.values, raw['theme'], defaults.theme),
    lastNonNightTheme: enumValue(ReaderThemePreset.values, raw['lastNonNightTheme'], defaults.lastNonNightTheme),
    lastNightTheme: enumValue(ReaderThemePreset.values, raw['lastNightTheme'], defaults.lastNightTheme),
    background: enumValue(ReaderBackgroundPreset.values, raw['background'], defaults.background),
    font: enumValue(ReaderFontPreset.values, raw['font'], defaults.font),
    customFontId: customFontId is String ? customFontId : null,
    fontSize: number('fontSize', defaults.fontSize).toDouble(),
    fontWeight: number('fontWeight', defaults.fontWeight).toInt(),
    letterSpacing: number('letterSpacing', defaults.letterSpacing).toDouble(),
    lineHeight: number('lineHeight', defaults.lineHeight).toDouble(),
    paragraphSpacing: number('paragraphSpacing', defaults.paragraphSpacing).toDouble(),
    firstLineIndent: number('firstLineIndent', defaults.firstLineIndent).toInt(),
    horizontalPadding: number('horizontalPadding', defaults.horizontalPadding).toDouble(),
    topPadding: number('topPadding', defaults.topPadding).toDouble(),
    bottomPadding: number('bottomPadding', defaults.bottomPadding).toDouble(),
    brightness: number('brightness', defaults.brightness).toDouble(),
    brightnessMode: enumValue(ReaderBrightnessMode.values, raw['brightnessMode'], defaults.brightnessMode),
    navigationMode: enumValue(ReaderNavigationMode.values, raw['navigationMode'], defaults.navigationMode),
    singleHandMode: boolean('singleHandMode', defaults.singleHandMode),
    pageTurnShortcuts: boolean('pageTurnShortcuts', defaults.pageTurnShortcuts),
    keepScreenOn: boolean('keepScreenOn', defaults.keepScreenOn),
    pageAnimation: enumValue(ReaderPageAnimation.values, raw['pageAnimation'], defaults.pageAnimation),
    immersiveMode: boolean('immersiveMode', defaults.immersiveMode),
    showBookComments: boolean('showBookComments', defaults.showBookComments),
    showChapterComments: boolean('showChapterComments', defaults.showChapterComments),
    showParagraphComments: boolean('showParagraphComments', defaults.showParagraphComments),
  ).normalized();
}
