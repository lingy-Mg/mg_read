/// User-initiated transfer. Never read the clipboard on open, show a cookie
/// preview, persist the text field, or pass a native exception into the UI.
library;

import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

class SourceLoginCookieDialog extends StatefulWidget {
  const SourceLoginCookieDialog({required this.onCopy, required this.onImport, super.key});
  final Future<void> Function(bool Function()) onCopy;
  final Future<void> Function(String) onImport;

  @override
  State<SourceLoginCookieDialog> createState() => _SourceLoginCookieDialogState();
}

class _SourceLoginCookieDialogState extends State<SourceLoginCookieDialog> {
  final _input = TextEditingController();
  bool _exporting = false;
  bool _working = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  bool _active() =>
      mounted && ModalRoute.of(context)?.isCurrent == true && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<void> _submit() async {
    if (_working) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      if (_exporting) {
        await widget.onCopy(_active);
      } else {
        final header = _input.text;
        _input.clear();
        await widget.onImport(header);
      }
      if (mounted) Navigator.of(context).pop(!_exporting);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _error = switch (error) {
          CookieTransferFailure.invalid => '请粘贴完整的 Cookie，格式为 name=value; name2=value2。不要粘贴整段请求或 Set-Cookie。',
          CookieTransferFailure.empty => '没有可导出的登录信息。请先完成网页登录，再返回重试。',
          CookieTransferFailure.unsupported => '当前环境不支持独立的 Cookie 管理，请使用网页登录。',
          CookieTransferFailure.busy => '请关闭内置网页或调试窗口，等当前加载完成后重试。',
          CookieTransferFailure.expired => '未能验证登录，已恢复原 Cookie。请检查网络或重新导出。',
          CookieTransferFailure.restoreFailed => '未能恢复原登录信息，请重新网页登录。',
          _ => _exporting ? '无法导出 Cookie，请确认登录状态后重试。' : '导入失败，请检查网络或重新网页登录。',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_working,
      child: MotionAlertDialog(
        scrollable: true,
        title: const Text('无名小站 · 登录 Cookie'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('导入'), icon: Icon(Icons.input_rounded)),
                  ButtonSegment(value: true, label: Text('导出'), icon: Icon(Icons.copy_rounded)),
                ],
                selected: {_exporting},
                onSelectionChanged: _working
                    ? null
                    : (next) => setState(() {
                        _input.clear();
                        _error = null;
                        _exporting = next.single;
                      }),
              ),
              const SizedBox(height: 16),
              if (_exporting)
                const Text('将复制本机保存的 Cookie，导入时才会联网验证。其他应用或剪贴板同步服务可能读取它并登录你的账号。请仅在自己的设备间使用，用完后清空剪贴板。')
              else ...[
                Text('只粘贴你本人在 www.hgeme.com 的 Cookie。导入将替换本机该站的登录信息，保存 ${SourceCookieTransfer.lifetime.inDays} 天，网站可能提前使其失效。'),
                const SizedBox(height: 12),
                TextField(
                  controller: _input,
                  enabled: !_working,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  autofillHints: null,
                  keyboardType: TextInputType.visiblePassword,
                  decoration: const InputDecoration(
                    labelText: 'Cookie',
                    hintText: 'name=value; name2=value2',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              if (_error case final message?) ...[
                const SizedBox(height: 12),
                Text(message, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
              if (_working) ...[
                const SizedBox(height: 16),
                const MotionLinearProgressIndicator(),
                const SizedBox(height: 8),
                Text(_exporting ? '正在复制本机 Cookie…' : '正在验证登录状态…'),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: _working ? null : () => Navigator.of(context).pop(), child: const Text('取消')),
          FilledButton(onPressed: _working ? null : _submit, child: Text(_exporting ? '确认复制' : '导入并验证')),
        ],
      ),
    );
  }
}
