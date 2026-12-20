import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core_providers.dart';
import 'workspace_snapshot.dart';

/// Read-only inspection payload collected for the current registry and active profile.
class WorkspaceInspectionData {
  const WorkspaceInspectionData({
    required this.runtimeStatus,
    required this.registry,
    required this.templates,
    required this.cliStatuses,
    required this.needsOnboarding,
    required this.gitStatusByProfileId,
    required this.activeGitStatus,
    required this.agentStatuses,
    required this.budgetMetrics,
    required this.diffOverview,
    required this.backupSchedule,
    required this.isWatcherRunning,
  });

  final CliRuntimeStatus runtimeStatus;
  final ProfileRegistry registry;
  final List<ProfileTemplate> templates;
  final List<CliProbeStatus> cliStatuses;
  final bool needsOnboarding;
  final Map<String, ProfileGitStatus> gitStatusByProfileId;
  final ProfileGitStatus? activeGitStatus;
  final List<AgentTargetStatus> agentStatuses;
  final BudgetMetrics? budgetMetrics;
  final DiffOverview? diffOverview;
  final BackupScheduleState? backupSchedule;
  final bool isWatcherRunning;

  WorkspaceSnapshot applyTo(
    WorkspaceSnapshot base, {
    bool updateRuntimeError = true,
    bool keepCliStatuses = false,
  }) {
    final nextError = updateRuntimeError && !runtimeStatus.isAvailable
        ? WorkspaceError.fromRuntimeUnavailable(runtimeStatus)
        : null;

    return base.copyWith(
      isInitialLoading: false,
      isRefreshing: false,
      runtimeStatus: runtimeStatus,
      registry: registry,
      templates: templates,
      cliStatuses: keepCliStatuses ? null : cliStatuses,
      gitStatusByProfileId: gitStatusByProfileId,
      activeGitStatus: activeGitStatus,
      clearActiveGitStatus: activeGitStatus == null,
      agentStatuses: agentStatuses,
      budgetMetrics: budgetMetrics,
      clearBudgetMetrics: budgetMetrics == null,
      diffOverview: diffOverview,
      clearDiffOverview: diffOverview == null,
      backupSchedule: backupSchedule,
      isWatcherRunning: isWatcherRunning,
      registryCorrupt: false,
      errorTitle: nextError?.title,
      errorMessage: nextError?.message,
      errorCommand: nextError?.command,
    );
  }
}

/// Cohesive coordinator for read-only workspace inspection (`AgentTargetParser`,
/// `BudgetCalculator`, `DiffInspectionService`, `AgentCliLauncher`, Git status)
/// and sidecar service synchronization (`watcher`, `logs`, `backupScheduler`).
class WorkspaceInspector {
  const WorkspaceInspector(this._ref);

  final Ref _ref;

  DesktopSettings loadSettingsSafe() {
    final settingsStore = _ref.read(settingsStoreProvider);
    try {
      return settingsStore.loadSync();
    } on SettingsStoreException {
      return const DesktopSettings();
    }
  }

  Future<WorkspaceInspectionData> inspectWorkspace({
    ProfileRegistry? preloadedRegistry,
    CliRuntimeStatus? preloadedRuntimeStatus,
    List<ProfileTemplate>? preloadedTemplates,
    List<CliProbeStatus>? preloadedCliStatuses,
    bool autoDiscoverDefault = true,
  }) async {
    final env = _ref.read(envContextProvider);
    final engine = _ref.read(agentSyncEngineProvider);
    final profileManager = _ref.read(profileManagerProvider);
    final agentParser = _ref.read(agentTargetParserProvider);
    final budgetCalc = _ref.read(budgetCalculatorProvider);
    final diffService = _ref.read(diffInspectionServiceProvider);
    final cliLauncher = _ref.read(agentCliLauncherProvider);
    final watcher = _ref.read(directoryWatcherServiceProvider);
    final scheduler = _ref.read(backupSchedulerProvider);

    final runtimeStatus =
        preloadedRuntimeStatus ?? await engine.checkRuntimeAvailable();
    final registry = preloadedRegistry ??
        await profileManager.loadRegistry(
          autoDiscoverDefault: autoDiscoverDefault,
        );
    final templates =
        preloadedTemplates ?? await profileManager.listTemplates();
    final cliStatuses = preloadedCliStatuses ??
        await cliLauncher.probeAll(
          settings: loadSettingsSafe(),
          probeVersions: false,
        );

    final active = registry.activeProfile;
    if (!WorkspaceSnapshot.isProfileOnboarded(active)) {
      return WorkspaceInspectionData(
        runtimeStatus: runtimeStatus,
        registry: registry,
        templates: templates,
        cliStatuses: cliStatuses,
        needsOnboarding: true,
        gitStatusByProfileId: const <String, ProfileGitStatus>{},
        activeGitStatus: null,
        agentStatuses: const <AgentTargetStatus>[],
        budgetMetrics: null,
        diffOverview: null,
        backupSchedule: scheduler.currentState,
        isWatcherRunning: watcher.isRunning,
      );
    }

    final activeDir = active!.path;
    final agentStatuses = agentParser.inspectAll(
      env: env,
      agentsDir: activeDir,
    );
    final budgetMetrics = budgetCalc.evaluateWorkspace(
      activeDir,
      includeConsolidatedIfPresent: false,
    );
    final diffOverview = await diffService.inspect(
      managedOnly: true,
      env: env,
      agentsDir: activeDir,
    );

    final gitStatusByProfileId = <String, ProfileGitStatus>{};
    for (final profile in registry.profiles) {
      try {
        gitStatusByProfileId[profile.id] =
            await profileManager.inspectGit(profile.id);
      } on ProfileNotFoundException {
        // Ignore transiently removed profile.
      }
    }

    final activeGit = gitStatusByProfileId[active.id];
    if (scheduler.currentState?.lastStatus == BackupStatus.behindOrDiverged &&
        activeGit != null &&
        activeGit.isGitRepo &&
        activeGit.hasOriginRemote &&
        !activeGit.detachedHead &&
        !activeGit.hasGitConflictOrDivergence) {
      try {
        await scheduler.refreshSchedule();
      } on BackupScheduleException catch (err) {
        _ref.read(appLogServiceProvider).log(
              LogLevel.warn,
              LogCategory.schedule,
              'Backup schedule: ${err.message}',
            );
      }
    }

    return WorkspaceInspectionData(
      runtimeStatus: runtimeStatus,
      registry: registry,
      templates: templates,
      cliStatuses: cliStatuses,
      needsOnboarding: false,
      gitStatusByProfileId: Map<String, ProfileGitStatus>.unmodifiable(
        gitStatusByProfileId,
      ),
      activeGitStatus: activeGit,
      agentStatuses: agentStatuses,
      budgetMetrics: budgetMetrics,
      diffOverview: diffOverview,
      backupSchedule: scheduler.currentState,
      isWatcherRunning: watcher.isRunning,
    );
  }

  Future<DiffOverview> inspectDiff(String agentsDir) {
    final env = _ref.read(envContextProvider);
    final diffService = _ref.read(diffInspectionServiceProvider);
    return diffService.inspect(env: env, agentsDir: agentsDir, managedOnly: true);
  }

  /// Coordinates sidecar services (`DirectoryWatcherService`, `AppLogService`,
  /// `BackupScheduler`, `activeAgentsDirHolderProvider`) whenever the active
  /// profile directory or Git state changes.
  Future<void> syncSidecarServicesForActiveProfile(
    String? activeDir, {
    bool startSchedulerIfProd = false,
  }) async {
    _ref.read(activeAgentsDirHolderProvider).value = activeDir;
    if (activeDir == null || activeDir.trim().isEmpty) return;

    if (_ref.read(directoryWatcherEnabledProvider)) {
      await _ref.read(directoryWatcherServiceProvider).updateAgentsDir(activeDir);
    }

    if (_ref.read(logTailerEnabledProvider)) {
      await _ref.read(appLogServiceProvider).attachAgentsDir(activeDir);
    }

    final scheduler = _ref.read(backupSchedulerProvider);
    try {
      if (startSchedulerIfProd) {
        await scheduler.start();
      } else {
        await scheduler.refreshSchedule();
      }
    } on BackupScheduleException catch (err) {
      _ref.read(appLogServiceProvider).log(
            LogLevel.warn,
            LogCategory.schedule,
            'Backup schedule: ${err.message}',
          );
    }
  }
}

final workspaceInspectorProvider = Provider<WorkspaceInspector>(
  WorkspaceInspector.new,
);
