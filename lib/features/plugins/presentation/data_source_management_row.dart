/// 数据源管理列表行与品牌标记。
///
/// 职责：
/// - 点击条目打开详情，右侧开关直接启停；长按或右键可快速浏览、搜索。
/// - 将开发数据源插件与已安装数据源插件的视觉状态保持一致且可访问。
///
/// 注意：
/// - 仅接收不可变展示数据，不发起 Runtime 或磁盘操作。
/// - 开发数据源插件不允许在此处切换启停状态。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/widgets/app_action_row.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/source_branding.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'source_management_tv.dart';
import 'plugin_content_kind_labels.dart';

part 'data_source_management_tv_row.dart';

enum DataSourceBrand { qidian, tomato, qimao, zongheng, jinjiang, seventeenK, generic }

final class DataSourceManagementRowData {
  const DataSourceManagementRowData({
    required this.id,
    required this.name,
    required this.description,
    required this.kindLabel,
    required this.enabled,
    required this.brand,
    required this.isDevelopment,
    this.iconUrl,
    this.contentKinds = const <String>[],
    this.r18 = false,
    this.canOpen = true,
    this.sourceUrl,
    this.version,
    this.pendingVersion,
    this.availabilityLabel,
    this.unavailableReason,
  });

  final String id;
  final String name;
  final String description;
  final String kindLabel;
  final bool enabled;
  final DataSourceBrand brand;
  final bool isDevelopment;
  final String? iconUrl;
  final List<String> contentKinds;
  final bool r18;
  final bool canOpen;
  final String? sourceUrl;
  final String? version;
  final String? pendingVersion;
  final String? availabilityLabel;
  final String? unavailableReason;

  Uri? get website {
    final text = sourceUrl?.trim() ?? '';
    final uri = Uri.tryParse(text);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.isEmpty || RegExp(r'\s').hasMatch(text)) return null;
    return uri;
  }

  bool get needsAttention => pendingVersion != null || (enabled && !canOpen);
  String get statusLabel => !enabled
      ? '已停用'
      : canOpen
      ? '已启用'
      : availabilityLabel ?? '等待激活';
}

class DataSourceManagementRow extends StatelessWidget {
  const DataSourceManagementRow({
    required this.source,
    required this.isPending,
    required this.onPressed,
    required this.onChanged,
    this.onDiscover,
    this.onSearch,
    this.onOpenSourceUrl,
    this.writesLocked = false,
    this.compact = false,
    this.dense = false,
    this.first = true,
    this.last = true,
    super.key,
  });

  final DataSourceManagementRowData source;
  final bool isPending;
  final VoidCallback onPressed;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onDiscover;
  final VoidCallback? onSearch;
  final VoidCallback? onOpenSourceUrl;
  final bool writesLocked;
  final bool compact;
  final bool dense;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      return _TvDataSourceManagementRow(
        source: source,
        pending: isPending,
        writesLocked: writesLocked,
        onDetail: onPressed,
        onToggle: () => onChanged(!source.enabled),
        onDiscover: onDiscover,
        onSearch: onSearch,
        onOpenSourceUrl: onOpenSourceUrl,
      );
    }
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final kind = source.contentKinds.isEmpty ? source.kindLabel : pluginContentKindsLabel(source.contentKinds);
    final host = source.website?.host.replaceFirst(RegExp(r'^www\.'), '');
    final status = isPending
        ? '正在处理'
        : source.pendingVersion != null
        ? '重启后更新'
        : !source.enabled || !source.canOpen
        ? source.statusLabel
        : source.isDevelopment
        ? '开发中'
        : null;
    final metadata = status != null
        ? '$status · $kind'
        : [kind, if (host != null && host.isNotEmpty) host else if (source.version != null) 'v${source.version}'].join(' · ');
    final canPreview = onDiscover != null || onSearch != null || onOpenSourceUrl != null;
    return Semantics(
      key: ValueKey<String>('data-source-${source.id}'),
      container: true,
      child: MotionMaterial(
        color: Colors.transparent,
        child: Column(
          children: [
            if (!first) Divider(indent: 54, height: 1, thickness: .5, color: tokens.divider),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    key: ValueKey('data-source-open-${source.id}'),
                    borderRadius: AppRadii.control,
                    onTap: onPressed,
                    onLongPress: canPreview ? () => _contentMenu(context) : null,
                    onSecondaryTap: canPreview ? () => _contentMenu(context) : null,
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: dense ? 5 : 12),
                      child: Row(
                        children: [
                          SizedBox.square(
                            key: ValueKey('data-source-icon-${source.id}'),
                            dimension: 40,
                            child: _DataSourceBrandMark(
                              sourceId: source.id,
                              displayName: source.name,
                              brand: source.brand,
                              isDevelopment: source.isDevelopment,
                              iconUrl: source.iconUrl,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        source.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleMedium,
                                      ),
                                    ),
                                    if (source.r18) ...[const SizedBox(width: 5), const SourceRatingBadge()],
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  metadata,
                                  key: ValueKey('data-source-status-${source.id}'),
                                  maxLines: source.needsAttention ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: source.needsAttention
                                        ? tokens.notification
                                        : isPending
                                        ? tokens.accent
                                        : tokens.mutedText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (source.isDevelopment)
                  IconButton(tooltip: '查看详情', icon: const Icon(Icons.chevron_right_rounded), onPressed: onPressed)
                else
                  MotionTooltip(
                    message: source.enabled ? '停用 ${source.name}' : '启用 ${source.name}',
                    // 缩小开关外观，仍由原尺寸的 Switch 响应点击、键盘和语义操作。
                    child: Transform.scale(
                      scale: .82,
                      transformHitTests: false,
                      child: MotionSwitch.adaptive(
                        key: ValueKey('data-source-enabled-${source.id}'),
                        value: source.enabled,
                        onChanged: writesLocked || isPending ? null : onChanged,
                      ),
                    ),
                  ),
              ],
            ),
            if (!compact)
              Padding(
                padding: const EdgeInsets.only(left: 54, bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      source.description,
                      key: ValueKey('data-source-description-${source.id}'),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
                    ),
                    if (source.sourceUrl != null) ...[
                      const SizedBox(height: AppSpacing.unit),
                      SelectableText(
                        source.sourceUrl!,
                        key: ValueKey('data-source-url-${source.id}'),
                        style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _contentMenu(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    final canOpen = source.canOpen && source.enabled && !isPending;
    final action = await showMenu<String>(
      context: context,
      semanticLabel: '${source.name}内容操作',
      position: RelativeRect.fromRect(origin & box.size, Offset.zero & overlay.size),
      popUpAnimationStyle: AppMotion.overlayStyle(context),
      items: [
        PopupMenuItem(
          enabled: false,
          child: Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium),
        ),
        if (onDiscover != null)
          PopupMenuItem(
            value: 'discover',
            enabled: canOpen,
            child: AppMenuLabel(Icons.explore_outlined, '浏览内容', enabled: canOpen),
          ),
        if (onSearch != null)
          PopupMenuItem(
            value: 'search',
            enabled: canOpen,
            child: AppMenuLabel(Icons.search_rounded, '搜索内容', enabled: canOpen),
          ),
        PopupMenuItem(
          value: 'website',
          enabled: onOpenSourceUrl != null,
          child: AppMenuLabel(Icons.open_in_new_rounded, '打开来源网站', enabled: onOpenSourceUrl != null),
        ),
      ],
    );
    if (!context.mounted) return;
    if (action == 'discover') onDiscover?.call();
    if (action == 'search') onSearch?.call();
    if (action == 'website') onOpenSourceUrl?.call();
  }
}

DataSourceBrand dataSourceBrandFor(String displayName) {
  return switch (displayName) {
    '起点中文网' => DataSourceBrand.qidian,
    '番茄小说' => DataSourceBrand.tomato,
    '七猫中文网' => DataSourceBrand.qimao,
    '纵横中文网' => DataSourceBrand.zongheng,
    '晋江文学城' => DataSourceBrand.jinjiang,
    '17K小说网' || '17K 小说网' => DataSourceBrand.seventeenK,
    _ => DataSourceBrand.generic,
  };
}

class _DataSourceBrandMark extends StatelessWidget {
  const _DataSourceBrandMark({
    required this.sourceId,
    required this.displayName,
    required this.brand,
    required this.isDevelopment,
    required this.iconUrl,
  });

  final String sourceId;
  final String displayName;
  final DataSourceBrand brand;
  final bool isDevelopment;
  final String? iconUrl;

  @override
  Widget build(BuildContext context) {
    final Widget mark = SourceIcon(
      sourceId: sourceId,
      displayName: displayName,
      iconUrl: iconUrl,
      fallback: _GeneratedBrandMark(brand: brand),
      size: 34,
      borderRadius: 8,
    );
    if (!isDevelopment) return mark;
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final ThemeData theme = Theme.of(context);
    return Semantics(
      label: '开发数据源插件',
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          mark,
          Positioned(
            right: -AppSpacing.unit,
            bottom: -AppSpacing.unit,
            child: DecoratedBox(
              key: ValueKey<String>('data-source-development-badge-$sourceId'),
              decoration: BoxDecoration(
                color: tokens.dataSourceAccent,
                shape: BoxShape.circle,
                border: Border.all(color: theme.colorScheme.surface, width: 2),
              ),
              child: SizedBox(
                width: AppSpacing.regular,
                height: AppSpacing.regular,
                child: Icon(Icons.code_rounded, size: AppSpacing.compact, color: theme.colorScheme.onPrimary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GeneratedBrandMark extends StatelessWidget {
  const _GeneratedBrandMark({required this.brand});

  final DataSourceBrand brand;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final ThemeData theme = Theme.of(context);
    final Color foreground = switch (brand) {
      DataSourceBrand.qimao => theme.colorScheme.onSurface,
      DataSourceBrand.generic => tokens.dataSourceAccent,
      _ => theme.colorScheme.onPrimary,
    };
    final _BrandColors colors = switch (brand) {
      DataSourceBrand.qidian => _BrandColors(tokens.notification, foreground),
      DataSourceBrand.tomato => _BrandColors(tokens.dataSourceAccent, foreground),
      DataSourceBrand.qimao => _BrandColors(tokens.dataSourceCat, foreground),
      DataSourceBrand.zongheng => _BrandColors(tokens.notification, foreground),
      DataSourceBrand.jinjiang => _BrandColors(tokens.dataSourceCommunity, foreground),
      DataSourceBrand.seventeenK => _BrandColors(tokens.dataSourceAccent, foreground),
      DataSourceBrand.generic => _BrandColors(tokens.accentSoft, foreground),
    };
    return DecoratedBox(
      decoration: BoxDecoration(color: colors.background, borderRadius: AppRadii.discoveryTile),
      child: SizedBox(
        width: AppSpacing.dataSourceManagementMarkExtent,
        height: AppSpacing.dataSourceManagementMarkExtent,
        child: Center(
          child: _BrandGlyph(brand: brand, color: colors.foreground),
        ),
      ),
    );
  }
}

class _BrandGlyph extends StatelessWidget {
  const _BrandGlyph({required this.brand, required this.color});

  final DataSourceBrand brand;
  final Color color;

  @override
  Widget build(BuildContext context) => switch (brand) {
    DataSourceBrand.qidian => Text('起', style: _glyphTextStyle(context, color)),
    DataSourceBrand.tomato => CustomPaint(
      size: const Size.square(AppSpacing.dataSourceManagementMarkExtent),
      painter: _TomatoMarkPainter(color),
    ),
    DataSourceBrand.qimao => CustomPaint(
      size: const Size.square(AppSpacing.dataSourceManagementMarkExtent),
      painter: _CatMarkPainter(color),
    ),
    DataSourceBrand.zongheng => _GridBrandGlyph(color: color),
    DataSourceBrand.jinjiang => CustomPaint(
      size: const Size.square(AppSpacing.dataSourceManagementMarkExtent),
      painter: _JinjiangMarkPainter(color),
    ),
    DataSourceBrand.seventeenK => Text('17K', style: _glyphTextStyle(context, color)),
    DataSourceBrand.generic => Icon(Icons.extension_rounded, color: color, size: AppSpacing.dataSourceAddIconSize),
  };

  TextStyle? _glyphTextStyle(BuildContext context, Color foreground) =>
      Theme.of(context).textTheme.titleLarge?.copyWith(color: foreground, height: 1, letterSpacing: -0.8);
}

class _GridBrandGlyph extends StatelessWidget {
  const _GridBrandGlyph({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: AppSpacing.dataSourceManagementMarkExtent - AppSpacing.regular,
    height: AppSpacing.dataSourceManagementMarkExtent - AppSpacing.regular,
    child: Wrap(
      spacing: AppSpacing.unit,
      runSpacing: AppSpacing.unit,
      children: List<Widget>.generate(
        9,
        (_) => SizedBox(
          width: AppSpacing.unit * 2,
          height: AppSpacing.unit * 2,
          child: DecoratedBox(decoration: BoxDecoration(color: color)),
        ),
      ),
    ),
  );
}

class _TomatoMarkPainter extends CustomPainter {
  const _TomatoMarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()..color = color;
    final double unit = size.width / AppSpacing.dataSourceManagementMarkExtent;
    final Path stem = Path()
      ..moveTo(20 * unit, 0)
      ..lineTo(27 * unit, 0)
      ..lineTo(29 * unit, 10 * unit)
      ..lineTo(22 * unit, 8 * unit)
      ..close();
    canvas.drawPath(stem, paint);
    for (final Offset center in <Offset>[
      Offset(12 * unit, 23 * unit),
      Offset(18 * unit, 19 * unit),
      Offset(24 * unit, 23 * unit),
      Offset(18 * unit, 27 * unit),
    ]) {
      canvas.drawCircle(center, 1.7 * unit, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _TomatoMarkPainter oldDelegate) => oldDelegate.color != color;
}

class _CatMarkPainter extends CustomPainter {
  const _CatMarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double unit = size.width / AppSpacing.dataSourceManagementMarkExtent;
    final Paint paint = Paint()..color = color;
    final Path cat = Path()
      ..moveTo(8 * unit, 29 * unit)
      ..lineTo(8 * unit, 14 * unit)
      ..lineTo(13 * unit, 8 * unit)
      ..lineTo(16 * unit, 11 * unit)
      ..lineTo(24 * unit, 11 * unit)
      ..lineTo(28 * unit, 7 * unit)
      ..lineTo(29 * unit, 17 * unit)
      ..quadraticBezierTo(28 * unit, 25 * unit, 23 * unit, 27 * unit)
      ..lineTo(25 * unit, 31 * unit)
      ..lineTo(25 * unit, 34 * unit)
      ..lineTo(10 * unit, 34 * unit)
      ..lineTo(10 * unit, 29 * unit)
      ..close();
    canvas.drawPath(cat, paint);
    final Paint eyePaint = Paint()..color = Colors.white;
    canvas.drawOval(Rect.fromCenter(center: Offset(15 * unit, 17 * unit), width: 5 * unit, height: 3 * unit), eyePaint);
    canvas.drawOval(Rect.fromCenter(center: Offset(23 * unit, 17 * unit), width: 5 * unit, height: 3 * unit), eyePaint);
    canvas.drawCircle(Offset(16 * unit, 17 * unit), unit, paint);
    canvas.drawCircle(Offset(22 * unit, 17 * unit), unit, paint);
  }

  @override
  bool shouldRepaint(covariant _CatMarkPainter oldDelegate) => oldDelegate.color != color;
}

class _JinjiangMarkPainter extends CustomPainter {
  const _JinjiangMarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width / 11
      ..strokeCap = StrokeCap.round;
    final double unit = size.width / AppSpacing.dataSourceManagementMarkExtent;
    final Path leaf = Path()
      ..moveTo(7 * unit, 29 * unit)
      ..quadraticBezierTo(10 * unit, 12 * unit, 11 * unit, 6 * unit)
      ..quadraticBezierTo(18 * unit, 13 * unit, 19 * unit, 24 * unit)
      ..quadraticBezierTo(25 * unit, 18 * unit, 29 * unit, 10 * unit)
      ..quadraticBezierTo(28 * unit, 25 * unit, 18 * unit, 31 * unit)
      ..quadraticBezierTo(11 * unit, 33 * unit, 7 * unit, 29 * unit);
    canvas.drawPath(leaf, paint);
    canvas.drawLine(Offset(11 * unit, 28 * unit), Offset(20 * unit, 16 * unit), paint);
  }

  @override
  bool shouldRepaint(covariant _JinjiangMarkPainter oldDelegate) => oldDelegate.color != color;
}

class _BrandColors {
  const _BrandColors(this.background, this.foreground);

  final Color background;
  final Color foreground;
}
