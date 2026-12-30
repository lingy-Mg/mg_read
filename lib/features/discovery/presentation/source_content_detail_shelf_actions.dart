part of 'source_content_detail_sheet.dart';

/// Shelf state actions and their confirmation/loading behavior.
class _ShelfActionBar extends StatefulWidget {
  const _ShelfActionBar({
    required this.title,
    required this.shelfState,
    required this.onAction,
    required this.onStartReading,
    required this.canStartReading,
    this.isCoverBlurred = false,
  });

  final String? title;
  final SourceDetailShelfState shelfState;
  final SourceShelfActionRequested onAction;
  final SourceStartReadingRequested onStartReading;
  final bool canStartReading;
  final bool isCoverBlurred;

  @override
  State<_ShelfActionBar> createState() => _ShelfActionBarState();
}

class _ShelfActionBarState extends State<_ShelfActionBar> {
  SourceShelfAction? _runningAction;
  late bool _isCoverBlurred;

  @override
  void initState() {
    super.initState();
    _isCoverBlurred = widget.isCoverBlurred;
  }

  @override
  void didUpdateWidget(covariant _ShelfActionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_runningAction == null && oldWidget.isCoverBlurred != widget.isCoverBlurred) {
      _isCoverBlurred = widget.isCoverBlurred;
    }
  }

  bool get _isRunning => _runningAction != null;
  bool get _isRefreshing => _runningAction == SourceShelfAction.refresh;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        TextButton.icon(
          key: const Key('source-detail-refresh-action'),
          onPressed: _isRunning ? null : () => _run(SourceShelfAction.refresh),
          icon: _isRefreshing
              ? const SizedBox.square(dimension: 18, child: MotionCircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.refresh_rounded),
          label: Text(_isRefreshing ? '刷新中' : '刷新'),
          style: TextButton.styleFrom(foregroundColor: tokens.mutedText, minimumSize: const Size(0, AppSpacing.minimumTouchTarget)),
        ),
        const SizedBox(width: AppSpacing.compact),
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('source-detail-start-reading'),
            onPressed: _isRunning || !widget.canStartReading ? null : _startReading,
            icon: const Icon(Icons.menu_book_rounded),
            label: const Text('开始阅读'),
            style:
                OutlinedButton.styleFrom(
                  foregroundColor: colors.onPrimaryContainer,
                  backgroundColor: tokens.accentSoft,
                  disabledBackgroundColor: tokens.mutedSurface,
                  minimumSize: const Size(0, AppSpacing.minimumTouchTarget),
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
                  shape: const RoundedRectangleBorder(borderRadius: AppRadii.control),
                ).copyWith(
                  side: WidgetStateBorderSide.resolveWith(
                    (states) => states.contains(WidgetState.focused) ? BorderSide(color: tokens.focusRing, width: 3) : BorderSide.none,
                  ),
                ),
          ),
        ),
        const SizedBox(width: AppSpacing.compact),
        MotionIconButtonSurface(
          child: IconButton(
            key: const Key('source-detail-shelf-menu'),
            tooltip: '更多书架操作',
            onPressed: _isRunning ? null : _showShelfMenu,
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ),
      ],
    );
  }

  Future<void> _showShelfMenu() async {
    final isPrivate = widget.shelfState == SourceDetailShelfState.private;
    final action = await showModalBottomSheet<SourceShelfAction>(
      context: context,
      enableDrag: !motionDisabled(context),
      sheetAnimationStyle: AppMotion.overlayStyle(context),
      showDragHandle: true,
      builder: motionOverlayBuilder(
        context,
        (context) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              MotionListTile(
                key: const Key('source-detail-privacy-action'),
                leading: Icon(isPrivate ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                title: Text(isPrivate ? '取消隐私' : '设为隐私'),
                onTap: () => Navigator.pop(context, isPrivate ? SourceShelfAction.cancelPrivate : SourceShelfAction.setPrivate),
              ),
              MotionListTile(
                key: const Key('source-detail-cover-blur-action'),
                leading: Icon(_isCoverBlurred ? Icons.blur_off_rounded : Icons.blur_on_rounded),
                title: Text(_isCoverBlurred ? '取消模糊' : '模糊封面'),
                onTap: () => Navigator.pop(context, SourceShelfAction.toggleCoverBlur),
              ),
              const Divider(height: 1),
              MotionListTile(
                key: const Key('source-detail-delete-action'),
                leading: const Icon(Icons.playlist_remove_rounded),
                title: const Text('移出'),
                textColor: Theme.of(context).colorScheme.error,
                iconColor: Theme.of(context).colorScheme.error,
                onTap: () => Navigator.pop(context, SourceShelfAction.delete),
              ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted || _isRunning) return;
    if (action == SourceShelfAction.delete) {
      await _confirmDelete(context);
    } else {
      await _run(action);
    }
  }

  Future<void> _startReading() async {
    if (_isRunning || !widget.canStartReading) return;
    Navigator.of(context).pop();
    await widget.onStartReading();
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final confirmed = await showBookshelfRemovalConfirmation(context, title: widget.title);
    if (confirmed && mounted) await _run(SourceShelfAction.delete);
  }

  Future<void> _run(SourceShelfAction action) async {
    if (_isRunning) return;
    setState(() => _runningAction = action);
    try {
      await widget.onAction(action);
      if (!mounted) return;
      if (action == SourceShelfAction.toggleCoverBlur) {
        setState(() => _isCoverBlurred = !_isCoverBlurred);
      } else if (action != SourceShelfAction.refresh) {
        Navigator.of(context).pop();
      }
    } on Object catch (error) {
      if (!mounted) return;
      if (action == SourceShelfAction.refresh) {
        await showAppOperationErrorDialog(context, operation: '刷新书籍', error: error, guidance: '书架已保留刷新前的数据。请稍后重试。');
        return;
      }
      ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('操作未能完成，请稍后重试。')));
    } finally {
      if (mounted) setState(() => _runningAction = null);
    }
  }
}
