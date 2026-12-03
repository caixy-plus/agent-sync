import 'enums.dart';

/// Lifecycle hook / plugin registration status for a single coding agent.
class HookStatus {
  const HookStatus({
    required this.agent,
    required this.configPath,
    required this.registered,
    required this.events,
    this.isBridge = false,
    this.error,
  });

  final AgentKind agent;
  final String configPath;
  final bool registered;
  final List<String> events;
  final bool isBridge;
  final String? error;
}

/// Read-only inspection snapshot for a single coding agent target.
class AgentTargetStatus {
  const AgentTargetStatus({
    required this.agent,
    required this.displayName,
    required this.configRoot,
    required this.instructionPath,
    required this.instructionState,
    required this.skillsCount,
    required this.excludedSkillsCount,
    required this.rulesCount,
    required this.rulesConsolidated,
    required this.subagentsCount,
    required this.hookStatus,
    required this.health,
    required this.summaryLine,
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
  final String instructionPath;
  final InstructionLinkState instructionState;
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
  final HookStatus hookStatus;
  final HealthSeverity health;
  final String summaryLine;
  final List<String> issues;
}
