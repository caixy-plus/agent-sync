import 'dart:async';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../app/navigation.dart';
import '../../../app/providers/core_providers.dart';
import '../../../app/providers/workspace_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/error_banner.dart';
import '../../../shared/widgets/status_pill.dart';
import '../diff/diff_controller.dart';
import 'backup_controller.dart';
import 'widgets/git_backup_card.dart';
import 'widgets/local_export_card.dart';
import 'widgets/scheduled_backup_card.dart';
import 'widgets/zip_import_dialog.dart';

/// Git Backup, Scheduled Backup, and Local `.zip` Export/Import screen (`05`/`05b`).
class BackupScreen extends ConsumerWidget {
  const BackupScreen({super.key});

  Future<String?> _pickOrAskSavePath(
    BuildContext context,
    WidgetRef ref, {
    required String defaultFileName,
    required String prompt,
  }) async {
    final env = ref.read(envContextProvider);
    final picker = ref.read(nativeFilePickerProvider);
    final picked = await picker.pickSaveFile(
      initialDirectory: env.homeDir,
      defaultFileName: defaultFileName,
      prompt: prompt,
      allowedExtensions: const <String>['zip'],
    );
    if (picked != null && picked.trim().isNotEmpty) {
      return picked.trim();
    }
    if (!context.mounted) return null;

    final edited = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => _SavePathDialog(
        title: prompt,
        labelText: '导出 .zip 目标路径',
        confirmLabel: '确认导出',
        initialPath: p.join(env.homeDir, defaultFileName),
      ),
    );
    if (edited == null || edited.trim().isEmpty) return null;
    return edited.trim();
  }

  Future<void> _handleExportCurrent(BuildContext context, WidgetRef ref) async {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;
    final outPath = await _pickOrAskSavePath(
      context,
      ref,
      defaultFileName: '${active.name}-backup.zip',
      prompt: '导出当前配置套 (.zip)',
    );
    if (outPath == null || !context.mounted) return;
    await ref
        .read(backupControllerProvider.notifier)
        .exportActiveProfile(outPath);
  }

  Future<void> _handleExportAll(BuildContext context, WidgetRef ref) async {
    final outPath = await _pickOrAskSavePath(
      context,
      ref,
      defaultFileName: 'agent-sync-all-profiles.zip',
      prompt: '导出全部配置套 (.zip)',
    );
    if (outPath == null || !context.mounted) return;
    await ref
        .read(backupControllerProvider.notifier)
        .exportAllProfiles(outPath);
  }

  Future<void> _handleImportZip(BuildContext context, WidgetRef ref) async {
    final env = ref.read(envContextProvider);
    final picker = ref.read(nativeFilePickerProvider);
    var zipPath = await picker.pickZipFile(
      initialDirectory: env.homeDir,
      prompt: '选择要导入的 .zip 配置包',
    );
    if (!context.mounted) return;
    if (zipPath == null || zipPath.trim().isEmpty) {
      return;
    }

    final ctrl = ref.read(backupControllerProvider.notifier);
    final inspection = await ctrl.inspectZip(zipPath.trim());
    if (!context.mounted || inspection == null) return;

    final selection = await ZipImportDialog.show(
      context,
      zipPath: zipPath.trim(),
      inspection: inspection,
      defaultParentDir: env.homeDir,
    );
    if (!context.mounted || selection == null) return;

    final ok = await ctrl.importZipAsProfile(
      zipPath: zipPath.trim(),
      targetDir: selection.targetDir,
      profileName: selection.profileName,
      bundleProfileSlug: selection.bundleProfileSlug,
      setActive: selection.setActive,
    );
    if (!context.mounted) return;
    if (ok) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text('已导入配置套「${selection.profileName}」'),
            duration: const Duration(seconds: 2),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspace = ref.watch(workspaceControllerProvider);
    final backupState = ref.watch(backupControllerProvider);
    final ctrl = ref.read(backupControllerProvider.notifier);
    final scheduleState =
        workspace.backupSchedule ??
        ref.read(backupSchedulerProvider).currentState;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _BackupHeader(backupState: backupState),
          const SizedBox(height: 14),
          if (backupState.isDiverged) ...<Widget>[
            ErrorBanner(
              title: 'Git 远端分支已分叉 — 已安全中止推送',
              message:
                  '本地领先 ${backupState.inspection?.aheadCount ?? 0} 个提交、落后远端 ${backupState.inspection?.behindCount ?? 0} 个提交。桌面端绝不执行 force push，请先变基同步后重试：',
              commandSnippet: backupState.divergedCommand,
              primaryActionLabel: '转交智能体合并冲突',
              primaryActionIcon: Icons.auto_awesome,
              onPrimaryAction: () {
                ref
                    .read(diffControllerProvider.notifier)
                    .setFocus(HandoffTaskFocus.resolveGitConflict);
                unawaited(navigateWithGuard(context, ref, AppTab.diff));
              },
              retryLabel: '重新检查',
              onRetry: () => unawaited(ctrl.refreshPreview(fetchRemote: true)),
            ),
            const SizedBox(height: 12),
          ],
          if (backupState.errorMessage != null) ...<Widget>[
            ErrorBanner(
              title: backupState.errorTitle ?? '备份操作异常',
              message: backupState.errorMessage!,
              commandSnippet: backupState.errorCommand,
              isWarning: backupState.lockBusy,
              onDismiss: ctrl.clearError,
            ),
            const SizedBox(height: 12),
          ],
          LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints constraints) {
              final activeAgentsDir =
                  backupState.inspectedAgentsDir ??
                  workspace.activeProfile?.path;
              final leftColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  GitBackupCard(
                    key: ValueKey<String?>(activeAgentsDir),
                    agentsDir: activeAgentsDir,
                    inspection: backupState.inspection,
                    preview: backupState.preview,
                    lastPushResult: backupState.lastPushResult,
                    isLoadingPreview: backupState.isLoadingPreview,
                    isPushing: backupState.isPushing,
                    isMutatingProfile: workspace.isMutatingProfile,
                    onRefreshPreview: () =>
                        unawaited(ctrl.refreshPreview(fetchRemote: true)),
                    onBackupNow: (String msg) => unawaited(ctrl.backupNow(msg)),
                    onInitGitAndBindRemote: (String? remoteUrl) => unawaited(
                      ctrl.initGitAndBindRemote(remoteUrl: remoteUrl),
                    ),
                    onOpenProfilesForBranch: () => ref
                        .read(navigationProvider.notifier)
                        .goTo(AppTab.profiles),
                  ),
                  const SizedBox(height: 12),
                  ScheduledBackupCard(
                    scheduleState: scheduleState,
                    isRunningNow: backupState.isRunningSchedule,
                    onSaveConfig: ctrl.updateSchedule,
                    onRunNow: () => unawaited(ctrl.runScheduledNow()),
                  ),
                ],
              );

              final rightColumn = LocalExportCard(
                includeGit: backupState.includeGitInExport,
                isExporting: backupState.isExporting,
                isImporting: backupState.isImporting,
                lastExportResult: backupState.lastExportResult,
                profileCount: workspace.registry.profiles.length,
                onToggleIncludeGit: ctrl.setIncludeGitInExport,
                onExportCurrent: () =>
                    unawaited(_handleExportCurrent(context, ref)),
                onExportAll: () => unawaited(_handleExportAll(context, ref)),
                onImportZip: () => unawaited(_handleImportZip(context, ref)),
                onOpenExportFolder: (String path) =>
                    unawaited(ctrl.openParentDirectory(path)),
              );

              if (constraints.maxWidth >= 660) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(child: leftColumn),
                    const SizedBox(width: 12),
                    SizedBox(width: 280, child: rightColumn),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  leftColumn,
                  const SizedBox(height: 12),
                  rightColumn,
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _BackupHeader extends StatelessWidget {
  const _BackupHeader({required this.backupState});

  final BackupPageState backupState;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final inspection = backupState.inspection;
    final (HealthSeverity sev, String label) = backupState.isDiverged
        ? (HealthSeverity.error, '远端分支已分叉')
        : (inspection == null || !inspection.isGitRepo)
        ? (HealthSeverity.warning, '未绑定 Git')
        : !inspection.hasOriginRemote
        ? (HealthSeverity.warning, '仅本地 Git')
        : inspection.detachedHead
        ? (HealthSeverity.warning, 'HEAD 游离')
        : (HealthSeverity.healthy, 'Git origin 已连接');

    final titleCol = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Git 备份、定时调度与本地导出',
          style: t.sans(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: t.textPrimary,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          '完整配置可打包导出和导入',
          style: t.sans(fontSize: 12, color: t.textSecondary),
        ),
      ],
    );

    final pill = StatusPill(severity: sev, label: label);

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        if (constraints.maxWidth >= 560) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(child: titleCol),
              const SizedBox(width: 12),
              pill,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[titleCol, const SizedBox(height: 8), pill],
        );
      },
    );
  }
}

class _SavePathDialog extends StatefulWidget {
  const _SavePathDialog({
    required this.title,
    required this.labelText,
    required this.confirmLabel,
    required this.initialPath,
  });

  final String title;
  final String labelText;
  final String confirmLabel;
  final String initialPath;

  @override
  State<_SavePathDialog> createState() => _SavePathDialogState();
}

class _SavePathDialogState extends State<_SavePathDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialPath);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ModalDialogShell(
      title: widget.title,
      maxWidth: 440,
      body: TextField(
        controller: _ctrl,
        style: t.tabularMono(fontSize: 12, color: t.textPrimary),
        decoration: InputDecoration(
          labelText: widget.labelText,
          labelStyle: t.sans(fontSize: 11, color: t.textSecondary),
          filled: true,
          fillColor: t.bgCanvas,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 9,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(7),
            borderSide: BorderSide(color: t.borderSubtle),
          ),
        ),
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        children: <Widget>[
          AppButton.secondary(
            label: '取消',
            onPressed: () => Navigator.of(context).pop(),
          ),
          AppButton.primary(
            label: widget.confirmLabel,
            onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          ),
        ],
      ),
    );
  }
}
