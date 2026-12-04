import '../models/agent_target_models.dart';
import '../models/budget_models.dart';
import '../models/diff_models.dart';
import '../models/engine_models.dart';
import '../models/enums.dart';
import '../models/launcher_models.dart';

/// Builds concise, high-signal-to-noise delegation prompts for AI CLI handoff
/// from `04-Consistency-Diff` and `01-Overview`.
class AgentHandoffPromptBuilder {
  const AgentHandoffPromptBuilder();

  HandoffPromptResult build({
    required String activeProfilePath,
    String? activeProfileName,
    String? gitBranch,
    DiffOverview? diffOverview,
    BudgetMetrics? budgetMetrics,
    DoctorReport? doctorReport,
    List<AgentTargetStatus>? agentStatuses,
    HandoffTaskFocus focus = HandoffTaskFocus.reconcileDiffAndSkills,
    String? customNote,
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

    final hasFindings = unmanaged.isNotEmpty ||
        drifts.isNotEmpty ||
        agentErrors.isNotEmpty ||
        budgetViolations.isNotEmpty ||
        doctorFails.isNotEmpty ||
        targetIssues.isNotEmpty;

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

    final buf = StringBuffer()
      ..writeln(_focusDirective(focus))
      ..writeln()
      ..writeln('Context:')
      ..writeln('- AGENTS_DIR: $activeProfilePath');
    if (activeProfileName != null && activeProfileName.trim().isNotEmpty) {
      buf.writeln('- Profile: ${activeProfileName.trim()}');
    }
    if (gitBranch != null && gitBranch.trim().isNotEmpty) {
      buf.writeln('- Git Branch: ${gitBranch.trim()}');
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
        targetIssues.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('Errors & Warnings:');
      for (final f in doctorFails) {
        buf.writeln('- [doctor] ${f.section}: ${f.message}');
      }
      for (final err in agentErrors) {
        buf.writeln('- [${err.scope}] ${err.path}: ${err.message}');
      }
      for (final issue in targetIssues) {
        buf.writeln('- $issue');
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
      ..writeln('agent-sync sync --agents-dir "$activeProfilePath"')
      ..writeln('agent-sync doctor --agents-dir "$activeProfilePath"');

    return HandoffPromptResult(
      prompt: buf.toString().trimRight(),
      focus: focus,
      isZeroDiff: !hasFindings,
      unmanagedSkillCount: unmanaged.length,
      driftFileCount: drifts.length,
      budgetViolationCount: budgetViolations.length,
    );
  }

  static String _focusDirective(HandoffTaskFocus focus) {
    return switch (focus) {
      HandoffTaskFocus.reconcileDiffAndSkills =>
        'Task: Inspect configuration drift against the active profile. Preserve local files and independent skills. Confirm ownership before changing a conflicting target.',
      HandoffTaskFocus.trim3DBudget =>
        'Task: Trim always-loaded instructions and modular rules to satisfy the 3D instruction budget (<= 200 lines, <= 12 KB, <= 300 chars/line, <= 24 KB rules).',
      HandoffTaskFocus.troubleshootSync =>
        'Task: Troubleshoot agent sync, symlink, hook, or doctor errors across the configured coding agents.',
      HandoffTaskFocus.createSkillOrRule =>
        'Task: Author a new canonical skill or modular rule under SSOT following repository conventions and frontmatter requirements.',
    };
  }
}
