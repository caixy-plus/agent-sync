import 'engine_models.dart';
import 'enums.dart';

/// Persisted configuration for `BackupScheduler`.
class BackupScheduleConfig {
  const BackupScheduleConfig({
    this.schemaVersion = 1,
    this.enabled = false,
    this.frequency = BackupFrequency.daily,
    this.timeOfDay = '09:00',
    this.weekday = DateTime.sunday,
    this.cronExpression = '0 9 * * 0',
    this.skipIfClean = true,
    this.commitMessage = 'chore(agent-config): scheduled backup',
  });

  final int schemaVersion;
  final bool enabled;
  final BackupFrequency frequency;
  final String timeOfDay;
  final int weekday;
  final String cronExpression;
  final bool skipIfClean;
  final String commitMessage;

  BackupScheduleConfig copyWith({
    int? schemaVersion,
    bool? enabled,
    BackupFrequency? frequency,
    String? timeOfDay,
    int? weekday,
    String? cronExpression,
    bool? skipIfClean,
    String? commitMessage,
  }) {
    return BackupScheduleConfig(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      enabled: enabled ?? this.enabled,
      frequency: frequency ?? this.frequency,
      timeOfDay: timeOfDay ?? this.timeOfDay,
      weekday: weekday ?? this.weekday,
      cronExpression: cronExpression ?? this.cronExpression,
      skipIfClean: skipIfClean ?? this.skipIfClean,
      commitMessage: commitMessage ?? this.commitMessage,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': schemaVersion,
        'enabled': enabled,
        'frequency': frequency.name,
        'timeOfDay': timeOfDay,
        'weekday': weekday,
        'cronExpression': cronExpression,
        'skipIfClean': skipIfClean,
        'commitMessage': commitMessage,
      };

  static BackupScheduleConfig fromJson(Map<String, dynamic> json) {
    final schemaVersion =
        json['schemaVersion'] is int ? json['schemaVersion'] as int : 1;
    final enabled = json['enabled'] is bool ? json['enabled'] as bool : false;
    final frequencyRaw = json['frequency'];
    final frequency = BackupFrequency.fromName(
      frequencyRaw is String ? frequencyRaw : null,
    );
    final timeOfDay = json['timeOfDay'] is String
        ? json['timeOfDay'] as String
        : '09:00';
    final weekday =
        json['weekday'] is int ? json['weekday'] as int : DateTime.sunday;
    final cronExpression = json['cronExpression'] is String
        ? json['cronExpression'] as String
        : '0 9 * * 0';
    final skipIfClean =
        json['skipIfClean'] is bool ? json['skipIfClean'] as bool : true;
    final commitMessage = json['commitMessage'] is String
        ? json['commitMessage'] as String
        : 'chore(agent-config): scheduled backup';

    return BackupScheduleConfig(
      schemaVersion: schemaVersion,
      enabled: enabled,
      frequency: frequency,
      timeOfDay: timeOfDay,
      weekday: weekday,
      cronExpression: cronExpression,
      skipIfClean: skipIfClean,
      commitMessage: commitMessage,
    );
  }
}

/// Runtime + persisted state of `BackupScheduler` (`backup_schedule.json`).
class BackupScheduleState {
  const BackupScheduleState({
    required this.config,
    required this.isActive,
    this.inactiveReason,
    this.lastRunAt,
    this.lastSuccessAt,
    this.lastCommitSha,
    this.lastStatus,
    this.lastError,
    this.lastPullRebaseHint,
    this.nextRunAt,
  });

  final BackupScheduleConfig config;
  final bool isActive;
  final String? inactiveReason;
  final DateTime? lastRunAt;
  final DateTime? lastSuccessAt;
  final String? lastCommitSha;
  final BackupStatus? lastStatus;
  final String? lastError;
  final String? lastPullRebaseHint;
  final DateTime? nextRunAt;

  BackupScheduleState copyWith({
    BackupScheduleConfig? config,
    bool? isActive,
    String? inactiveReason,
    bool clearInactiveReason = false,
    DateTime? lastRunAt,
    bool clearLastRunAt = false,
    DateTime? lastSuccessAt,
    bool clearLastSuccessAt = false,
    String? lastCommitSha,
    bool clearLastCommitSha = false,
    BackupStatus? lastStatus,
    bool clearLastStatus = false,
    String? lastError,
    bool clearLastError = false,
    String? lastPullRebaseHint,
    bool clearLastPullRebaseHint = false,
    DateTime? nextRunAt,
    bool clearNextRunAt = false,
  }) {
    return BackupScheduleState(
      config: config ?? this.config,
      isActive: isActive ?? this.isActive,
      inactiveReason:
          clearInactiveReason ? null : (inactiveReason ?? this.inactiveReason),
      lastRunAt: clearLastRunAt ? null : (lastRunAt ?? this.lastRunAt),
      lastSuccessAt:
          clearLastSuccessAt ? null : (lastSuccessAt ?? this.lastSuccessAt),
      lastCommitSha:
          clearLastCommitSha ? null : (lastCommitSha ?? this.lastCommitSha),
      lastStatus: clearLastStatus ? null : (lastStatus ?? this.lastStatus),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      lastPullRebaseHint: clearLastPullRebaseHint
          ? null
          : (lastPullRebaseHint ?? this.lastPullRebaseHint),
      nextRunAt: clearNextRunAt ? null : (nextRunAt ?? this.nextRunAt),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        ...config.toJson(),
        'lastRunAt': lastRunAt?.toUtc().toIso8601String(),
        'lastSuccessAt': lastSuccessAt?.toUtc().toIso8601String(),
        'lastCommitSha': lastCommitSha,
        'lastStatus': lastStatus?.name,
        'lastError': lastError,
        'lastPullRebaseHint': lastPullRebaseHint,
        'nextRunAt': nextRunAt?.toUtc().toIso8601String(),
      };

  static BackupScheduleState fromJson(
    Map<String, dynamic> json, {
    bool isActive = false,
    String? inactiveReason,
  }) {
    final config = BackupScheduleConfig.fromJson(json);
    BackupStatus? parseStatus(dynamic raw) {
      if (raw is! String) return null;
      for (final s in BackupStatus.values) {
        if (s.name == raw) return s;
      }
      return null;
    }

    DateTime? parseDate(dynamic raw) {
      if (raw is! String || raw.trim().isEmpty) return null;
      return DateTime.tryParse(raw)?.toUtc();
    }

    return BackupScheduleState(
      config: config,
      isActive: isActive,
      inactiveReason: inactiveReason,
      lastRunAt: parseDate(json['lastRunAt']),
      lastSuccessAt: parseDate(json['lastSuccessAt']),
      lastCommitSha:
          json['lastCommitSha'] is String ? json['lastCommitSha'] as String : null,
      lastStatus: parseStatus(json['lastStatus']),
      lastError: json['lastError'] is String ? json['lastError'] as String : null,
      lastPullRebaseHint: json['lastPullRebaseHint'] is String
          ? json['lastPullRebaseHint'] as String
          : null,
      nextRunAt: parseDate(json['nextRunAt']),
    );
  }
}

/// Outcome of a single `BackupScheduler.runIfDue` or `triggerNow` execution.
class BackupScheduleRunResult {
  const BackupScheduleRunResult({
    required this.executed,
    required this.wasNoOp,
    required this.skippedLocked,
    required this.skippedClean,
    required this.status,
    this.commitSha,
    this.branch,
    this.checkReport,
    this.backupResult,
    this.errorMessage,
    this.pullRebaseHint,
  });

  final bool executed;
  final bool wasNoOp;
  final bool skippedLocked;
  final bool skippedClean;
  final BackupStatus status;
  final String? commitSha;
  final String? branch;
  final CheckReport? checkReport;
  final BackupResult? backupResult;
  final String? errorMessage;
  final String? pullRebaseHint;
}

enum BackupScheduleEventType {
  started,
  completed,
  skippedClean,
  skippedLocked,
  checkFailed,
  diverged,
  failed,
  configUpdated,
}

class BackupScheduleEvent {
  const BackupScheduleEvent({
    required this.type,
    required this.timestamp,
    required this.message,
    this.status,
    this.commitSha,
  });

  final BackupScheduleEventType type;
  final DateTime timestamp;
  final String message;
  final BackupStatus? status;
  final String? commitSha;
}

/// Pure git inspection snapshot used by `GitBackupHelper` and `BackupScheduler`.
class GitRepoInspection {
  const GitRepoInspection({
    required this.isGitRepo,
    required this.hasOriginRemote,
    required this.detachedHead,
    required this.hasHeadCommit,
    required this.uncommittedFiles,
    required this.unpushedCommits,
    required this.aheadCount,
    required this.behindCount,
    required this.isDiverged,
    required this.isClean,
    this.originUrl,
    this.branch,
    this.headSha,
    this.fetchError,
    this.pullRebaseCommand,
    this.hasConflicts = false,
  });

  final bool isGitRepo;
  final bool hasOriginRemote;
  final String? originUrl;
  final String? branch;
  final bool detachedHead;
  final bool hasHeadCommit;
  final String? headSha;
  final List<String> uncommittedFiles;
  final List<String> unpushedCommits;
  final int aheadCount;
  final int behindCount;
  final bool isDiverged;
  final bool isClean;
  final String? fetchError;
  final String? pullRebaseCommand;
  final bool hasConflicts;

  bool get canSchedule =>
      isGitRepo && hasOriginRemote && !detachedHead && !hasConflicts;
}

class BackupScheduleException implements Exception {
  const BackupScheduleException(this.message);

  final String message;

  @override
  String toString() => 'BackupScheduleException: $message';
}
