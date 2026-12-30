/// 视频卡片只展示来源已返回的信息。绘制海报时不打开详情页或解析磁链。
library;

import 'package:flutter/material.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';

class DiscoveryVideoFacts {
  DiscoveryVideoFacts._(this._values);

  final Map<String, String> _values;

  static DiscoveryVideoFacts? of(PluginContentSummary content) {
    if (content.contentKind != PluginContentKind.video || content.attributes.isEmpty) return null;
    final values = {
      for (final a in content.attributes)
        if (a.value.trim().isNotEmpty) a.key: a.value.trim(),
    };
    if (!values.containsKey('videoFacts') && !values.containsKey('doubanRating') && !values.containsKey('imdbRating')) return null;
    return DiscoveryVideoFacts._(values);
  }

  String? get subtitle => _values['videoFacts'];
  String get scores => [
    if (_values['doubanRating'] case final value?) '豆瓣 $value',
    if (_values['imdbRating'] case final value?) 'IMDb $value',
    if (_values['rating'] case final value?) '评分 $value',
  ].join(' · ');

  Iterable<Widget> overlays(BuildContext context, {required bool inBookshelf, required bool hasMetric}) sync* {
    final small = Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white, fontWeight: AppTypography.medium);
    final badge = [?_values['quality'], ?_values['episodeStatus'], if (_values['magnetCount'] case final count?) '磁力 $count'].join(' · ');
    final counts = [
      if (_values['magnetCount'] case final count?) '磁力 $count',
      if (_values['shareCount'] case final count?) '网盘 $count',
      if (_values['streamCount'] case final count?) '播放 $count',
    ].join(' · ');
    if (badge.isNotEmpty && !inBookshelf) {
      yield Positioned(
        left: 4,
        right: 4,
        top: 4,
        child: Align(
          alignment: Alignment.topLeft,
          child: Tooltip(
            message: counts.isEmpty ? badge : counts,
            child: DecoratedBox(
              decoration: const BoxDecoration(color: Color(0x99000000), borderRadius: AppRadii.discoveryCover),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                child: Text(badge, style: small, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            ),
          ),
        ),
      );
    }
    if (hasMetric) return;
    Widget metric(Widget icon, String value, String name) => Semantics(
      label: '$name $value',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 2),
          Text(value, style: small),
        ],
      ),
    );
    final metrics = [
      if (_values['doubanRating'] case final score?) metric(Text('豆', style: small?.copyWith(color: const Color(0xFF75ED9D))), score, '豆瓣'),
      if (_values['imdbRating'] case final score?)
        metric(Text('IMDb', style: small?.copyWith(color: const Color(0xFFFFD568))), score, 'IMDb'),
      if (_values['rating'] case final score?) metric(const Icon(Icons.star_rounded, size: 13, color: Color(0xFFFFD568)), score, '评分'),
      if (_values['heat'] case final heat?)
        metric(const Icon(Icons.local_fire_department_rounded, size: 13, color: Color(0xFFFFAD7E)), heat, '热度'),
    ];
    if (metrics.isEmpty) return;
    yield Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          borderRadius: BorderRadius.vertical(bottom: Radius.circular(6)),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Color(0xC0000000), Color(0xE6000000)],
            stops: [0, .5, 1],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 14, 5, 4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.bottomLeft,
            child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: metrics),
          ),
        ),
      ),
    );
  }
}
