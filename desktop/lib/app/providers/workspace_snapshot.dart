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

  bool get isScheduleDiverged =>
      backupSchedule?.isActive == true &&
      backupSchedule?.lastStatus == BackupStatus.behindOrDiverged;

  bool get hasGitConflictOrDivergence =>
      (activeGitStatus?.hasGitConflictOrDivergence ?? false) ||
      isScheduleDiverged;

  bool get hasScheduledBackupFailure =>
      backupSchedule?.isActive == true &&
      !isScheduleDiverged &&
      (backupSchedule?.lastStatus == BackupStatus.checkFailed ||
          backupSchedule?.lastStatus == BackupStatus.error ||
          backupSchedule?.lastStatus == BackupStatus.syncFailed);

  bool get hasBackupAttention =>
      hasGitConflictOrDivergence || hasScheduledBackupFailure;

  int get gitConflictBadgeCount => hasGitConflictOrDivergence ? 1 : 0;

  int get totalDiffCenterBadgeCount => diffBadgeCount + gitConflictBadgeCount;

  bool get areLocalAgentsHealthy =>
      agentStatuses.every((a) => a.health == HealthSeverity.healthy) &&
      diffBadgeCount == 0 &&
      (diffOverview?.agentErrors.isEmpty ?? true);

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
    if (activeGitStatus?.hasGitConflictOrDivergence == true) hasWarning = true;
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

  String get statusTooltip {
    if (isSyncing) return '正在同步配置…';
    final reasons = <String>[];
    if (registryCorrupt) {
      reasons.add('配置套注册表损坏 (profiles.json)');
    }
    if (registry.profiles.isNotEmpty && needsOnboarding) {
      reasons.add('当前配置目录不可用 — 点击前往配置与模板');
    }
    if (runtimeStatus != null && !runtimeStatus!.isAvailable) {
      reasons.add('CLI 运行环境不可用');
    }
    if (errorMessage != null) {
      reasons.add(errorTitle ?? '最近操作失败');
    }
    if (agentStatuses.any((a) => a.health != HealthSeverity.healthy)) {
      reasons.add('部分本机智能体配置待同步 — 点击前往差异中心');
    }
    if (diffOverview != null && diffOverview!.agentErrors.isNotEmpty) {
      reasons.add('部分目录或文件只读探测异常 — 点击前往差异中心');
    }
    if (diffBadgeCount > 0) {
      reasons.add('检测到 $diffBadgeCount 项跨智能体配置差异 — 点击前往差异中心');
    }
    if (activeGitStatus?.hasUnmergedConflicts == true) {
      reasons.add('配置套存在未解决 Git 合并冲突 — 点击前往差异中心交由智能体合并');
    } else if (hasGitConflictOrDivergence) {
      final suffix = areLocalAgentsHealthy ? '（本机智能体配置一致）' : '';
      reasons.add('Git 远端分支已分叉$suffix — 点击前往差异中心交由智能体合并');
    }
    if (hasScheduledBackupFailure) {
      reasons.add('上次定时 Git 备份未完成 — 点击前往备份与导出查看');
    }
    if (budgetMetrics?.overallStatus == BudgetStatus.error) {
      reasons.add('3D 指令预算超限 — 点击查看规则预算');
    } else if (budgetMetrics?.overallStatus == BudgetStatus.warning) {
      reasons.add('3D 指令预算接近上限 — 点击查看规则预算');
    }
    if (reasons.isEmpty) {
      return '本机智能体配置、3D 预算与备份状态均正常';
    }
    return reasons.join('\n');
  }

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
