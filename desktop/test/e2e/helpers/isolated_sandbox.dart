import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

/// Strictly isolated per-test E2E sandbox guaranteeing zero mutations to the
/// host user's real `$HOME` agent directories or `LaunchAgents`.
class IsolatedSandbox {
  IsolatedSandbox._({
    required this.rootDir,
    required this.homeDir,
    required this.agentsDir,
    required this.stateDir,
    required this.exportsDir,
    required this.remotesDir,
    required this.binDir,
    required this.toolDir,
    required this.realHomeDir,
    required String gitConfigPath,
    required Map<String, Map<String, String>> initialHostSnapshot,
  })  : _gitConfigPath = gitConfigPath,
        _initialHostSnapshot = initialHostSnapshot;

  final String rootDir;
  final String homeDir;
  final String agentsDir;
  final String stateDir;
  final String exportsDir;
  final String remotesDir;
  final String binDir;
  final String toolDir;
  final String? realHomeDir;
  final String _gitConfigPath;
  final Map<String, Map<String, String>> _initialHostSnapshot;
  bool _disposed = false;

  static const Set<String> _cliSubcommandsWithAgentsDir = <String>{
    'init',
    'sync',
    'watch',
    'backup',
    'doctor',
  };

  static Future<IsolatedSandbox> create({String prefix = 'e2e_'}) async {
    final realHome = _resolveRealHome();
    final initialSnapshot = _captureHostSnapshot(realHome);

    final root = await Directory.systemTemp.createTemp(prefix);
    final rootPath = p.normalize(root.path);
    final homePath = p.join(rootPath, 'home');
    final agentsPath = p.join(homePath, '.agent-config');
    final statePath = p.join(rootPath, 'state');
    final exportsPath = p.join(rootPath, 'exports');
    final remotesPath = p.join(rootPath, 'remotes');
    final binPath = p.join(rootPath, 'fake_bin');

    await Directory(homePath).create(recursive: true);
    await Directory(statePath).create(recursive: true);
    await Directory(exportsPath).create(recursive: true);
    await Directory(remotesPath).create(recursive: true);
    await Directory(binPath).create(recursive: true);

    // App-spawned Git processes use HOME while explicit fixture calls use GIT_CONFIG_GLOBAL.
    final gitConfigPath = p.join(homePath, '.gitconfig');
    await File(gitConfigPath).writeAsString(
      '[user]\n'
      '\tname = E2E Test User\n'
      '\temail = e2e@example.com\n'
      '[init]\n'
      '\tdefaultBranch = main\n',
    );

    final resolvedToolDir = _discoverToolDir();

    return IsolatedSandbox._(
      rootDir: rootPath,
      homeDir: homePath,
      agentsDir: agentsPath,
      stateDir: statePath,
      exportsDir: exportsPath,
      remotesDir: remotesPath,
      binDir: binPath,
      toolDir: resolvedToolDir,
      realHomeDir: realHome,
      gitConfigPath: gitConfigPath,
      initialHostSnapshot: initialSnapshot,
    );
  }

  EnvContext get envContext => EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        mcodeDataDirOverride: p.join(homeDir, '.minimax'),
        defaultAgentsDirOverride: agentsDir,
        toolDirOverride: toolDir,
        appDataDirOverride: stateDir,
        isIsolatedTestModeOverride: true,
      );

  /// Verifies real host agent directories & `LaunchAgents` were untouched,
  /// then deletes the temporary sandbox root.
  Future<void> verifyHostUntouchedAndDispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;

    final diffs = <String>[];
    try {
      final afterSnapshot = _captureHostSnapshot(realHomeDir);
      for (final target in _initialHostSnapshot.keys) {
        final before = _initialHostSnapshot[target] ?? const <String, String>{};
        final after = afterSnapshot[target] ?? const <String, String>{};
        _diffSnapshotMaps(target, before, after, diffs);
      }
    } finally {
      final root = Directory(rootDir);
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    }

    if (diffs.isNotEmpty) {
      throw StateError(
        'Host isolation breach detected after E2E test:\n${diffs.join('\n')}',
      );
    }
  }

  /// Runs `<toolDir>/bin/agent-sync` (or `.ps1` on Windows) strictly inside
  /// the isolated `EnvContext`.
  Future<ProcessResult> runCli(
    List<String> args, {
    String? agentsDir,
    bool appendAgentsDirFlag = true,
    Map<String, String>? extraEnv,
  }) async {
    final targetAgentsDir = p.normalize(agentsDir ?? this.agentsDir);
    final effectiveArgs = List<String>.from(args);

    if (appendAgentsDirFlag &&
        effectiveArgs.isNotEmpty &&
        _cliSubcommandsWithAgentsDir.contains(effectiveArgs.first) &&
        !effectiveArgs.contains('--agents-dir') &&
        !effectiveArgs.contains('--help') &&
        !effectiveArgs.contains('-h')) {
      effectiveArgs.addAll(<String>[
        '--agents-dir',
        targetAgentsDir,
        '--home',
        homeDir,
      ]);
    }

    final env = <String, String>{
      ...envContext.childEnv(agentsDir: targetAgentsDir),
      'AGENT_SYNC_DESKTOP_STATE_DIR': stateDir,
      'GIT_CONFIG_NOSYSTEM': '1',
      'GIT_CONFIG_GLOBAL': _gitConfigPath,
      ...?extraEnv,
    };

    if (Platform.isWindows) {
      final psScript = p.join(toolDir, 'bin', 'agent-sync.ps1');
      return Process.run(
        'powershell.exe',
        <String>[
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          psScript,
          ...effectiveArgs,
        ],
        workingDirectory: toolDir,
        environment: env,
      );
    }

    final cliScript = p.join(toolDir, 'bin', 'agent-sync');
    return Process.run(
      '/bin/bash',
      <String>[cliScript, ...effectiveArgs],
      workingDirectory: toolDir,
      environment: env,
    );
  }

  /// Runs `git` inside [workingDir] with isolated git config and test identity.
  Future<ProcessResult> runGit(
    String workingDir,
    List<String> args, {
    Map<String, String>? extraEnv,
  }) {
    final env = <String, String>{
      'HOME': homeDir,
      if (Platform.isWindows) 'USERPROFILE': homeDir,
      'GIT_CONFIG_NOSYSTEM': '1',
      'GIT_CONFIG_GLOBAL': _gitConfigPath,
      'GIT_AUTHOR_NAME': 'E2E Test User',
      'GIT_AUTHOR_EMAIL': 'e2e@example.com',
      'GIT_COMMITTER_NAME': 'E2E Test User',
      'GIT_COMMITTER_EMAIL': 'e2e@example.com',
      ...?extraEnv,
    };

    return Process.run(
      'git',
      args,
      workingDirectory: workingDir,
      environment: env,
    );
  }

  /// Creates an isolated bare git repository under [remotesDir] with default
  /// `main` branch for offline backup & remote divergence tests.
  Future<String> createBareGitRemote(String name) async {
    final sanitized = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final remotePath = p.join(remotesDir, '$sanitized.git');
    final remoteDir = Directory(remotePath);
    if (!await remoteDir.exists()) {
      await remoteDir.create(recursive: true);
    }

    final initResult = await runGit(
      remotePath,
      <String>['init', '--bare', '--initial-branch=main'],
    );
    if (initResult.exitCode != 0) {
      final fallbackResult = await runGit(remotePath, <String>['init', '--bare']);
      if (fallbackResult.exitCode != 0) {
        throw StateError(
          'Failed to initialize bare git remote at $remotePath: '
          '${fallbackResult.stderr}',
        );
      }
      await runGit(
        remotePath,
        <String>['symbolic-ref', 'HEAD', 'refs/heads/main'],
      );
    }
    return remotePath;
  }

  /// Creates an executable stub binary in [binDir] that appends its `cwd` and
  /// args to `<binDir>/<name>.trace.log` without running real external CLIs.
  String createFakeCliBinary(
    String name, {
    int exitCode = 0,
    String stdoutText = 'ok',
  }) {
    final tracePath = fakeCliTraceFile(name).path;
    if (Platform.isWindows) {
      final batPath = p.join(binDir, '$name.cmd');
      final escapedStdout = stdoutText.replaceAll('%', '%%');
      final script = '@echo off\r\n'
          '>>"$tracePath" echo cwd=%CD% args=%*\r\n'
          'echo $escapedStdout\r\n'
          'exit /b $exitCode\r\n';
      File(batPath).writeAsStringSync(script);
      return batPath;
    }

    final scriptPath = p.join(binDir, name);
    final qTrace = _shellSingleQuote(tracePath);
    final qStdout = _shellSingleQuote(stdoutText);
    final script = '#!/bin/sh\n'
        'printf \'cwd=%s\\n\' "\$(pwd)" >> $qTrace\n'
        'printf \'args=%s\\n\' "\$*" >> $qTrace\n'
        'printf \'%s\\n\' $qStdout\n'
        'exit $exitCode\n';
    File(scriptPath).writeAsStringSync(script);
    final chmod = Process.runSync('chmod', <String>['755', scriptPath]);
    if (chmod.exitCode != 0) {
      throw StateError(
        'Failed to chmod fake CLI binary $scriptPath: ${chmod.stderr}',
      );
    }
    return scriptPath;
  }

  /// Trace file written by [createFakeCliBinary] stubs on invocation.
  File fakeCliTraceFile(String name) =>
      File(p.join(binDir, '$name.trace.log'));

  /// Builds `.zip` archive bytes from raw [entries] (supports both valid and
  /// adversarial traversal paths such as `../escape.txt`).
  List<int> buildZipBytes(Map<String, List<int>> entries) {
    final archive = Archive();
    for (final entry in entries.entries) {
      archive.addFile(
        ArchiveFile.bytes(entry.key, entry.value),
      );
    }
    return ZipEncoder().encode(archive);
  }

  /// Captures a deterministic snapshot (`relativePosixPath -> metadata`) of
  /// [root] without following symlinks, for asserting strictly read-only ops.
  Map<String, String> snapshotTree(Directory root) {
    return _snapshotTreeInternal(root, includeContentHash: true);
  }

  static Map<String, String> _snapshotTreeInternal(
    Directory root, {
    bool includeContentHash = true,
    bool Function(String relativePosixPath)? shouldSkipRelative,
  }) {
    final result = <String, String>{};
    if (!root.existsSync()) {
      return result;
    }

    final rootPath = p.normalize(root.path);
    final queue = <Directory>[root];

    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      List<FileSystemEntity> children;
      try {
        children = current.listSync(recursive: false, followLinks: false);
      } on FileSystemException catch (err) {
        final rel = _toPosixRelative(rootPath, current.path);
        result[rel.isEmpty ? '.' : rel] =
            'unreadable:${err.osError?.errorCode ?? -1}';
        continue;
      }

      children.sort((FileSystemEntity a, FileSystemEntity b) {
        return a.path.compareTo(b.path);
      });

      for (final entity in children) {
        final rel = _toPosixRelative(rootPath, entity.path);
        if (shouldSkipRelative != null && shouldSkipRelative(rel)) {
          continue;
        }

        if (entity is Link) {
          String target;
          try {
            target = entity.targetSync();
          } on FileSystemException {
            target = '<unreadable-target>';
          }
          result[rel] = 'link:$target';
        } else if (entity is Directory) {
          result[rel] = 'dir';
          queue.add(entity);
        } else if (entity is File) {
          try {
            final stat = entity.statSync();
            if (includeContentHash) {
              final bytes = entity.readAsBytesSync();
              final hash = _fnv1a64Hex(bytes);
              result[rel] =
                  'file:${stat.size}:${stat.modified.millisecondsSinceEpoch}:$hash';
            } else {
              result[rel] =
                  'file:${stat.size}:${stat.modified.millisecondsSinceEpoch}';
            }
          } on FileSystemException catch (err) {
            result[rel] = 'file-error:${err.osError?.errorCode ?? -1}';
          }
        }
      }
    }

    return Map<String, String>.fromEntries(
      result.entries.toList()
        ..sort((MapEntry<String, String> a, MapEntry<String, String> b) {
          return a.key.compareTo(b.key);
        }),
    );
  }

  static String? _resolveRealHome() {
    final runnerHome = Platform.environment['AGENT_SYNC_E2E_REAL_HOME'];
    if (runnerHome != null && runnerHome.trim().isNotEmpty) {
      return p.normalize(runnerHome.trim());
    }
    final envHome = Platform.environment['HOME'] ??
        (Platform.isWindows ? Platform.environment['USERPROFILE'] : null);
    if (envHome != null && envHome.trim().isNotEmpty) {
      return p.normalize(envHome.trim());
    }
    return null;
  }

  static Map<String, Map<String, String>> _captureHostSnapshot(
    String? realHome,
  ) {
    final snapshot = <String, Map<String, String>>{};
    if (realHome == null || realHome.isEmpty) {
      return snapshot;
    }

    final hostMinimax = Platform.environment['AGENT_SYNC_E2E_HOST_MINIMAX_DATA_DIR'];
    final hostMavis = Platform.environment['AGENT_SYNC_E2E_HOST_MAVIS_DATA_DIR'];
    final targets = <String>[
      p.join(realHome, '.agent-config'),
      p.join(realHome, '.gemini'),
      p.join(realHome, '.claude'),
      p.join(realHome, '.codex'),
      p.join(realHome, '.cursor'),
      p.join(realHome, '.config', 'opencode'),
      p.join(realHome, '.agents', 'skills'),
      p.join(realHome, '.minimax'),
      p.join(realHome, 'Library', 'LaunchAgents'),
      if (hostMinimax != null && hostMinimax.isNotEmpty) hostMinimax,
      if (hostMavis != null && hostMavis.isNotEmpty) hostMavis,
    ];

    for (final target in targets) {
      final type = FileSystemEntity.typeSync(target, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        snapshot[target] = const <String, String>{'__state__': 'ABSENT'};
        continue;
      }
      if (type == FileSystemEntityType.link) {
        snapshot[target] = <String, String>{
          '__state__': 'LINK:${Link(target).targetSync()}',
        };
        continue;
      }

      final isGemini = p.equals(target, p.join(realHome, '.gemini'));
      final isAgentConfig = p.equals(target, p.join(realHome, '.agent-config'));
      final isCodex = p.equals(target, p.join(realHome, '.codex'));
      final tree = _snapshotTreeInternal(
        Directory(target),
        includeContentHash: false,
        shouldSkipRelative: (String rel) {
          if (isGemini) {
            return rel == 'antigravity' || rel.startsWith('antigravity/');
          }
          if (isAgentConfig) {
            return rel == '.git/index.lock';
          }
          if (isCodex) {
            return _shouldSkipCodexRelative(rel);
          }
          return false;
        },
      );
      if (isGemini) {
        final agySkillsDir = Directory(p.join(target, 'antigravity', 'skills'));
        final skillsType = FileSystemEntity.typeSync(
          agySkillsDir.path,
          followLinks: false,
        );
        if (skillsType == FileSystemEntityType.link) {
          tree['antigravity/skills'] =
              'link:${Link(agySkillsDir.path).targetSync()}';
        } else if (skillsType == FileSystemEntityType.directory) {
          final skillsTree = _snapshotTreeInternal(
            agySkillsDir,
            includeContentHash: false,
          );
          for (final entry in skillsTree.entries) {
            tree['antigravity/skills/${entry.key}'] = entry.value;
          }
        }
      }
      snapshot[target] = <String, String>{
        '__state__': 'PRESENT',
        ...tree,
      };
    }

    return snapshot;
  }

  static bool _shouldSkipCodexRelative(String rel) {
    if (rel == 'AGENTS.md' ||
        rel == 'config.toml' ||
        rel == 'hooks.json' ||
        rel == 'skills' ||
        rel.startsWith('skills/')) {
      return false;
    }

    const skippedDirs = <String>{
      'ipc',
      'sessions',
      'shell_snapshots',
      'tmp',
      '.tmp',
      'sqlite',
      'thread-writer-locks',
      'project-metadata-locks',
      'cache',
      'node_repl',
      'browser/sessions',
    };
    for (final dir in skippedDirs) {
      if (rel == dir || rel.startsWith('$dir/')) {
        return true;
      }
    }

    final base = p.posix.basename(rel);
    if (base == 'history.jsonl' ||
        base == 'session_index.jsonl' ||
        base.startsWith('session_index.jsonl.') ||
        base == 'models_cache.json' ||
        base.startsWith('models_cache.json.') ||
        base == '.codex.lock' ||
        base.endsWith('.lock')) {
      return true;
    }

    if ((base.startsWith('logs_') || base.startsWith('memories_')) &&
        base.contains('.sqlite')) {
      return true;
    }
    if (base.endsWith('.sqlite') ||
        base.endsWith('.sqlite-wal') ||
        base.endsWith('.sqlite-shm') ||
        base.endsWith('.sqlite-journal')) {
      return true;
    }

    return false;
  }

  static void _diffSnapshotMaps(
    String target,
    Map<String, String> before,
    Map<String, String> after,
    List<String> diffs,
  ) {
    final allKeys = <String>{...before.keys, ...after.keys}.toList()..sort();
    for (final key in allKeys) {
      final b = before[key];
      final a = after[key];
      if (b != a) {
        diffs.add('$target [$key]: before=${b ?? "<missing>"} after=${a ?? "<missing>"}');
      }
    }
  }

  static String _discoverToolDir() {
    final fromEnv = Platform.environment['AGENT_SYNC_TOOL_DIR'];
    if (fromEnv != null && fromEnv.trim().isNotEmpty) {
      final candidate = p.normalize(fromEnv.trim());
      if (File(p.join(candidate, 'bin', 'agent-sync')).existsSync()) {
        return candidate;
      }
    }

    var current = p.normalize(Directory.current.path);
    for (var i = 0; i < 8; i++) {
      if (File(p.join(current, 'bin', 'agent-sync')).existsSync()) {
        return current;
      }
      final parent = p.dirname(current);
      if (parent == current) {
        break;
      }
      current = parent;
    }

    throw StateError(
      'Unable to locate agent-sync repository root containing bin/agent-sync '
      'from cwd=${Directory.current.path}.',
    );
  }

  static String _toPosixRelative(String rootPath, String entityPath) {
    final rel = p.relative(entityPath, from: rootPath);
    if (rel == '.') {
      return '';
    }
    return rel.split(p.separator).join('/');
  }

  static String _fnv1a64Hex(List<int> bytes) {
    var hash = 0xcbf29ce484222325;
    const prime = 0x100000001b3;
    const mask64 = 0xffffffffffffffff;
    for (final byte in bytes) {
      hash ^= byte & 0xff;
      hash = (hash * prime) & mask64;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  static String _shellSingleQuote(String value) {
    return "'${value.replaceAll("'", "'\\''")}'";
  }
}
