/// 小说与漫画阅读器共用的顶部来源副标题。
///
/// 职责：
/// - 展示来源、外链与可选的入架操作，完整网址保留在提示及无障碍语义中。
/// - 由调用方提供阅读器类别对应的视觉样式和外部打开动作。
///
/// 注意：
/// - 书架归属由宿主持有，仅在当前阅读器内跟踪入架按钮的提交状态。
/// - 小说与漫画只复用结构和交互语义，不共享各自的顶栏颜色。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import '../api/models.dart';
import 'reader_accessible_tooltip.dart';
import 'reader_strings.dart';
import 'reader_theme.dart';
import 'settings/reader_settings_tokens.dart';

@immutable
class ReaderSourceStripStyle {
  const ReaderSourceStripStyle({
    required this.surface,
    required this.sourceText,
  });

  factory ReaderSourceStripStyle.text(ReaderPalette palette) =>
      ReaderSourceStripStyle(
        surface: palette.panel,
        sourceText: palette.secondaryText,
      );

  factory ReaderSourceStripStyle.comic(ReaderPalette palette) =>
      ReaderSourceStripStyle(
        surface: const Color(0xFF17191B),
        sourceText: palette.secondaryText,
      );

  final Color surface;
  final Color sourceText;
}

class ReaderSourceStrip extends StatelessWidget {
  const ReaderSourceStrip({
    this.shelfAction,
    required this.sourceName,
    required this.sourceUrl,
    required this.sourceUri,
    required this.style,
    this.onOpenSource,
    this.sourceNameKey,
    this.sourceUrlRegionKey,
    super.key,
  });

  final Widget? shelfAction;
  final String? sourceName;
  final String? sourceUrl;
  final Uri? sourceUri;
  final ReaderSourceStripStyle style;
  final VoidCallback? onOpenSource;
  final Key? sourceNameKey;
  final Key? sourceUrlRegionKey;

  @override
  Widget build(BuildContext context) {
    final name = sourceName?.trim() ?? '';
    final hasLink = sourceUri != null && onOpenSource != null;
    final add = shelfAction;
    if (name.isEmpty && !hasLink && add == null) {
      return const SizedBox.shrink();
    }
    final source = LayoutBuilder(
      builder: (context, constraints) {
        final showLinkLabel =
            name.isEmpty ||
            constraints.maxWidth >=
                MediaQuery.textScalerOf(context).scale(12) * 14;
        return Row(
          children: [
            if (name.isNotEmpty)
              Flexible(
                child: Text(
                  name,
                  key: sourceNameKey,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: style.sourceText,
                    fontSize: 13,
                    fontFamily: readerPackageFontFamily,
                    fontWeight: ReaderSettingsTokens.regular,
                  ),
                ),
              ),
            if (hasLink) ...[
              if (name.isNotEmpty) const SizedBox(width: 8),
              Icon(
                Icons.open_in_new_rounded,
                size: 15,
                color: style.sourceText,
              ),
              if (showLinkLabel) ...[
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '打开原网页',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: style.sourceText,
                      fontSize: 12,
                      fontFamily: readerPackageFontFamily,
                      fontWeight: ReaderSettingsTokens.regular,
                    ),
                  ),
                ),
              ],
            ],
          ],
        );
      },
    );
    return MotionMaterial(
      color: style.surface,
      child: Padding(
        padding: const EdgeInsets.only(left: 48, right: 12),
        child: Row(
          children: [
            Expanded(
              key: sourceUrlRegionKey,
              child: hasLink
                  ? ReaderAccessibleTooltip(
                      label: '$name ${ReaderStrings.openSourceUrl}: $sourceUrl',
                      tooltipMessage: sourceUrl,
                      link: true,
                      onTap: onOpenSource!,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: onOpenSource,
                        child: SizedBox(height: 44, child: source),
                      ),
                    )
                  : SizedBox(height: 36, child: source),
            ),
            if (add != null) ...[
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  heightFactor: 1,
                  child: add,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

enum _ShelfAction { idle, pending, added, failed }

/// The reader owns the action across chapter changes and book preview visits.
/// Rebinding or closing a book invalidates late results of the host write.
class ReaderBookshelfAction {
  final _action = ValueNotifier(_ShelfAction.idle);
  int _generation = 0;

  void reset() {
    _generation++;
    _action.value = _ShelfAction.idle;
  }

  void dispose() {
    _generation++;
    _action.dispose();
  }

  bool get _enabled =>
      _action.value == _ShelfAction.idle ||
      _action.value == _ShelfAction.failed;

  Future<void> _add(
    Future<void> Function() add,
    ValueChanged<ReaderFailure> onFailure,
  ) async {
    if (!_enabled) return;
    final generation = _generation;
    _action.value = _ShelfAction.pending;
    try {
      await add();
      if (generation == _generation) _action.value = _ShelfAction.added;
    } catch (error) {
      if (generation != _generation) return;
      _action.value = _ShelfAction.failed;
      onFailure(
        error is ReaderFailure
            ? error
            : ReaderFailure(
                ReaderFailureKind.persistence,
                '加入书架失败',
                cause: error,
              ),
      );
    }
  }

  Widget? button({
    required String bookId,
    required ReaderPalette palette,
    required Future<void> Function(String bookId)? onAdd,
    required ValueChanged<ReaderFailure> onFailure,
  }) {
    if (onAdd == null) return null;
    final accent = ReaderSettingsTokens.accentText(palette);
    return ValueListenableBuilder(
      valueListenable: _action,
      builder: (context, state, child) {
        final (icon, label) = switch (state) {
          _ShelfAction.idle => (Icons.add_rounded, '加入书架'),
          _ShelfAction.pending => (Icons.hourglass_top_rounded, '加入中'),
          _ShelfAction.added => (Icons.check_rounded, '已加入书架'),
          _ShelfAction.failed => (Icons.refresh_rounded, '加入失败，重试'),
        };
        return Semantics(
          liveRegion: true,
          child: FilledButton(
            key: const ValueKey('reader-add-to-bookshelf'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(96, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              backgroundColor: palette.accent.withValues(alpha: .1),
              foregroundColor: accent,
              disabledBackgroundColor: ReaderSettingsTokens.mutedControl(
                palette,
              ),
              disabledForegroundColor: palette.secondaryText,
            ),
            onPressed: _enabled
                ? () => _add(() => onAdd(bookId), onFailure)
                : null,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 18),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 13,
                      fontFamily: readerPackageFontFamily,
                      fontWeight: ReaderSettingsTokens.medium,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
