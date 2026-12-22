import 'dart:io';

import 'package:path/path.dart' as p;

import '../engine/agent_sync_engine.dart';
import '../engine/process_runner.dart';
import '../env/env_context.dart';
import '../models/backup_schedule_models.dart';
import '../models/engine_models.dart';

/// Git inspection, safe repo initialization/remote binding, and backup push
/// wrapper for `agent-sync backup`.
class GitBackupHelper {
  GitBackupHelper({
    required this.env,
    required this.engine,
    ProcessRunner? processRunner,
    bool? isWindowsOverride,
  })  : _runner = processRunner ?? const DartIoProcessRunner(),
        _isWindows = isWindowsOverride ?? Platform.isWindows;

  final EnvContext env;
  final AgentSyncEngine engine;
  final ProcessRunner _runner;
  final bool _isWindows;

  p.Context get _pathCtx => p.context;

  /// Pure Git state inspection via `git -C <agentsDir> ...`.
  /// Never mutates repository state when [fetchRemote] is `false`.
  Future<GitRepoInspection> inspectRepo(
    String agentsDir, {
    bool fetchRemote = false,
    CancellationToken? cancelToken,
  }) async {
    final normalized = _pathCtx.normalize(agentsDir);
    final gitPath = _pathCtx.join(normalized, '.git');
    final hasLocalGit = Directory(normalized).existsSync() &&
        FileSystemEntity.typeSync(gitPath, followLinks: false) !=
            FileSystemEntityType.notFound;
    if (!hasLocalGit) {
      return const GitRepoInspection(
        isGitRepo: false,
        hasOriginRemote: false,
        detachedHead: false,
        hasHeadCommit: false,
        uncommittedFiles: <String>[],
        unpushedCommits: <String>[],
        aheadCount: 0,
        behindCount: 0,
        isDiverged: false,
        isClean: true,
      );
    }

    final childEnv = env.childEnv(
      agentsDir: normalized,
      isWindowsOverride: _isWindows,
    );

    final originRes = await _runGit(
      normalized,
      const <String>['remote', 'get-url', 'origin'],
      childEnv,
      cancelToken: cancelToken,
    );
    final originUrl =
        originRes.isSuccess && originRes.stdout.trim().isNotEmpty
            ? originRes.stdout.trim()
            : null;
    final hasOrigin = originUrl != null;

    final symRes = await _runGit(
      normalized,
      const <String>['symbolic-ref', '--short', 'HEAD'],
      childEnv,
      cancelToken: cancelToken,
    );
    final branch =
        symRes.isSuccess && symRes.stdout.trim().isNotEmpty
            ? symRes.stdout.trim()
            : null;
    final detachedHead = branch == null;

    final headRes = await _runGit(
      normalized,
      const <String>['rev-parse', '--short', 'HEAD'],
      childEnv,
      cancelToken: cancelToken,
    );
    final hasHeadCommit = headRes.isSuccess;
    final headSha = hasHeadCommit && headRes.stdout.trim().isNotEmpty
        ? headRes.stdout.trim()
        : null;

    final statusRes = await _runGit(
      normalized,
      const <String>['status', '--short'],
      childEnv,
      cancelToken: cancelToken,
    );
    final uncommitted = statusRes.isSuccess
        ? statusRes.stdout
            .replaceAll('\r', '')
            .split('\n')
            .where((l) => l.trim().isNotEmpty)
            .toList()
        : <String>[];

    String? fetchError;
    if (fetchRemote && hasOrigin && branch != null) {
      final fetchRes = await _runGit(
        normalized,
        <String>['fetch', '--quiet', 'origin', branch],
        childEnv,
        cancelToken: cancelToken,
      );
      if (!fetchRes.isSuccess) {
        fetchError = fetchRes.combinedOutput;
      }
    }

    final unpushed = <String>[];
    var aheadCount = 0;
    var behindCount = 0;

    if (branch != null && hasHeadCommit) {
      final remoteRefRes = await _runGit(
        normalized,
        <String>['rev-parse', '--verify', 'refs/remotes/origin/$branch'],
        childEnv,
        cancelToken: cancelToken,
      );
      if (remoteRefRes.isSuccess) {
        final logRes = await _runGit(
          normalized,
          <String>['log', '--oneline', 'origin/$branch..HEAD'],
          childEnv,
          cancelToken: cancelToken,
        );
        if (logRes.isSuccess) {
          unpushed.addAll(
            logRes.stdout
                .replaceAll('\r', '')
                .split('\n')
                .where((l) => l.trim().isNotEmpty),
          );
        }

        final lrRes = await _runGit(
          normalized,
          <String>[
            'rev-list',
            '--left-right',
            '--count',
            'HEAD...origin/$branch',
          ],
          childEnv,
          cancelToken: cancelToken,
        );
        if (lrRes.isSuccess) {
          final parts = lrRes.stdout.trim().split(RegExp(r'\s+'));
          if (parts.length >= 2) {
            aheadCount = int.tryParse(parts[0]) ?? 0;
            behindCount = int.tryParse(parts[1]) ?? 0;
          }
        }
      } else {
        final logRes = await _runGit(
          normalized,
          const <String>['log', '--oneline', '-n', '20', 'HEAD'],
          childEnv,
          cancelToken: cancelToken,
        );
        if (logRes.isSuccess) {
          unpushed.addAll(
            logRes.stdout
                .replaceAll('\r', '')
                .split('\n')
                .where((l) => l.trim().isNotEmpty),
          );
          aheadCount = unpushed.length;
        }
      }
    }

    final hasConflicts = await _hasUnmergedOrInProgressOperation(
      normalized,
      childEnv,
      cancelToken: cancelToken,
    );
    final isClean = uncommitted.isEmpty && unpushed.isEmpty && behindCount == 0 && !hasConflicts;
    return GitRepoInspection(
      isGitRepo: true,
      hasOriginRemote: hasOrigin,
      originUrl: originUrl,
      branch: branch,
      detachedHead: detachedHead,
      hasHeadCommit: hasHeadCommit,
      headSha: headSha,
      uncommittedFiles: List<String>.unmodifiable(uncommitted),
      unpushedCommits: List<String>.unmodifiable(unpushed),
      aheadCount: aheadCount,
      behindCount: behindCount,
      isDiverged: behindCount > 0,
      isClean: isClean,
      fetchError: fetchError,
      pullRebaseCommand: branch != null
          ? 'git -C "$normalized" pull --rebase origin "$branch"'
          : null,
      hasConflicts: hasConflicts,
    );
  }

  Future<bool> _hasUnmergedOrInProgressOperation(
    String repoDir,
    Map<String, String> childEnv, {
    CancellationToken? cancelToken,
  }) async {
    final unmergedRes = await _runGit(
      repoDir,
      const <String>['ls-files', '-u'],
      childEnv,
      cancelToken: cancelToken,
    );
    if (unmergedRes.isSuccess && unmergedRes.stdout.trim().isNotEmpty) {
      return true;
    }
    final gitDirRes = await _runGit(
      repoDir,
      const <String>['rev-parse', '--git-dir'],
      childEnv,
      cancelToken: cancelToken,
    );
    if (!gitDirRes.isSuccess || gitDirRes.stdout.trim().isEmpty) return false;
    final rawGitDir = gitDirRes.stdout.trim();
    final gitDir = _pathCtx.isAbsolute(rawGitDir)
        ? _pathCtx.normalize(rawGitDir)
        : _pathCtx.normalize(_pathCtx.join(repoDir, rawGitDir));
    for (final marker in const <String>[
      'MERGE_HEAD',
      'CHERRY_PICK_HEAD',
      'REVERT_HEAD',
    ]) {
      if (File(_pathCtx.join(gitDir, marker)).existsSync()) return true;
    }
    for (final markerDir in const <String>['rebase-merge', 'rebase-apply']) {
      if (Directory(_pathCtx.join(gitDir, markerDir)).existsSync()) return true;
    }
    return false;
  }

  /// Initializes `.git` (default branch [defaultBranch]) if missing and binds
  /// or updates the `origin` remote. Never commits or force-pushes.
  Future<GitRepoInspection> initGitAndBindRemote({
    required String agentsDir,
    String defaultBranch = 'main',
    String? remoteUrl,
    CancellationToken? cancelToken,
  }) async {
    final normalized = _pathCtx.normalize(agentsDir);
    if (!Directory(normalized).existsSync()) {
      throw BackupScheduleException(
        'Config directory does not exist: $normalized',
      );
    }

    final childEnv = env.childEnv(
      agentsDir: normalized,
      isWindowsOverride: _isWindows,
    );

    final trimmedBranch = defaultBranch.trim();
    if (trimmedBranch.isEmpty ||
        trimmedBranch.startsWith('-') ||
        trimmedBranch.contains(RegExp(r'\s'))) {
      throw BackupScheduleException('Invalid git branch name: "$defaultBranch"');
    }

    final trimmedUrl = remoteUrl?.trim();
    if (trimmedUrl != null && trimmedUrl.isNotEmpty) {
      if (trimmedUrl.startsWith('-') ||
          RegExp(r'^ext::', caseSensitive: false).hasMatch(trimmedUrl)) {
        throw BackupScheduleException(
          'Unsupported or unsafe git remote URL: "$trimmedUrl"',
        );
      }
    }

    final gitPath = _pathCtx.join(normalized, '.git');
    if (FileSystemEntity.typeSync(gitPath, followLinks: false) ==
        FileSystemEntityType.notFound) {
      final initRes = await _runGit(
        normalized,
        <String>['init', '-q', '-b', trimmedBranch],
        childEnv,
        cancelToken: cancelToken,
      );
      if (!initRes.isSuccess) {
        final fallback = await _runGit(
          normalized,
          const <String>['init', '-q'],
          childEnv,
          cancelToken: cancelToken,
        );
        if (!fallback.isSuccess) {
          throw BackupScheduleException(
            'git init failed: ${fallback.combinedOutput}',
          );
        }
        await _runGit(
          normalized,
          <String>['checkout', '-B', trimmedBranch],
          childEnv,
          cancelToken: cancelToken,
        );
      }
    }

    if (trimmedUrl != null && trimmedUrl.isNotEmpty) {
      final existing = await _runGit(
        normalized,
        const <String>['remote', 'get-url', 'origin'],
        childEnv,
        cancelToken: cancelToken,
      );
      final remoteRes = await _runGit(
        normalized,
        existing.isSuccess
            ? <String>['remote', 'set-url', '--', 'origin', trimmedUrl]
            : <String>['remote', 'add', '--', 'origin', trimmedUrl],
        childEnv,
        cancelToken: cancelToken,
      );
      if (!remoteRes.isSuccess) {
        throw BackupScheduleException(
          'Failed to bind origin remote: ${remoteRes.combinedOutput}',
        );
      }
    }

    return inspectRepo(normalized, cancelToken: cancelToken);
  }

  /// Saves the validated local commit under its immutable object ID while
  /// leaving the active branch and its upstream untouched.
  Future<String> pushRecoverySnapshot(String agentsDir) async {
    final childEnv = env.childEnv(agentsDir: agentsDir);
    final head = await _runGit(agentsDir, ['rev-parse', '--verify', 'HEAD'], childEnv);
    if (!head.isSuccess) throw BackupScheduleException(head.stderr);
    final sha = head.stdout.trim();
    final branch = 'backup/$sha';
    final push = await _runGit(agentsDir, ['push', 'origin', '$sha:refs/heads/$branch'], childEnv);
    if (!push.isSuccess) throw BackupScheduleException(push.stderr);
    return branch;
  }

  Future<BackupPreview> dryRun({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) {
    return engine.backupDryRun(
      agentsDir: agentsDir,
      cancelToken: cancelToken,
    );
  }

  Future<BackupResult> push({
    required String agentsDir,
    String message = '',
    bool syncBefore = true,
    bool verifyBefore = true,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) {
    return engine.backupPush(
      agentsDir: agentsDir,
      message: message,
      syncBefore: syncBefore,
      verifyBefore: verifyBefore,
      acquireLock: acquireLock,
      cancelToken: cancelToken,
    );
  }

  Future<EngineResult> _runGit(
    String agentsDir,
    List<String> gitArgs,
    Map<String, String> childEnv, {
    CancellationToken? cancelToken,
  }) {
    return _runner.run(
      executable: 'git',
      arguments: <String>['-C', agentsDir, ...gitArgs],
      environment: childEnv,
      timeout: const Duration(seconds: 15),
      cancelToken: cancelToken,
    );
  }
}
