import 'enums.dart';

/// Read-only inspection snapshot for a single coding agent target.
class AgentTargetStatus {
  const AgentTargetStatus({
    required this.agent,
    required this.displayName,
    required this.configRoot,
    required this.skillsCount,
    required this.excludedSkillsCount,
    required this.rulesCount,
    required this.rulesConsolidated,
    required this.subagentsCount,
    required this.health,
    required this.summaryLine,
    this.instructionPath,
    this.instructionState,
    this.instructionTarget,
    this.skillsDir,
    this.rulesDir,
    this.secondaryInstructionPath,
    this.secondaryInstructionState,
    this.issues = const <String>[],
  });

  final AgentKind agent;
  final String displayName;
  final String configRoot;
  /// Global instruction file path, or `null` for targets without a global
  /// instruction file (e.g. MiniMax Code).
  final String? instructionPath;

  /// Global instruction link state, or `null` when the target has no global
  /// instruction file (e.g. MiniMax Code).
  final InstructionLinkState? instructionState;
  final String? instructionTarget;
  final String? secondaryInstructionPath;
  final InstructionLinkState? secondaryInstructionState;
  final String? skillsDir;
  final int skillsCount;
  final int excludedSkillsCount;
  final String? rulesDir;
  final int rulesCount;
  final bool rulesConsolidated;
  final int subagentsCount;
  final HealthSeverity health;
  final String summaryLine;
  final List<String> issues;
}
