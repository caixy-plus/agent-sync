import 'dart:io';

import 'package:path/path.dart' as p;

import '../engine/process_runner.dart';
import '../env/env_context.dart';
import '../models/engine_models.dart';
import '../models/profile_models.dart';

/// Profile Git CLI operations: initialization, read-only status inspection, and
/// safe branch checkout/creation.
class ProfileGitService {
  ProfileGitService({
    required this.env,
    ProcessRunner? processRunner,
    bool? isWindowsOverride,
  })  : _runner = processRunner ?? const DartIoProcessRunner(),
        _isWindows = isWindowsOverride ?? Platform.isWindows;

  final EnvContext env;
  final ProcessRunner _runner;
  final bool _isWindows;

  p.Context get _pathCtx => p.context;

  bool hasLocalGitDir(String profileDir) {
    final gitPath = _pathCtx.join(_pathCtx.normalize(profileDir), '.git');
    return FileSystemEntity.typeSync(gitPath, followLinks: false) !=
        FileSystemEntityType.notFound;
  }

  /// Initializes a new git repository in [targetDir] with `main` as initial
  /// branch (falling back to default `git init -q` on older git versions).
  Future<EngineResult> initGitRepo(
    String targetDir, {
    CancellationToken? cancelToken,
  }) async {
    final normalized = _pathCtx.normalize(targetDir);
    final childEnv = env.childEnv(
      agentsDir: normalized,
      isWindowsOverride: _isWindows,
    );
    final initMain = await _runGit(
      normalized,
      const <String>['init', '-q', '-b', 'main'],
      childEnv,
      cancelToken: cancelToken,
    );
    if (initMain.isSuccess) return initMain;
    return _runGit(
      normalized,
      const <String>['init', '-q'],
      childEnv,
      cancelToken: cancelToken,
    );
  }

  Future<ProfileGitStatus> inspectGit(
    String profileDir, {
    CancellationToken? cancelToken,
  }) async {
    final normalized = _pathCtx.normalize(profileDir);
    if (!Directory(normalized).existsSync() || !hasLocalGitDir(normalized)) {
      return const ProfileGitStatus(
        isGitRepo: false,
        hasOriginRemote: false,
        detachedHead: false,
        unbornHead: false,
        localBranches: <String>[],
        isDirty: false,
        dirtyFiles: <String>[],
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

    final symRes = await _runGit(
      normalized,
      const <String>['symbolic-ref', '--short', 'HEAD'],
      childEnv,
      cancelToken: cancelToken,
    );
    final currentBranch =
        symRes.isSuccess && symRes.stdout.trim().isNotEmpty
            ? symRes.stdout.trim()
            : null;
    final detachedHead = currentBranch == null;

    final headRes = await _runGit(
      normalized,
      const <String>['rev-parse', '--short', 'HEAD'],
      childEnv,
      cancelToken: cancelToken,
    );
    final unbornHead = !headRes.isSuccess;
    final headSha = headRes.isSuccess && headRes.stdout.trim().isNotEmpty
        ? headRes.stdout.trim()
        : null;

    final branchesRes = await _runGit(
      normalized,
      const <String>['for-each-ref', '--format=%(refname:short)', 'refs/heads'],
      childEnv,
      cancelToken: cancelToken,
    );
    final branches = branchesRes.isSuccess
        ? branchesRes.stdout
            .replaceAll('\r', '')
            .split('\n')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : <String>[];

    final dirtyFiles = await _readDirtyFiles(
      normalized,
      childEnv,
      cancelToken: cancelToken,
    );

    return ProfileGitStatus(
      isGitRepo: true,
      hasOriginRemote: originUrl != null,
      originUrl: originUrl,
      currentBranch: currentBranch,
      detachedHead: detachedHead,
      unbornHead: unbornHead,
      headSha: headSha,
      localBranches: List<String>.unmodifiable(branches),
      isDirty: dirtyFiles.isNotEmpty,
      dirtyFiles: List<String>.unmodifiable(dirtyFiles),
    );
  }

  /// Safely checks out an existing branch or creates a new branch (`-b`).
  /// Never passes `-f`/`--force`.
  Future<GitBranchSwitchResult> checkoutBranchRaw({
    required String profileDir,
    required String branchName,
    bool createNew = false,
    String? startPoint,
    CancellationToken? cancelToken,
  }) async {
    final trimmedBranch = branchName.trim();
    if (trimmedBranch.isEmpty ||
        trimmedBranch.startsWith('-') ||
        trimmedBranch.contains(RegExp(r'\s'))) {
      throw ProfileValidationException(
        'Invalid git branch name: "$branchName".',
      );
    }

    final normalized = _pathCtx.normalize(profileDir);
    final before = await inspectGit(normalized, cancelToken: cancelToken);
    if (!before.isGitRepo) {
      return const GitBranchSwitchResult(
        success: false,
        conflictDetected: false,
        dirtyFiles: <String>[],
        errorMessage: 'Profile directory is not a git repository.',
      );
    }

    final childEnv = env.childEnv(
      agentsDir: normalized,
      isWindowsOverride: _isWindows,
    );
    final args = <String>[
      'checkout',
      if (createNew) '-b',
      trimmedBranch,
      if (createNew &&
          startPoint != null &&
          startPoint.trim().isNotEmpty &&
          !startPoint.trim().startsWith('-'))
        startPoint.trim(),
    ];

    final res = await _runGit(
      normalized,
      args,
      childEnv,
      cancelToken: cancelToken,
    );

    if (!res.isSuccess) {
      final dirty = await _readDirtyFiles(
        normalized,
        childEnv,
        cancelToken: cancelToken,
      );
      final out = res.combinedOutput;
      final conflictDetected =
          out.contains('would be overwritten by checkout') ||
              out.contains('Please commit your changes or stash them') ||
              out.contains('Aborting') ||
              dirty.isNotEmpty;
      return GitBranchSwitchResult(
        success: false,
        previousBranch: before.currentBranch,
        currentBranch: before.currentBranch,
        conflictDetected: conflictDetected,
        dirtyFiles: List<String>.unmodifiable(dirty),
        errorMessage: out.isEmpty
            ? 'git checkout failed with exit code ${res.exitCode}.'
            : out,
      );
    }

    return GitBranchSwitchResult(
      success: true,
      previousBranch: before.currentBranch,
      currentBranch: trimmedBranch,
      conflictDetected: false,
      dirtyFiles: const <String>[],
    );
  }

  Future<List<String>> _readDirtyFiles(
    String profileDir,
    Map<String, String> childEnv, {
    CancellationToken? cancelToken,
  }) async {
    final statusRes = await _runGit(
      profileDir,
      const <String>['status', '--porcelain'],
      childEnv,
      cancelToken: cancelToken,
    );
    if (!statusRes.isSuccess) return const <String>[];
    final dirty = <String>[];
    for (final rawLine in statusRes.stdout.replaceAll('\r', '').split('\n')) {
      if (rawLine.trim().isEmpty) continue;
      // Porcelain v1 format: `XY <path>`
      final pathPart =
          rawLine.length > 3 ? rawLine.substring(3).trim() : rawLine.trim();
      dirty.add(pathPart.isNotEmpty ? pathPart : rawLine.trim());
    }
    return dirty;
  }

  Future<EngineResult> _runGit(
    String profileDir,
    List<String> gitArgs,
    Map<String, String> childEnv, {
    CancellationToken? cancelToken,
  }) {
    return _runner.run(
      executable: 'git',
      arguments: <String>['-C', profileDir, ...gitArgs],
      environment: childEnv,
      timeout: const Duration(seconds: 15),
      cancelToken: cancelToken,
    );
  }
}
