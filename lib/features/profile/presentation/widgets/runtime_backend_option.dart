/// 运行时的当前选择与可用性由平台持有。TV 在写入期间保留原焦点，
/// 平台页的忙碌保护会丢弃重复确认，无法使用的后端不参与遍历。
library;

import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/features/profile/presentation/widgets/tv_setting_tile.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

class RuntimeBackendOption extends StatelessWidget {
  const RuntimeBackendOption({
    required this.actionKey,
    required this.title,
    required this.description,
    required this.selected,
    required this.supported,
    required this.busy,
    required this.onSelected,
    super.key,
  });

  final Key actionKey;
  final String title;
  final String description;
  final bool selected;
  final bool supported;
  final bool busy;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      return TvSettingTile(
        key: actionKey,
        title: title,
        description: description,
        selected: selected,
        onPressed: supported ? onSelected : null,
      );
    }
    return MotionCard(
      child: MotionListTile(
        key: actionKey,
        title: Text(title),
        subtitle: Text(description),
        selected: selected,
        trailing: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked),
        enabled: !busy && supported,
        onTap: onSelected,
      ),
    );
  }
}
