import 'dart:async';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../app/navigation.dart';
import '../../../app/providers/core_providers.dart';
import '../../../app/providers/diff_resolution_providers.dart';
import '../../../app/providers/settings_providers.dart';
import '../../../app/providers/skill_change_providers.dart';
import '../../../app/providers/workspace_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/error_banner.dart';
import 'diff_controller.dart';
import 'widgets/diff_resolution_history_card.dart';
import 'widgets/git_divergence_card.dart';
import 'widgets/handoff_card.dart';
import 'widgets/skill_changes_card.dart';
import 'widgets/unmanaged_skills_card.dart';
import 'widgets/unified_diff_panel.dart';

/// Read-only Diff Inspection & AI Handoff screen (`04` / `04b`).
class DiffScreen extends ConsumerStatefulWidget {
  const DiffScreen({super.key});

  @override
  ConsumerState<DiffScreen> createState() => _DiffScreenState();
}

class _DiffScreenState extends ConsumerState<DiffScreen>
    with WidgetsBindingObserver {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    final env = ref.read(envContextProvider);
    final snapshot = ref.read(workspaceControllerProvider);
    final activePath = snapshot.activeProfile?.path;
    if (!env.isIsolatedTestMode && activePath != null) {
      final normalized = p.normalize(activePath);
      final hasExplicitPending = ref
          .read(diffResolutionControllerProvider)
          .any(
            (r) =>
                p.normalize(r.profilePath) == normalized &&
                r.status == DiffResolutionStatus.pending &&
                r.source != DiffResolutionSource.autoDetected,
          );
      if (hasExplicitPending) {
        // Rescan ingests pending AI reports during reconcileWorkspace with full
        // git/diff/budget context instead of pre-resolving them without context.
        unawaited(ref.read(diffControllerProvider.notifier).rescan());
        return;
      }
    }
    ref
        .read(diffResolutionControllerProvider.notifier)
        .ingestPendingReportsSync(activePath);
  }

  void _copyPrompt(WorkspaceSnapshot snapshot) {
    final text = ref
        .read(diffControllerProvider.notifier)
        .preparePromptForCopy(snapshot);
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('已复制转交提示词到剪贴板'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final env = ref.watch(envContextProvider);
    final snapshot = ref.watch(workspaceControllerProvider);
    final settings = ref.watch(settingsControllerProvider);
    final diffState = ref.watch(diffControllerProvider);
    final ctrl = ref.read(diffControllerProvider.notifier);
    final allResolutions = ref.watch(diffResolutionControllerProvider);
    final activeProfilePath = snapshot.activeProfile?.path;
    final normalizedActive =
        activeProfilePath == null ? null : p.normalize(activeProfilePath);
    final visibleRecords = normalizedActive == null
        ? const <DiffResolutionRecord>[]
        : allResolutions
            .where(
              (r) =>
                  p.normalize(r.profilePath) == normalizedActive &&
                  r.isVisibleInHistory,
            )
            .toList();
    final inbox = ref.watch(skillChangeInboxProvider);
    ref.listen(skillChangeInboxProvider, (previous, next) {
      if (next.focusedPath == null ||
          !identical(previous?.changes, next.changes)) {
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    });

    final overview = diffState.localInventory ?? snapshot.diffOverview;
    final unmanagedSkills =
        overview?.unmanagedSkills ?? const <UnmanagedSkill>[];
    final allDrifts = overview?.driftFiles ?? const <DiffFile>[];
    final filteredDrifts = ctrl.filterDrifts(allDrifts);
    final selectedDrift = ctrl.resolveSelectedDrift(filteredDrifts);
    final agentErrors = overview?.agentErrors ?? const <DiffAgentError>[];
    final effectiveFocus = ctrl.effectiveFocus(snapshot);
    final effectivePrompt = ctrl.effectivePrompt(snapshot);
    final hasLocalIssues =
        (overview != null && overview.hasDiffs) || agentErrors.isNotEmpty;
    final showCleanBackupNotice = !snapshot.hasGitConflictOrDivergence &&
        !hasLocalIssues &&
        snapshot.hasScheduledBackupFailure;
    final showCleanBudgetNotice = !snapshot.hasGitConflictOrDivergence &&
        !hasLocalIssues &&
        !showCleanBackupNotice &&
        snapshot.budgetMetrics?.overallStatus == BudgetStatus.error;

    return SingleChildScrollView(
      controller: _scroll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _DiffHeader(
            isRescanning: diffState.isRescanning || snapshot.isRefreshing,
            hasIssues: (overview != null && overview.hasDiffs) ||
                snapshot.hasGitConflictOrDivergence,
            onRescan: () => unawaited(ctrl.rescan()),
            onCopyPrompt: () => _copyPrompt(snapshot),
          ),
          const SizedBox(height: 14),
          if (snapshot.hasGitConflictOrDivergence) ...<Widget>[
            GitDivergenceCard(
              gitStatus: snapshot.activeGitStatus,
              backupSchedule: snapshot.backupSchedule,
              isConflictFocusActive:
                  effectiveFocus == HandoffTaskFocus.resolveGitConflict,
              onFocusConflictHandoff: () {
                ctrl.setFocus(HandoffTaskFocus.resolveGitConflict);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _scroll.hasClients) {
                    _scroll.animateTo(
                      _scroll.position.maxScrollExtent,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                    );
                  }
                });
              },
              onOpenBackup: () =>
                  unawaited(navigateWithGuard(context, ref, AppTab.backup)),
            ),
            const SizedBox(height: 12),
          ] else if (showCleanBackupNotice) ...<Widget>[
            ErrorBanner(
              title: snapshot.backupSchedule?.lastStatus ==
                      BackupStatus.checkFailed
                  ? '本机配置一致，但上次定时备份校验未通过'
                  : '本机配置一致，但上次定时 Git 备份未完成',
              message: snapshot.backupSchedule?.lastError ??
                  '当前全局状态提示来自定时备份任务，请前往「备份与导出」查看详情。',
              isWarning: true,
              retryLabel: '前往备份与导出',
              retryIcon: Icons.arrow_forward,
              onRetry: () =>
                  unawaited(navigateWithGuard(context, ref, AppTab.backup)),
            ),
            const SizedBox(height: 12),
          ] else if (showCleanBudgetNotice) ...<Widget>[
            ErrorBanner(
              title: '本机配置一致，但 3D 指令预算超限',
              message: '当前全局状态提示来自指令或规则预算超限，可在下方切换到「精简 3D 预算」交由智能体优化。',
              isWarning: true,
              primaryActionLabel: '切换至精简 3D 预算',
              primaryActionIcon: Icons.auto_awesome,
              onPrimaryAction: () => ctrl.setFocus(HandoffTaskFocus.trim3DBudget),
              retryLabel: '查看规则预算',
              retryIcon: Icons.arrow_forward,
              onRetry: () => unawaited(
                navigateWithGuard(
                  context,
                  ref,
                  AppTab.skills,
                  skillsSubTabIndex: 1,
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (inbox.changes.isNotEmpty) ...<Widget>[
            SkillChangesCard(
              inbox: inbox,
              homeDir: env.homeDir,
              onOpen: (path) => unawaited(ctrl.openUnmanagedSkillDir(path)),
              onHandled: ref.read(skillChangeInboxProvider.notifier).markHandled,
            ),
            const SizedBox(height: 12),
          ],
          if (diffState.lastError != null) ...<Widget>[
            ErrorBanner(
              title: '操作未完成',
              message: diffState.lastError!,
              isWarning: true,
              onDismiss: ctrl.clearError,
            ),
            const SizedBox(height: 12),
          ],
          if (agentErrors.isNotEmpty) ...<Widget>[
            ErrorBanner(
              title: '部分目录或文件只读探测异常 (${agentErrors.length})',
              message: agentErrors
                  .map(
                    (DiffAgentError e) =>
                        '[${e.scope}] ${abbreviateHomePath(e.path, env.homeDir)}: ${e.message}',
                  )
                  .join('\n'),
              onRetry: () => unawaited(ctrl.rescan()),
            ),
            const SizedBox(height: 12),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              TextButton(
                onPressed: ctrl.toggleLocalInventory,
                child: Text(
                  diffState.localInventory == null ? '查看本机技能与规则' : '仅看同步范围',
                ),
              ),
              TextButton(
                onPressed: () => unawaited(ctrl.toggleRecentGitHistory()),
                child: Text(
                  diffState.showRecentGitHistory ? '隐藏提交记录' : '查看修复与提交记录',
                ),
              ),
            ],
          ),
          if (unmanagedSkills.isNotEmpty || diffState.localInventory != null)
            UnmanagedSkillsCard(
              skills: unmanagedSkills,
              scannedTargets: const AgentTargetParser().allSkillTargetDirs(env),
              homeDir: env.homeDir,
              onOpenDirectory: (String path) =>
                  unawaited(ctrl.openUnmanagedSkillDir(path)),
            ),
          const SizedBox(height: 12),
          UnifiedDiffPanel(
            allDrifts: allDrifts,
            filteredDrifts: filteredDrifts,
            selectedDrift: selectedDrift,
            searchQuery: diffState.searchQuery,
            homeDir: env.homeDir,
            hasAgentErrors: agentErrors.isNotEmpty,
            activeProfilePath: snapshot.activeProfile?.path,
            onSelectDrift: ctrl.selectDrift,
            onSearchChanged: ctrl.setSearchQuery,
          ),
          if (visibleRecords.isNotEmpty ||
              diffState.showRecentGitHistory) ...<Widget>[
            const SizedBox(height: 12),
            DiffResolutionHistoryCard(
              records: visibleRecords,
              showRecentGitHistory: diffState.showRecentGitHistory,
              isLoadingGitHistory: diffState.isLoadingGitHistory,
              recentGitCommits: diffState.recentGitCommits,
              onRefreshGitHistory: () =>
                  unawaited(ctrl.reloadRecentGitHistory()),
              onRemoveRecord: (String id) => ref
                  .read(diffResolutionControllerProvider.notifier)
                  .removeRecord(id),
              onClearRecords: () {
                if (activeProfilePath != null) {
                  ref
                      .read(diffResolutionControllerProvider.notifier)
                      .clearForProfile(activeProfilePath);
                }
              },
            ),
          ],
          const SizedBox(height: 12),
          AiHandoffCard(
            selectedFocus: effectiveFocus,
            customNote: diffState.customNote,
            promptText: effectivePrompt,
            isPromptEdited: diffState.editedPrompt != null,
            cliStatuses: snapshot.cliStatuses,
            launchingAgent: diffState.launchingAgent,
            defaultTerminal: settings.defaultTerminal,
            onSelectFocus: ctrl.setFocus,
            onCustomNoteChanged: ctrl.setCustomNote,
            onPromptChanged: ctrl.setEditedPrompt,
            onResetPrompt: ctrl.resetPrompt,
            onCopyPrompt: () => _copyPrompt(snapshot),
            onLaunchCli: (AgentKind agent) =>
                unawaited(ctrl.launchHandoff(agent)),
            onConfigureMissingCli: () =>
                ref.read(navigationProvider.notifier).goTo(AppTab.settings),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              overview == null
                  ? '尚未完成扫描'
                  : '只读扫描时间：${_formatTime(overview.scannedAt)} · 绝不自动修改或归并',
              style: t.tabularMono(fontSize: 10.5, color: t.textMuted),
            ),
          ),
        ],
      ),
    );
  }

  static String _formatTime(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }
}

class _DiffHeader extends StatelessWidget {
  const _DiffHeader({
    required this.isRescanning,
    required this.hasIssues,
    required this.onRescan,
    required this.onCopyPrompt,
  });

  final bool isRescanning;
  final bool hasIssues;
  final VoidCallback onRescan;
  final VoidCallback onCopyPrompt;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final titleCol = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '技能探测与跨智能体 Diff 检查',
          style: t.sans(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: t.textPrimary,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          '仅做只读差异检查，不做自动合并；支持生成精简提示词一键转交智能体处理',
          style: t.sans(fontSize: 12, color: t.textSecondary),
        ),
      ],
    );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        AppButton.secondary(
          label: '重新扫描',
          icon: Icons.manage_search,
          isLoading: isRescanning,
          onPressed: onRescan,
        ),
        if (hasIssues)
          AppButton.primary(
            label: '复制提示词',
            icon: Icons.copy,
            onPressed: onCopyPrompt,
          )
        else
          AppButton.secondary(
            label: '复制提示词',
            icon: Icons.copy,
            onPressed: onCopyPrompt,
          ),
      ],
    );

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        if (constraints.maxWidth >= 560) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(child: titleCol),
              const SizedBox(width: 12),
              actions,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[titleCol, const SizedBox(height: 10), actions],
        );
      },
    );
  }
}
