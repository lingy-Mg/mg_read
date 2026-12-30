/// 手机列表用两行文字的实际缩放估算统一行高，按序号直接定位，避免先构建几百个不可见项。
/// 分类和搜索结果更换时由父级的 key 重建滚动位置，修改常用状态不重置浏览进度。
part of 'source_picker_sheet.dart';

class _MobileSourceList extends StatefulWidget {
  const _MobileSourceList({
    required this.itemCount,
    required this.selectedIndex,
    required this.onLocateCurrent,
    required this.searching,
    required this.itemBuilder,
  });

  final int itemCount;
  final int selectedIndex;
  final VoidCallback? onLocateCurrent;
  final bool searching;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_MobileSourceList> createState() => _MobileSourceListState();
}

class _MobileSourceListState extends State<_MobileSourceList> {
  ScrollController? _controller;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final textHeight = (scaler.scale(AppTypography.body) + scaler.scale(AppTypography.caption)) * 1.3;
    final extent = (textHeight + 17).ceilToDouble().clamp(58.0, double.infinity);
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final selected = widget.selectedIndex;
        final top = AppSpacing.unit + selected * extent;
        final listHeight = AppSpacing.unit + widget.itemCount * extent + AppSpacing.compact;
        final canReturn = widget.onLocateCurrent != null && height >= 160;
        // 保证最末一项能滚到定位按钮上方，靠近末尾打开时对齐首个可见行。
        final needsSpace = canReturn && (selected < 0 || top + height < listHeight);
        final reserve = needsSpace ? AppSpacing.minimumTouchTarget + AppSpacing.compact : 0.0;
        final extra = listHeight + reserve > height ? reserve + (height - listHeight - reserve) % extent : 0.0;
        final maxScroll = (listHeight + extra - height).clamp(0.0, double.infinity);
        final firstRow = (selected - (height / extent - 1) / 2).round();
        final target = (firstRow * extent).clamp(0.0, maxScroll);
        final controller = _controller ??= ScrollController(initialScrollOffset: widget.searching ? 0 : target, keepScrollOffset: false);
        final longList = listHeight > 2 * height;
        return Stack(
          fit: StackFit.expand,
          alignment: Alignment.bottomCenter,
          children: [
            MotionScrollbar(
              controller: controller,
              thumbVisibility: longList ? true : null,
              child: ListView.builder(
                key: const Key('discovery-source-picker-list'),
                controller: controller,
                itemExtent: extent,
                padding: EdgeInsets.fromLTRB(AppSpacing.regular, AppSpacing.unit, AppSpacing.regular, AppSpacing.compact + extra),
                itemCount: widget.itemCount,
                itemBuilder: widget.itemBuilder,
              ),
            ),
            if (canReturn)
              Positioned(
                bottom: AppSpacing.compact,
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) {
                    final offset = controller.hasClients ? controller.offset : controller.initialScrollOffset;
                    final center = top + extent / 2;
                    if (selected >= 0 && center >= offset && center <= offset + height) return const SizedBox.shrink();
                    final icon = selected < 0
                        ? Icons.my_location_rounded
                        : center < offset
                        ? Icons.arrow_upward_rounded
                        : Icons.arrow_downward_rounded;
                    return _LocateCurrentButton(
                      icon: icon,
                      onPressed: () {
                        if (selected < 0) {
                          widget.onLocateCurrent!();
                        } else {
                          controller.jumpTo(target.clamp(0.0, controller.position.maxScrollExtent));
                        }
                      },
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _LocateCurrentButton extends StatelessWidget {
  const _LocateCurrentButton({required this.icon, required this.onPressed});

  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton.icon(
      key: const Key('discovery-source-picker-locate'),
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        foregroundColor: scheme.onInverseSurface,
        backgroundColor: scheme.inverseSurface,
        shape: const StadiumBorder(),
        side: BorderSide.none,
        elevation: 2,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular),
        tapTargetSize: MaterialTapTargetSize.padded,
        textStyle: Theme.of(context).textTheme.bodyMedium,
      ),
      icon: Icon(icon, size: 16),
      label: const Text('回到当前'),
    );
  }
}
