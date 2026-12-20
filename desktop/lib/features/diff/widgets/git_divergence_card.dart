import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/status_pill.dart';

/// Read-only card surfacing Git branch divergence and unmerged rebase/merge
/// conflicts inside `DiffScreen`, clearly separated from local 6-agent drift.
class GitDivergenceCard extends StatelessWidget {
  const GitDivergenceCard({
    required this.gitStatus,
    required this.backupSchedule,
    required this.isConflictFocusActive,
    required this.onFocusConflictHandoff,
    required this.onOpenBackup,
    super.key,
  });

  final ProfileGitStatus? gitStatus;
  final BackupScheduleState? backupSchedule;
  final bool isConflictFocusActive;
  final VoidCallback onFocusConflictHandoff;
  final VoidCallback onOpenBackup;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasUnmerged = gitStatus?.hasUnmergedConflicts ?? false;
    final conflictedFiles = gitStatus?.conflictedFiles ?? const <String>[];
    final aheadCount = gitStatus?.aheadCount ?? 0;
    final behindCount = gitStatus?.behindCount ?? 0;
    final aheadCommits = gitStatus?.aheadCommits ?? const <String>[];
    final behindCommits = gitStatus?.behindCommits ?? const <String>[];
    final branch = gitStatus?.effectiveBranch ?? 'main';
    final pullRebaseCommand =
        gitStatus?.pullRebaseCommand ?? backupSchedule?.lastPullRebaseHint;
    final scheduleNote = backupSchedule?.lastStatus == BackupStatus.behindOrDiverged
        ? backupSchedule?.lastError
        : null;

    final title = hasUnmerged
        ? '配置套 Git 存在未解决合并冲突'
        : '配置套 Git 远端分支已分叉（云端版本差异）';
    final pillLabel = hasUnmerged
        ? '待解决冲突 (${conflictedFiles.length})'
        : '领先 $aheadCount · 落后 $behindCount';

    final hasDetails = conflictedFiles.isNotEmpty ||
        aheadCommits.isNotEmpty ||
        behindCommits.isNotEmpty ||
        (scheduleNote != null && scheduleNote.trim().isNotEmpty);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.statusWarningTint,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: t.statusWarning.withValues(alpha: 0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.call_split, size: 16, color: t.statusWarning),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      title,
                      style: t.sans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: t.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              StatusPill(
                severity: HealthSeverity.warning,
                label: pillLabel,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '本机智能体目录与本地配置套对比见下方；此处为配置套 ($branch) 与远端 origin/$branch 的 Git 版本冲突。可交由下方智能体安全完成变基与冲突归并。',
            style: t.sans(
              fontSize: 11.5,
              color: t.textSecondary,
              height: 1.45,
            ),
          ),
          if (hasDetails) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              constraints: const BoxConstraints(maxHeight: 130),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: t.bgCanvas,
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                border: Border.all(color: t.borderSubtle),
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (final file in conflictedFiles)
                      Text(
                        '! 冲突文件: $file',
                        style: t.tabularMono(
                          fontSize: 10.5,
                          color: t.statusError,
                        ),
                      ),
                    for (final commit in aheadCommits)
                      Text(
                        '↑ $commit',
                        style: t.tabularMono(
                          fontSize: 10.5,
                          color: t.accentPrimary,
                        ),
                      ),
                    for (final commit in behindCommits)
                      Text(
                        '↓ $commit',
                        style: t.tabularMono(
                          fontSize: 10.5,
                          color: t.statusWarning,
                        ),
                      ),
                    if (scheduleNote != null &&
                        scheduleNote.trim().isNotEmpty) ...<Widget>[
                      if (conflictedFiles.isNotEmpty ||
                          aheadCommits.isNotEmpty ||
                          behindCommits.isNotEmpty)
                        const SizedBox(height: 4),
                      Text(
                        scheduleNote.trim(),
                        style: t.sans(
                          fontSize: 10.5,
                          color: t.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              if (isConflictFocusActive)
                AppButton.accentSoft(
                  label: '定位至下方智能体转交区 ↓',
                  icon: Icons.auto_awesome,
                  compact: true,
                  onPressed: onFocusConflictHandoff,
                )
              else
                AppButton.primary(
                  label: '生成冲突合并提示词',
                  icon: Icons.auto_awesome,
                  compact: true,
                  onPressed: onFocusConflictHandoff,
                ),
              if (pullRebaseCommand != null &&
                  pullRebaseCommand.trim().isNotEmpty)
                AppButton.secondary(
                  label: '复制变基命令',
                  icon: Icons.copy,
                  compact: true,
                  onPressed: () {
                    Clipboard.setData(
                      ClipboardData(text: pullRebaseCommand.trim()),
                    );
                    ScaffoldMessenger.maybeOf(context)
                      ?..clearSnackBars()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text('已复制变基命令到剪贴板'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                  },
                ),
              AppButton.secondary(
                label: '前往备份与导出',
                icon: Icons.archive_outlined,
                compact: true,
                onPressed: onOpenBackup,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
