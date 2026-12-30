/// In-player reference for the controls available on this input platform.
library;

import 'package:flutter/material.dart';

import 'video_player_compact_panel.dart';
import 'video_player_modal.dart';
import 'video_player_visuals.dart';

/// Keeps the settings route underneath so Back returns to the original scroll position.
Future<void> showVideoPlayerInputGuide(BuildContext context) {
  final pointer = videoPlayerUsesPointerControls(context);
  return showVideoPlayerModal<void>(
    context: context,
    maxWidth: pointer ? 380 : 440,
    builder: (_) => VideoPlayerCompactPanel(
      title: pointer ? '鼠标与快捷键' : '手势指南',
      closeKey: const Key('video-player-guide-close'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!pointer) ...[
              const _TapZones(),
              const Padding(
                padding: EdgeInsets.only(top: 8, bottom: 12),
                child: Text(
                  '双击画面对应区域。连续点按同侧，每次再跳 10 秒。',
                  style: TextStyle(fontSize: 12, color: videoPlayerSecondary),
                ),
              ),
            ],
            for (final (index, group)
                in (pointer ? _desktop : _touch).indexed) ...[
              if (index > 0) const Divider(height: 18),
              for (final (input, action) in group)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: VideoPlayerInfoRow(
                    fontSize: 13,
                    labelEm: pointer ? 8 : 6.5,
                    label: Text(
                      input,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: videoPlayerRegular,
                        color: videoPlayerForeground,
                      ),
                    ),
                    value: Text(
                      action,
                      style: const TextStyle(
                        fontSize: 13,
                        color: videoPlayerSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    ),
  );
}

const _touch = [
  [
    ('轻点画面', '显示或隐藏控制栏'),
    ('全屏锁定', '点锁图标切换，按返回键先解锁'),
    ('双指开合', '张开填充，捏合适应，松手生效'),
  ],
  [
    ('左右滑动', '预览进度，松手跳转'),
    ('拖动进度条', '按住上移后横滑微调，松手跳转'),
    ('点击时间', '切换总时长和剩余时间'),
    ('长按画面', '临时加速至 2×，松开恢复。原速已达 2× 时加速至 3×。'),
    ('长按后滑动', '上滑调至 3×，下滑调至 1.5×'),
  ],
  [('左侧上下滑', '调整画面亮度'), ('右侧上下滑', '调整系统音量')],
];

const _desktop = [
  [
    ('单击画面', '播放或暂停'),
    ('双击画面', '进入或退出全屏'),
    ('横向拖动', '预览进度，松开跳转'),
    ('进度条', '悬停预览时间，按住上移后横拖可精细定位'),
    ('点击时间', '切换总时长和剩余时间'),
    ('滚轮或触控板', '在画面上纵向滚动调整播放器音量'),
  ],
  [
    ('空格 / K', '播放或暂停'),
    ('← / → 或 J / L', '短按跳转 10 秒，长按持续加速，松开停止'),
    ('0 – 9', '跳到视频的 0% – 90%'),
    (r'[ / ] / \', '减速、加速、恢复原速'),
    ('Home / End', '跳到开头或结尾'),
  ],
  [
    ('↑ / ↓', '音量增加或减小 5%'),
    ('M', '静音或恢复音量'),
    ('P / N', '上一集或下一集'),
    ('E / A', '打开选集 / 切换画面比例'),
    ('Shift + /', '查看鼠标与快捷键'),
    ('F / Esc', '切换全屏 / 逐层返回'),
  ],
];

class _TapZones extends StatelessWidget {
  const _TapZones();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: videoPlayerControlSurface,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        for (final (icon, label) in const [
          (Icons.replay_10_rounded, '双击后退'),
          (Icons.play_arrow_rounded, '播放 / 暂停'),
          (Icons.forward_10_rounded, '双击快进'),
        ])
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
              child: Column(
                children: [
                  Icon(icon, color: videoPlayerForeground),
                  const SizedBox(height: 6),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final twoLines =
                          constraints.maxWidth <
                          MediaQuery.textScalerOf(context).scale(12) * 4;
                      return Text(
                        twoLines ? label.replaceFirst('双击', '双击\n') : label,
                        semanticsLabel: label,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}
