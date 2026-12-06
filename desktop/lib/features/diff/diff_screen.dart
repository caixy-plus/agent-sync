import 'dart:async';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../app/providers/core_providers.dart';
import '../../../app/providers/settings_providers.dart';
import '../../../app/providers/skill_change_providers.dart';
import '../../../app/providers/workspace_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/error_banner.dart';
import 'diff_controller.dart';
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

class _DiffScreenState extends ConsumerState<DiffScreen> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final env = ref.watch(envContextProvider);
    final snapshot = ref.watch(workspaceControllerProvider);
    final settings = ref.watch(settingsControllerProvider);
    final diffState = ref.watch(diffControllerProvider);
    final ctrl = ref.read(diffControllerProvider.notifier);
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
    final effectivePrompt = ctrl.effectivePrompt(snapshot);

    return SingleChildScrollView(
      controller: _scroll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _DiffHeader(
            isRescanning: diffState.isRescanning || snapshot.isRefreshing,
            hasIssues: overview != null && overview.hasDiffs,
            onRescan: () => unawaited(ctrl.rescan()),
            onCopyPrompt: () {
              Clipboard.setData(ClipboardData(text: effectivePrompt));
              ScaffoldMessenger.maybeOf(context)
                ?..clearSnackBars()
                ..showSnackBar(
                  const SnackBar(
                    content: Text('已复制转交提示词到剪贴板'),
                    duration: Duration(seconds: 2),
                  ),
                );
            },
          ),
          const SizedBox(height: 14),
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
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: ctrl.toggleLocalInventory,
              child: Text(
                diffState.localInventory == null ? '查看本机技能与规则' : '仅看同步范围',
              ),
            ),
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
          const SizedBox(height: 12),
          AiHandoffCard(
            selectedFocus: diffState.selectedFocus,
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
