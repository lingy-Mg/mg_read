/// Shared manual LAN endpoint dialog. Its state owns the text controllers so
/// they stay alive for the route's reverse transition after submission.
/// Validation reuses the LAN endpoint policy; network connection is caller-owned.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/lan_sync/domain/lan_endpoint_policy.dart';

typedef ManualTvAddress = ({String address, int port});

Future<ManualTvAddress?> showManualTvAddressDialog(BuildContext context) => showDialog<ManualTvAddress>(
  context: context,
  animationStyle: AppMotion.overlayStyle(context),
  builder: motionOverlayBuilder(context, (_) => const _ManualTvAddressDialog()),
);

final class _ManualTvAddressDialog extends StatefulWidget {
  const _ManualTvAddressDialog();

  @override
  State<_ManualTvAddressDialog> createState() => _ManualTvAddressDialogState();
}

final class _ManualTvAddressDialogState extends State<_ManualTvAddressDialog> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _port = TextEditingController(text: '$lanPeerDefaultPort');
  final _form = GlobalKey<FormState>();

  bool _combined = false;

  bool _validPort(String value) {
    final port = int.tryParse(value.trim());
    return port != null && port > 0 && port <= 65535;
  }

  void _submit() {
    if (_form.currentState?.validate() != true) return;
    final parts = _address.text.trim().split(':');
    Navigator.pop(context, (address: parts.first, port: int.parse(_combined ? parts.last : _port.text.trim())));
  }

  @override
  void dispose() {
    _address.dispose();
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MotionAlertDialog(
    scrollable: true,
    title: const Text('手动连接 TV'),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('在电视上打开“手机辅助 TV”，输入电视的 IP，或粘贴完整地址。如果电视显示其他端口，请一并修改。'),
          const SizedBox(height: AppSpacing.section),
          MotionTextFormField(
            key: const Key('companion-manual-address'),
            controller: _address,
            onChanged: (value) {
              final combined = value.contains(':');
              if (combined != _combined) setState(() => _combined = combined);
            },
            decoration: const InputDecoration(
              labelText: 'TV 的局域网地址',
              hintText: '例如 192.168.1.20',
              prefixIcon: Icon(Icons.tv_rounded),
              errorMaxLines: 3,
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: _combined ? TextInputAction.done : TextInputAction.next,
            onFieldSubmitted: _combined ? (_) => _submit() : null,
            autocorrect: false,
            validator: (value) {
              final parts = (value ?? '').trim().split(':');
              if (!isLanSyncPrivateIpv4(parts.first)) return '请输入有效的局域网 IPv4 地址';
              if (parts.length > 1 && (parts.length != 2 || !_validPort(parts.last))) return '请输入 1–65535 之间的端口';
              return null;
            },
          ),
          const SizedBox(height: AppSpacing.comfortable),
          if (!_combined)
            MotionTextFormField(
              key: const Key('companion-manual-port'),
              controller: _port,
              decoration: const InputDecoration(
                labelText: '端口',
                hintText: '填写 TV 上显示的端口',
                prefixIcon: Icon(Icons.lan_outlined),
                errorMaxLines: 3,
              ),
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              validator: (value) => _validPort(value ?? '') ? null : '请输入 1–65535 之间的端口',
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
      FilledButton(key: const Key('companion-manual-connect'), onPressed: _submit, child: const Text('连接')),
    ],
  );
}
