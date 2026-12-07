import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/workspace_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../skills_controller.dart';
import 'skill_actions.dart';

enum _SkillAction { create, edit, remove }

typedef _SkillSelection = ({_SkillAction action, String? name});

const _profileChangedMessage = '当前配置已切换，请重新打开「管理技能」。';

Future<void> showSkillManagement(BuildContext context, WidgetRef ref) async {
  final profile = ref.read(workspaceControllerProvider).activeProfile;
  if (profile == null) return;

  final profileChanged = ValueNotifier(false);
  final subscription = ref.listenManual(
    workspaceControllerProvider.select(
      (state) => (state.activeProfile?.id, state.activeProfile?.path),
    ),
    (_, _) => profileChanged.value = true,
  );

  bool verifyProfile() {
    if (!profileChanged.value &&
        ref.read(skillsControllerProvider).agentsDir == profile.path) {
      return true;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text(_profileChangedMessage)));
    return false;
  }

  try {
    final selection = await showDialog<_SkillSelection>(
      context: context,
      builder: (_) => ValueListenableBuilder<bool>(
        valueListenable: profileChanged,
        builder: (_, changed, _) => _SkillManagementDialog(
          profile: profile,
          profileChanged: changed,
        ),
      ),
    );
    if (selection == null || !context.mounted || !verifyProfile()) return;

    if (selection.action == _SkillAction.create) {
      await showSkillConversation(context, ref, verifyProfile: verifyProfile);
      return;
    }

    final skill = ref
        .read(skillsControllerProvider)
        .skillsByName[selection.name];
    if (skill == null ||
        FileSystemEntity.typeSync(skill.dirPath, followLinks: false) !=
            FileSystemEntityType.directory ||
        !File(skill.skillMdPath).existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('共享技能 ${selection.name} 已不存在，请重新打开「管理技能」。')),
      );
      return;
    }

    if (selection.action == _SkillAction.edit) {
      await showSkillConversation(
        context,
        ref,
        skill: skill,
        verifyProfile: verifyProfile,
      );
    } else {
      await confirmSkillRemoval(
        context,
        ref,
        skill,
        verifyProfile: verifyProfile,
      );
    }
  } finally {
    subscription.close();
    profileChanged.dispose();
  }
}

class _SkillManagementDialog extends ConsumerStatefulWidget {
  const _SkillManagementDialog({
    required this.profile,
    required this.profileChanged,
  });

  final AgentProfile profile;
  final bool profileChanged;

  @override
  ConsumerState<_SkillManagementDialog> createState() =>
      _SkillManagementDialogState();
}

class _SkillManagementDialogState
    extends ConsumerState<_SkillManagementDialog> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _select(_SkillAction action, [String? name]) {
    Navigator.of(context).pop((action: action, name: name));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final state = ref.watch(skillsControllerProvider);
    final canManage =
        !widget.profileChanged && state.agentsDir == widget.profile.path;
    final query = _searchController.text.trim().toLowerCase();
    final names = [
      for (final entry in state.skillsByName.entries)
        if (entry.key.toLowerCase().contains(query) ||
            entry.value.description.toLowerCase().contains(query))
          entry.key,
    ];
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final searchBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
      borderSide: BorderSide(color: t.borderSubtle),
    );

    return ModalDialogShell(
      title: '管理技能',
      subtitle: '当前配置  ${widget.profile.name}',
      maxWidth: 628,
      body: canManage
          ? LayoutBuilder(
              builder: (context, constraints) {
                final search = TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  style: t.sans(fontSize: 12, color: t.textPrimary),
                  decoration: InputDecoration(
                    hintText: '搜索共享技能…',
                    hintStyle: t.sans(fontSize: 12, color: t.textMuted),
                    prefixIcon: Icon(
                      Icons.search,
                      color: t.textSecondary,
                      size: 17,
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: t.bgCanvas,
                    border: searchBorder,
                    enabledBorder: searchBorder,
                  ),
                );
                final add = AppButton.primary(
                  label: '新增技能',
                  icon: Icons.add,
                  onPressed: () => _select(_SkillAction.create),
                );

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (constraints.maxWidth >= 320 * textScale)
                      Row(
                        children: [
                          Expanded(child: search),
                          const SizedBox(width: 12),
                          add,
                        ],
                      )
                    else ...[
                      search,
                      const SizedBox(height: 8),
                      Align(alignment: Alignment.centerRight, child: add),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      '共享技能',
                      style: t.sans(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: t.textSecondary,
                      ),
                    ),
                    Divider(height: 14, color: t.borderSubtle),
                    if (names.isEmpty)
                      Text(
                        query.isEmpty ? '当前配置还没有共享技能。' : '未找到匹配的共享技能。',
                        style: t.sans(fontSize: 12, color: t.textMuted),
                      ),
                    for (final name in names) ...[
                      _SkillManagementRow(
                        name: name,
                        stacked: constraints.maxWidth < 420 * textScale,
                        onEdit: () => _select(_SkillAction.edit, name),
                        onRemove: () => _select(_SkillAction.remove, name),
                      ),
                      Divider(height: 14, color: t.borderSubtle),
                    ],
                  ],
                );
              },
            )
          : Text(
              _profileChangedMessage,
              style: t.sans(fontSize: 12, color: t.textSecondary),
            ),
      footer: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          if (canManage)
            Text(
              '新增和修改将在所选智能体的终端中完成。',
              style: t.sans(fontSize: 11, color: t.textMuted),
            ),
          AppButton.secondary(
            label: '关闭',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}

class _SkillManagementRow extends StatelessWidget {
  const _SkillManagementRow({
    required this.name,
    required this.stacked,
    required this.onEdit,
    required this.onRemove,
  });

  final String name;
  final bool stacked;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final label = Text(
      name,
      style: t.tabularMono(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: t.textPrimary,
      ),
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        AppButton.secondary(
          label: '用智能体修改',
          icon: Icons.edit_outlined,
          compact: true,
          tooltip: '用智能体修改 $name',
          onPressed: onEdit,
        ),
        AppButton.destructive(
          label: '删除技能',
          icon: Icons.delete_outline,
          compact: true,
          tooltip: '删除技能 $name',
          onPressed: onRemove,
        ),
      ],
    );

    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [label, const SizedBox(height: 6), actions],
      );
    }
    return Row(
      children: [
        Expanded(child: label),
        const SizedBox(width: 8),
        actions,
      ],
    );
  }
}
