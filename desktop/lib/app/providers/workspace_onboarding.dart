import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'core_providers.dart';
import 'workspace_inspector.dart';
import 'workspace_snapshot.dart';

class WorkspaceOnboardingResult {
  const WorkspaceOnboardingResult._({
    required this.success,
    this.inspection,
    this.doctorReport,
    this.error,
  });

  const WorkspaceOnboardingResult.ok({
    required WorkspaceInspectionData inspection,
    DoctorReport? doctorReport,
  }) : this._(
          success: true,
          inspection: inspection,
          doctorReport: doctorReport,
        );

  const WorkspaceOnboardingResult.failed(WorkspaceError error)
      : this._(
          success: false,
          error: error,
        );

  final bool success;
  final WorkspaceInspectionData? inspection;
  final DoctorReport? doctorReport;
  final WorkspaceError? error;
}

/// Cohesive onboarding workflows: first-run template initialization and `.zip`
/// bundle import with automatic profile discovery/deduplication and cleanup.
class WorkspaceOnboardingCoordinator {
  const WorkspaceOnboardingCoordinator(this._ref);

  final Ref _ref;

  /// Primary onboarding flow: `initConfig` -> register/activate profile ->
  /// `doctor` -> inspect + sidecar sync.
  Future<WorkspaceOnboardingResult> initializeFromTemplate({
    required TemplateKind template,
    required String targetDir,
    required bool initGit,
    String? profileName,
  }) async {
    final env = _ref.read(envContextProvider);
    final engine = _ref.read(agentSyncEngineProvider);
    final inspector = _ref.read(workspaceInspectorProvider);

    final trimmedTarget = targetDir.trim();
    if (trimmedTarget.isEmpty) {
      return const WorkspaceOnboardingResult.failed(
        WorkspaceError(
          title: '目标目录不能为空',
          message: '请输入或选择有效的配置目录路径。',
        ),
      );
    }
    final normalizedTarget = p.normalize(trimmedTarget);

    var watcherStopped = false;
    try {
      final runtimeStatus = await engine.checkRuntimeAvailable();
      if (!runtimeStatus.isAvailable) {
        return WorkspaceOnboardingResult.failed(
          WorkspaceError.fromRuntimeUnavailable(runtimeStatus),
        );
      }

      final initRes = await engine.initConfig(
        targetDir: normalizedTarget,
        template: template,
        initGit: initGit,
      );
      if (!initRes.isSuccess) {
        return WorkspaceOnboardingResult.failed(
          WorkspaceError(
            title: '初始化配置目录失败',
            message: initRes.combinedOutput.isEmpty
                ? 'agent-sync init 返回退出码 ${initRes.exitCode}'
                : initRes.combinedOutput,
          ),
        );
      }

      await _ref.read(directoryWatcherServiceProvider).stop();
      watcherStopped = true;
      final isDefaultPath =
          normalizedTarget == p.normalize(env.defaultAgentsDir);
      await _registerOrActivateTarget(
        normalizedTarget: normalizedTarget,
        preferredName: profileName,
        fallbackBaseName:
            isDefaultPath ? 'default' : p.basename(normalizedTarget),
        isDefaultPath: isDefaultPath,
        notes: 'Initialized from ${template.cliValue}',
        renameExistingIfRequested: false,
      );

      final doctorReport = await engine.doctor(agentsDir: normalizedTarget);
      final inspection = await inspector.inspectWorkspace(
        preloadedRuntimeStatus: runtimeStatus,
        autoDiscoverDefault: false,
      );
      final activePath = inspection.registry.activeProfile?.path;
      await inspector.syncSidecarServicesForActiveProfile(
        activePath,
        startSchedulerIfProd: !env.isIsolatedTestMode,
      );

      return WorkspaceOnboardingResult.ok(
        inspection: inspection,
        doctorReport: doctorReport,
      );
    } on SyncLockBusyException catch (err) {
      if (watcherStopped) {
        await _restoreSidecarsBestEffort(inspector, env);
      }
      return WorkspaceOnboardingResult.failed(
        WorkspaceError.lockBusy(
          err.lockPath,
          message: '初始化后同步遇到锁占用：${err.lockPath}',
        ),
      );
    } catch (err) {
      if (watcherStopped) {
        await _restoreSidecarsBestEffort(inspector, env);
      }
      return WorkspaceOnboardingResult.failed(
        WorkspaceError(
          title: '初始化配置失败',
          message: err.toString(),
        ),
      );
    }
  }

  Future<void> _restoreSidecarsBestEffort(
    WorkspaceInspector inspector,
    EnvContext env,
  ) async {
    try {
      final fallbackPath =
          (await _ref.read(profileManagerProvider).loadRegistry())
              .activeProfile
              ?.path;
      await inspector.syncSidecarServicesForActiveProfile(
        fallbackPath,
        startSchedulerIfProd: !env.isIsolatedTestMode,
      );
    } catch (_) {
      // Best-effort recovery when onboarding fails after stopping watcher.
    }
  }

  /// Onboarding / Backup `.zip` import flow: `LocalArchiveExporter.importProfile` ->
  /// register/activate profile (cleaning up `targetDir` on registration
  /// failure) -> `sync` -> inspect + sidecar sync.
  Future<WorkspaceOnboardingResult> importFromZip({
    required String zipPath,
    required String targetDir,
    String? profileName,
    String? bundleProfileSlug,
    bool setActive = true,
  }) async {
    final env = _ref.read(envContextProvider);
    final exporter = _ref.read(localArchiveExporterProvider);
    final inspector = _ref.read(workspaceInspectorProvider);

    final trimmedTarget = targetDir.trim();
    if (zipPath.trim().isEmpty || trimmedTarget.isEmpty) {
      return const WorkspaceOnboardingResult.failed(
        WorkspaceError(
          title: '导入参数不完整',
          message: '请提供有效的 .zip 路径与目标目录。',
        ),
      );
    }
    final normalizedTarget = p.normalize(trimmedTarget);

    var extractedFreshly = false;
    var watcherStopped = false;
    try {
      await exporter.importProfile(
        zipPath: zipPath.trim(),
        targetDir: normalizedTarget,
        bundleProfileSlug: bundleProfileSlug,
      );
      extractedFreshly = true;

      final isDefaultPath =
          normalizedTarget == p.normalize(env.defaultAgentsDir);
      final fallbackBaseName =
          (bundleProfileSlug?.trim().isNotEmpty == true)
              ? bundleProfileSlug!.trim()
              : p.basename(normalizedTarget);

      if (setActive) {
        await _ref.read(directoryWatcherServiceProvider).stop();
        watcherStopped = true;
      }
      try {
        await _registerOrActivateTarget(
          normalizedTarget: normalizedTarget,
          preferredName: profileName,
          fallbackBaseName: fallbackBaseName,
          isDefaultPath: isDefaultPath,
          notes: 'Imported from ${p.basename(zipPath)}',
          renameExistingIfRequested: true,
          setActive: setActive,
        );
      } catch (err) {
        if (extractedFreshly && Directory(normalizedTarget).existsSync()) {
          Directory(normalizedTarget).deleteSync(recursive: true);
        }
        rethrow;
      }

      final inspection = await inspector.inspectWorkspace(
        autoDiscoverDefault: false,
      );
      if (setActive) {
        final activePath = inspection.registry.activeProfile?.path;
        await inspector.syncSidecarServicesForActiveProfile(
          activePath,
          startSchedulerIfProd: !env.isIsolatedTestMode,
        );
      }

      return WorkspaceOnboardingResult.ok(inspection: inspection);
    } catch (err) {
      if (watcherStopped) {
        await _restoreSidecarsBestEffort(inspector, env);
      }
      return WorkspaceOnboardingResult.failed(
        WorkspaceError(
          title: '导入 .zip 配置包失败',
          message: err.toString(),
        ),
      );
    }
  }

  Future<void> _registerOrActivateTarget({
    required String normalizedTarget,
    required String? preferredName,
    required String fallbackBaseName,
    required bool isDefaultPath,
    required String notes,
    required bool renameExistingIfRequested,
    bool setActive = true,
  }) async {
    final profileManager = _ref.read(profileManagerProvider);
    final registry = await profileManager.loadRegistry(
      autoDiscoverDefault: true,
    );
    final existingByPath = registry.profiles
        .where((AgentProfile pr) => p.normalize(pr.path) == normalizedTarget)
        .toList();

    if (existingByPath.isNotEmpty) {
      final existing = existingByPath.first;
      final desiredName = (preferredName ?? '').trim();
      if (renameExistingIfRequested &&
          desiredName.isNotEmpty &&
          desiredName.toLowerCase() != existing.name.toLowerCase()) {
        await profileManager.updateProfile(
          profileId: existing.id,
          name: desiredName,
          notes: notes,
        );
      }
      if (setActive) {
        final switchRes = await profileManager.switchProfile(existing.id);
        if (!switchRes.success) {
          throw ProfileValidationException(
            switchRes.errorMessage ?? '切换配置套失败',
          );
        }
      }
      return;
    }

    final explicitName = (preferredName ?? '').trim();
    final resolvedName = explicitName.isNotEmpty
        ? explicitName
        : _resolveUniqueProfileName(registry, fallbackBaseName);

    await profileManager.registerExistingProfile(
      name: resolvedName,
      path: normalizedTarget,
      isDefault: isDefaultPath && !registry.profiles.any((pr) => pr.isDefault),
      setActive: setActive,
      notes: notes,
    );
  }

  static String _resolveUniqueProfileName(
    ProfileRegistry registry,
    String baseName,
  ) {
    var candidate = baseName;
    var suffix = 2;
    while (registry.profiles.any(
      (AgentProfile pr) => pr.name.toLowerCase() == candidate.toLowerCase(),
    )) {
      candidate = '$baseName-$suffix';
      suffix++;
    }
    return candidate;
  }
}

final workspaceOnboardingCoordinatorProvider =
    Provider<WorkspaceOnboardingCoordinator>(
  WorkspaceOnboardingCoordinator.new,
);
