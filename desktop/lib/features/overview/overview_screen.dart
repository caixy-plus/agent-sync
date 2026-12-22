import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../app/providers/core_providers.dart';
import '../../../app/providers/workspace_providers.dart';
import '../../../shared/widgets/error_banner.dart';
import '../diff/diff_controller.dart';
import 'widgets/agent_status_grid.dart';
import 'widgets/budget_health_card.dart';
import 'widgets/cli_quick_launcher_bar.dart';
import 'widgets/doctor_report_drawer.dart';
import 'widgets/overview_header_banner.dart';
import 'widgets/quick_diff_summary_card.dart';

/// Main overview dashboard matching `.pen` `01-Overview-Light` and `08a-Overview-Dark`.
class OverviewScreen extends ConsumerWidget {
  const OverviewScreen({super.key});

  Future<void> _handleDoctor(BuildContext context, WidgetRef ref) async {
    final report = await ref
        .read(workspaceControllerProvider.notifier)
        .runDoctor();
    if (!context.mounted || report == null) return;
    await DoctorReportDrawer.show(
      context,
      report,
      onRerun: () => _handleDoctor(context, ref),
    );
  }

  Future<void> _handleCliLaunch(
    BuildContext context,
    WidgetRef ref,
    AgentKind agent,
  ) async {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;
    final launcher = ref.read(agentCliLauncherProvider);
    final res = await launcher.launch(
      CliLaunchRequest(
        agent: agent,
        activeProfilePath: active.path,
        inTerminal: true,
        separateConsole: true,
      ),
    );
    if (!context.mounted) return;
    if (!res.launched) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(res.errorMessage ?? '无法启动 ${agent.displayName} CLI'),
          ),
        );
    }
  }

  Future<void> _openGitConflictInDiffCenter(
    BuildContext context,
    WidgetRef ref,
  ) async {
    ref
        .read(diffControllerProvider.notifier)
        .setFocus(HandoffTaskFocus.resolveGitConflict);
    await navigateWithGuard(context, ref, AppTab.diff);
  }

  Future<void> _handleTapStatus(
    BuildContext context,
    WidgetRef ref,
    WorkspaceSnapshot snapshot,
  ) async {
    if (snapshot.registry.profiles.isNotEmpty && snapshot.needsOnboarding) {
      await navigateWithGuard(context, ref, AppTab.profiles);
      return;
    }
    if (snapshot.diffBadgeCount > 0 ||
        (snapshot.diffOverview?.agentErrors.isNotEmpty ?? false) ||
        snapshot.agentStatuses.any((a) => a.health != HealthSeverity.healthy)) {
      await navigateWithGuard(context, ref, AppTab.diff);
      return;
    }
    if (snapshot.hasGitConflictOrDivergence) {
      await _openGitConflictInDiffCenter(context, ref);
      return;
    }
    if (snapshot.hasScheduledBackupFailure) {
      await navigateWithGuard(context, ref, AppTab.backup);
      return;
    }
    if (snapshot.budgetMetrics?.overallStatus == BudgetStatus.error ||
        snapshot.budgetMetrics?.overallStatus == BudgetStatus.warning) {
      await navigateWithGuard(
        context,
        ref,
        AppTab.skills,
        skillsSubTabIndex: 1,
      );
    }
  }

  Widget _buildBackupAttentionBanner(
    BuildContext context,
    WidgetRef ref,
    WorkspaceSnapshot snapshot,
  ) {
    if (snapshot.hasGitConflictOrDivergence) {
      final git = snapshot.activeGitStatus;
      final hasUnmerged = git?.hasUnmergedConflicts ?? false;
      final branch = git?.effectiveBranch ?? 'main';
      final localNote = snapshot.areLocalAgentsHealthy
          ? '本机 ${AgentKind.values.length} 个智能体配置一致，'
          : '';
      final detail = hasUnmerged
          ? '$localNote当前配置套分支 $branch 存在 ${git?.conflictedFiles.length ?? 0} 个未解决合并冲突文件。可一键转交智能体安全解决冲突，绝不执行强推。'
          : '$localNote但本地分支 $branch 与远端 origin/$branch 已分叉（领先 ${git?.aheadCount ?? 0} · 落后 ${git?.behindCount ?? 0}）。可一键转交智能体合并冲突或前往备份与导出查看详情。';
      return ErrorBanner(
        title: hasUnmerged
            ? '配置套存在 Git 合并冲突（本机智能体同步正常）'
            : 'Git 远端分支已分叉（本机 ${AgentKind.values.length} 个智能体同步一致）',
        message: detail,
        isWarning: true,
        primaryActionLabel: '转交智能体合并冲突',
        primaryActionIcon: Icons.auto_awesome,
        onPrimaryAction: () => _openGitConflictInDiffCenter(context, ref),
        retryLabel: '前往备份与导出',
        retryIcon: Icons.arrow_forward,
        onRetry: () => navigateWithGuard(context, ref, AppTab.backup),
      );
    }
    final isCheckFailed =
        snapshot.backupSchedule?.lastStatus == BackupStatus.checkFailed;
    return ErrorBanner(
      title: isCheckFailed ? '上次定时备份前配置校验未通过' : '上次定时 Git 备份未完成',
      message:
          snapshot.backupSchedule?.lastError ?? '请前往「备份与导出」检查远端连接或错误详情。',
      isWarning: isCheckFailed,
      retryLabel: '前往备份与导出',
      retryIcon: Icons.arrow_forward,
      onRetry: () => navigateWithGuard(context, ref, AppTab.backup),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(workspaceControllerProvider);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (snapshot.errorMessage != null) ...<Widget>[
            ErrorBanner(
              title: snapshot.errorTitle ?? '操作失败',
              message: snapshot.errorMessage!,
              commandSnippet: snapshot.errorCommand,
              retryLabel: snapshot.lockBusy
                  ? '重试同步'
                  : (snapshot.registryCorrupt ? '重新加载' : null),
              onRetry: snapshot.lockBusy
                  ? () =>
                        ref.read(workspaceControllerProvider.notifier).syncNow()
                  : (snapshot.registryCorrupt
                        ? () => ref
                              .read(workspaceControllerProvider.notifier)
                              .bootstrap()
                        : null),
              onDismiss: () =>
                  ref.read(workspaceControllerProvider.notifier).dismissError(),
            ),
            const SizedBox(height: 16),
          ] else if (snapshot.hasBackupAttention) ...<Widget>[
            _buildBackupAttentionBanner(context, ref, snapshot),
            const SizedBox(height: 16),
          ],

          OverviewHeaderBanner(
            snapshot: snapshot,
            onRunDoctor: () => _handleDoctor(context, ref),
            onSyncNow: () =>
                ref.read(workspaceControllerProvider.notifier).syncNow(),
            onTapStatus: () => _handleTapStatus(context, ref, snapshot),
          ),
          const SizedBox(height: 16),

          CliQuickLauncherBar(
            cliStatuses: snapshot.cliStatuses,
            onLaunch: (AgentKind agent) =>
                _handleCliLaunch(context, ref, agent),
            onConfigureMissing: () =>
                navigateWithGuard(context, ref, AppTab.settings),
          ),
          const SizedBox(height: 16),

          AgentStatusGrid(
            homeDir: ref.watch(envContextProvider).homeDir,
            snapshot: snapshot,
            onTapAgent: (AgentTargetStatus status) async {
              if (status.health == HealthSeverity.healthy) {
                await navigateWithGuard(
                  context,
                  ref,
                  AppTab.skills,
                  skillsSubTabIndex: 0,
                );
              } else {
                await navigateWithGuard(context, ref, AppTab.diff);
              }
            },
            onTapTemplateQuickCard: () =>
                navigateWithGuard(context, ref, AppTab.profiles),
            onTapBackupIssue: () {
              if (snapshot.hasGitConflictOrDivergence) {
                _openGitConflictInDiffCenter(context, ref);
              } else {
                navigateWithGuard(context, ref, AppTab.backup);
              }
            },
          ),
          const SizedBox(height: 16),

          LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints constraints) {
              final diffCard = QuickDiffSummaryCard(
                diffOverview: snapshot.diffOverview,
                onOpenDiffCenter: () =>
                    navigateWithGuard(context, ref, AppTab.diff),
              );
              final budgetCard = BudgetHealthCard(
                budgetMetrics: snapshot.budgetMetrics,
                onTapRulesTab: () => navigateWithGuard(
                  context,
                  ref,
                  AppTab.skills,
                  skillsSubTabIndex: 1,
                ),
              );

              final textScale = MediaQuery.textScalerOf(ctx).scale(1);
              if (constraints.maxWidth >= 640 * textScale) {
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Expanded(child: diffCard),
                      const SizedBox(width: 12),
                      SizedBox(width: 300 * textScale, child: budgetCard),
                    ],
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  diffCard,
                  const SizedBox(height: 12),
                  budgetCard,
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
