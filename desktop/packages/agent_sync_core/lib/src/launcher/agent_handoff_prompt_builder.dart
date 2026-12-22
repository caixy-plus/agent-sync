import '../models/agent_target_models.dart';
import '../models/backup_schedule_models.dart';
import '../models/budget_models.dart';
import '../models/diff_models.dart';
import '../models/engine_models.dart';
import '../models/enums.dart';
import '../models/launcher_models.dart';
import '../models/profile_models.dart';
import 'secret_redactor.dart';

/// Builds concise, high-signal-to-noise delegation prompts for AI CLI handoff
/// from `04-Consistency-Diff` and `01-Overview`.
class AgentHandoffPromptBuilder {
  const AgentHandoffPromptBuilder();

  HandoffPromptResult build({
    required String activeProfilePath,
    String? activeProfileName,
    String? gitBranch,
    ProfileGitStatus? gitStatus,
    BackupScheduleState? backupSchedule,
    DiffOverview? diffOverview,
    BudgetMetrics? budgetMetrics,
    DoctorReport? doctorReport,
    List<AgentTargetStatus>? agentStatuses,
    HandoffTaskFocus focus = HandoffTaskFocus.reconcileDiffAndSkills,
    String? customNote,
    String? resolutionReportPath,
  }) {
    final unmanaged = diffOverview?.unmanagedSkills ?? const <UnmanagedSkill>[];
    final drifts = diffOverview?.driftFiles ?? const <DiffFile>[];
    final agentErrors = diffOverview?.agentErrors ?? const <DiffAgentError>[];
    final budgetViolations = budgetMetrics?.violations ?? const <String>[];
    final doctorFails = doctorReport?.items
            .where((i) => i.status == DoctorItemStatus.fail)
            .toList() ??
        const <DoctorCheckItem>[];
    final targetIssues = <String>[
      if (agentStatuses != null)
        for (final st in agentStatuses)
          for (final issue in st.issues) '${st.displayName}: $issue',
    ];

    final hasGitConflict = gitStatus?.hasGitConflictOrDivergence ?? false;
    final scheduleDiverged = backupSchedule?.isActive == true &&
        backupSchedule?.lastStatus == BackupStatus.behindOrDiverged;
    final scheduleFailed = backupSchedule?.isActive == true &&
        !scheduleDiverged &&
        (backupSchedule?.lastStatus == BackupStatus.error ||
            backupSchedule?.lastStatus == BackupStatus.syncFailed ||
            backupSchedule?.lastStatus == BackupStatus.checkFailed);

    final hasFindings = unmanaged.isNotEmpty ||
        drifts.isNotEmpty ||
        agentErrors.isNotEmpty ||
        budgetViolations.isNotEmpty ||
        doctorFails.isNotEmpty ||
        targetIssues.isNotEmpty ||
        hasGitConflict ||
        scheduleDiverged ||
        scheduleFailed;

    final trimmedNote = customNote?.trim() ?? '';
    final isCleanDiagnosticFocus =
        focus == HandoffTaskFocus.reconcileDiffAndSkills ||
            focus == HandoffTaskFocus.troubleshootSync;

    if (!hasFindings && isCleanDiagnosticFocus) {
      final buf = StringBuffer()
        ..writeln(
          'Status: Healthy — no issues found within the inspected scope.',
        )
        ..writeln('AGENTS_DIR: $activeProfilePath');
      if (activeProfileName != null && activeProfileName.trim().isNotEmpty) {
        buf.writeln('Profile: ${activeProfileName.trim()}');
      }
      if (gitBranch != null && gitBranch.trim().isNotEmpty) {
        buf.writeln('Git Branch: ${gitBranch.trim()}');
      }
      if (trimmedNote.isNotEmpty) {
        buf
          ..writeln()
          ..writeln('Note: $trimmedNote');
      }
      buf
        ..writeln()
        ..writeln('No action required unless you want to make further edits.');

      return HandoffPromptResult(
        prompt: buf.toString().trimRight(),
        focus: focus,
        isZeroDiff: true,
        unmanagedSkillCount: 0,
        driftFileCount: 0,
        budgetViolationCount: 0,
      );
    }

    final effectiveBranch = gitStatus?.effectiveBranch ?? gitBranch;
    final buf = StringBuffer()
      ..writeln(_focusDirective(focus))
      ..writeln()
      ..writeln('Context:')
      ..writeln('- AGENTS_DIR: $activeProfilePath');
    if (activeProfileName != null && activeProfileName.trim().isNotEmpty) {
      buf.writeln('- Profile: ${activeProfileName.trim()}');
    }
    if (effectiveBranch != null && effectiveBranch.trim().isNotEmpty) {
      buf.writeln('- Git Branch: ${effectiveBranch.trim()}');
    }

    if (hasGitConflict ||
        scheduleDiverged ||
        focus == HandoffTaskFocus.resolveGitConflict) {
      final branch = effectiveBranch?.trim().isNotEmpty == true
          ? effectiveBranch!.trim()
          : 'main';
      buf
        ..writeln()
        ..writeln('Git Branch Divergence & Conflict:')
        ..writeln(
          '- Branch: $branch (ahead=${gitStatus?.aheadCount ?? 0}, behind=${gitStatus?.behindCount ?? 0})',
        );
      if (gitStatus?.originUrl != null &&
          gitStatus!.originUrl!.trim().isNotEmpty) {
        buf.writeln(
          '- Remote origin: ${SecretRedactor.redact(gitStatus.originUrl!.trim())}',
        );
      }
      if (gitStatus?.rebaseInProgress == true) {
        buf.writeln('- State: rebase in progress');
      }
      if (gitStatus?.mergeInProgress == true) {
        buf.writeln('- State: merge in progress');
      }
      if (gitStatus != null && gitStatus.conflictedFiles.isNotEmpty) {
        buf.writeln('Conflicted Files (${gitStatus.conflictedFiles.length}):');
        for (final file in gitStatus.conflictedFiles) {
          buf.writeln('  - $file');
        }
      }
      if (gitStatus != null && gitStatus.aheadCommits.isNotEmpty) {
        buf.writeln('Local Ahead Commits (${gitStatus.aheadCommits.length}):');
        for (final c in gitStatus.aheadCommits) {
          buf.writeln('  - $c');
        }
      }
      if (gitStatus != null && gitStatus.behindCommits.isNotEmpty) {
        buf.writeln(
          'Remote Incoming Commits (${gitStatus.behindCommits.length}):',
        );
        for (final c in gitStatus.behindCommits) {
          buf.writeln('  - $c');
        }
      }
      final rebaseCmd =
          gitStatus?.pullRebaseCommand ?? backupSchedule?.lastPullRebaseHint;
      if (rebaseCmd != null && rebaseCmd.trim().isNotEmpty) {
        buf.writeln('- Suggested command: ${rebaseCmd.trim()}');
      }
      if (backupSchedule?.lastError != null &&
          backupSchedule!.lastError!.trim().isNotEmpty &&
          scheduleDiverged) {
        buf.writeln(
          '- Scheduled backup note: ${SecretRedactor.redact(backupSchedule.lastError!.trim())}',
        );
      }
      buf.writeln(
        '- Instructions: fetch origin, rebase/merge without losing intentional rules/skills/instructions from either side, keep the 3D instruction budget (<= 200 lines, <= 12 KB, <= 300 chars/line), never run git push --force, and ask the user before running git push.',
      );
    }

    if (unmanaged.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('Unmanaged Skills (${unmanaged.length}):');
      for (final skill in unmanaged) {
        final conflictTag =
            skill.conflictsWithCanonical ? ' [CONFLICTS WITH SSOT]' : '';
        buf.writeln(
          '- ${skill.name} (${skill.agentLabel}): ${skill.path}$conflictTag',
        );
      }
    }

    if (drifts.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('Config Drift (${drifts.length}):');
      for (final drift in drifts) {
        final canonicalLabel =
            drift.canonicalPath.isEmpty ? '(none)' : drift.canonicalPath;
        buf.writeln(
          '- ${drift.agent.displayName}: ${drift.targetPath} ↔ $canonicalLabel (${drift.driftKind.name})',
        );
      }
    }

    if (budgetViolations.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('3D Budget Violations (${budgetViolations.length}):');
      for (final v in budgetViolations) {
        buf.writeln('- $v');
      }
    }

    if (doctorFails.isNotEmpty ||
        agentErrors.isNotEmpty ||
        targetIssues.isNotEmpty ||
        scheduleFailed) {
      buf
        ..writeln()
        ..writeln('Errors & Warnings:');
      if (scheduleFailed) {
        buf.writeln(
          '- [scheduled-backup] ${backupSchedule!.lastStatus!.name}: ${SecretRedactor.redact(backupSchedule.lastError ?? 'Scheduled Git backup failed.')}',
        );
      }
      for (final f in doctorFails) {
        buf.writeln(
          '- [doctor] ${f.section}: ${SecretRedactor.redact(f.message)}',
        );
      }
      for (final err in agentErrors) {
        buf.writeln(
          '- [${err.scope}] ${err.path}: ${SecretRedactor.redact(err.message)}',
        );
      }
      for (final issue in targetIssues) {
        buf.writeln('- ${SecretRedactor.redact(issue)}');
      }
    }

    if (trimmedNote.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('User Note: $trimmedNote');
    }

    buf
      ..writeln()
      ..writeln('After making changes, verify with:')
      ..writeln('agent-sync check "$activeProfilePath"')
      ..writeln('agent-sync sync --agents-dir "$activeProfilePath"')
      ..writeln('agent-sync doctor --agents-dir "$activeProfilePath"');

    final promptText = (resolutionReportPath != null &&
            resolutionReportPath.trim().isNotEmpty)
        ? appendResolutionReportDirective(
            buf.toString().trimRight(),
            resolutionReportPath.trim(),
          )
        : buf.toString().trimRight();

    return HandoffPromptResult(
      prompt: promptText,
      focus: focus,
      isZeroDiff: !hasFindings,
      unmanagedSkillCount: unmanaged.length,
      driftFileCount: drifts.length,
      budgetViolationCount: budgetViolations.length,
    );
  }

  /// Appends a compact instruction asking the AI agent to write a structured
  /// Chinese resolution record JSON file explaining what changed and why.
  static String appendResolutionReportDirective(
    String prompt,
    String reportPath,
  ) {
    final trimmedPath = reportPath.trim();
    if (trimmedPath.isEmpty) return prompt;
    final trimmedPrompt = prompt.trimRight();
    if (trimmedPrompt.contains(trimmedPath)) return trimmedPrompt;
    return '$trimmedPrompt\n\n'
        'After verifying, write a concise Chinese resolution record (UTF-8 JSON) to:\n'
        '$trimmedPath\n'
        'Schema: {"summary": "一句话概述改了什么", "why": "为什么这样处理及取舍依据", "changes": ["文件或操作：具体改动与原因"]}';
  }

  static String _focusDirective(HandoffTaskFocus focus) {
    return switch (focus) {
      HandoffTaskFocus.reconcileDiffAndSkills =>
        'Task: Inspect configuration drift against the active profile. Preserve local files and independent skills. Confirm ownership before changing a conflicting target.',
      HandoffTaskFocus.resolveGitConflict =>
        'Task: Resolve Git branch divergence or rebase/merge conflicts in this canonical agent-config repository while preserving intentional instructions, rules, skills, and subagents from both local HEAD and origin. Never run git push --force.',
      HandoffTaskFocus.trim3DBudget =>
        'Task: Trim always-loaded instructions and modular rules to satisfy the 3D instruction budget (<= 200 lines, <= 12 KB, <= 300 chars/line, <= 24 KB rules).',
      HandoffTaskFocus.troubleshootSync =>
        'Task: Troubleshoot agent sync, symlink, or doctor errors across the configured coding agents.',
      HandoffTaskFocus.createSkillOrRule =>
        'Task: Author a new canonical skill or modular rule under SSOT following repository conventions and frontmatter requirements.',
    };
  }
}
