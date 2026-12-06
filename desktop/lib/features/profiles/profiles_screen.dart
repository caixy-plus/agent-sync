import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app/navigation.dart';
import '../../app/providers/core_providers.dart';
import '../../app/providers/workspace_providers.dart';
import '../../app/theme/app_theme.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_state_view.dart';
import '../../shared/widgets/error_banner.dart';
import 'profiles_controller.dart';
import 'widgets/git_branch_dialog.dart';
import 'widgets/profile_card.dart';
import 'widgets/profile_modals.dart';
import 'widgets/template_card.dart';

/// Profiles & Template Center matching `.pen` `02-Profiles-Templates` (`clCmT`).
class ProfilesScreen extends ConsumerWidget {
  const ProfilesScreen({super.key});

  Future<void> _addExistingProfile(BuildContext context, WidgetRef ref) async {
    final env = ref.read(envContextProvider);
    final profiles = ref.read(workspaceControllerProvider).registry.profiles;
    final manager = ref.read(profileManagerProvider);
    final picker = ref.read(nativeFilePickerProvider);
    final defaultIsRegistered = profiles.any(
      (profile) => p.equals(profile.path, env.defaultAgentsDir),
    );
    final added = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AddExistingProfileDialog(
        initialPath: defaultIsRegistered ? '' : env.defaultAgentsDir,
        homeDir: env.homeDir,
        onPickDirectory: (path) => picker.pickDirectory(
          initialDirectory: path,
          prompt: '选择现有配置目录',
        ),
        onRegister: (name, path) async {
          await manager.registerExistingProfile(name: name, path: path);
        },
      ),
    );
    if (added == true && context.mounted) {
      await ref.read(workspaceControllerProvider.notifier).refreshSnapshotOnly();
    }
  }

  Future<void> _switchOrResync(
    BuildContext context,
    WidgetRef ref,
    String profileId,
  ) async {
    final workspace = ref.read(workspaceControllerProvider.notifier);
    if (ref.read(workspaceControllerProvider).activeProfile?.id == profileId) {
      await workspace.syncNow();
      return;
    }
    final canProceed = await confirmUnsavedChangesIfNeeded(context, ref);
    if (canProceed && context.mounted) await workspace.switchProfile(profileId);
  }

  Future<void> _openNewOrCloneModal(
    BuildContext context,
    WidgetRef ref, {
    required NewProfileSourceMode initialMode,
    String? initialTemplateId,
    String? initialSourceProfileId,
  }) async {
    final snapshot = ref.read(workspaceControllerProvider);
    final picker = ref.read(nativeFilePickerProvider);

    final result = await NewOrCloneProfileDialog.show(
      context,
      initialMode: initialMode,
      templates: snapshot.templates,
      profiles: snapshot.registry.profiles,
      initialTemplateId: initialTemplateId,
      initialSourceProfileId: initialSourceProfileId,
      onPickDirectory: (String? current) => picker.pickDirectory(
        initialDirectory: current,
        prompt: '选择配置套存储目录',
      ),
    );
    if (!context.mounted || result == null) return;

    if (result.setActive) {
      final canProceed = await confirmUnsavedChangesIfNeeded(context, ref);
      if (!canProceed || !context.mounted) return;
    }

    final ctrl = ref.read(profilesControllerProvider.notifier);
    if (result.mode == NewProfileSourceMode.fromTemplate) {
      final tmpl = result.template;
      await ctrl.createFromTemplate(
        name: result.name,
        templateId: tmpl?.id ?? 'standard',
        isBuiltIn: tmpl?.isBuiltIn ?? true,
        builtInKind: tmpl?.builtInKind ?? TemplateKind.standard,
        targetPath: result.targetPath,
        initGit: result.initGit,
        setActive: result.setActive,
        notes: result.notes,
      );
    } else if (result.sourceProfileId != null &&
        result.sourceProfileId!.isNotEmpty) {
      await ctrl.cloneProfile(
        sourceProfileId: result.sourceProfileId!,
        newName: result.name,
        targetPath: result.targetPath,
        setActive: result.setActive,
        notes: result.notes,
      );
    }
  }

  Future<void> _handleEditProfile(
    BuildContext context,
    WidgetRef ref,
    AgentProfile profile,
  ) async {
    final ctrl = ref.read(profilesControllerProvider.notifier);
    final edited = await EditProfileDialog.show(
      context,
      profile: profile,
      onOpenFolder: () => ctrl.openFolder(profile.id),
    );
    if (!context.mounted || edited == null) return;
    await ctrl.updateProfile(
      profileId: profile.id,
      name: edited.name,
      notes: edited.notes,
    );
  }

  Future<void> _handleDeleteProfile(
    BuildContext context,
    WidgetRef ref,
    AgentProfile profile,
  ) async {
    var deleteDir = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) {
        final t = ctx.tokens;
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setLocalState) {
            return ModalDialogShell(
              title: '删除配置套「${profile.name}」',
              maxWidth: 420,
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '此操作将从桌面端注册表中移除该配置套。',
                    style: t.sans(fontSize: 12, color: t.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: t.bgCanvas,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: t.borderSubtle),
                    ),
                    child: Text(
                      profile.path,
                      style: t.tabularMono(fontSize: 11, color: t.textPrimary),
                    ),
                  ),
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    value: deleteDir,
                    onChanged: (bool? v) =>
                        setLocalState(() => deleteDir = v ?? false),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      '同时删除磁盘目录及所有文件（不可恢复）',
                      style: t.sans(fontSize: 12, color: t.statusError),
                    ),
                  ),
                ],
              ),
              footer: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: <Widget>[
                  AppButton.secondary(
                    label: '取消',
                    onPressed: () => Navigator.of(ctx).pop(false),
                  ),
                  AppButton.destructive(
                    label: '确认删除',
                    solid: true,
                    onPressed: () => Navigator.of(ctx).pop(true),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    if (!context.mounted || confirmed != true) return;
    await ref
        .read(profilesControllerProvider.notifier)
        .deleteProfile(profile.id, deleteDirectory: deleteDir);
  }

  Future<void> _handleOpenBranchModal(
    BuildContext context,
    WidgetRef ref,
    AgentProfile profile,
    ProfileGitStatus gitStatus,
  ) async {
    final isActive =
        ref.read(workspaceControllerProvider).activeProfile?.id == profile.id;
    if (isActive) {
      final canProceed = await confirmUnsavedChangesIfNeeded(context, ref);
      if (!canProceed || !context.mounted) return;
    }

    final branchResult = await GitBranchDialog.show(
      context,
      profile: profile,
      gitStatus: gitStatus,
      onCheckout: ({required String branchName, required bool createNew}) {
        return ref.read(workspaceControllerProvider.notifier).checkoutBranch(
              profileId: profile.id,
              branchName: branchName,
              createNew: createNew,
            );
      },
    );
    if (branchResult != null && branchResult.success && context.mounted) {
      await ref
          .read(profilesControllerProvider.notifier)
          .refreshGitStatuses(ref.read(workspaceControllerProvider).registry.profiles);
    }
  }

  Future<void> _handleApplyTemplate(
    BuildContext context,
    WidgetRef ref,
    ProfileTemplate template,
  ) async {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;

    final canProceed = await confirmUnsavedChangesIfNeeded(context, ref);
    if (!canProceed || !context.mounted) return;

    var mode = TemplateApplyMode.addMissingOnly;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) {
        final t = ctx.tokens;
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setLocalState) {
            return ModalDialogShell(
              title: '套用模板「${template.name}」',
              subtitle: '目标配置套: ${active.name} (${active.path})',
              maxWidth: 440,
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '选择合并策略（套用后将自动同步 ${AgentKind.values.length} 个智能体）',
                    style: t.sans(fontSize: 12, color: t.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  RadioGroup<TemplateApplyMode>(
                    groupValue: mode,
                    onChanged: (TemplateApplyMode? v) {
                      if (v != null) setLocalState(() => mode = v);
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        RadioListTile<TemplateApplyMode>(
                          value: TemplateApplyMode.addMissingOnly,
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(
                            '仅补齐缺失文件（推荐）',
                            style: t.sans(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          subtitle: Text(
                            '保留现有自定义修改，仅写入目标中缺少的规则与技能',
                            style: t.sans(fontSize: 11, color: t.textMuted),
                          ),
                        ),
                        RadioListTile<TemplateApplyMode>(
                          value: TemplateApplyMode.overwriteCanonical,
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(
                            '覆盖同名规范文件',
                            style: t.sans(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          subtitle: Text(
                            '用模板中的文件覆盖目标配置目录中的同名文件',
                            style: t.sans(fontSize: 11, color: t.textMuted),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              footer: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: <Widget>[
                  AppButton.secondary(
                    label: '取消',
                    onPressed: () => Navigator.of(ctx).pop(false),
                  ),
                  AppButton.primary(
                    label: '套用并一键同步',
                    onPressed: () => Navigator.of(ctx).pop(true),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    if (!context.mounted || confirmed != true) return;

    await ref.read(workspaceControllerProvider.notifier).applyTemplate(
          profileId: active.id,
          templateId: template.id,
          mode: mode,
        );
  }

  Future<void> _handleSaveCurrentAsTemplate(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;

    final result = await SaveAsTemplateDialog.show(
      context,
      sourceProfileName: active.name,
    );
    if (!context.mounted || result == null) return;

    await ref.read(profilesControllerProvider.notifier).saveAsTemplate(
          profileId: active.id,
          templateName: result.name,
          description: result.description,
          overwrite: result.overwrite,
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final snapshot = ref.watch(workspaceControllerProvider);
    final pageState = ref.watch(profilesControllerProvider);
    final profiles = snapshot.registry.profiles;
    final activeId = snapshot.activeProfile?.id;
    final syncTarget = snapshot.switchingProfileId ?? activeId;
    final canSwitch = !snapshot.isSyncing && !snapshot.isMutatingProfile;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Header
          LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints constraints) {
              final titleBlock = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '配置目录与模板中心',
                    style: t.sans(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: t.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '自由切换多套配置目录、Git 分支，或套用模板一键同步全部智能体',
                    style: t.sans(fontSize: 12, color: t.textSecondary),
                  ),
                ],
              );
              final actions = Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  AppButton.secondary(
                    label: '添加现有目录',
                    icon: Icons.folder_open_outlined,
                    onPressed: () => _addExistingProfile(context, ref),
                  ),
                  AppButton.primary(
                    label: '新建配置套',
                    icon: Icons.add,
                    onPressed: () => _openNewOrCloneModal(
                      context,
                      ref,
                      initialMode: NewProfileSourceMode.fromTemplate,
                    ),
                  ),
                ],
              );

              if (constraints.maxWidth >= 540) {
                return Row(
                  children: <Widget>[
                    Expanded(child: titleBlock),
                    const SizedBox(width: 12),
                    actions,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  titleBlock,
                  const SizedBox(height: 10),
                  actions,
                ],
              );
            },
          ),

          if (pageState.errorMessage != null ||
              snapshot.errorMessage != null) ...<Widget>[
            const SizedBox(height: 14),
            ErrorBanner(
              title: pageState.errorMessage != null
                  ? '配置套操作失败'
                  : (snapshot.errorTitle ?? '操作失败'),
              message: pageState.errorMessage ?? snapshot.errorMessage!,
              commandSnippet: pageState.errorMessage != null
                  ? null
                  : snapshot.errorCommand,
              onDismiss: () {
                ref.read(profilesControllerProvider.notifier).clearError();
                ref.read(workspaceControllerProvider.notifier).dismissError();
              },
            ),
          ],

          const SizedBox(height: 18),
          Text(
            '已管理配置目录（支持复制、修改与 Git 分支切换）',
            style: t.sans(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 10),

          if (profiles.isEmpty)
            EmptyStateView(
              icon: Icons.folder_copy_outlined,
              title: '暂无已登记配置套',
              subtitle: '点击右上角「新建配置套」创建新的隔离配置目录。',
              actionLabel: '新建配置套',
              actionIcon: Icons.add,
              onAction: () => _openNewOrCloneModal(
                context,
                ref,
                initialMode: NewProfileSourceMode.fromTemplate,
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (var i = 0; i < profiles.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: 10),
                  ProfileCard(
                    profile: profiles[i],
                    isActive: profiles[i].id == activeId,
                    isSyncing: snapshot.isSyncing && profiles[i].id == syncTarget,
                    gitStatus:
                        pageState.gitStatusByProfileId[profiles[i].id] ??
                            (profiles[i].id == activeId
                                ? snapshot.activeGitStatus
                                : null),
                    onSwitchOrResync: canSwitch
                        ? () => _switchOrResync(context, ref, profiles[i].id)
                        : null,
                    onOpenBranchModal: () async {
                      final git =
                          pageState.gitStatusByProfileId[profiles[i].id] ??
                              (profiles[i].id == activeId
                                  ? snapshot.activeGitStatus
                                  : null);
                      if (git != null && git.isGitRepo) {
                        await _handleOpenBranchModal(
                          context,
                          ref,
                          profiles[i],
                          git,
                        );
                        return;
                      }
                      final ok = await ConfirmDialog.show(
                        context,
                        title: '初始化本地 Git 仓库',
                        message:
                            '配置目录 ${profiles[i].path} 尚未初始化 Git 仓库。是否立即初始化本地 Git（main 分支）？',
                        confirmLabel: '初始化 Git',
                      );
                      if (ok && context.mounted) {
                        await ref
                            .read(workspaceControllerProvider.notifier)
                            .initGitAndBindRemote(agentsDir: profiles[i].path);
                        await ref
                            .read(profilesControllerProvider.notifier)
                            .refreshGitStatuses(profiles);
                      }
                    },
                    onClone: () => _openNewOrCloneModal(
                      context,
                      ref,
                      initialMode: NewProfileSourceMode.cloneExisting,
                      initialSourceProfileId: profiles[i].id,
                    ),
                    onEdit: () =>
                        _handleEditProfile(context, ref, profiles[i]),
                    onOpenFolder: () => ref
                        .read(profilesControllerProvider.notifier)
                        .openFolder(profiles[i].id),
                    onDelete: (!profiles[i].isDefault &&
                            profiles[i].id != activeId)
                        ? () =>
                            _handleDeleteProfile(context, ref, profiles[i])
                        : null,
                  ),
                ],
              ],
            ),

          const SizedBox(height: 22),

          // Section 2 — Templates
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: <Widget>[
              Text(
                '模板库（一键套用并同步 ${AgentKind.values.length} 个智能体）',
                style: t.sans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: t.textSecondary,
                ),
              ),
              AppButton.secondary(
                label: '保存当前为模板',
                icon: Icons.bookmark_add_outlined,
                compact: true,
                onPressed: snapshot.activeProfile == null
                    ? null
                    : () => _handleSaveCurrentAsTemplate(context, ref),
              ),
            ],
          ),
          const SizedBox(height: 10),

          LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints constraints) {
              final cols = constraints.maxWidth >= 640 ? 3 : 2;
              const gap = 12.0;
              final templates = snapshot.templates;
              final rows = <Widget>[];
              for (var i = 0; i < templates.length; i += cols) {
                final slice = templates.sublist(
                  i,
                  (i + cols).clamp(0, templates.length),
                );
                rows.add(
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        for (var j = 0; j < slice.length; j++) ...<Widget>[
                          if (j > 0) const SizedBox(width: gap),
                          Expanded(
                            child: TemplateCard(
                              template: slice[j],
                              onApply: () => _handleApplyTemplate(
                                context,
                                ref,
                                slice[j],
                              ),
                              onCreateProfile: () => _openNewOrCloneModal(
                                context,
                                ref,
                                initialMode: NewProfileSourceMode.fromTemplate,
                                initialTemplateId: slice[j].id,
                              ),
                              onDelete: slice[j].isBuiltIn
                                  ? null
                                  : () async {
                                      final ok = await ConfirmDialog.show(
                                        context,
                                        title: '删除自定义模板「${slice[j].name}」',
                                        message: '删除后无法恢复，确定要移除此自定义模板吗？',
                                        confirmLabel: '删除模板',
                                        isDestructive: true,
                                      );
                                      if (ok && context.mounted) {
                                        await ref
                                            .read(
                                              profilesControllerProvider
                                                  .notifier,
                                            )
                                            .deleteCustomTemplate(slice[j].id);
                                      }
                                    },
                            ),
                          ),
                        ],
                        for (var k = slice.length; k < cols; k++) ...<Widget>[
                          const SizedBox(width: gap),
                          const Expanded(child: SizedBox.shrink()),
                        ],
                      ],
                    ),
                  ),
                );
                if (i + cols < templates.length) {
                  rows.add(const SizedBox(height: gap));
                }
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rows,
              );
            },
          ),
        ],
      ),
    );
  }
}
