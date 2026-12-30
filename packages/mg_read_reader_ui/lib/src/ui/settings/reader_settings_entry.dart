part of 'reader_settings_sheet.dart';

Future<void> showReaderSettingsSheet({
  required BuildContext context,
  required TextReaderPreferences preferences,
  required ReaderPalette palette,
  required ReaderPlatformCapabilities platformCapabilities,
  required bool commentsAvailable,
  required ReaderAutoReadingPace autoReadingPace,
  required bool layoutDebugMode,
  required ReaderFontRepository? fontRepository,
  required FutureOr<void> Function(
    ReaderFontDescriptor descriptor,
    String runtimeFamily,
  )
  onCustomFontSelected,
  required ValueChanged<Object> onFontError,
  required ValueChanged<TextReaderPreferences> onPreferencesPreview,
  required ValueChanged<TextReaderPreferences> onPreferencesCommit,
  required VoidCallback onStartAutoReading,
  required ValueChanged<ReaderAutoReadingPace> onAutoReadingPaceChanged,
  required ValueChanged<bool> onLayoutDebugModeChanged,
  required VoidCallback onFinish,
  VoidCallback? onDismissed,
}) {
  TextReaderPreferences latestPreferences = preferences.normalized();
  bool hasPendingPreview = false;
  return showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    isScrollControlled: true,
    isDismissible: true,
    // Keep vertical gestures inside the settings page. Back or the barrier
    // steps out one level; Done exits directly to the book.
    enableDrag: false,
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    barrierColor: ReaderSettingsTokens.sheetBarrier(palette),
    builder: motionOverlayBuilder(context, (BuildContext context) {
      // The modal must follow the visible page's height; a transparent
      // full-height wrapper would intercept taps on the reading surface.
      return ReaderSettingsSheet(
        preferences: preferences,
        platformCapabilities: platformCapabilities,
        commentsAvailable: commentsAvailable,
        autoReadingPace: autoReadingPace,
        layoutDebugMode: layoutDebugMode,
        fontRepository: fontRepository,
        onCustomFontSelected: onCustomFontSelected,
        onFontError: onFontError,
        onPreferencesPreview: (TextReaderPreferences value) {
          latestPreferences = value.normalized();
          hasPendingPreview = true;
          onPreferencesPreview(latestPreferences);
        },
        onPreferencesCommit: (TextReaderPreferences value) {
          latestPreferences = value.normalized();
          hasPendingPreview = false;
          onPreferencesCommit(latestPreferences);
        },
        onStartAutoReading: onStartAutoReading,
        onAutoReadingPaceChanged: onAutoReadingPaceChanged,
        onLayoutDebugModeChanged: onLayoutDebugModeChanged,
        onFinish: onFinish,
      );
    }),
  ).whenComplete(() {
    // A route can be dismissed while a Slider gesture is still active. Flush
    // exactly its latest preview rather than losing it or persisting every
    // intermediate drag value.
    if (hasPendingPreview) onPreferencesCommit(latestPreferences);
    onDismissed?.call();
  });
}

class ReaderSettingsSheet extends StatefulWidget {
  const ReaderSettingsSheet({
    super.key,
    required this.preferences,
    required this.platformCapabilities,
    required this.commentsAvailable,
    required this.autoReadingPace,
    required this.layoutDebugMode,
    required this.fontRepository,
    required this.onCustomFontSelected,
    required this.onFontError,
    required this.onPreferencesPreview,
    required this.onPreferencesCommit,
    required this.onStartAutoReading,
    required this.onAutoReadingPaceChanged,
    required this.onLayoutDebugModeChanged,
    required this.onFinish,
  });

  final TextReaderPreferences preferences;
  final ReaderPlatformCapabilities platformCapabilities;
  final bool commentsAvailable;
  final ReaderAutoReadingPace autoReadingPace;
  final bool layoutDebugMode;
  final ReaderFontRepository? fontRepository;
  final FutureOr<void> Function(
    ReaderFontDescriptor descriptor,
    String runtimeFamily,
  )
  onCustomFontSelected;
  final ValueChanged<Object> onFontError;
  final ValueChanged<TextReaderPreferences> onPreferencesPreview;
  final ValueChanged<TextReaderPreferences> onPreferencesCommit;
  final VoidCallback onStartAutoReading;
  final ValueChanged<ReaderAutoReadingPace> onAutoReadingPaceChanged;
  final ValueChanged<bool> onLayoutDebugModeChanged;
  final VoidCallback onFinish;

  @override
  State<ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

enum _SettingsPage { main, font, catalog, spacing, paper, more, comments }

enum _PagingChoice { pageCurl, cover, slide, vertical, none }
