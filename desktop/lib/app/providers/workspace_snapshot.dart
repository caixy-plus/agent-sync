import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;

/// Structured user-facing error details mapped from CLI/lock/registry failures.
class WorkspaceError {
  const WorkspaceError({
    required this.title,
    required this.message,
    this.command,
    this.lockBusy = false,
  });

  factory WorkspaceError.lockBusy(
    String lockPath, {
    String? message,
  }) {
    return WorkspaceError(
      title: '同步锁被占用 (sync.lock)',
      message: message ??
          '检测到正在进行的同步任务或残留锁目录 $lockPath（超过 300 秒将自动清理）。请稍后重试。',
      command: 'rmdir "$lockPath"',
      lockBusy: true,
    );
  }

  factory WorkspaceError.fromSyncFailure(
    EngineResult result, {
    String? title,
    String fallbackMessage = '同步命令返回非零退出码，请运行健康检查或查看同步日志。',
  }) {
    return WorkspaceError(
      title: title ?? '同步失败 (exit ${result.exitCode})',
      message: result.combinedOutput.isEmpty
          ? fallbackMessage
          : result.combinedOutput,
    );
  }

  factory WorkspaceError.fromRuntimeUnavailable(
    CliRuntimeStatus runtimeStatus,
  ) {
    return WorkspaceError(
      title: 'CLI 运行时不可用',
      message: runtimeStatus.missingReason ?? '未检测到可用的 Bash 运行环境。',
      command: runtimeStatus.remediationCommand,
    );
  }

  factory WorkspaceError.fromRegistryCorrupt(
    String appDataDir,
    String errMessage,
  ) {
    return WorkspaceError(
      title: '配置套注册表损坏 (profiles.json)',
      message:
          '无法解析 ${p.join(appDataDir, 'profiles.json')}：$errMessage。已保留原文件未覆盖，请检查 JSON 格式后重试。',
    );
  }

  final String title;
  final String message;
  final String? command;
  final bool lockBusy;
}

/// Immutable workspace state backing `AppShell`, `Onboarding`, `Overview`,
/// `Profiles`, `Skills`, and `TraySyncBridge`.
class WorkspaceSnapshot {
  const WorkspaceSnapshot({
    required this.isInitialLoading,
    required this.isSyncing,
    required this.isDoctorRunning,
    required this.isRefreshing,
    required this.isMutatingProfile,
    required this.registry,
    required this.gitStatusByProfileId,
    required this.agentStatuses,
    required this.cliStatuses,
    required this.templates,
    required this.isWatcherRunning,
    required this.lockBusy,
    required this.registryCorrupt,
    this.switchingProfileId,
    this.runtimeStatus,
    this.activeGitStatus,
    this.budgetMetrics,
    this.diffOverview,
    this.lastDoctorReport,
    this.backupSchedule,
    this.lastSyncedAt,
    this.lastSyncScope,
    this.errorTitle,
    this.errorMessage,
    this.errorCommand,
  });

  const WorkspaceSnapshot.initial({this.isInitialLoading = true})
      : isSyncing = false,
        isDoctorRunning = false,
        isRefreshing = false,
        isMutatingProfile = false,
        registry = const ProfileRegistry(),
        gitStatusByProfileId = const <String, ProfileGitStatus>{},
        agentStatuses = const <AgentTargetStatus>[],
        cliStatuses = const <CliProbeStatus>[],
        templates = const <ProfileTemplate>[],
        isWatcherRunning = false,
        lockBusy = false,
        registryCorrupt = false,
        switchingProfileId = null,
        runtimeStatus = null,
        activeGitStatus = null,
        budgetMetrics = null,
        diffOverview = null,
        lastDoctorReport = null,
        backupSchedule = null,
        lastSyncedAt = null,
        lastSyncScope = null,
        errorTitle = null,
        errorMessage = null,
        errorCommand = null;

  final bool isInitialLoading;
  final bool isSyncing;
  final bool isDoctorRunning;
  final bool isRefreshing;
  final bool isMutatingProfile;
  final String? switchingProfileId;
  final CliRuntimeStatus? runtimeStatus;
  final ProfileRegistry registry;
  final Map<String, ProfileGitStatus> gitStatusByProfileId;
  final ProfileGitStatus? activeGitStatus;
  final List<AgentTargetStatus> agentStatuses;
  final BudgetMetrics? budgetMetrics;
  final DiffOverview? diffOverview;
  final DoctorReport? lastDoctorReport;
  final List<CliProbeStatus> cliStatuses;
  final List<ProfileTemplate> templates;
  final BackupScheduleState? backupSchedule;
  final DateTime? lastSyncedAt;
  final SyncScope? lastSyncScope;
  final bool isWatcherRunning;
  final bool lockBusy;
  final bool registryCorrupt;
  final String? errorTitle;
  final String? errorMessage;
  final String? errorCommand;

  String? get lastError => errorMessage;
  String? get remediationCommand => errorCommand;

  AgentProfile? get activeProfile => registry.activeProfile;

  static bool isProfileOnboarded(AgentProfile? profile) {
    if (profile == null) return false;
    if (!Directory(profile.path).existsSync()) return false;
    return File(p.join(profile.path, 'global', 'instructions.md')).existsSync();
  }

  bool get needsOnboarding {
    if (isInitialLoading || registryCorrupt) return false;
    return !isProfileOnboarded(activeProfile);
  }

  int get diffBadgeCount => diffOverview?.totalIssueCount ?? 0;

  HealthSeverity get overallHealth {
    if (isSyncing) return HealthSeverity.syncing;
    if (registryCorrupt ||
        (registry.profiles.isNotEmpty && needsOnboarding) ||
        (runtimeStatus != null && !runtimeStatus!.isAvailable) ||
        errorMessage != null) {
      return HealthSeverity.error;
    }
    var hasError = false;
    var hasWarning = false;
    for (final agent in agentStatuses) {
      if (agent.health == HealthSeverity.error) hasError = true;
      if (agent.health == HealthSeverity.warning) hasWarning = true;
    }
    if (budgetMetrics?.overallStatus == BudgetStatus.error) hasError = true;
    if (budgetMetrics?.overallStatus == BudgetStatus.warning) hasWarning = true;
    if (diffOverview != null && diffOverview!.agentErrors.isNotEmpty) {
      hasError = true;
    }
    if (diffBadgeCount > 0) hasWarning = true;
    if (backupSchedule?.isActive == true) {
      switch (backupSchedule!.lastStatus) {
        case BackupStatus.behindOrDiverged:
        case BackupStatus.checkFailed:
          hasWarning = true;
        case BackupStatus.error:
        case BackupStatus.syncFailed:
          hasError = true;
        default:
          break;
      }
    }

    if (hasError) return HealthSeverity.error;
    if (hasWarning) return HealthSeverity.warning;
    return HealthSeverity.healthy;
  }

  String get statusLabel => switch (overallHealth) {
        HealthSeverity.healthy => '已一致',
        HealthSeverity.syncing => '同步中',
        HealthSeverity.warning => '待处理',
        HealthSeverity.error => '异常',
      };

  WorkspaceSnapshot withError(WorkspaceError error) {
    return copyWith(
      isInitialLoading: false,
      isSyncing: false,
      isDoctorRunning: false,
      isMutatingProfile: false,
      lockBusy: error.lockBusy,
      errorTitle: error.title,
      errorMessage: error.message,
      errorCommand: error.command,
    );
  }

  WorkspaceSnapshot copyWith({
    bool? isInitialLoading,
    bool? isSyncing,
    bool? isDoctorRunning,
    bool? isRefreshing,
    bool? isMutatingProfile,
    String? switchingProfileId,
    bool clearSwitchingProfile = false,
    CliRuntimeStatus? runtimeStatus,
    ProfileRegistry? registry,
    Map<String, ProfileGitStatus>? gitStatusByProfileId,
    ProfileGitStatus? activeGitStatus,
    bool clearActiveGitStatus = false,
    List<AgentTargetStatus>? agentStatuses,
    BudgetMetrics? budgetMetrics,
    bool clearBudgetMetrics = false,
    DiffOverview? diffOverview,
    bool clearDiffOverview = false,
    DoctorReport? lastDoctorReport,
    bool clearLastDoctorReport = false,
    List<CliProbeStatus>? cliStatuses,
    List<ProfileTemplate>? templates,
    BackupScheduleState? backupSchedule,
    bool clearBackupSchedule = false,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    SyncScope? lastSyncScope,
    bool? isWatcherRunning,
    bool? lockBusy,
    bool? registryCorrupt,
    String? errorTitle,
    String? errorMessage,
    String? errorCommand,
    bool clearError = false,
  }) {
    return WorkspaceSnapshot(
      isInitialLoading: isInitialLoading ?? this.isInitialLoading,
      isSyncing: isSyncing ?? this.isSyncing,
      isDoctorRunning: isDoctorRunning ?? this.isDoctorRunning,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      isMutatingProfile: isMutatingProfile ?? this.isMutatingProfile,
      switchingProfileId: clearSwitchingProfile
          ? null
          : (switchingProfileId ?? this.switchingProfileId),
      runtimeStatus: runtimeStatus ?? this.runtimeStatus,
      registry: registry ?? this.registry,
      gitStatusByProfileId: gitStatusByProfileId ?? this.gitStatusByProfileId,
      activeGitStatus: clearActiveGitStatus
          ? null
          : (activeGitStatus ?? this.activeGitStatus),
      agentStatuses: agentStatuses ?? this.agentStatuses,
      budgetMetrics:
          clearBudgetMetrics ? null : (budgetMetrics ?? this.budgetMetrics),
      diffOverview:
          clearDiffOverview ? null : (diffOverview ?? this.diffOverview),
      lastDoctorReport: clearLastDoctorReport
          ? null
          : (lastDoctorReport ?? this.lastDoctorReport),
      cliStatuses: cliStatuses ?? this.cliStatuses,
      templates: templates ?? this.templates,
      backupSchedule:
          clearBackupSchedule ? null : (backupSchedule ?? this.backupSchedule),
      lastSyncedAt:
          clearLastSyncedAt ? null : (lastSyncedAt ?? this.lastSyncedAt),
      lastSyncScope: lastSyncScope ?? this.lastSyncScope,
      isWatcherRunning: isWatcherRunning ?? this.isWatcherRunning,
      lockBusy: lockBusy ?? this.lockBusy,
      registryCorrupt: registryCorrupt ?? this.registryCorrupt,
      errorTitle: clearError ? null : (errorTitle ?? this.errorTitle),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCommand: clearError ? null : (errorCommand ?? this.errorCommand),
    );
  }
}
