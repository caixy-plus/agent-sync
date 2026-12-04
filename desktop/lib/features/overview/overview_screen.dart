import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../app/providers/core_providers.dart';
import '../../../app/providers/workspace_providers.dart';
import '../../../shared/widgets/error_banner.dart';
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
    final report =
        await ref.read(workspaceControllerProvider.notifier).runDoctor();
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
      ),
    );
    if (!context.mounted) return;
    if (!res.launched) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            res.errorMessage ?? '无法启动 ${agent.displayName} CLI',
          ),
        ),
      );
    }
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
                  ? () => ref
                      .read(workspaceControllerProvider.notifier)
                      .syncNow()
                  : (snapshot.registryCorrupt
                      ? () => ref
                          .read(workspaceControllerProvider.notifier)
                          .bootstrap()
                      : null),
              onDismiss: () => ref
                  .read(workspaceControllerProvider.notifier)
                  .dismissError(),
            ),
            const SizedBox(height: 16),
          ],

          OverviewHeaderBanner(
            snapshot: snapshot,
            onRunDoctor: () => _handleDoctor(context, ref),
            onSyncNow: () =>
                ref.read(workspaceControllerProvider.notifier).syncNow(),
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
            snapshot: snapshot,
            onTapAgent: (AgentTargetStatus status) async {
              if (!status.hookStatus.registered) {
                final workspace = ref.read(workspaceControllerProvider.notifier);
                await navigateWithGuard(context, ref, AppTab.skills,
                    skillsSubTabIndex: 3);
                await workspace.refreshSnapshotOnly();
              } else if (status.health == HealthSeverity.healthy) {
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

              if (constraints.maxWidth >= 640) {
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Expanded(child: diffCard),
                      const SizedBox(width: 12),
                      SizedBox(width: 300, child: budgetCard),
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
