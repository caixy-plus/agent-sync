import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/watcher/directory_watcher_service.dart';
import 'core_providers.dart';
import 'diff_resolution_providers.dart';
import 'skill_change_providers.dart';
import 'workspace_inspector.dart';
import 'workspace_onboarding.dart';
import 'workspace_snapshot.dart';

export 'workspace_snapshot.dart';

/// Coordinates workspace lifecycle: bootstrap, watcher/scheduler/registry
/// subscriptions, sync/doctor actions, onboarding delegation, and active
/// profile / branch / template switches.
class WorkspaceController extends Notifier<WorkspaceSnapshot> {
  StreamSubscription<WatchActivity>? _watcherSub;
  StreamSubscription<BackupScheduleState>? _backupSub;
  StreamSubscription<BackupScheduleEvent>? _backupEventSub;
  StreamSubscription<ProfileRegistry>? _registrySub;
  bool _disposed = false;
  bool _bootstrapped = false;
  bool _bootstrapStarted = false;
  Future<void>? _bootstrapInFlight;
  int _inspectGen = 0;
  int _cliStatusesRevision = 0;

  @override
  WorkspaceSnapshot build() {
    _disposed = false;
    _bootstrapStarted = false;
    _bootstrapInFlight = null;
    ref.onDispose(() {
      _disposed = true;
      unawaited(_watcherSub?.cancel());
      unawaited(_backupSub?.cancel());
      unawaited(_backupEventSub?.cancel());
      unawaited(_registrySub?.cancel());
    });

    final env = ref.watch(envContextProvider);
    final hasRegistryFile =
        File(p.join(env.appDataDir, 'profiles.json')).existsSync();
    final hasDefaultInstr =
        File(p.join(env.defaultAgentsDir, 'global', 'instructions.md'))
            .existsSync();
    final initialLoading = hasRegistryFile || hasDefaultInstr;

    if (ref.read(workspaceAutoBootstrapProvider) && !_bootstrapped) {
      _bootstrapped = true;
      Future<void>.microtask(() {
        if (!_disposed && !_bootstrapStarted) {
          unawaited(bootstrap());
        }
      });
    }

    return WorkspaceSnapshot.initial(isInitialLoading: initialLoading);
  }

  Future<void> bootstrap() {
    if (_disposed) return Future<void>.value();
    final existing = _bootstrapInFlight;
    if (existing != null) return existing;

    _bootstrapStarted = true;
    final future = _runBootstrap().whenComplete(() {
      _bootstrapInFlight = null;
    });
    _bootstrapInFlight = future;
    return future;
  }

  Future<void> _runBootstrap() async {
    final cliRevision = _cliStatusesRevision;
    if (_disposed) return;
    final gen = ++_inspectGen;

    final env = ref.read(envContextProvider);
    final profileManager = ref.read(profileManagerProvider);
    final inspector = ref.read(workspaceInspectorProvider);

    _bindSubscriptions();

    final ProfileRegistry registry;
    try {
      registry = await profileManager.loadRegistry(autoDiscoverDefault: true);
    } on ProfileRegistryException catch (err) {
      if (_disposed || gen != _inspectGen) return;
      final inspection = await inspector.inspectWorkspace(
        preloadedRegistry: const ProfileRegistry(),
      );
      if (_disposed || gen != _inspectGen) return;
      state = inspection
          .applyTo(
            state,
            updateRuntimeError: false,
            keepCliStatuses: cliRevision != _cliStatusesRevision,
          )
          .copyWith(registryCorrupt: true)
          .withError(
            WorkspaceError.fromRegistryCorrupt(env.appDataDir, err.message),
          );
      return;
    }

    if (_disposed || gen != _inspectGen) return;

    final inspection = await inspector.inspectWorkspace(
      preloadedRegistry: registry,
    );
    if (_disposed || gen != _inspectGen) return;

    if (!inspection.needsOnboarding) {
      await inspector.syncSidecarServicesForActiveProfile(
        inspection.registry.activeProfile?.path,
        startSchedulerIfProd: !env.isIsolatedTestMode,
      );
      if (_disposed || gen != _inspectGen) return;
    }

    state = inspection.applyTo(
      state.copyWith(clearError: true, lockBusy: false),
      keepCliStatuses: cliRevision != _cliStatusesRevision,
    ).copyWith(isWatcherRunning: ref.read(directoryWatcherServiceProvider).isRunning);
    if (!state.needsOnboarding && state.activeProfile != null) {
      ref.read(diffResolutionControllerProvider.notifier).reconcile(state);
    }
  }

  void _bindSubscriptions() {
    if (_registrySub == null) {
      final profileManager = ref.read(profileManagerProvider);
      _registrySub = profileManager.changes.listen((ProfileRegistry updated) {
        if (_disposed) return;
        final prevPath = state.activeProfile?.path;
        final nextPath = updated.activeProfile?.path;
        final pathChanged = (prevPath == null) != (nextPath == null) ||
            (prevPath != null &&
                nextPath != null &&
                p.normalize(prevPath) != p.normalize(nextPath));
        if (pathChanged) {
          state = state.copyWith(
            registry: updated,
            agentStatuses: const <AgentTargetStatus>[],
            clearActiveGitStatus: true,
            clearBudgetMetrics: true,
            clearDiffOverview: true,
            clearLastDoctorReport: true,
          );
        } else {
          state = state.copyWith(registry: updated);
        }
      });
    }

    if (_watcherSub == null) {
      final watcher = ref.read(directoryWatcherServiceProvider);
      _watcherSub = watcher.activities.listen((WatchActivity activity) {
        if (_disposed) return;
        switch (activity.kind) {
          case WatchActivityKind.started:
            state = state.copyWith(isWatcherRunning: true);
          case WatchActivityKind.stopped:
            state = state.copyWith(isWatcherRunning: false);
          case WatchActivityKind.syncCompleted:
            state = state.copyWith(
              lastSyncedAt: activity.timestamp,
              lastSyncScope: SyncScope.all,
              clearError: true,
              lockBusy: false,
            );
            unawaited(refreshSnapshotOnly());
          case WatchActivityKind.skillDirectoryChanged:
            if (activity.skillChanges.isNotEmpty) {
              ref
                  .read(skillChangeInboxProvider.notifier)
                  .record(activity.skillChanges);
              final env = ref.read(envContextProvider);
              unawaited(
                ref
                    .read(skillSystemNotificationsProvider)
                    .show(activity.skillChanges, env.homeDir),
              );
            }
            unawaited(refreshDiffOnly());
          case WatchActivityKind.syncSkippedLocked:
            state = state.copyWith(
              lockBusy: true,
              errorTitle: '同步锁被占用 (sync.lock)',
              errorMessage: '检测到另一个同步任务正在执行，自动监听已安全跳过本次同步。',
            );
          case WatchActivityKind.syncFailed:
            state = state.copyWith(
              errorTitle: '自动同步失败',
              errorMessage: activity.message ?? '后台同步执行失败，请检查日志或执行健康检查。',
            );
          case WatchActivityKind.changeDetected:
          case WatchActivityKind.error:
            break;
        }
      });
    }

    if (_backupSub == null) {
      final scheduler = ref.read(backupSchedulerProvider);
      _backupSub = scheduler.stateStream.listen((BackupScheduleState schedule) {
        if (_disposed) return;
        state = state.copyWith(backupSchedule: schedule);
      });
    }

    if (_backupEventSub == null) {
      final scheduler = ref.read(backupSchedulerProvider);
      _backupEventSub = scheduler.events.listen((BackupScheduleEvent event) {
        if (_disposed) return;
        final level = switch (event.type) {
          BackupScheduleEventType.started ||
          BackupScheduleEventType.completed ||
          BackupScheduleEventType.skippedClean ||
          BackupScheduleEventType.configUpdated =>
            LogLevel.info,
          BackupScheduleEventType.diverged ||
          BackupScheduleEventType.skippedLocked =>
            LogLevel.warn,
          BackupScheduleEventType.checkFailed ||
          BackupScheduleEventType.failed =>
            LogLevel.error,
        };
        ref.read(appLogServiceProvider).log(
              level,
              LogCategory.schedule,
              event.message,
              source: 'scheduler',
            );
      });
    }
  }

  void updateCliStatuses(List<CliProbeStatus> statuses) {
    if (_disposed) return;
    _cliStatusesRevision++;
    state = state.copyWith(cliStatuses: statuses);
  }

  /// Refreshes read-only inspection cards without clearing mounted UI state
  /// (anti-CLS `stale-while-revalidate`).
  Future<void> refreshSnapshotOnly() async {
    if (_disposed) return;
    final gen = ++_inspectGen;
    final cliRevision = _cliStatusesRevision;
    final inspector = ref.read(workspaceInspectorProvider);
    state = state.copyWith(isRefreshing: true);

    try {
      final inspection = await inspector.inspectWorkspace(
        autoDiscoverDefault: true,
      );
      if (_disposed || gen != _inspectGen) return;
      state = inspection.applyTo(
        state,
        updateRuntimeError: !inspection.runtimeStatus.isAvailable,
        keepCliStatuses: cliRevision != _cliStatusesRevision,
      );
      if (!state.needsOnboarding && state.activeProfile != null) {
        ref.read(diffResolutionControllerProvider.notifier).reconcile(state);
      }
    } on ProfileRegistryException {
      // Preserve existing registryCorrupt state without overwriting files.
    } finally {
      if (!_disposed && gen == _inspectGen && state.isRefreshing) {
        state = state.copyWith(isRefreshing: false);
      }
    }
  }

  Future<void> refreshDiffOnly() async {
    if (_disposed ||
        state.isSyncing ||
        state.isMutatingProfile ||
        state.switchingProfileId != null) {
      return;
    }
    final gen = _inspectGen;
    final active = state.activeProfile;
    if (active == null) return;
    final diffOverview =
        await ref.read(workspaceInspectorProvider).inspectDiff(active.path);
    if (_disposed ||
        gen != _inspectGen ||
        state.activeProfile == null ||
        p.normalize(state.activeProfile!.path) != p.normalize(active.path)) {
      return;
    }
    state = state.copyWith(diffOverview: diffOverview);
    if (!state.needsOnboarding && state.activeProfile != null) {
      ref.read(diffResolutionControllerProvider.notifier).reconcile(state);
    }
  }

  Future<bool> syncNow({SyncScope scope = SyncScope.all}) async {
    if (_disposed || state.isSyncing || state.isMutatingProfile) return false;
    final active = state.activeProfile;
    if (active == null) return false;

    ++_inspectGen;
    final engine = ref.read(agentSyncEngineProvider);
    final logService = ref.read(appLogServiceProvider);

    state = state.copyWith(
      isSyncing: true,
      lockBusy: false,
      clearError: true,
    );

    try {
      final result = await engine.sync(
        agentsDir: active.path,
        scope: scope,
      );
      if (_disposed) return result.isSuccess;
      if (state.activeProfile == null ||
          p.normalize(state.activeProfile!.path) != p.normalize(active.path)) {
        if (state.switchingProfileId == null && state.isSyncing) {
          state = state.copyWith(isSyncing: false);
        }
        return result.isSuccess;
      }

      if (!result.isSuccess) {
        logService.log(
          LogLevel.error,
          LogCategory.sync,
          'Manual sync failed (rc=${result.exitCode}): ${result.combinedOutput}',
          exitCode: result.exitCode,
        );
        ++_inspectGen;
        final err = WorkspaceError.fromSyncFailure(result);
        state = state.copyWith(
          isSyncing: false,
          lockBusy: err.lockBusy,
          errorTitle: err.title,
          errorMessage: err.message,
          errorCommand: err.command,
        );
        await refreshSnapshotOnly();
        return false;
      }

      ref.read(directoryWatcherServiceProvider).markExternalSyncCompleted();
      final holderPath = ref.read(activeAgentsDirHolderProvider).value;
      if (holderPath == null ||
          p.normalize(holderPath) != p.normalize(active.path)) {
        final inspector = ref.read(workspaceInspectorProvider);
        await inspector.syncSidecarServicesForActiveProfile(
          active.path,
          startSchedulerIfProd: !ref.read(envContextProvider).isIsolatedTestMode,
        );
        if (_disposed) return true;
      }

      logService.log(
        LogLevel.info,
        LogCategory.sync,
        'Manual sync succeeded (${scope.cliValue}) for ${active.name}',
      );
      ++_inspectGen;
      state = state.copyWith(
        isSyncing: false,
        lastSyncedAt: DateTime.now(),
        lastSyncScope: scope,
        clearError: true,
      );
      await refreshSnapshotOnly();
      return true;
    } on SyncLockBusyException catch (err) {
      reportLockBusy(err.lockPath);
      return false;
    } catch (err) {
      if (_disposed) return false;
      final errObj = WorkspaceError(title: '同步执行异常', message: err.toString());
      state = state.copyWith(
        isSyncing: false,
        lockBusy: errObj.lockBusy,
        errorTitle: errObj.title,
        errorMessage: errObj.message,
        errorCommand: errObj.command,
      );
      return false;
    }
  }

  Future<DoctorReport?> runDoctor() async {
    if (_disposed || state.isDoctorRunning) return state.lastDoctorReport;
    final active = state.activeProfile;
    if (active == null) return null;

    final engine = ref.read(agentSyncEngineProvider);
    final logService = ref.read(appLogServiceProvider);

    state = state.copyWith(isDoctorRunning: true);
    try {
      final report = await engine.doctor(agentsDir: active.path);
      if (_disposed) return report;
      logService.log(
        report.isHealthy ? LogLevel.info : LogLevel.warn,
        LogCategory.doctor,
        'Doctor completed: ${report.okCount} ok, ${report.warningCount} warn, ${report.failureCount} fail',
        exitCode: report.exitCode,
      );
      if (state.activeProfile != null &&
          p.normalize(state.activeProfile!.path) == p.normalize(active.path)) {
        state = state.copyWith(
          isDoctorRunning: false,
          lastDoctorReport: report,
        );
      } else {
        state = state.copyWith(isDoctorRunning: false);
      }
      return report;
    } catch (err) {
      if (_disposed) return null;
      state = state.copyWith(
        isDoctorRunning: false,
        errorTitle: '健康检查失败',
        errorMessage: err.toString(),
      );
      return null;
    }
  }

  Future<bool> initializeFromTemplate({
    required TemplateKind template,
    required String targetDir,
    required bool initGit,
    String? profileName,
  }) async {
    if (_disposed || state.isSyncing || state.isMutatingProfile) return false;
    ++_inspectGen;
    final cliRevision = _cliStatusesRevision;
    state = state.copyWith(isSyncing: true, clearError: true);

    final res = await ref
        .read(workspaceOnboardingCoordinatorProvider)
        .initializeFromTemplate(
          template: template,
          targetDir: targetDir,
          initGit: initGit,
          profileName: profileName,
        );
    if (_disposed) return res.success;

    ++_inspectGen;
    if (!res.success || res.inspection == null) {
      state = state.withError(
        res.error ?? const WorkspaceError(title: '初始化配置失败', message: '未知错误'),
      );
      return false;
    }

    state = res.inspection!
        .applyTo(state, keepCliStatuses: cliRevision != _cliStatusesRevision)
        .copyWith(
          isSyncing: false,
          lastDoctorReport: res.doctorReport,
          lastSyncedAt: DateTime.now(),
          lastSyncScope: SyncScope.all,
          clearError: true,
        );
    return true;
  }

  Future<bool> importFromZip({
    required String zipPath,
    required String targetDir,
    String? profileName,
    String? bundleProfileSlug,
    bool setActive = true,
  }) async {
    if (_disposed || state.isSyncing || state.isMutatingProfile) return false;
    ++_inspectGen;
    final cliRevision = _cliStatusesRevision;
    state = state.copyWith(isSyncing: setActive, clearError: true);

    final res =
        await ref.read(workspaceOnboardingCoordinatorProvider).importFromZip(
              zipPath: zipPath,
              targetDir: targetDir,
              profileName: profileName,
              bundleProfileSlug: bundleProfileSlug,
              setActive: setActive,
            );
    if (_disposed) return res.success;

    ++_inspectGen;
    if (!res.success || res.inspection == null) {
      state = state.withError(
        res.error ?? const WorkspaceError(title: '导入 .zip 配置包失败', message: '未知错误'),
      );
      return false;
    }

    state = res.inspection!
        .applyTo(state, keepCliStatuses: cliRevision != _cliStatusesRevision)
        .copyWith(
          isSyncing: false,
          lastSyncedAt: setActive ? DateTime.now() : state.lastSyncedAt,
          lastSyncScope: setActive ? SyncScope.all : state.lastSyncScope,
          clearLastDoctorReport: setActive,
          clearError: true,
        );
    return true;
  }

  Future<ProfileSwitchResult> switchProfile(String profileId) async {
    if (_disposed || state.isSyncing || state.isMutatingProfile) {
      return const ProfileSwitchResult(
        success: false,
        lockBusy: false,
        errorMessage: '请等当前操作完成后再切换配置套。',
      );
    }
    ++_inspectGen;
    final profileManager = ref.read(profileManagerProvider);
    final inspector = ref.read(workspaceInspectorProvider);
    final recovering = state.needsOnboarding;
    state = state.copyWith(
      isSyncing: true,
      switchingProfileId: profileId,
      isRefreshing: false,
      lockBusy: false,
      clearError: true,
    );

    final previousPath = state.activeProfile?.path;
    try {
      // Stop watching old profile & shared $HOME targets BEFORE syncing the new profile.
      await ref.read(directoryWatcherServiceProvider).stop();
      if (_disposed) {
        return const ProfileSwitchResult(
          success: false,
          lockBusy: false,
          errorMessage: 'Workspace disposed during profile switch.',
        );
      }

      final result = await profileManager.switchProfile(profileId);
      if (_disposed) return result;

      if (!result.success) {
        await inspector.syncSidecarServicesForActiveProfile(
          result.activeProfile?.path ?? previousPath,
        );
        await refreshSnapshotOnly();
        if (_disposed) return result;
        final detail = result.errorMessage?.trim();
        state = state.withError(
          WorkspaceError(
            title: '切换配置套失败',
            message: result.lockBusy
                ? '同步锁被占用，请稍后重新选择目标配置套。\n${detail ?? ''}'
                : (detail == null || detail.isEmpty
                    ? '目标配置套未能完成同步，请检查目录后重试。'
                    : detail),
          ),
        );
        return result;
      }

      await inspector.syncSidecarServicesForActiveProfile(
        result.activeProfile?.path,
        startSchedulerIfProd:
            recovering && !ref.read(envContextProvider).isIsolatedTestMode,
      );
      if (_disposed) return result;

      ++_inspectGen;
      state = state.copyWith(
        lastSyncedAt: DateTime.now(),
        lastSyncScope: SyncScope.all,
        clearLastDoctorReport: true,
        clearError: true,
      );
      await refreshSnapshotOnly();
      return result;
    } catch (err) {
      if (_disposed) {
        return ProfileSwitchResult(
          success: false,
          lockBusy: false,
          errorMessage: err.toString(),
        );
      }
      ++_inspectGen;
      try {
        final fallbackPath =
            (await profileManager.loadRegistry()).activeProfile?.path ??
                previousPath;
        await inspector.syncSidecarServicesForActiveProfile(fallbackPath);
      } catch (_) {
        // Best-effort watcher restoration on switchProfile failure.
      }
      if (_disposed) {
        return ProfileSwitchResult(
          success: false,
          lockBusy: false,
          errorMessage: err.toString(),
        );
      }
      state = state.withError(
        WorkspaceError(title: '切换配置套异常', message: err.toString()),
      );
      return ProfileSwitchResult(
        success: false,
        lockBusy: false,
        errorMessage: err.toString(),
      );
    } finally {
      if (!_disposed) {
        state = state.copyWith(isSyncing: false, clearSwitchingProfile: true);
      }
    }
  }

  Future<GitBranchSwitchResult> checkoutBranch({
    required String profileId,
    required String branchName,
    bool createNew = false,
  }) async {
    ++_inspectGen;
    final profileManager = ref.read(profileManagerProvider);
    final inspector = ref.read(workspaceInspectorProvider);
    final isActive = state.activeProfile?.id == profileId;
    if (isActive) {
      state = state.copyWith(isSyncing: true, lockBusy: false, clearError: true);
    }

    try {
      final result = await profileManager.checkoutBranch(
        profileId: profileId,
        branchName: branchName,
        createNew: createNew,
      );
      if (_disposed) return result;

      if (!result.success) {
        if (isActive) {
          state = state.copyWith(isSyncing: false);
        }
        return result;
      }

      if (isActive) {
        ref.read(directoryWatcherServiceProvider).markExternalSyncCompleted();
        await inspector.syncSidecarServicesForActiveProfile(
          state.activeProfile?.path,
        );
        if (_disposed) return result;
        final syncRes = result.syncResult;
        if (syncRes != null && !syncRes.isSuccess) {
          state = state.withError(
            WorkspaceError.fromSyncFailure(
              syncRes,
              title: '切换分支后同步失败 (exit ${syncRes.exitCode})',
            ),
          );
        } else {
          state = state.copyWith(
            isSyncing: false,
            lastSyncedAt: DateTime.now(),
            lastSyncScope: SyncScope.all,
            clearError: true,
          );
        }
      }
      ++_inspectGen;
      await refreshSnapshotOnly();
      return result;
    } on SyncLockBusyException catch (err) {
      if (!_disposed && isActive) {
        state = state.withError(
          WorkspaceError.lockBusy(
            err.lockPath,
            message: '切换分支时无法获取同步锁：${err.lockPath}',
          ),
        );
      }
      return GitBranchSwitchResult(
        success: false,
        conflictDetected: false,
        dirtyFiles: const <String>[],
        errorMessage: err.toString(),
      );
    } catch (err) {
      if (!_disposed && isActive) {
        state = state.withError(
          WorkspaceError(title: '切换 Git 分支失败', message: err.toString()),
        );
      }
      return GitBranchSwitchResult(
        success: false,
        conflictDetected: false,
        dirtyFiles: const <String>[],
        errorMessage: err.toString(),
      );
    }
  }

  Future<TemplateApplyResult?> applyTemplate({
    required String profileId,
    required String templateId,
    TemplateApplyMode mode = TemplateApplyMode.addMissingOnly,
  }) async {
    ++_inspectGen;
    final profileManager = ref.read(profileManagerProvider);
    final inspector = ref.read(workspaceInspectorProvider);
    final isActive = state.activeProfile?.id == profileId;
    if (isActive) {
      state = state.copyWith(isSyncing: true, lockBusy: false, clearError: true);
    }

    try {
      final res = await profileManager.applyTemplate(
        profileId: profileId,
        templateId: templateId,
        mode: mode,
      );
      if (_disposed) return res;

      if (isActive) {
        ref.read(directoryWatcherServiceProvider).markExternalSyncCompleted();
        await inspector.syncSidecarServicesForActiveProfile(
          state.activeProfile?.path,
        );
        if (_disposed) return res;

        final syncRes = res.syncResult;
        if (syncRes != null && !syncRes.isSuccess) {
          state = state.withError(
            WorkspaceError.fromSyncFailure(
              syncRes,
              title: '套用模板后同步失败 (exit ${syncRes.exitCode})',
            ),
          );
        } else {
          state = state.copyWith(
            isSyncing: false,
            lastSyncedAt: DateTime.now(),
            lastSyncScope: SyncScope.all,
            clearError: true,
          );
        }
      }
      ++_inspectGen;
      await refreshSnapshotOnly();
      return res;
    } on SyncLockBusyException catch (err) {
      if (!_disposed) {
        state = state.withError(
          WorkspaceError.lockBusy(
            err.lockPath,
            message: '套用模板时无法获取同步锁：${err.lockPath}',
          ),
        );
      }
      return null;
    } catch (err) {
      if (!_disposed) {
        state = state.withError(
          WorkspaceError(title: '套用模板失败', message: err.toString()),
        );
      }
      return null;
    }
  }

  Future<bool> initGitAndBindRemote({
    required String agentsDir,
    String defaultBranch = 'main',
    String? remoteUrl,
  }) async {
    if (_disposed) return false;
    ++_inspectGen;
    final gitHelper = ref.read(gitBackupHelperProvider);
    final inspector = ref.read(workspaceInspectorProvider);
    state = state.copyWith(isMutatingProfile: true, clearError: true);

    try {
      await gitHelper.initGitAndBindRemote(
        agentsDir: agentsDir,
        defaultBranch: defaultBranch,
        remoteUrl: remoteUrl,
      );
      if (_disposed) return true;

      if (state.activeProfile != null &&
          p.normalize(state.activeProfile!.path) == p.normalize(agentsDir)) {
        await inspector.syncSidecarServicesForActiveProfile(
          state.activeProfile!.path,
        );
      }
      ++_inspectGen;
      await refreshSnapshotOnly();
      if (!_disposed) {
        state = state.copyWith(isMutatingProfile: false);
      }
      return true;
    } catch (err) {
      if (!_disposed) {
        state = state.withError(
          WorkspaceError(title: '初始化 Git 仓库失败', message: err.toString()),
        );
      }
      return false;
    }
  }

  void reportLockBusy(String lockPath) {
    if (_disposed) return;
    ref.read(appLogServiceProvider).log(
          LogLevel.warn,
          LogCategory.lock,
          'Sync lock busy: $lockPath',
        );
    final err = WorkspaceError.lockBusy(lockPath);
    state = state.copyWith(
      isInitialLoading: false,
      isSyncing: false,
      lockBusy: err.lockBusy,
      errorTitle: err.title,
      errorMessage: err.message,
      errorCommand: err.command,
    );
  }

  void clearError() => dismissError();

  void dismissError() {
    state = state.copyWith(clearError: true, lockBusy: false);
  }
}

final workspaceControllerProvider =
    NotifierProvider<WorkspaceController, WorkspaceSnapshot>(
  WorkspaceController.new,
);
