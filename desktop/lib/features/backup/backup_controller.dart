import 'dart:async';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app/providers/core_providers.dart';
import '../../app/providers/workspace_providers.dart';

class BackupPageState {
  const BackupPageState({
    this.inspectedAgentsDir,
    this.inspection,
    this.preview,
    this.lastPushResult,
    this.lastScheduleRun,
    this.lastExportResult,
    this.includeGitInExport = true,
    this.isLoadingPreview = false,
    this.isPushing = false,
    this.isRunningSchedule = false,
    this.isExporting = false,
    this.isImporting = false,
    this.lockBusy = false,
    this.errorTitle,
    this.errorMessage,
    this.errorCommand,
  });

  final String? inspectedAgentsDir;
  final GitRepoInspection? inspection;
  final BackupPreview? preview;
  final BackupResult? lastPushResult;
  final BackupScheduleRunResult? lastScheduleRun;
  final ArchiveExportResult? lastExportResult;
  final bool includeGitInExport;
  final bool isLoadingPreview;
  final bool isPushing;
  final bool isRunningSchedule;
  final bool isExporting;
  final bool isImporting;
  final bool lockBusy;
  final String? errorTitle;
  final String? errorMessage;
  final String? errorCommand;

  bool get isGitReady =>
      inspection != null &&
      inspection!.isGitRepo &&
      inspection!.hasOriginRemote &&
      !inspection!.detachedHead;

  bool get isDiverged =>
      (inspection?.isDiverged ?? false) ||
      preview?.status == BackupStatus.behindOrDiverged ||
      lastPushResult?.status == BackupStatus.behindOrDiverged;

  String? get divergedCommand =>
      lastPushResult?.pullRebaseHint ??
      preview?.pullRebaseHint ??
      inspection?.pullRebaseCommand;

  BackupPageState copyWith({
    String? inspectedAgentsDir,
    GitRepoInspection? inspection,
    bool clearInspection = false,
    BackupPreview? preview,
    bool clearPreview = false,
    BackupResult? lastPushResult,
    bool clearLastPushResult = false,
    BackupScheduleRunResult? lastScheduleRun,
    ArchiveExportResult? lastExportResult,
    bool? includeGitInExport,
    bool? isLoadingPreview,
    bool? isPushing,
    bool? isRunningSchedule,
    bool? isExporting,
    bool? isImporting,
    bool? lockBusy,
    String? errorTitle,
    String? errorMessage,
    String? errorCommand,
    bool clearError = false,
  }) {
    return BackupPageState(
      inspectedAgentsDir: inspectedAgentsDir ?? this.inspectedAgentsDir,
      inspection: clearInspection ? null : (inspection ?? this.inspection),
      preview: clearPreview ? null : (preview ?? this.preview),
      lastPushResult: clearLastPushResult
          ? null
          : (lastPushResult ?? this.lastPushResult),
      lastScheduleRun: lastScheduleRun ?? this.lastScheduleRun,
      lastExportResult: lastExportResult ?? this.lastExportResult,
      includeGitInExport: includeGitInExport ?? this.includeGitInExport,
      isLoadingPreview: isLoadingPreview ?? this.isLoadingPreview,
      isPushing: isPushing ?? this.isPushing,
      isRunningSchedule: isRunningSchedule ?? this.isRunningSchedule,
      isExporting: isExporting ?? this.isExporting,
      isImporting: isImporting ?? this.isImporting,
      lockBusy: lockBusy ?? this.lockBusy,
      errorTitle: clearError ? null : (errorTitle ?? this.errorTitle),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCommand: clearError ? null : (errorCommand ?? this.errorCommand),
    );
  }
}

/// Coordinates Git backup preview/push/init, `BackupScheduler` configuration,
/// and `.zip` archive export/import (delegating zip import + rollback to
/// `WorkspaceController.importFromZip`).
class BackupController extends Notifier<BackupPageState> {
  bool _disposed = false;
  int _inspectGen = 0;

  @override
  BackupPageState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);

    ref.listen<(String?, String?, bool?, bool?)>(
      workspaceControllerProvider.select(
        (WorkspaceSnapshot s) => (
          s.activeProfile?.path,
          s.activeGitStatus?.currentBranch,
          s.activeGitStatus?.hasOriginRemote,
          s.activeGitStatus?.isGitRepo,
        ),
      ),
      (
        (String?, String?, bool?, bool?)? prev,
        (String?, String?, bool?, bool?) next,
      ) {
        final nextPath = next.$1;
        if (nextPath != null &&
            (nextPath != state.inspectedAgentsDir || prev != next)) {
          Future<void>.microtask(() => refreshPreview());
        }
      },
    );

    final activePath = ref.read(workspaceControllerProvider).activeProfile?.path;
    if (activePath != null) {
      Future<void>.microtask(() => refreshPreview());
    }

    return const BackupPageState();
  }

  Future<void> refreshPreview({
    bool fetchRemote = false,
    bool preserveError = false,
  }) async {
    if (_disposed) return;
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;

    final gen = ++_inspectGen;
    final switchedProfile = state.inspectedAgentsDir != active.path;
    state = state.copyWith(
      inspectedAgentsDir: active.path,
      clearInspection: switchedProfile,
      clearPreview: switchedProfile,
      clearLastPushResult: switchedProfile,
      isLoadingPreview: true,
      clearError: !preserveError,
      lockBusy: preserveError ? state.lockBusy : false,
    );

    try {
      final helper = ref.read(gitBackupHelperProvider);
      final inspection = await helper.inspectRepo(
        active.path,
        fetchRemote: fetchRemote,
      );
      final preview = await helper.dryRun(agentsDir: active.path);
      if (_disposed || gen != _inspectGen) return;

      String? scheduleErrorTitle;
      String? scheduleErrorMessage;
      final scheduler = ref.read(backupSchedulerProvider);
      try {
        if (scheduler.currentState == null) {
          await scheduler.load();
        } else {
          await scheduler.refreshSchedule();
        }
      } on BackupScheduleException catch (err) {
        ref.read(appLogServiceProvider).log(
              LogLevel.warn,
              LogCategory.schedule,
              'Backup schedule file corrupt: ${err.message}',
            );
        scheduleErrorTitle = '定时备份配置损坏 (backup_schedule.json)';
        scheduleErrorMessage =
            '无法解析 backup_schedule.json：${err.message}。已保留原文件未覆盖，定时调度暂按未启用处理。';
      }
      if (_disposed || gen != _inspectGen) return;

      state = state.copyWith(
        inspectedAgentsDir: active.path,
        inspection: inspection,
        preview: preview,
        isLoadingPreview: false,
        errorTitle: scheduleErrorTitle,
        errorMessage: scheduleErrorMessage,
      );
      if (fetchRemote && !_disposed) {
        await ref
            .read(workspaceControllerProvider.notifier)
            .refreshSnapshotOnly();
      }
    } catch (err) {
      if (_disposed || gen != _inspectGen) return;
      state = state.copyWith(
        isLoadingPreview: false,
        errorTitle: '检查 Git 备份状态失败',
        errorMessage: err.toString(),
      );
    }
  }

  Future<BackupResult?> backupNow(String commitMessage) async {
    if (_disposed || state.isPushing) return null;
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return null;

    state = state.copyWith(
      isPushing: true,
      lockBusy: false,
      clearError: true,
    );

    final helper = ref.read(gitBackupHelperProvider);
    final logService = ref.read(appLogServiceProvider);

    try {
      final result = await helper.push(
        agentsDir: active.path,
        message: commitMessage.trim(),
      );
      if (_disposed) return result;

      state = state.copyWith(
        isPushing: false,
        lastPushResult: result,
      );

      if (result.success) {
        logService.log(
          LogLevel.info,
          LogCategory.backup,
          result.wasNoOp
              ? 'Git backup: clean (nothing to push)'
              : 'Git backup pushed ${result.commitSha ?? ''}'.trim(),
        );
        final scheduler = ref.read(backupSchedulerProvider);
        if (scheduler.currentState?.lastStatus == BackupStatus.behindOrDiverged) {
          await scheduler.refreshSchedule();
          if (_disposed) return result;
        }
        await scheduler.clearFailureAfterManualSuccess(
          commitSha: result.commitSha,
        );
        if (_disposed) return result;
        await refreshPreview();
        if (_disposed) return result;
        await ref
            .read(workspaceControllerProvider.notifier)
            .refreshSnapshotOnly();
      } else if (result.status == BackupStatus.behindOrDiverged) {
        logService.log(
          LogLevel.warn,
          LogCategory.backup,
          'Git backup aborted: remote diverged',
        );
        await refreshPreview();
        if (!_disposed) {
          await ref
              .read(workspaceControllerProvider.notifier)
              .refreshSnapshotOnly();
        }
      } else if (result.status == BackupStatus.checkFailed) {
        state = state.copyWith(
          errorTitle: '备份前配置校验未通过',
          errorMessage:
              result.errorMessage ?? 'agent-sync check 未通过，请先修复后再推送备份。',
        );
      } else {
        state = state.copyWith(
          errorTitle: 'Git 备份失败 (${result.status.name})',
          errorMessage: result.errorMessage ?? '推送过程发生异常，请查看详情后重试。',
          errorCommand: result.pullRebaseHint,
        );
      }
      return result;
    } on SyncLockBusyException catch (err) {
      if (_disposed) return null;
      logService.log(
        LogLevel.warn,
        LogCategory.lock,
        'Backup skipped: sync.lock busy (${err.lockPath})',
      );
      state = state.copyWith(
        isPushing: false,
        lockBusy: true,
        errorTitle: '同步锁被占用 (sync.lock)',
        errorMessage: '另一个同步或备份任务正在运行，请稍后重试或清理残留锁目录。',
        errorCommand: 'rmdir "${err.lockPath}"',
      );
      return null;
    } catch (err) {
      if (_disposed) return null;
      state = state.copyWith(
        isPushing: false,
        errorTitle: 'Git 备份异常',
        errorMessage: err.toString(),
      );
      return null;
    }
  }

  Future<bool> initGitAndBindRemote({
    String defaultBranch = 'main',
    String? remoteUrl,
  }) async {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return false;
    state = state.copyWith(clearError: true);

    final ok = await ref
        .read(workspaceControllerProvider.notifier)
        .initGitAndBindRemote(
          agentsDir: active.path,
          defaultBranch: defaultBranch,
          remoteUrl: remoteUrl,
        );
    if (_disposed) return ok;
    if (!ok) {
      final wsErr = ref.read(workspaceControllerProvider);
      state = state.copyWith(
        errorTitle: wsErr.errorTitle ?? '初始化 Git 失败',
        errorMessage: wsErr.errorMessage ?? '未知错误',
      );
      return false;
    }
    await refreshPreview();
    return true;
  }

  Future<String?> updateSchedule(BackupScheduleConfig config) async {
    state = state.copyWith(clearError: true);
    try {
      await ref.read(backupSchedulerProvider).updateConfig(config);
      return null;
    } on FormatException catch (err) {
      return err.message;
    } catch (err) {
      return err.toString();
    }
  }

  Future<BackupScheduleRunResult?> runScheduledNow() async {
    if (_disposed || state.isRunningSchedule) return null;
    state = state.copyWith(
      isRunningSchedule: true,
      lockBusy: false,
      clearError: true,
    );
    try {
      final res = await ref
          .read(backupSchedulerProvider)
          .triggerNow(ignoreSkipIfClean: true);
      if (_disposed) return res;
      final errTitle = res.skippedLocked
          ? '定时备份跳过：同步锁被占用'
          : (res.status == BackupStatus.checkFailed
              ? '定时备份校验失败'
              : (res.errorMessage != null &&
                      res.status != BackupStatus.behindOrDiverged
                  ? '定时备份未完成'
                  : null));
      final errMsg = res.status == BackupStatus.behindOrDiverged
          ? null
          : res.errorMessage;
      state = state.copyWith(
        isRunningSchedule: false,
        lastScheduleRun: res,
        lockBusy: res.skippedLocked,
        errorTitle: errTitle,
        errorMessage: errMsg,
        errorCommand: res.pullRebaseHint,
      );
      await refreshPreview(
        preserveError: errTitle != null || errMsg != null || res.skippedLocked,
      );
      if (!_disposed) {
        await ref
            .read(workspaceControllerProvider.notifier)
            .refreshSnapshotOnly();
      }
      return res;
    } catch (err) {
      if (_disposed) return null;
      state = state.copyWith(
        isRunningSchedule: false,
        errorTitle: '执行定时备份失败',
        errorMessage: err.toString(),
      );
      return null;
    }
  }

  void setIncludeGitInExport(bool value) {
    state = state.copyWith(includeGitInExport: value);
  }

  Future<ArchiveExportResult?> exportActiveProfile(String outputZipPath) async {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null || _disposed || state.isExporting) return null;

    state = state.copyWith(isExporting: true, clearError: true);
    try {
      final res = await ref.read(localArchiveExporterProvider).exportProfile(
            profile: active,
            outputZipPath: outputZipPath,
            options: ArchiveExportOptions(includeGit: state.includeGitInExport),
          );
      if (_disposed) return res;
      ref.read(appLogServiceProvider).log(
            LogLevel.info,
            LogCategory.backup,
            'Exported profile "${active.name}" to ${res.outputZipPath} (${res.fileCount} files)',
          );
      state = state.copyWith(isExporting: false, lastExportResult: res);
      return res;
    } catch (err) {
      if (_disposed) return null;
      state = state.copyWith(
        isExporting: false,
        errorTitle: '导出配置包失败',
        errorMessage: err.toString(),
      );
      return null;
    }
  }

  Future<ArchiveExportResult?> exportAllProfiles(String outputZipPath) async {
    final snapshot = ref.read(workspaceControllerProvider);
    final profiles = snapshot.registry.profiles;
    if (profiles.isEmpty || _disposed || state.isExporting) return null;

    state = state.copyWith(isExporting: true, clearError: true);
    try {
      final res =
          await ref.read(localArchiveExporterProvider).exportAllProfiles(
                profiles: profiles,
                outputZipPath: outputZipPath,
                activeProfileId: snapshot.activeProfile?.id,
                options:
                    ArchiveExportOptions(includeGit: state.includeGitInExport),
              );
      if (_disposed) return res;
      ref.read(appLogServiceProvider).log(
            LogLevel.info,
            LogCategory.backup,
            'Exported ${res.profileCount} profiles to ${res.outputZipPath}',
          );
      state = state.copyWith(isExporting: false, lastExportResult: res);
      return res;
    } catch (err) {
      if (_disposed) return null;
      state = state.copyWith(
        isExporting: false,
        errorTitle: '导出全部配置套失败',
        errorMessage: err.toString(),
      );
      return null;
    }
  }

  Future<ArchiveInspectionResult?> inspectZip(String zipPath) async {
    state = state.copyWith(clearError: true);
    try {
      return await ref.read(localArchiveExporterProvider).inspectArchive(zipPath);
    } catch (err) {
      if (!_disposed) {
        state = state.copyWith(
          errorTitle: '校验 .zip 配置包失败',
          errorMessage: err.toString(),
        );
      }
      return null;
    }
  }

  Future<bool> importZipAsProfile({
    required String zipPath,
    required String targetDir,
    String? profileName,
    String? bundleProfileSlug,
    bool setActive = false,
  }) async {
    if (_disposed || state.isImporting) return false;
    state = state.copyWith(isImporting: true, clearError: true);
    try {
      final ok =
          await ref.read(workspaceControllerProvider.notifier).importFromZip(
                zipPath: zipPath,
                targetDir: targetDir,
                profileName: profileName,
                bundleProfileSlug: bundleProfileSlug,
                setActive: setActive,
              );
      if (_disposed) return ok;
      if (!ok) {
        final ws = ref.read(workspaceControllerProvider);
        state = state.copyWith(
          isImporting: false,
          errorTitle: ws.errorTitle ?? '导入 .zip 配置包失败',
          errorMessage: ws.errorMessage ?? '请检查配置包内容与目标目录后重试。',
        );
        return false;
      }
      state = state.copyWith(isImporting: false);
      if (setActive) {
        await refreshPreview();
      }
      return true;
    } catch (err) {
      if (_disposed) return false;
      state = state.copyWith(
        isImporting: false,
        errorTitle: '导入 .zip 配置包异常',
        errorMessage: err.toString(),
      );
      return false;
    }
  }

  Future<void> openParentDirectory(String filePath) async {
    await ref.read(desktopOpenerProvider).openDirectory(p.dirname(filePath));
  }

  void clearError() {
    state = state.copyWith(clearError: true, lockBusy: false);
  }
}

final backupControllerProvider =
    NotifierProvider<BackupController, BackupPageState>(BackupController.new);
