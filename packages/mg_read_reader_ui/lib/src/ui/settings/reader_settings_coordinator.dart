/// 设置路由、预览、提交与自动阅读状态协调器。
///
/// 不访问宿主 IO；所有持久化仍通过公开回调提交。
part of 'reader_settings_sheet.dart';

class _ReaderSettingsSheetState extends State<ReaderSettingsSheet> {
  late TextReaderPreferences _preferences;
  late ReaderAutoReadingPace _autoReadingPace;
  late bool _layoutDebugMode;
  bool _advanced = false;
  _SettingsPage _page = _SettingsPage.main;
  double? _systemBrightness;
  int _brightnessRequest = 0;

  ReaderPalette get _palette => ReaderPalette.fromPreset(_preferences.theme);

  @override
  void initState() {
    super.initState();
    _preferences = widget.preferences.normalized();
    _autoReadingPace = widget.autoReadingPace;
    _layoutDebugMode = widget.layoutDebugMode;
    if (_preferences.brightnessMode == ReaderBrightnessMode.system) {
      unawaited(_readSystemBrightness());
    }
  }

  // OS brightness is only a hint for the thumb. Never persist it in place
  // of the reader's manual setting or let a late result take over a drag.
  Future<void> _readSystemBrightness() async {
    final request = ++_brightnessRequest;
    final value = await ReaderPlatform.instance.readSystemBrightness();
    if (!mounted ||
        request != _brightnessRequest ||
        _preferences.brightnessMode != ReaderBrightnessMode.system ||
        value == _systemBrightness) {
      return;
    }
    setState(() => _systemBrightness = value);
  }

  void _followSystemBrightness() {
    if (_preferences.brightnessMode == ReaderBrightnessMode.system) return;
    _commit(_preferences.copyWith(brightnessMode: ReaderBrightnessMode.system));
    unawaited(_readSystemBrightness());
  }

  @override
  void didUpdateWidget(covariant ReaderSettingsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.preferences != oldWidget.preferences) {
      _preferences = widget.preferences.normalized();
    }
    if (widget.autoReadingPace != oldWidget.autoReadingPace) {
      _autoReadingPace = widget.autoReadingPace;
    }
    if (widget.layoutDebugMode != oldWidget.layoutDebugMode) {
      _layoutDebugMode = widget.layoutDebugMode;
    }
  }

  void _preview(TextReaderPreferences next) {
    final TextReaderPreferences normalized = next.normalized();
    setState(() => _preferences = normalized);
    widget.onPreferencesPreview(normalized);
  }

  void _commit(TextReaderPreferences next) {
    final TextReaderPreferences normalized = next.normalized();
    if (_preferences != normalized) {
      setState(() => _preferences = normalized);
      widget.onPreferencesPreview(normalized);
    }
    widget.onPreferencesCommit(normalized);
  }

  void _adjustFontSize(double delta) {
    _commit(_preferences.copyWith(fontSize: _preferences.fontSize + delta));
  }

  void _toggleAdvanced(BuildContext group) {
    setState(() => _advanced = !_advanced);
    if (!_advanced) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!group.mounted || !_advanced) return;
      unawaited(
        Scrollable.ensureVisible(
          group,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          duration: ReaderSettingsTokens.effectiveDuration(group),
        ),
      );
    });
  }

  void _setPace(ReaderAutoReadingPace pace) {
    setState(() => _autoReadingPace = pace);
    widget.onAutoReadingPaceChanged(pace);
  }

  void _setDebugMode(bool value) {
    setState(() => _layoutDebugMode = value);
    widget.onLayoutDebugModeChanged(value);
  }

  // Secondary pages have a single parent, including the nested catalog
  // and comments. Platform back and the visible back button share this path.
  _SettingsPage get _parent => switch (_page) {
    _SettingsPage.catalog => _SettingsPage.font,
    _SettingsPage.comments => _SettingsPage.more,
    _ => _SettingsPage.main,
  };

  void _openPage(_SettingsPage page) => setState(() => _page = page);
  void _goBack() => _openPage(_parent);

  void _finish({bool autoRead = false}) {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    widget.onFinish();
    Navigator.of(context).pop();
    if (autoRead) widget.onStartAutoReading();
  }

  @override
  Widget build(BuildContext context) {
    final palette = _palette;
    final media = MediaQuery.of(context);
    final page = KeyedSubtree(key: ValueKey(_page), child: _buildPage(palette));
    return PopScope<void>(
      canPop: _page == _SettingsPage.main,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _page != _SettingsPage.main) _goBack();
      },
      child: MediaQuery(
        data: media.copyWith(
          textScaler: media.textScaler.clamp(maxScaleFactor: 1.3),
        ),
        child: MotionTheme(
          data: readerThemeData(palette, font: _preferences.font),
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth:
                    ReaderSettingsTokens.maxContentWidth +
                    2 * ReaderSettingsTokens.contentHorizontalPadding,
                maxHeight:
                    media.size.height * (media.size.height < 400 ? .9 : .78),
              ),
              child: MotionMaterial(
                clipBehavior: Clip.antiAlias,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(ReaderSettingsTokens.sheetRadius),
                ),
                color: palette.panel,
                child: SafeArea(
                  top: false,
                  // A zero-duration AnimatedSize can notify layout listeners
                  // during layout. Static mode needs no size controller.
                  child: media.disableAnimations
                      ? page
                      : AnimatedSize(
                          alignment: Alignment.bottomCenter,
                          curve: Curves.easeOutCubic,
                          duration: ReaderSettingsTokens.transitionDuration,
                          child: page,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPage(ReaderPalette palette) {
    if (_page == _SettingsPage.main) return _buildMainPage(palette);
    final (title, body) = switch (_page) {
      _SettingsPage.font => (ReaderStrings.typography, _buildFontPage(palette)),
      _SettingsPage.catalog => (
        ReaderStrings.externalFonts,
        _buildFontCatalogPage(palette),
      ),
      _SettingsPage.spacing => ('排版', _buildSpacingPage(palette)),
      _SettingsPage.paper => ('阅读背景', _buildPaperPage(palette)),
      _SettingsPage.more => ('更多设置', _buildMorePage(palette)),
      _SettingsPage.comments => (
        ReaderStrings.commentSettings,
        _buildCommentsPage(palette),
      ),
      _SettingsPage.main => throw StateError('The quick panel has no header'),
    };

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 386),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 14, 0),
            child: Row(
              children: [
                MotionIconButtonSurface(
                  child: IconButton(
                    tooltip: ReaderStrings.back,
                    onPressed: _goBack,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                ),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                _doneButton(palette),
              ],
            ),
          ),
          Divider(height: 1, color: palette.divider),
          Flexible(child: body),
        ],
      ),
    );
  }

  Widget _doneButton(ReaderPalette palette) => TextButton(
    key: const ValueKey('reader-settings-done'),
    onPressed: _finish,
    style: TextButton.styleFrom(
      foregroundColor: ReaderSettingsTokens.accentText(palette),
      backgroundColor: palette.accent.withValues(alpha: .12),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      minimumSize: const Size(0, 32),
    ),
    child: const Text(
      '完成',
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    ),
  );

  _PagingChoice get _selectedPagingChoice {
    if (_preferences.navigationMode == ReaderNavigationMode.verticalScroll) {
      return _PagingChoice.vertical;
    }
    return switch (_preferences.pageAnimation) {
      ReaderPageAnimation.pageCurl => _PagingChoice.pageCurl,
      ReaderPageAnimation.cover => _PagingChoice.cover,
      ReaderPageAnimation.slide => _PagingChoice.slide,
      ReaderPageAnimation.none => _PagingChoice.none,
    };
  }

  void _updatePaging(_PagingChoice choice) {
    final TextReaderPreferences next = switch (choice) {
      _PagingChoice.vertical => _preferences.copyWith(
        navigationMode: ReaderNavigationMode.verticalScroll,
      ),
      _PagingChoice.pageCurl => _preferences.copyWith(
        navigationMode: ReaderNavigationMode.horizontalPages,
        pageAnimation: ReaderPageAnimation.pageCurl,
      ),
      _PagingChoice.cover => _preferences.copyWith(
        navigationMode: ReaderNavigationMode.horizontalPages,
        pageAnimation: ReaderPageAnimation.cover,
      ),
      _PagingChoice.slide => _preferences.copyWith(
        navigationMode: ReaderNavigationMode.horizontalPages,
        pageAnimation: ReaderPageAnimation.slide,
      ),
      _PagingChoice.none => _preferences.copyWith(
        navigationMode: ReaderNavigationMode.horizontalPages,
        pageAnimation: ReaderPageAnimation.none,
      ),
    };
    _commit(next);
  }

  String _pagingLabel(_PagingChoice choice) => switch (choice) {
    _PagingChoice.pageCurl => ReaderStrings.pageCurl,
    _PagingChoice.cover => ReaderStrings.cover,
    _PagingChoice.slide => ReaderStrings.slide,
    _PagingChoice.vertical => ReaderStrings.verticalPaging,
    _PagingChoice.none => ReaderStrings.noAnimation,
  };

  String _themeLabel(ReaderThemePreset preset) => switch (preset) {
    ReaderThemePreset.day => ReaderStrings.day,
    ReaderThemePreset.eyeCare => ReaderStrings.eyeCare,
    ReaderThemePreset.parchment => ReaderStrings.parchment,
    ReaderThemePreset.night => ReaderStrings.night,
    ReaderThemePreset.mistBlue => ReaderStrings.mistBlue,
    ReaderThemePreset.deepNight => ReaderStrings.deepNight,
    ReaderThemePreset.charcoal => ReaderStrings.charcoal,
    ReaderThemePreset.oled => ReaderStrings.oled,
    ReaderThemePreset.midnight => ReaderStrings.midnight,
    ReaderThemePreset.forestNight => ReaderStrings.forestNight,
    ReaderThemePreset.lavenderMist => ReaderStrings.lavenderMist,
    ReaderThemePreset.roseTea => ReaderStrings.roseTea,
    ReaderThemePreset.seaGlass => ReaderStrings.seaGlass,
  };

  String _backgroundLabel(ReaderBackgroundPreset preset) => switch (preset) {
    ReaderBackgroundPreset.plain => ReaderStrings.plainBackground,
    ReaderBackgroundPreset.softPaper => ReaderStrings.softPaperBackground,
    ReaderBackgroundPreset.ricePaper => ReaderStrings.ricePaperBackground,
    ReaderBackgroundPreset.clouds => ReaderStrings.cloudsBackground,
    ReaderBackgroundPreset.mistMountains =>
      ReaderStrings.mistMountainsBackground,
    ReaderBackgroundPreset.distantLandscape =>
      ReaderStrings.distantLandscapeBackground,
  };

  String _threeLevelLabel(double value) => value == 1.5 || value == 8
      ? ReaderStrings.compact
      : value == 1.8 || value == 14
      ? ReaderStrings.standard
      : ReaderStrings.relaxed;

  bool _isNightTheme(ReaderThemePreset theme) =>
      theme == ReaderThemePreset.night ||
      theme == ReaderThemePreset.deepNight ||
      theme == ReaderThemePreset.charcoal ||
      theme == ReaderThemePreset.oled ||
      theme == ReaderThemePreset.midnight ||
      theme == ReaderThemePreset.forestNight;
}
