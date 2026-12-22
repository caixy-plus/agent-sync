import 'dart:io';

import 'package:path/path.dart' as p;

import '../engine/process_runner.dart';
import '../env/env_context.dart';
import '../models/diff_resolution_models.dart';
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

    final statusSummary = await _readStatusSummary(
      normalized,
      childEnv,
      cancelToken: cancelToken,
    );
    final dirtyFiles = statusSummary.dirtyFiles;
    final conflictedFiles = statusSummary.conflictedFiles;

    final operationState = _inspectGitOperationState(normalized);
    final targetBranch = currentBranch ?? operationState.rebaseBranch;

    var aheadCount = 0;
    var behindCount = 0;
    final aheadCommits = <String>[];
    final behindCommits = <String>[];
    String? pullRebaseCommand;

    if (originUrl != null && !unbornHead && targetBranch != null) {
      pullRebaseCommand =
          'git -C "$normalized" pull --rebase origin "$targetBranch"';
      final remoteRefRes = await _runGit(
        normalized,
        <String>['rev-parse', '--verify', 'refs/remotes/origin/$targetBranch'],
        childEnv,
        cancelToken: cancelToken,
      );
      if (remoteRefRes.isSuccess && remoteRefRes.stdout.trim().isNotEmpty) {
        final lrRes = await _runGit(
          normalized,
          <String>[
            'rev-list',
            '--left-right',
            '--count',
            'HEAD...origin/$targetBranch',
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

        if (aheadCount > 0) {
          final aheadLogRes = await _runGit(
            normalized,
            <String>['log', '--oneline', '-n', '10', 'origin/$targetBranch..HEAD'],
            childEnv,
            cancelToken: cancelToken,
          );
          if (aheadLogRes.isSuccess) {
            aheadCommits.addAll(
              aheadLogRes.stdout
                  .replaceAll('\r', '')
                  .split('\n')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty),
            );
          }
        }

        if (behindCount > 0) {
          final behindLogRes = await _runGit(
            normalized,
            <String>['log', '--oneline', '-n', '10', 'HEAD..origin/$targetBranch'],
            childEnv,
            cancelToken: cancelToken,
          );
          if (behindLogRes.isSuccess) {
            behindCommits.addAll(
              behindLogRes.stdout
                  .replaceAll('\r', '')
                  .split('\n')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty),
            );
          }
        }
      }
    }

    return ProfileGitStatus(
      isGitRepo: true,
      hasOriginRemote: originUrl != null,
      originUrl: originUrl,
      currentBranch: currentBranch,
      rebaseBranch: operationState.rebaseBranch,
      detachedHead: detachedHead,
      unbornHead: unbornHead,
      headSha: headSha,
      localBranches: List<String>.unmodifiable(branches),
      isDirty: dirtyFiles.isNotEmpty,
      dirtyFiles: List<String>.unmodifiable(dirtyFiles),
      conflictedFiles: List<String>.unmodifiable(conflictedFiles),
      rebaseInProgress: operationState.rebaseInProgress,
      mergeInProgress: operationState.mergeInProgress,
      aheadCount: aheadCount,
      behindCount: behindCount,
      aheadCommits: List<String>.unmodifiable(aheadCommits),
      behindCommits: List<String>.unmodifiable(behindCommits),
      pullRebaseCommand: pullRebaseCommand,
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

    final checkRefRes = await _runGit(
      normalized,
      <String>['check-ref-format', '--branch', trimmedBranch],
      childEnv,
      cancelToken: cancelToken,
    );
    if (!checkRefRes.isSuccess) {
      throw ProfileValidationException(
        'Invalid git branch name: "$branchName".',
      );
    }

    if (!createNew) {
      final existsRes = await _runGit(
        normalized,
        <String>['show-ref', '--verify', '--quiet', 'refs/heads/$trimmedBranch'],
        childEnv,
        cancelToken: cancelToken,
      );
      if (!existsRes.isSuccess) {
        return GitBranchSwitchResult(
          success: false,
          previousBranch: before.currentBranch,
          currentBranch: before.currentBranch,
          conflictDetected: false,
          dirtyFiles: const <String>[],
          errorMessage: 'Local git branch does not exist: "$trimmedBranch".',
        );
      }
    }

    final args = <String>[
      'checkout',
      if (createNew) '-b',
      trimmedBranch,
      if (createNew &&
          startPoint != null &&
          startPoint.trim().isNotEmpty &&
          !startPoint.trim().startsWith('-'))
        startPoint.trim(),
      '--',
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
    final summary = await _readStatusSummary(
      profileDir,
      childEnv,
      cancelToken: cancelToken,
    );
    return summary.dirtyFiles;
  }

  Future<({List<String> dirtyFiles, List<String> conflictedFiles})>
      _readStatusSummary(
    String profileDir,
    Map<String, String> childEnv, {
    CancellationToken? cancelToken,
  }) async {
    final statusRes = await _runGit(
      profileDir,
      const <String>['-c', 'core.quotepath=false', 'status', '--porcelain'],
      childEnv,
      cancelToken: cancelToken,
    );
    if (!statusRes.isSuccess) {
      return (
        dirtyFiles: const <String>[],
        conflictedFiles: const <String>[],
      );
    }
    final dirty = <String>[];
    final conflicted = <String>[];
    for (final rawLine in statusRes.stdout.replaceAll('\r', '').split('\n')) {
      if (rawLine.trim().isEmpty) continue;
      // Porcelain v1 format: `XY <path>`
      final pathPart =
          rawLine.length > 3 ? rawLine.substring(3).trim() : rawLine.trim();
      final entry = pathPart.isNotEmpty ? pathPart : rawLine.trim();
      dirty.add(entry);
      if (rawLine.length >= 2) {
        final x = rawLine[0];
        final y = rawLine[1];
        if (x == 'U' || y == 'U' || (x == 'A' && y == 'A') || (x == 'D' && y == 'D')) {
          conflicted.add(entry);
        }
      }
    }
    return (dirtyFiles: dirty, conflictedFiles: conflicted);
  }

  ({bool rebaseInProgress, bool mergeInProgress, String? rebaseBranch})
      _inspectGitOperationState(String profileDir) {
    final resolvedGitDir = _resolveGitDir(profileDir);
    if (resolvedGitDir == null) {
      return (
        rebaseInProgress: false,
        mergeInProgress: false,
        rebaseBranch: null,
      );
    }
    final rebaseMergeDir = Directory(_pathCtx.join(resolvedGitDir, 'rebase-merge'));
    final rebaseApplyDir = Directory(_pathCtx.join(resolvedGitDir, 'rebase-apply'));
    final hasRebaseMerge = rebaseMergeDir.existsSync();
    final hasRebaseApply = rebaseApplyDir.existsSync();
    final rebaseInProgress = hasRebaseMerge || hasRebaseApply;
    final mergeInProgress =
        File(_pathCtx.join(resolvedGitDir, 'MERGE_HEAD')).existsSync();

    String? rebaseBranch;
    if (rebaseInProgress) {
      for (final dirPath in <String>[
        if (hasRebaseMerge) rebaseMergeDir.path,
        if (hasRebaseApply) rebaseApplyDir.path,
      ]) {
        final headNameFile = File(_pathCtx.join(dirPath, 'head-name'));
        if (headNameFile.existsSync()) {
          final raw = headNameFile.readAsStringSync().trim();
          if (raw.isNotEmpty) {
            rebaseBranch = raw.startsWith('refs/heads/')
                ? raw.substring('refs/heads/'.length)
                : raw;
            break;
          }
        }
      }
    }
    return (
      rebaseInProgress: rebaseInProgress,
      mergeInProgress: mergeInProgress,
      rebaseBranch: rebaseBranch,
    );
  }

  String? _resolveGitDir(String profileDir) {
    final gitEntryPath = _pathCtx.join(profileDir, '.git');
    final type = FileSystemEntity.typeSync(gitEntryPath, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      return gitEntryPath;
    }
    if (type == FileSystemEntityType.file) {
      try {
        final content = File(gitEntryPath).readAsStringSync();
        for (final line in content.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.startsWith('gitdir:')) {
            final target = trimmed.substring('gitdir:'.length).trim();
            if (target.isEmpty) return null;
            return _pathCtx.isAbsolute(target)
                ? _pathCtx.normalize(target)
                : _pathCtx.normalize(_pathCtx.join(profileDir, target));
          }
        }
      } on FileSystemException {
        return null;
      }
    }
    return null;
  }

  /// Reads recent Git commits with per-file unified diffs without taking
  /// optional repository locks.
  Future<List<ProfileGitCommitRecord>> readRecentCommitHistory(
    String profileDir, {
    int limit = 5,
    CancellationToken? cancelToken,
  }) async {
    final normalized = _pathCtx.normalize(profileDir);
    if (limit <= 0 ||
        !Directory(normalized).existsSync() ||
        !hasLocalGitDir(normalized)) {
      return const <ProfileGitCommitRecord>[];
    }

    final childEnv = env.childEnv(
      agentsDir: normalized,
      isWindowsOverride: _isWindows,
    );
    final res = await _runner.run(
      executable: 'git',
      arguments: <String>[
        '-c',
        'core.quotepath=false',
        '--no-optional-locks',
        '-C',
        normalized,
        'log',
        '-n',
        '$limit',
        '--no-color',
        '--no-ext-diff',
        '--no-textconv',
        '--no-show-signature',
        '--root',
        '--diff-merges=first-parent',
        '--src-prefix=a/',
        '--dst-prefix=b/',
        '--format=%x1e%h%x1f%an%x1f%aI%x1f%s%x1f%b%x1d',
        '-p',
        '--unified=3',
      ],
      environment: childEnv,
      timeout: const Duration(seconds: 15),
      cancelToken: cancelToken,
    );
    if (!res.isSuccess) return const <ProfileGitCommitRecord>[];

    final raw = res.stdout.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final records = <ProfileGitCommitRecord>[];
    for (final chunk in raw.split('\x1e')) {
      if (chunk.trim().isEmpty) continue;
      final endMeta = chunk.indexOf('\x1d');
      if (endMeta < 0) continue;
      final metaParts = chunk.substring(0, endMeta).split('\x1f');
      if (metaParts.length < 5) continue;

      final sha = metaParts[0].trim();
      final author = metaParts[1].trim();
      final committedAt = DateTime.tryParse(metaParts[2].trim())?.toUtc();
      final subject = metaParts[3].trim();
      final body = metaParts[4].trim();
      if (sha.isEmpty) continue;

      final patchText = chunk.substring(endMeta + 1).trim();
      final fileChanges = _parseGitPatchFiles(patchText);
      records.add(
        ProfileGitCommitRecord(
          sha: sha,
          subject: subject,
          body: body,
          author: author,
          committedAt: committedAt,
          fileChanges: List<DiffResolvedFileChange>.unmodifiable(fileChanges),
        ),
      );
    }
    return List<ProfileGitCommitRecord>.unmodifiable(records);
  }

  List<DiffResolvedFileChange> _parseGitPatchFiles(String patchText) {
    if (patchText.isEmpty) return const <DiffResolvedFileChange>[];
    final lines = patchText.split('\n');
    final fileSections = <List<String>>[];
    List<String>? current;

    for (final line in lines) {
      if (line.startsWith('diff --git ')) {
        if (current != null) fileSections.add(current);
        current = <String>[line];
      } else if (current != null) {
        current.add(line);
      }
    }
    if (current != null) fileSections.add(current);

    final changes = <DiffResolvedFileChange>[];
    for (final section in fileSections) {
      final header = section.first;
      final match = RegExp(r'^diff --git a/(.+) b/(.+)$').firstMatch(header);
      var relativePath = match?.group(2) ?? header;
      var changeKind = 'modified';
      var added = 0;
      var removed = 0;
      final diffLines = <String>[];
      var inHunk = false;

      for (var i = 1; i < section.length; i++) {
        final line = section[i];
        if (!inHunk && line.startsWith('new file mode')) {
          changeKind = 'added';
        } else if (!inHunk && line.startsWith('deleted file mode')) {
          changeKind = 'deleted';
          if (match != null) relativePath = match.group(1)!;
        } else if (!inHunk && line.startsWith('--- ')) {
          diffLines.add(line);
          if (line.startsWith('--- a/')) {
            final pth = line.substring('--- a/'.length).split('\t').first;
            if (pth.isNotEmpty && changeKind == 'deleted') relativePath = pth;
          }
        } else if (!inHunk && line.startsWith('+++ ')) {
          diffLines.add(line);
          if (line.startsWith('+++ b/')) {
            final pth = line.substring('+++ b/'.length).split('\t').first;
            if (pth.isNotEmpty && changeKind != 'deleted') relativePath = pth;
          }
        } else if (line.startsWith('@@ ')) {
          inHunk = true;
          diffLines.add(line);
        } else if (inHunk) {
          diffLines.add(line);
          if (line.startsWith('+')) {
            added++;
          } else if (line.startsWith('-')) {
            removed++;
          }
        }
      }

      if (diffLines.isEmpty && section.length > 1) {
        diffLines.addAll(section.skip(1));
      }
      changes.add(
        DiffResolvedFileChange(
          relativePath: relativePath,
          changeKind: changeKind,
          addedLines: added,
          removedLines: removed,
          unifiedDiff: diffLines.join('\n').trimRight(),
        ),
      );
    }
    return changes;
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
