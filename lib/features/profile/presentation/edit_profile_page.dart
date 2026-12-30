/// 本地个人资料编辑页。
///
/// 职责：
/// - 编辑资料卡展示的昵称和个性签名。
/// - 明确说明资料仅保存在当前设备，并呈现持久化结果。
///
/// 注意：
/// - 内置头像仅用于本地展示，本页不申请相册权限或上传文件。
/// - 保存失败时保留用户输入，不自动退出页面。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_panel.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_overview_card.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_traversal.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/tv_text_input_navigation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/application/profile_identity_store.dart';
import 'package:mg_read/features/profile/domain/profile_identity.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

final class EditProfilePage extends ConsumerStatefulWidget {
  const EditProfilePage({required this.onBackRequested, super.key});

  final VoidCallback onBackRequested;

  @override
  ConsumerState<EditProfilePage> createState() => _EditProfilePageState();
}

final class _EditProfilePageState extends ConsumerState<EditProfilePage> {
  final _formKey = GlobalKey<FormState>();
  final _saveErrorKey = GlobalKey();
  final _displayNameFocus = FocusNode();
  final _mottoFocus = FocusNode();
  final _saveFocus = FocusNode();
  late final TextEditingController _displayNameController;
  late final TextEditingController _mottoController;
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    // 编辑页只取一次已加载的本机快照。等待资料流首帧会先填入默认值，后续通知也不能覆盖草稿。
    final identity = ref.read(profileIdentityStoreProvider).read();
    _displayNameController = TextEditingController(text: identity.displayName);
    _mottoController = TextEditingController(text: identity.motto);
  }

  @override
  void dispose() {
    _displayNameFocus.dispose();
    _mottoFocus.dispose();
    _saveFocus.dispose();
    _displayNameController.dispose();
    _mottoController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tv = TvModeScope.isEnabled(context);
    final availableHeight = MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).top - MediaQuery.viewInsetsOf(context).bottom;
    final saveInHeader = !tv && availableHeight < 260;
    final page = MotionScaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        child: AppSecondaryPageContent(
          child: Column(
            children: <Widget>[
              AppSecondaryPageTopBar(
                title: '编辑资料',
                onBack: widget.onBackRequested,
                actions: [
                  if (saveInHeader)
                    AppSecondaryPageIconButton(
                      key: const Key('edit-profile-save'),
                      label: _saving ? '正在保存' : '保存资料',
                      icon: _saving ? Icons.hourglass_top_rounded : Icons.check_rounded,
                      onPressed: _save,
                    ),
                ],
              ),
              Expanded(
                child: Form(
                  key: _formKey,
                  // 只有两个输入框，保持挂载以便短屏上也能校验并定位到屏幕外的字段。
                  child: SingleChildScrollView(
                    key: const Key('edit-profile-content'),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(
                      AppDetailMetrics.horizontalPadding,
                      AppSpacing.regular,
                      AppDetailMetrics.horizontalPadding,
                      AppSpacing.section,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        ProfilePanel(
                          key: const Key('edit-profile-local-header'),
                          child: ListenableBuilder(
                            listenable: Listenable.merge([_displayNameController, _mottoController]),
                            builder: (context, _) => ProfileIdentityHeader(
                              displayName: _displayNameController.text.trim().isEmpty ? '昵称' : _displayNameController.text.trim(),
                              motto: _mottoController.text.trim().isEmpty ? '个性签名' : _mottoController.text.trim(),
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.comfortable),
                        _ProfileFieldsCard(
                          displayNameController: _displayNameController,
                          mottoController: _mottoController,
                          displayNameFocus: _displayNameFocus,
                          mottoFocus: _mottoFocus,
                          saveFocus: _saveFocus,
                          enabled: !_saving,
                        ),
                        if (_saveError != null)
                          Padding(
                            key: _saveErrorKey,
                            padding: const EdgeInsets.only(top: AppSpacing.regular),
                            child: ProfileNotice(
                              key: const Key('edit-profile-save-error'),
                              icon: Icons.error_outline_rounded,
                              message: _saveError!,
                              warning: true,
                            ),
                          ),
                        const SizedBox(height: AppSpacing.regular),
                        const ProfileNotice(icon: Icons.lock_outline_rounded, message: '资料仅当前设备可见，不会上传或同步。'),
                      ],
                    ),
                  ),
                ),
              ),
              if (!saveInHeader) _ProfileSaveBar(focusNode: _saveFocus, saving: _saving, onPressed: _save),
            ],
          ),
        ),
      ),
    );
    if (!tv) return page;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true, includeRepeats: false): _saveFromKeyboard,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true, includeRepeats: false): _saveFromKeyboard,
      },
      child: page,
    );
  }

  void _saveFromKeyboard() {
    // Leave incomplete text with the IME, including an in-progress Chinese composition.
    if (_saving || !_displayNameController.value.composing.isCollapsed || !_mottoController.value.composing.isCollapsed) return;
    _save();
  }

  Future<void> _save() async {
    final form = _formKey.currentState;
    if (_saving || form == null) return;
    final tv = TvModeScope.isEnabled(context);
    final invalid = form.validateGranularly();
    if (invalid.isNotEmpty) {
      final field = invalid.first.widget;
      if (field is MotionTextFormField && field.focusNode != null) {
        if (tv) {
          requestTvFocus(field.focusNode!, alignment: .5, alignmentPolicy: ScrollPositionAlignmentPolicy.explicit);
        } else {
          field.focusNode!.requestFocus();
        }
      }
      return;
    }
    if (tv) {
      _saveFocus.requestFocus();
    } else {
      FocusScope.of(context).unfocus();
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final identity = ProfileIdentity(displayName: _displayNameController.text.trim(), motto: _mottoController.text.trim());
    try {
      await ref.read(profileIdentityStoreProvider).save(identity);
      if (mounted) widget.onBackRequested();
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = '资料保存失败，请稍后重试。';
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _saveErrorKey.currentContext;
        if (target != null) Scrollable.ensureVisible(target, alignment: 0);
      });
    }
  }
}

class _ProfileFieldsCard extends StatelessWidget {
  const _ProfileFieldsCard({
    required this.displayNameController,
    required this.mottoController,
    required this.displayNameFocus,
    required this.mottoFocus,
    required this.saveFocus,
    required this.enabled,
  });

  final TextEditingController displayNameController;
  final TextEditingController mottoController;
  final FocusNode displayNameFocus, mottoFocus, saveFocus;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return ProfilePanel(
      padding: const EdgeInsets.all(AppSpacing.comfortable),
      child: Column(
        children: <Widget>[
          TvTextInputNavigation(
            child: MotionTextFormField(
              key: const Key('edit-profile-display-name'),
              controller: displayNameController,
              focusNode: displayNameFocus,
              enabled: enabled,
              maxLength: ProfileIdentity.displayNameMaxLength,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: '昵称', hintText: '请输入昵称', prefixIcon: Icon(Icons.person_outline_rounded)),
              validator: (String? value) {
                final text = value?.trim() ?? '';
                if (text.isEmpty) return '昵称不能为空';
                if (text.length > ProfileIdentity.displayNameMaxLength) {
                  return '昵称不能超过 ${ProfileIdentity.displayNameMaxLength} 个字符';
                }
                return null;
              },
            ),
          ),
          const SizedBox(height: AppSpacing.compact),
          TvTextInputNavigation(
            child: MotionTextFormField(
              key: const Key('edit-profile-motto'),
              controller: mottoController,
              focusNode: mottoFocus,
              enabled: enabled,
              maxLength: ProfileIdentity.mottoMaxLength,
              minLines: 2,
              maxLines: 3,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: '个性签名',
                hintText: '写下一句喜欢的话',
                alignLabelWithHint: true,
                prefixIcon: Icon(Icons.edit_note_rounded),
              ),
              validator: (String? value) {
                final text = value?.trim() ?? '';
                if (text.isEmpty) return '个性签名不能为空';
                if (text.length > ProfileIdentity.mottoMaxLength) {
                  return '个性签名不能超过 ${ProfileIdentity.mottoMaxLength} 个字符';
                }
                return null;
              },
              onFieldSubmitted: (_) {
                if (!enabled) return;
                if (TvModeScope.isEnabled(context)) {
                  saveFocus.requestFocus();
                } else {
                  FocusScope.of(context).unfocus();
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileSaveBar extends StatelessWidget {
  const _ProfileSaveBar({required this.focusNode, required this.saving, required this.onPressed});

  final FocusNode focusNode;
  final bool saving;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.pageBackground,
        border: Border(top: BorderSide(color: tokens.divider)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(
          AppDetailMetrics.horizontalPadding,
          AppSpacing.regular,
          AppDetailMetrics.horizontalPadding,
          AppSpacing.regular,
        ),
        child: TvModeScope.isEnabled(context)
            ? TvFocusable(
                key: const Key('edit-profile-save'),
                focusNode: focusNode,
                onPressed: onPressed,
                child: Text(saving ? '正在保存…' : '保存资料'),
              )
            : FilledButton(
                key: const Key('edit-profile-save'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(AppSpacing.minimumTouchTarget),
                  shape: const RoundedRectangleBorder(borderRadius: AppRadii.control),
                ),
                onPressed: saving ? null : onPressed,
                child: saving
                    ? const SizedBox.square(dimension: 20, child: MotionCircularProgressIndicator(strokeWidth: 2))
                    : const Text('保存资料'),
              ),
      ),
    );
  }
}
