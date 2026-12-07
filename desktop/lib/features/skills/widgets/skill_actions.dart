import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../app/providers/workspace_providers.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../skills_controller.dart';

Future<void> showSkillConversation(
  BuildContext context,
  WidgetRef ref, {
  required bool Function() verifyProfile,
  SkillItem? skill,
}) async {
  final profile = ref.read(skillsControllerProvider).agentsDir;
  if (profile == null) return;
  final agents = ref
      .read(workspaceControllerProvider)
      .cliStatuses
      .where((status) => status.isAvailable)
      .map((status) => status.agent)
      .toList();
  final agent = await showDialog<AgentKind>(
    context: context,
    builder: (dialogContext) => ModalDialogShell(
      title: skill == null ? '新增技能' : '修改 ${p.basename(skill.dirPath)}',
      body: agents.isEmpty
          ? const Text('未检测到可用的智能体 CLI。请先在「设置与日志」配置路径。')
          : const Text('选择智能体，在终端对话中说明需求。'),
      footer: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: [
          AppButton.secondary(
            label: '取消',
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
          for (final agent in agents)
            AppButton.primary(
              label: agent.displayName,
              onPressed: () => Navigator.of(dialogContext).pop(agent),
            ),
        ],
      ),
    ),
  );
  if (agent == null || !context.mounted || !verifyProfile()) return;
  final error = await ref
      .read(skillsControllerProvider.notifier)
      .launchSkillConversation(profile: profile, agent: agent, skill: skill);
  if (error != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
  }
}

Future<void> confirmSkillRemoval(
  BuildContext context,
  WidgetRef ref,
  SkillItem skill, {
  required bool Function() verifyProfile,
}) async {
  final profile = ref.read(skillsControllerProvider).agentsDir;
  if (profile == null) return;
  final confirmed = await ConfirmDialog.show(
    context,
    title: '删除技能',
    message: '将从当前配置移除 ${p.basename(skill.dirPath)}，并保留一份可恢复的备份。\n'
        '配置目录 $profile',
    callout: '同步后，此共享技能会从所有已同步的智能体中移除。请谨慎操作。',
    confirmLabel: '删除并保留备份',
    isDestructive: true,
  );
  if (!confirmed || !context.mounted || !verifyProfile()) return;
  final messenger = ScaffoldMessenger.of(context);
  final result = await ref
      .read(skillsControllerProvider.notifier)
      .removeSharedSkill(profile: profile, skill: skill);
  if (messenger.mounted) {
    messenger.showSnackBar(SnackBar(content: Text(result)));
  }
}
