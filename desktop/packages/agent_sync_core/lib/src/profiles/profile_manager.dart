import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../engine/agent_sync_engine.dart';
import '../engine/process_runner.dart';
import '../env/env_context.dart';
import '../lock/sync_lock.dart';
import '../models/engine_models.dart';
import '../models/enums.dart';
import '../models/profile_models.dart';
import 'canonical_file_copier.dart';
import 'profile_git_service.dart';
import 'profile_path_guard.dart';
import 'profile_registry_store.dart';
import 'profile_template_service.dart';

/// Multi-profile registry, switching, git branch operations, and custom
/// template library manager persisted in `<appDataDir>/profiles.json`.
class ProfileManager {
  ProfileManager({
    required EnvContext env,
    required AgentSyncEngine engine,
    ProcessRunner? processRunner,
    SyncLock Function(String agentsDir)? lockFactory,
    DateTime Function()? now,
    bool? isWindowsOverride,
    bool? isMacOSOverride,
  }) : this._internal(
          env: env,
          engine: engine,
          runner: processRunner ?? const DartIoProcessRunner(),
          lockFactory:
              lockFactory ?? ((String dir) => SyncLock(agentsDir: dir)),
          now: now ?? DateTime.now,
          isWindows: isWindowsOverride ?? Platform.isWindows,
          isMacOS: isMacOSOverride ?? Platform.isMacOS,
          store: ProfileRegistryStore(
            env: env,
            isWindowsOverride: isWindowsOverride,
            now: now,
          ),
          copier: CanonicalFileCopier(
            isWindowsOverride: isWindowsOverride,
          ),
          gitService: ProfileGitService(
            env: env,
            processRunner: processRunner,
            isWindowsOverride: isWindowsOverride,
          ),
          pathGuard: ProfilePathGuard(
            env: env,
            isWindowsOverride: isWindowsOverride,
          ),
        );

  ProfileManager._internal({
    required this.env,
    required this.engine,
    required ProcessRunner runner,
    required SyncLock Function(String agentsDir) lockFactory,
    required DateTime Function() now,
    required bool isWindows,
    required bool isMacOS,
    required ProfileRegistryStore store,
    required CanonicalFileCopier copier,
    required ProfileGitService gitService,
    required ProfilePathGuard pathGuard,
  })  : _runner = runner,
        _lockFactory = lockFactory,
        _now = now,
        _isWindows = isWindows,
        _isMacOS = isMacOS,
        _store = store,
        _copier = copier,
        _gitService = gitService,
        _pathGuard = pathGuard,
        _templates = ProfileTemplateService(
          env: env,
          copier: copier,
          store: store,
          now: now,
        );

  final EnvContext env;
  final AgentSyncEngine engine;
  final ProcessRunner _runner;
  final SyncLock Function(String agentsDir) _lockFactory;
  final DateTime Function() _now;
  final bool _isWindows;
  final bool _isMacOS;
  final ProfileRegistryStore _store;
  final CanonicalFileCopier _copier;
  final ProfileGitService _gitService;
  final ProfilePathGuard _pathGuard;
  final ProfileTemplateService _templates;

  static final Map<String, Future<void>> _targetSyncQueues =
      <String, Future<void>>{};

  Stream<ProfileRegistry> get changes => _store.changes;

  p.Context get _pathCtx => p.context;

  /// Loads `<appDataDir>/profiles.json`.
  ///
  /// When `profiles.json` does not exist and [autoDiscoverDefault] is `true`
  /// and `env.defaultAgentsDir` exists on disk, auto-registers it as the
  /// default active profile.
  Future<ProfileRegistry> loadRegistry({bool autoDiscoverDefault = true}) =>
      _store.loadOrDiscover(autoDiscoverDefault: autoDiscoverDefault);

  Future<List<AgentProfile>> listProfiles() async {
    final registry = await loadRegistry();
    return registry.profiles;
  }

  Future<AgentProfile?> getActiveProfile() async {
    final registry = await loadRegistry();
    return registry.activeProfile;
  }

  Future<AgentProfile> createFromBuiltInTemplate({
    required String name,
    required TemplateKind template,
    String? targetPath,
    bool initGit = false,
    bool setActive = false,
    String? notes,
  }) async {
    final trimmedName = _store.validateProfileName(name);
    final slug = ProfileRegistryStore.slugify(trimmedName);

    final created = await _store.synchronized(() async {
      final registry = _store.loadOrDiscoverSync(autoDiscoverDefault: true);
      _store.ensureUniqueName(registry, trimmedName);

      final resolvedPath = _store.normalizeProfilePath(
        targetPath ?? _pathCtx.join(env.appDataDir, 'profiles', slug),
      );
      _store.ensureUniquePath(registry, resolvedPath);

      final initRes = await engine.initConfig(
        targetDir: resolvedPath,
        template: template,
        initGit: initGit,
      );
      if (!initRes.isSuccess) {
        throw ProfileValidationException(
          'Failed to initialize profile "$trimmedName": ${initRes.combinedOutput}',
        );
      }

      final profile = AgentProfile(
        id: _store.allocateUniqueId(registry, slug),
        name: trimmedName,
        path: resolvedPath,
        createdAt: _now().toUtc(),
        isDefault: false,
        templateSource: template.cliValue,
        notes: _store.normalizeOptional(notes),
      );
      return _appendAndPersistProfileSync(registry, profile);
    });

    if (setActive) {
      await switchProfile(created.id);
    }
    return created;
  }

  Future<AgentProfile> createFromCustomTemplate({
    required String name,
    required String templateId,
    String? targetPath,
    bool initGit = false,
    bool setActive = false,
    String? notes,
  }) async {
    final trimmedName = _store.validateProfileName(name);
    final template = await _templates.findCustomTemplateOrThrow(templateId);
    final slug = ProfileRegistryStore.slugify(trimmedName);

    final created = await _store.synchronized(() async {
      final registry = _store.loadOrDiscoverSync(autoDiscoverDefault: true);
      _store.ensureUniqueName(registry, trimmedName);

      final resolvedPath = _store.normalizeProfilePath(
        targetPath ?? _pathCtx.join(env.appDataDir, 'profiles', slug),
      );
      _store.ensureUniquePath(registry, resolvedPath);

      final targetDir = Directory(resolvedPath);
      if (targetDir.existsSync() &&
          targetDir.listSync(followLinks: false).isNotEmpty) {
        throw ProfileConflictException(
          'Target directory already exists and is non-empty: $resolvedPath',
        );
      }

      _copier.copyDirectory(
        sourceDir: template.payloadPath,
        destDir: resolvedPath,
        mode: TemplateApplyMode.overwriteCanonical,
        includeGit: false,
      );

      if (initGit && !_gitService.hasLocalGitDir(resolvedPath)) {
        final initRes = await _gitService.initGitRepo(resolvedPath);
        if (!initRes.isSuccess) {
          throw ProfileValidationException(
            'git init failed for "$resolvedPath": ${initRes.combinedOutput}',
          );
        }
      }

      final profile = AgentProfile(
        id: _store.allocateUniqueId(registry, slug),
        name: trimmedName,
        path: resolvedPath,
        createdAt: _now().toUtc(),
        isDefault: false,
        templateSource: 'custom:${template.id}',
        notes: _store.normalizeOptional(notes),
      );
      return _appendAndPersistProfileSync(registry, profile);
    });

    if (setActive) {
      await switchProfile(created.id);
    }
    return created;
  }

  Future<AgentProfile> registerExistingProfile({
    required String name,
    required String path,
    bool isDefault = false,
    bool setActive = false,
    String? notes,
  }) async {
    final trimmedName = _store.validateProfileName(name);
    final normalizedPath = _store.normalizeProfilePath(path);
    if (!Directory(normalizedPath).existsSync()) {
      throw ProfileValidationException(
        'Profile directory does not exist: $normalizedPath',
      );
    }
    final instructionsFile =
        File(_pathCtx.join(normalizedPath, 'global', 'instructions.md'));
    if (!instructionsFile.existsSync()) {
      throw ProfileValidationException(
        'Directory is missing global/instructions.md: $normalizedPath',
      );
    }

    final registered = await _store.synchronized(() async {
      final registry = _store.loadOrDiscoverSync(autoDiscoverDefault: true);
      _store.ensureUniqueName(registry, trimmedName);
      _store.ensureUniquePath(registry, normalizedPath);
      if (isDefault && registry.profiles.any((p) => p.isDefault)) {
        throw const ProfileConflictException(
          'A default profile is already registered.',
        );
      }

      final slug = ProfileRegistryStore.slugify(trimmedName);
      final profile = AgentProfile(
        id: _store.allocateUniqueId(registry, slug),
        name: trimmedName,
        path: normalizedPath,
        createdAt: _now().toUtc(),
        isDefault: isDefault,
        notes: _store.normalizeOptional(notes),
      );
      return _appendAndPersistProfileSync(registry, profile);
    });

    if (setActive) {
      await switchProfile(registered.id);
    }
    return registered;
  }

  /// Copies canonical files from [sourceProfileId], excluding `.generated/`,
  /// `.git/`, `sync.lock`, `*.bak-*`, `*.conflict-*`, and `.DS_Store`, while
  /// preserving dotfiles, empty directories, and POSIX `+x` bits.
  Future<AgentProfile> cloneProfile({
    required String sourceProfileId,
    required String newName,
    String? targetPath,
    bool setActive = false,
    String? notes,
  }) async {
    final trimmedName = _store.validateProfileName(newName);
    final slug = ProfileRegistryStore.slugify(trimmedName);

    final cloned = await _store.synchronized(() async {
      final registry = _store.loadOrDiscoverSync(autoDiscoverDefault: true);
      final source = registry.findById(sourceProfileId);
      if (source == null) {
        throw ProfileNotFoundException(sourceProfileId);
      }
      if (!Directory(source.path).existsSync()) {
        throw ProfileValidationException(
          'Source profile directory does not exist: ${source.path}',
        );
      }

      _store.ensureUniqueName(registry, trimmedName);
      final resolvedPath = _store.normalizeProfilePath(
        targetPath ?? _pathCtx.join(env.appDataDir, 'profiles', slug),
      );
      _store.ensureUniquePath(registry, resolvedPath);

      final dstDir = Directory(resolvedPath);
      if (dstDir.existsSync() &&
          dstDir.listSync(followLinks: false).isNotEmpty) {
        throw ProfileConflictException(
          'Target directory already exists and is non-empty: $resolvedPath',
        );
      }

      _copier.copyDirectory(
        sourceDir: source.path,
        destDir: resolvedPath,
        mode: TemplateApplyMode.overwriteCanonical,
        includeGit: false,
      );

      final profile = AgentProfile(
        id: _store.allocateUniqueId(registry, slug),
        name: trimmedName,
        path: resolvedPath,
        createdAt: _now().toUtc(),
        isDefault: false,
        templateSource: 'clone:${source.id}',
        notes: _store.normalizeOptional(notes),
      );
      return _appendAndPersistProfileSync(
        registry,
        profile,
        autoActivateIfFirst: false,
      );
    });

    if (setActive) {
      await switchProfile(cloned.id);
    }
    return cloned;
  }

  Future<AgentProfile> updateProfile({
    required String profileId,
    String? name,
    String? notes,
  }) {
    return _store.synchronized(() async {
      final registry = _store.loadOrDiscoverSync(autoDiscoverDefault: true);
      final existing = registry.findById(profileId);
      if (existing == null) {
        throw ProfileNotFoundException(profileId);
      }

      final nextName =
          name != null ? _store.validateProfileName(name) : existing.name;
      if (name != null) {
        _store.ensureUniqueName(registry, nextName, excludingId: profileId);
      }

      final normalizedNotes =
          notes != null ? _store.normalizeOptional(notes) : null;
      final updatedProfile = existing.copyWith(
        name: nextName,
        notes: notes != null ? normalizedNotes : existing.notes,
        clearNotes: notes != null && normalizedNotes == null,
      );
      final updatedList = registry.profiles
          .map((p) => p.id == profileId ? updatedProfile : p)
          .toList();
      final updatedRegistry = registry.copyWith(
        profiles: List<AgentProfile>.unmodifiable(updatedList),
      );
      _store.persistAndEmit(updatedRegistry);
      return updatedProfile;
    });
  }

  Future<void> deleteProfile(
    String profileId, {
    bool deleteDirectory = false,
  }) {
    if (!deleteDirectory) {
      return _store.synchronized(() async {
        final registry = _store.loadOrDiscoverSync(autoDiscoverDefault: true);
        final target = registry.findById(profileId);
        if (target == null) {
          throw ProfileNotFoundException(profileId);
        }
        if (target.isDefault) {
          throw const ProfileConflictException(
            'Cannot delete the default profile.',
          );
        }
        if (target.id == registry.activeProfileId) {
          throw const ProfileConflictException(
            'Cannot delete the currently active profile; switch to another profile first.',
          );
        }

        final updatedList =
            registry.profiles.where((p) => p.id != profileId).toList();
        _store.persistAndEmit(
          registry.copyWith(
            profiles: List<AgentProfile>.unmodifiable(updatedList),
          ),
        );
      });
    }

    // Acquire SyncLock outside _store.synchronized (matching switchProfile /
    // applyTemplate) to avoid AB-BA lock inversion and skip locking symlinks
    // or missing directories so no .generated/sync.lock side effect is created.
    return _runSerializedTargetOperation(() async {
      final candidate = await _store.synchronized(() async {
        final registry = _store.loadOrDiscoverSync(autoDiscoverDefault: true);
        final target = registry.findById(profileId);
        if (target == null) {
          throw ProfileNotFoundException(profileId);
        }
        if (target.isDefault) {
          throw const ProfileConflictException(
            'Cannot delete the default profile.',
          );
        }
        if (target.id == registry.activeProfileId) {
          throw const ProfileConflictException(
            'Cannot delete the currently active profile; switch to another profile first.',
          );
        }
        final remainingPaths = registry.profiles
            .where((p) => p.id != profileId)
            .map((p) => p.path)
            .toList(growable: false);
        _pathGuard.assertSafeToDeleteDirectory(
          target.path,
          extraProtectedPaths: remainingPaths,
        );
        return target;
      });

      Future<void> deleteAndPersist() {
        return _store.synchronized(() async {
          final registry = _store.loadOrDiscoverSync(autoDiscoverDefault: true);
          final target = registry.findById(profileId);
          if (target == null) {
            throw ProfileNotFoundException(profileId);
          }
          if (target.isDefault) {
            throw const ProfileConflictException(
              'Cannot delete the default profile.',
            );
          }
          if (target.id == registry.activeProfileId) {
            throw const ProfileConflictException(
              'Cannot delete the currently active profile; switch to another profile first.',
            );
          }
          final updatedList =
              registry.profiles.where((p) => p.id != profileId).toList();
          final updatedRegistry = registry.copyWith(
            profiles: List<AgentProfile>.unmodifiable(updatedList),
          );
          _pathGuard.assertSafeToDeleteDirectory(
            target.path,
            extraProtectedPaths: updatedList.map((p) => p.path),
          );
          _pathGuard.deleteDirectoryOrSymlink(target.path);
          _store.persistAndEmit(updatedRegistry);
        });
      }

      final entityType =
          FileSystemEntity.typeSync(candidate.path, followLinks: false);
      if (entityType == FileSystemEntityType.directory) {
        final lock = _lockFactory(candidate.path);
        await lock.runWithLock(deleteAndPersist);
      } else {
        await deleteAndPersist();
      }
    });
  }

  /// Validates target dir & `global/instructions.md`, acquires [SyncLock],
  /// runs `engine.sync(..., acquireLock: false)`, and persists
  /// `activeProfileId` only after sync succeeds.
  Future<ProfileSwitchResult> switchProfile(
    String profileId, {
    SyncScope scope = SyncScope.all,
  }) {
    return _runSerializedTargetOperation(() async {
      final initial = await loadRegistry();
      final target = initial.findById(profileId);
      if (target == null) {
        throw ProfileNotFoundException(profileId);
      }

      if (!Directory(target.path).existsSync()) {
        return ProfileSwitchResult(
          success: false,
          lockBusy: false,
          previousProfileId: initial.activeProfileId,
          activeProfile: initial.activeProfile,
          errorMessage: 'Profile directory does not exist: ${target.path}',
        );
      }

      final instructionsFile =
          File(_pathCtx.join(target.path, 'global', 'instructions.md'));
      if (!instructionsFile.existsSync()) {
        return ProfileSwitchResult(
          success: false,
          lockBusy: false,
          previousProfileId: initial.activeProfileId,
          activeProfile: initial.activeProfile,
          errorMessage:
              'Profile is missing global/instructions.md: ${target.path}',
        );
      }

      final lock = _lockFactory(target.path);
      try {
        return await lock.runWithLock(() async {
          final beforeSyncTarget = await _store.synchronized(() async {
            final current =
                _store.loadOrDiscoverSync(autoDiscoverDefault: true);
            final refreshedTarget = current.findById(profileId);
            if (refreshedTarget == null) {
              throw ProfileNotFoundException(profileId);
            }
            return refreshedTarget;
          });

          final syncRes = await engine.sync(
            agentsDir: beforeSyncTarget.path,
            scope: scope,
            acquireLock: false,
          );
          if (!syncRes.isSuccess) {
            final latest = await loadRegistry();
            return ProfileSwitchResult(
              success: false,
              lockBusy: false,
              previousProfileId: latest.activeProfileId,
              activeProfile: latest.activeProfile,
              syncResult: syncRes,
              errorMessage: syncRes.combinedOutput,
            );
          }

          final committed = await _store.synchronized(() async {
            final current =
                _store.loadOrDiscoverSync(autoDiscoverDefault: true);
            final refreshedTarget = current.findById(profileId);
            if (refreshedTarget == null) {
              throw ProfileNotFoundException(profileId);
            }
            final prev = current.activeProfileId;
            final updated =
                current.copyWith(activeProfileId: refreshedTarget.id);
            _store.persistAndEmit(updated);
            return (previousId: prev, activeProfile: refreshedTarget);
          });

          return ProfileSwitchResult(
            success: true,
            lockBusy: false,
            previousProfileId: committed.previousId,
            activeProfile: committed.activeProfile,
            syncResult: syncRes,
          );
        });
      } on SyncLockBusyException catch (e) {
        return ProfileSwitchResult(
          success: false,
          lockBusy: true,
          previousProfileId: initial.activeProfileId,
          activeProfile: initial.activeProfile,
          errorMessage: e.toString(),
        );
      }
    });
  }

  /// Opens the profile folder in the native file manager.
  ///
  /// Note: On Windows, `explorer.exe` frequently returns exit code `1` even
  /// when opening the folder succeeds; exit code `1` with an existing target
  /// directory is normalized to success (`exitCode: 0`).
  Future<EngineResult> openProfileFolder(String profileId) async {
    final registry = await loadRegistry();
    final target = registry.findById(profileId);
    if (target == null) {
      throw ProfileNotFoundException(profileId);
    }
    if (!Directory(target.path).existsSync()) {
      throw ProfileValidationException(
        'Profile directory does not exist: ${target.path}',
      );
    }

    final executable = _isWindows
        ? 'explorer.exe'
        : (_isMacOS ? 'open' : 'xdg-open');
    final result = await _runner.run(
      executable: executable,
      arguments: <String>[target.path],
      environment: env.childEnv(
        agentsDir: target.path,
        isWindowsOverride: _isWindows,
      ),
      timeout: const Duration(seconds: 10),
    );
    if (_isWindows &&
        result.exitCode == 1 &&
        !result.timedOut &&
        !result.cancelled) {
      return EngineResult(
        exitCode: 0,
        stdout: result.stdout,
        stderr: result.stderr,
        duration: result.duration,
        executable: result.executable,
        arguments: result.arguments,
      );
    }
    return result;
  }

  Future<ProfileGitStatus> inspectGit(String profileId) async {
    final registry = await loadRegistry();
    final target = registry.findById(profileId);
    if (target == null) {
      throw ProfileNotFoundException(profileId);
    }
    return _gitService.inspectGit(target.path);
  }

  /// Checks out or creates a git branch inside [profileId] under [SyncLock].
  ///
  /// Runs `engine.checkAll` after checkout. Runs `engine.sync` ONLY when
  /// [profileId] is the active profile so inactive branch checkouts never
  /// hijack live agent symlinks.
  Future<GitBranchSwitchResult> checkoutBranch({
    required String profileId,
    required String branchName,
    bool createNew = false,
    String? startPoint,
  }) {
    return _runSerializedTargetOperation(() async {
      final registry = await loadRegistry();
      final target = registry.findById(profileId);
      if (target == null) {
        throw ProfileNotFoundException(profileId);
      }
      if (!Directory(target.path).existsSync()) {
        throw ProfileValidationException(
          'Profile directory does not exist: ${target.path}',
        );
      }

      final lock = _lockFactory(target.path);
      return lock.runWithLock(() async {
        final checkoutRes = await _gitService.checkoutBranchRaw(
          profileDir: target.path,
          branchName: branchName,
          createNew: createNew,
          startPoint: startPoint,
        );
        if (!checkoutRes.success) {
          return checkoutRes;
        }

        final checkReport = await engine.checkAll(agentsDir: target.path);
        final latestRegistry = await loadRegistry();
        final isActive = latestRegistry.activeProfileId == target.id;
        EngineResult? syncResult;
        if (isActive) {
          syncResult = await engine.sync(
            agentsDir: target.path,
            acquireLock: false,
          );
        }

        return GitBranchSwitchResult(
          success: true,
          previousBranch: checkoutRes.previousBranch,
          currentBranch: checkoutRes.currentBranch,
          conflictDetected: false,
          dirtyFiles: const <String>[],
          checkReport: checkReport,
          syncResult: syncResult,
        );
      });
    });
  }

  /// Lists built-in (`standard`, `minimal`) and custom templates under
  /// `<appDataDir>/templates/<slug>/`.
  Future<List<ProfileTemplate>> listTemplates() => _templates.listTemplates();

  Future<ProfileTemplate> saveAsTemplate({
    required String profileId,
    required String templateName,
    String? description,
    bool overwrite = false,
  }) async {
    final trimmedName = _store.validateProfileName(templateName);
    final registry = await loadRegistry();
    final source = registry.findById(profileId);
    if (source == null) {
      throw ProfileNotFoundException(profileId);
    }
    return _templates.saveAsTemplate(
      source: source,
      templateName: trimmedName,
      description: description,
      overwrite: overwrite,
    );
  }

  /// Applies a built-in or custom template onto [profileId] under [SyncLock].
  ///
  /// Only runs `engine.sync` when [profileId] is currently active.
  Future<TemplateApplyResult> applyTemplate({
    required String profileId,
    required String templateId,
    TemplateApplyMode mode = TemplateApplyMode.addMissingOnly,
  }) {
    return _runSerializedTargetOperation(() async {
      final registry = await loadRegistry();
      final target = registry.findById(profileId);
      if (target == null) {
        throw ProfileNotFoundException(profileId);
      }
      if (!Directory(target.path).existsSync()) {
        throw ProfileValidationException(
          'Profile directory does not exist: ${target.path}',
        );
      }

      final template = await _templates.findAnyTemplateOrThrow(templateId);
      if (!Directory(template.payloadPath).existsSync()) {
        throw TemplateNotFoundException(templateId);
      }

      final lock = _lockFactory(target.path);
      return lock.runWithLock(() async {
        final stats = _copier.copyDirectory(
          sourceDir: template.payloadPath,
          destDir: target.path,
          mode: mode,
          includeGit: false,
        );

        final latest = await loadRegistry();
        EngineResult? syncRes;
        if (latest.activeProfileId == target.id) {
          syncRes = await engine.sync(
            agentsDir: target.path,
            acquireLock: false,
          );
        }

        return TemplateApplyResult(
          createdCount: stats.createdCount,
          overwrittenCount: stats.overwrittenCount,
          skippedCount: stats.skippedCount,
          syncResult: syncRes,
        );
      });
    });
  }

  Future<void> deleteCustomTemplate(String templateId) =>
      _templates.deleteCustomTemplate(templateId);

  Future<void> dispose() => _store.dispose();

  Future<T> _runSerializedTargetOperation<T>(Future<T> Function() action) {
    final key = _pathGuard.comparablePath(env.homeDir);
    final previous = _targetSyncQueues[key] ?? Future<void>.value();
    final completer = Completer<T>();
    late final Future<void> next;
    next = previous.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      } finally {
        if (identical(_targetSyncQueues[key], next)) {
          unawaited(_targetSyncQueues.remove(key));
        }
      }
    });
    _targetSyncQueues[key] = next;
    return completer.future;
  }

  AgentProfile _appendAndPersistProfileSync(
    ProfileRegistry registry,
    AgentProfile profile, {
    bool autoActivateIfFirst = true,
  }) {
    final shouldBecomeActive = autoActivateIfFirst &&
        registry.activeProfileId == null &&
        registry.profiles.isEmpty;
    final updated = registry.copyWith(
      activeProfileId:
          shouldBecomeActive ? profile.id : registry.activeProfileId,
      profiles: List<AgentProfile>.unmodifiable(<AgentProfile>[
        ...registry.profiles,
        profile,
      ]),
    );
    _store.persistAndEmit(updated);
    return profile;
  }
}
