import 'enums.dart';

/// Raw result returned by executing a CLI subprocess.
class EngineResult {
  const EngineResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    required this.duration,
    required this.executable,
    required this.arguments,
    this.timedOut = false,
    this.cancelled = false,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final Duration duration;
  final String executable;
  final List<String> arguments;
  final bool timedOut;
  final bool cancelled;

  bool get isSuccess => !timedOut && !cancelled && exitCode == 0;

  String get combinedOutput {
    final out = stdout.trim();
    final err = stderr.trim();
    if (out.isEmpty) return err;
    if (err.isEmpty) return out;
    return '$out\n$err';
  }
}

/// Availability probe for the platform CLI runtime (bash / Git Bash).
class CliRuntimeStatus {
  const CliRuntimeStatus({
    required this.isAvailable,
    this.shellPath,
    this.missingReason,
    this.remediationCommand,
  });

  final bool isAvailable;
  final String? shellPath;
  final String? missingReason;
  final String? remediationCommand;
}

/// Single parsed check line from `agent-sync doctor`.
class DoctorCheckItem {
  const DoctorCheckItem({
    required this.section,
    required this.status,
    required this.message,
    this.path,
  });

  final String section;
  final DoctorItemStatus status;
  final String message;
  final String? path;
}

/// Structured report parsed from `agent-sync doctor`.
class DoctorReport {
  const DoctorReport({
    required this.toolDir,
    required this.configDir,
    required this.homeDir,
    required this.items,
    required this.failureCount,
    required this.warningCount,
    required this.okCount,
    required this.exitCode,
    required this.rawOutput,
  });

  final String toolDir;
  final String configDir;
  final String homeDir;
  final List<DoctorCheckItem> items;
  final int failureCount;
  final int warningCount;
  final int okCount;
  final int exitCode;
  final String rawOutput;

  bool get isHealthy => exitCode == 0 && failureCount == 0;
}

/// Single phase result (`check`, `check-skills`, or `check-links`).
class CheckPhaseResult {
  const CheckPhaseResult({
    required this.phase,
    required this.exitCode,
    required this.passed,
    required this.stdout,
    required this.stderr,
    required this.violations,
  });

  final String phase;
  final int exitCode;
  final bool passed;
  final String stdout;
  final String stderr;
  final List<String> violations;
}

/// Combined validation report across `check`, `check-skills`, and `check-links`.
class CheckReport {
  const CheckReport({
    required this.passed,
    required this.instructionAndRuleResult,
    this.skillsResult,
    this.linksResult,
  });

  final bool passed;
  final CheckPhaseResult instructionAndRuleResult;
  final CheckPhaseResult? skillsResult;
  final CheckPhaseResult? linksResult;

  List<String> get allViolations => <String>[
        ...instructionAndRuleResult.violations,
        ...?skillsResult?.violations,
        ...?linksResult?.violations,
      ];
}

/// Preview parsed from `agent-sync backup --dry-run`.
class BackupPreview {
  const BackupPreview({
    required this.status,
    required this.isGitRepo,
    required this.hasOriginRemote,
    required this.detachedHead,
    required this.uncommittedFiles,
    required this.unpushedCommits,
    required this.isClean,
    required this.rawOutput,
    this.originUrl,
    this.branch,
    this.errorMessage,
    this.pullRebaseHint,
  });

  final BackupStatus status;
  final bool isGitRepo;
  final bool hasOriginRemote;
  final String? originUrl;
  final String? branch;
  final bool detachedHead;
  final List<String> uncommittedFiles;
  final List<String> unpushedCommits;
  final bool isClean;
  final String rawOutput;
  final String? errorMessage;
  final String? pullRebaseHint;

  bool get canBackup =>
      isGitRepo &&
      hasOriginRemote &&
      !detachedHead &&
      status != BackupStatus.checkFailed &&
      status != BackupStatus.syncFailed &&
      status != BackupStatus.error;
}

/// Result parsed from `agent-sync backup -y -m <message>`.
class BackupResult {
  const BackupResult({
    required this.status,
    required this.success,
    required this.wasNoOp,
    required this.isDiverged,
    required this.aheadCount,
    required this.behindCount,
    required this.rawResult,
    this.branch,
    this.commitSha,
    this.errorMessage,
    this.pullRebaseHint,
  });

  final BackupStatus status;
  final bool success;
  final String? branch;
  final String? commitSha;
  final bool wasNoOp;
  final bool isDiverged;
  final int aheadCount;
  final int behindCount;
  final String? errorMessage;
  final String? pullRebaseHint;
  final EngineResult rawResult;
}

/// Status parsed from `agent-sync watch status`.
class WatchStatus {
  const WatchStatus({
    required this.platform,
    required this.installed,
    required this.loaded,
    required this.recentErrors,
    required this.rawOutput,
    this.configPath,
    this.logFilePath,
    this.statusMessage,
  });

  final String platform;
  final bool installed;
  final bool loaded;
  final String? configPath;
  final String? logFilePath;
  final String? statusMessage;
  final List<String> recentErrors;
  final String rawOutput;
}
