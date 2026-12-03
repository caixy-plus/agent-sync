import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'isolated_sandbox.dart';

const List<String> kStandardSkills = <String>[
  'agent-config-ops',
  'code-review',
  'diagnosing-bugs',
  'executing-plans',
  'finishing-a-development-branch',
  'harness-reflect',
  'receiving-code-review',
  'requesting-code-review',
  'setup-agents',
  'test-driven-development',
  'update-agents',
  'using-git-worktrees',
  'verification-before-completion',
  'writing-plans',
];

const List<String> kStandardSubagents = <String>[
  'diff-auditor.md',
  'docs-fact-checker.md',
  'log-triage.md',
];

/// Initializes and syncs an isolated canonical directory via real [CliEngineAdapter].
Future<CliEngineAdapter> initAndSync(
  IsolatedSandbox sandbox, {
  TemplateKind template = TemplateKind.standard,
  String? targetDir,
  bool initGit = false,
  SyncLock Function(String agentsDir)? lockFactory,
  ProcessRunner? processRunner,
}) async {
  final engine = CliEngineAdapter(
    env: sandbox.envContext,
    lockFactory: lockFactory,
    processRunner: processRunner,
  );
  final agentsDir = targetDir ?? sandbox.agentsDir;
  final initRes = await engine.initConfig(
    targetDir: agentsDir,
    template: template,
    initGit: initGit,
  );
  expect(initRes.isSuccess, isTrue, reason: initRes.combinedOutput);

  final syncRes = await engine.sync(agentsDir: agentsDir);
  expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);
  return engine;
}

/// Seeds a canonical or unmanaged skill directory with `SKILL.md` and optional `scripts/`.
Future<Directory> writeSkillDir(
  String parentSkillsDir,
  String name, {
  String description = 'Use when testing isolated skill discovery.',
  bool withScript = false,
  bool executableScript = true,
}) async {
  final dir = Directory(p.join(parentSkillsDir, name));
  await dir.create(recursive: true);
  await File(p.join(dir.path, 'SKILL.md')).writeAsString(
    '---\n'
    'name: $name\n'
    'description: $description\n'
    '---\n\n'
    '# $name\n\n'
    'Skill instructions for $name.\n',
  );
  if (withScript) {
    final scriptsDir = Directory(p.join(dir.path, 'scripts'));
    await scriptsDir.create(recursive: true);
    final script = File(p.join(scriptsDir.path, 'run.sh'));
    await script.writeAsString('#!/bin/sh\necho ok\n');
    if (!Platform.isWindows) {
      final mode = executableScript ? '755' : '644';
      final chmod = Process.runSync('chmod', <String>[mode, script.path]);
      expect(chmod.exitCode, 0);
    }
  }
  return dir;
}

/// Creates a local bare Git remote under [sandbox.remotesDir] and binds it as
/// `origin` on [agentsDir] (defaulting to [sandbox.agentsDir]).
Future<String> bindBareGitOrigin(
  IsolatedSandbox sandbox, {
  required String remoteName,
  String? agentsDir,
}) async {
  final target = agentsDir ?? sandbox.agentsDir;
  final bareRemote = await sandbox.createBareGitRemote(remoteName);
  final addRemote = await sandbox.runGit(target, <String>[
    'remote',
    'add',
    'origin',
    bareRemote,
  ]);
  expect(addRemote.exitCode, 0, reason: '${addRemote.stdout}\n${addRemote.stderr}');
  return bareRemote;
}

/// Asserts all 5 agent global instruction targets and lifecycle hook targets exist.
void assertFiveAgentTargetsExist(String homeDir) {
  final instructionTargets = <String>[
    p.join(homeDir, '.gemini', 'config', 'AGENTS.md'),
    p.join(homeDir, '.gemini', 'GEMINI.md'),
    p.join(homeDir, '.claude', 'CLAUDE.md'),
    p.join(homeDir, '.codex', 'AGENTS.md'),
    p.join(homeDir, '.cursor', 'AGENTS.md'),
    p.join(homeDir, '.config', 'opencode', 'AGENTS.md'),
  ];
  for (final target in instructionTargets) {
    expect(
      FileSystemEntity.typeSync(target, followLinks: true),
      isNot(FileSystemEntityType.notFound),
      reason: 'Expected synced global instruction target: $target',
    );
  }

  final hookTargets = <String>[
    p.join(homeDir, '.gemini', 'config', 'hooks.json'),
    p.join(homeDir, '.claude', 'settings.json'),
    p.join(homeDir, '.codex', 'hooks.json'),
    p.join(homeDir, '.cursor', 'hooks.json'),
    p.join(homeDir, '.config', 'opencode', 'plugins', 'agents-md-guard.js'),
  ];
  for (final hook in hookTargets) {
    expect(
      FileSystemEntity.typeSync(hook, followLinks: true),
      isNot(FileSystemEntityType.notFound),
      reason: 'Expected synced hook target: $hook',
    );
  }
}

String resolvedDirPath(String path) => Directory(path).resolveSymbolicLinksSync();
String resolvedFilePath(String path) => File(path).resolveSymbolicLinksSync();
