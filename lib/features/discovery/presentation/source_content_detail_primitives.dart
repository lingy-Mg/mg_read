/// 数据源内容详情使用的轻量展示基础组件。
///
/// 职责：
/// - 长简介默认显示三行，仅在文字实际溢出时提供展开与收起操作。
///
/// 注意：
/// - 不持有加载状态，不发起 IO，也不处理领域动作。
part of 'source_content_detail_sheet.dart';

class _DetailIntroduction extends StatefulWidget {
  const _DetailIntroduction({required this.description, super.key});

  final String description;

  @override
  State<_DetailIntroduction> createState() => _DetailIntroductionState();
}

class _DetailIntroductionState extends State<_DetailIntroduction> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: .82), height: 1.7);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.description, style: style),
          maxLines: 3,
          ellipsis: '…',
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final long = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.description,
              style: style,
              maxLines: _expanded ? null : 3,
              overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
            ),
            if (long)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: Icon(_expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
                  label: Text(_expanded ? '收起简介' : '展开简介'),
                ),
              ),
          ],
        );
      },
    );
  }
}
