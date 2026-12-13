import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('DiffInspectionService', () {
    late Directory tempRoot;
    late String homeDir;
    late String agentsDir;
    late String toolDir;
    late EnvContext env;
    late CliEngineAdapter engine;
    late DiffInspectionService service;
    final List<String> chmodRestorePaths = <String>[];

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_diff_test_');
      homeDir = p.join(tempRoot.path, 'home');
      agentsDir = p.join(homeDir, '.agent-config');
      Directory(homeDir).createSync(recursive: true);
      toolDir = _findRepoToolDir();

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: agentsDir,
        appDataDirOverride: p.join(tempRoot.path, 'app_data'),
        toolDirOverride: toolDir,
        isIsolatedTestModeOverride: true,
      );
      engine = CliEngineAdapter(env: env);
      service = const DiffInspectionService();
    });

    tearDown(() {
      if (!Platform.isWindows) {
        for (final path in chmodRestorePaths) {
          if (FileSystemEntity.typeSync(path, followLinks: false) !=
              FileSystemEntityType.notFound) {
            Process.runSync('chmod', <String>['755', path]);
          }
        }
      }
      chmodRestorePaths.clear();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('consolidated rules point to the active custom profile', () async {
      final custom = p.join(homeDir, 'work profile');
      final init = await engine.initConfig(
        targetDir: custom,
        template: TemplateKind.standard,
      );
      expect(init.isSuccess, isTrue, reason: init.combinedOutput);
      final sync = await engine.sync(agentsDir: custom);
      expect(sync.isSuccess, isTrue, reason: sync.combinedOutput);
      final text = File(p.join(custom, '.generated', 'AGENTS.consolidated.md'))
          .readAsStringSync();
      expect(text, contains('`~/work profile/rules/`'));
      final overview = await service.inspect(env: env, agentsDir: custom);
      expect(overview.isClean, isTrue, reason: overview.driftFiles.toString());
    });

    test('returns isClean == true after initConfig + sync and preserves strict read-only invariant', () async {
      final initRes = await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.standard,
      );
      expect(initRes.isSuccess, isTrue, reason: initRes.combinedOutput);

      // Add a glob rule and a model_decision rule to exercise all rendering modes.
      File(p.join(agentsDir, 'rules', 'ts-only.md')).writeAsStringSync(
        '---\n'
        'trigger: glob\n'
        'paths: ["*.ts", "src/**/*.tsx"]\n'
        'description: TypeScript guidelines\n'
        '---\n\n'
        'Use strict TypeScript.\n',
      );
      File(p.join(agentsDir, 'rules', 'on-demand.md')).writeAsStringSync(
        '---\n'
        'trigger: model_decision\n'
        'description: Use when debugging memory leaks\n'
        '---\n\n'
        'Profile heap allocations first.\n',
      );

      final syncRes = await engine.sync(agentsDir: agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      final beforeSnapshot = _snapshotTree(tempRoot.path);
      final overview = await service.inspect(env: env, agentsDir: agentsDir);
      final afterSnapshot = _snapshotTree(tempRoot.path);

      expect(
        overview.isClean,
        isTrue,
        reason:
            'Expected clean diff after sync.\nUnmanaged: ${overview.unmanagedSkills.map((s) => s.path).toList()}\nDrifts: ${overview.driftFiles.map((d) => '${d.id}: ${d.summary}\n${d.unifiedDiff}').toList()}\nErrors: ${overview.agentErrors.map((e) => e.message).toList()}',
      );
      expect(afterSnapshot, equals(beforeSnapshot));
    });

    test('detects only real non-symlink unmanaged skills across 7 target dirs and skips symlinked parent dirs & ignored entries', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.standard,
      );
      await engine.sync(agentsDir: agentsDir);

      // 1. Real unmanaged skill in ~/.claude/skills/my-new-skill (with scripts)
      final claudeUnmanaged = Directory(p.join(homeDir, '.claude', 'skills', 'my-new-skill'));
      Directory(p.join(claudeUnmanaged.path, 'scripts')).createSync(recursive: true);
      File(p.join(claudeUnmanaged.path, 'SKILL.md')).writeAsStringSync(
        '---\nname: my-new-skill\ndescription: Use when testing discovery.\n---\n\n# My Skill\n',
      );
      File(p.join(claudeUnmanaged.path, 'scripts', 'run.sh')).writeAsStringSync('#!/bin/bash\necho ok\n');

      // 2. Real unmanaged skill in ~/.gemini/antigravity-cli/skills conflicting with canonical skill name
      final conflictSkill = Directory(
        p.join(homeDir, '.gemini', 'antigravity-cli', 'skills', 'code-review'),
      );
      conflictSkill.createSync(recursive: true);
      File(p.join(conflictSkill.path, 'SKILL.md')).writeAsStringSync(
        '---\nname: code-review\ndescription: Use when reviewing local overrides.\n---\n\n# Conflict\n',
      );

      // 3. Ignored directories: hidden, .bak-, .conflict-, missing SKILL.md
      Directory(p.join(homeDir, '.claude', 'skills', '.hidden-skill')).createSync(recursive: true);
      File(p.join(homeDir, '.claude', 'skills', '.hidden-skill', 'SKILL.md')).writeAsStringSync('hidden');
      Directory(p.join(homeDir, '.claude', 'skills', 'foo.bak-123')).createSync(recursive: true);
      File(p.join(homeDir, '.claude', 'skills', 'foo.bak-123', 'SKILL.md')).writeAsStringSync('bak');
      Directory(p.join(homeDir, '.claude', 'skills', 'bar.conflict-999')).createSync(recursive: true);
      File(p.join(homeDir, '.claude', 'skills', 'bar.conflict-999', 'SKILL.md')).writeAsStringSync('conflict');
      Directory(p.join(homeDir, '.claude', 'skills', 'not-a-skill')).createSync(recursive: true);

      // 4. Symlinked parent skill target dir (~/.codex/skills -> ~/.agents/skills)
      final codexSkillsPath = p.join(homeDir, '.codex', 'skills');
      final codexType = FileSystemEntity.typeSync(codexSkillsPath, followLinks: false);
      if (codexType == FileSystemEntityType.directory) {
        Directory(codexSkillsPath).deleteSync(recursive: true);
      } else if (codexType == FileSystemEntityType.link) {
        Link(codexSkillsPath).deleteSync();
      }
      Link(codexSkillsPath).createSync(p.join(homeDir, '.agents', 'skills'));

      // Put a real skill in ~/.agents/skills to verify public finds it once, while symlinked codex skips it.
      final publicUnmanaged = Directory(p.join(homeDir, '.agents', 'skills', 'shared-unmanaged'));
      publicUnmanaged.createSync(recursive: true);
      File(p.join(publicUnmanaged.path, 'SKILL.md')).writeAsStringSync(
        '---\nname: shared-unmanaged\ndescription: Use when testing public dir.\n---\n\n# Shared\n',
      );

      final beforeSkills = Directory(p.join(agentsDir, 'skills'))
          .listSync(followLinks: false)
          .map((e) => p.basename(e.path))
          .toSet();

      final overview = await service.inspect(env: env, agentsDir: agentsDir);

      final afterSkills = Directory(p.join(agentsDir, 'skills'))
          .listSync(followLinks: false)
          .map((e) => p.basename(e.path))
          .toSet();
      expect(afterSkills, equals(beforeSkills));

      expect(overview.unmanagedSkills.length, 3);
      final byName = <String, UnmanagedSkill>{
        for (final s in overview.unmanagedSkills) s.dirName: s,
      };
      expect(byName.keys, containsAll(<String>['my-new-skill', 'code-review', 'shared-unmanaged']));
      expect(byName['my-new-skill']!.hasScripts, isTrue);
      expect(byName['my-new-skill']!.fileCount, 2);
      expect(byName['my-new-skill']!.totalBytes, greaterThan(0));
      expect(byName['my-new-skill']!.conflictsWithCanonical, isFalse);
      expect(byName['code-review']!.conflictsWithCanonical, isTrue);
      expect(byName['shared-unmanaged']!.agentLabel, 'public');
    });

    test('detects locally edited Cursor .mdc, canonical-newer rules, stale consolidated AGENTS.md, and missing/broken symlinks', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      File(p.join(agentsDir, 'rules', 'style.md')).writeAsStringSync(
        '---\ntrigger: always_on\ndescription: Style guide\n---\n\nAlways format cleanly.\n',
      );
      File(p.join(agentsDir, 'rules', 'manual-only.md')).writeAsStringSync(
        '---\ntrigger: manual\n---\n\nManual checklist.\n',
      );
      await engine.sync(agentsDir: agentsDir);

      // 1. Locally edit Cursor .mdc
      final cursorMdc = File(p.join(homeDir, '.cursor', 'rules', 'style.mdc'));
      cursorMdc.writeAsStringSync('${cursorMdc.readAsStringSync()}\nLocal Cursor note.\n');

      // 2. Edit canonical rule without syncing
      File(p.join(agentsDir, 'rules', 'style.md')).writeAsStringSync(
        '---\ntrigger: always_on\ndescription: Style guide\n---\n\nAlways format cleanly v2.\n',
      );

      // 3. Delete ~/.cursor/AGENTS.md (missing) and break ~/.gemini/GEMINI.md (dangling)
      File(p.join(homeDir, '.cursor', 'AGENTS.md')).deleteSync();
      final geminiLink = Link(p.join(homeDir, '.gemini', 'GEMINI.md'));
      geminiLink.deleteSync();
      geminiLink.createSync(p.join(tempRoot.path, 'nonexistent.md'));

      // 4. Add unmanaged extra rule in Claude
      File(p.join(homeDir, '.claude', 'rules', 'extra.md')).writeAsStringSync('# Unmanaged extra\n');

      final overview = await service.inspect(env: env, agentsDir: agentsDir);
      final byId = <String, DiffFile>{
        for (final d in overview.driftFiles) d.id: d,
      };

      expect(byId['cursor:rule:style']?.isLocallyEdited, isTrue);
      expect(byId['cursor:rule:style']?.hunks, isNotEmpty);
      expect(byId['agy:rule:style']?.isCanonicalNewer, isTrue);
      expect(byId['agy:rule:style']?.isLocallyEdited, isFalse);
      expect(byId['claude:rule:style']?.isCanonicalNewer, isTrue);
      // manual-only rule must NOT appear for Claude
      expect(byId.containsKey('claude:rule:manual-only'), isFalse);

      expect(byId['codex:instruction:consolidated']?.driftKind, DiffDriftKind.staleConsolidated);
      expect(byId['opencode:instruction:consolidated']?.driftKind, DiffDriftKind.staleConsolidated);
      expect(byId['cursor:instruction:primary']?.driftKind, DiffDriftKind.missingTarget);
      expect(byId['agy:instruction:legacy']?.driftKind, DiffDriftKind.brokenSymlink);
      expect(byId['claude:rule-extra:extra.md']?.driftKind, DiffDriftKind.unmanagedExtraTarget);
    });

    test('handles unreadable skill dir / SKILL.md gracefully without crashing', () async {
      if (Platform.isWindows) return;
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      await engine.sync(agentsDir: agentsDir);

      final lockedSkillDir = Directory(p.join(homeDir, '.claude', 'skills', 'locked-skill'))
        ..createSync(recursive: true);
      final lockedMd = File(p.join(lockedSkillDir.path, 'SKILL.md'))
        ..writeAsStringSync('---\nname: locked-skill\ndescription: Use when locked.\n---\n');
      chmodRestorePaths.add(lockedMd.path);
      Process.runSync('chmod', <String>['000', lockedMd.path]);

      final overview = await service.inspect(env: env, agentsDir: agentsDir);
      expect(overview.agentErrors, isNotEmpty);
      expect(
        overview.unmanagedSkills.any((s) => s.dirName == 'locked-skill' && !s.frontmatterValid),
        isTrue,
      );
    });

    test('detects subagent drift (missing, contentDrifted, symlinkMismatch/brokenSymlink) and respects includeSubagents: false', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      Directory(p.join(agentsDir, 'agents')).createSync(recursive: true);
      File(p.join(agentsDir, 'agents', 'alpha.md')).writeAsStringSync(
        '---\nname: alpha\ndescription: Alpha reviewer\ntools: [read]\n---\n\nCheck alpha.\n',
      );
      File(p.join(agentsDir, 'agents', 'beta.md')).writeAsStringSync(
        '---\nname: beta\ndescription: Beta runner\ntools: [shell]\n---\n\nRun beta.\n',
      );
      await engine.sync(agentsDir: agentsDir);

      // Missing AGY alpha subagent
      final agyAlpha = File(
        p.join(
          homeDir,
          '.gemini',
          'config',
          'plugins',
          'agent-config-subagents',
          'agents',
          'alpha.md',
        ),
      );
      if (agyAlpha.existsSync()) agyAlpha.deleteSync();

      // Locally edited Claude alpha subagent
      final claudeAlpha = File(p.join(homeDir, '.claude', 'agents', 'alpha.md'));
      claudeAlpha.writeAsStringSync('${claudeAlpha.readAsStringSync()}\nLocal edit.\n');

      // Broken symlink for AGY beta subagent
      final agyBetaPath = p.join(
        homeDir,
        '.gemini',
        'config',
        'plugins',
        'agent-config-subagents',
        'agents',
        'beta.md',
      );
      if (File(agyBetaPath).existsSync()) File(agyBetaPath).deleteSync();
      Link(agyBetaPath).createSync(p.join(tempRoot.path, 'missing_subagent.md'));

      // Non-broken symlink replacing Claude beta subagent
      final claudeBetaPath = p.join(homeDir, '.claude', 'agents', 'beta.md');
      if (File(claudeBetaPath).existsSync()) File(claudeBetaPath).deleteSync();
      final decoy = File(p.join(tempRoot.path, 'decoy_subagent.md'))
        ..writeAsStringSync('decoy');
      Link(claudeBetaPath).createSync(decoy.path);

      final withSubagents = await service.inspect(
        env: env,
        agentsDir: agentsDir,
        includeSubagents: true,
      );
      final byId = <String, DiffFile>{
        for (final d in withSubagents.driftFiles) d.id: d,
      };
      expect(byId['agy:subagent:alpha']?.category, DiffCategory.subagent);
      expect(byId['agy:subagent:alpha']?.driftKind, DiffDriftKind.missingTarget);
      expect(byId['claude:subagent:alpha']?.driftKind, DiffDriftKind.contentDrifted);
      expect(byId['claude:subagent:alpha']?.isLocallyEdited, isTrue);
      expect(byId['agy:subagent:beta']?.driftKind, DiffDriftKind.brokenSymlink);
      expect(byId['claude:subagent:beta']?.driftKind, DiffDriftKind.symlinkMismatch);

      final withoutSubagents = await service.inspect(
        env: env,
        agentsDir: agentsDir,
        includeSubagents: false,
      );
      expect(
        withoutSubagents.driftFiles.where((d) => d.category == DiffCategory.subagent),
        isEmpty,
      );
    });

    test('detects instruction symlinkMismatch, regular-file contentDrifted, claude override drift, and combined rule flags', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      File(p.join(agentsDir, 'rules', 'style.md')).writeAsStringSync(
        '---\ntrigger: always_on\ndescription: Style guide\n---\n\nAlways format cleanly.\n',
      );
      Directory(p.join(agentsDir, 'global', 'claude')).createSync(recursive: true);
      final claudeOverride = File(
        p.join(agentsDir, 'global', 'claude', 'instructions.md'),
      )..writeAsStringSync('# Claude Override v1\n');
      await engine.sync(agentsDir: agentsDir);

      // 1. Instruction symlinkMismatch on ~/.cursor/AGENTS.md
      final decoyTarget = File(p.join(tempRoot.path, 'other_instructions.md'))
        ..writeAsStringSync('# Other instructions\n');
      final cursorInstrLink = Link(p.join(homeDir, '.cursor', 'AGENTS.md'));
      if (cursorInstrLink.existsSync()) cursorInstrLink.deleteSync();
      cursorInstrLink.createSync(decoyTarget.path);

      // 2. Regular file replacing ~/.gemini/config/AGENTS.md symlink
      final agyInstrLink = Link(p.join(homeDir, '.gemini', 'config', 'AGENTS.md'));
      if (agyInstrLink.existsSync()) agyInstrLink.deleteSync();
      File(agyInstrLink.path).writeAsStringSync('# Replaced regular file\n');

      // 3. Edit global/claude/instructions.md without re-syncing? Wait: CLAUDE.md
      //    is symlinked to global/claude/instructions.md, so replace CLAUDE.md
      //    with drifted content to observe claude override canonicalPath + drift.
      final claudeLink = Link(p.join(homeDir, '.claude', 'CLAUDE.md'));
      if (claudeLink.existsSync()) claudeLink.deleteSync();
      File(claudeLink.path).writeAsStringSync('# Stale Claude file\n');

      // 4. Both target cursor .mdc and canonical rule edited -> both flags true
      final cursorMdc = File(p.join(homeDir, '.cursor', 'rules', 'style.mdc'));
      cursorMdc.writeAsStringSync('${cursorMdc.readAsStringSync()}\nLocal edit.\n');
      File(p.join(agentsDir, 'rules', 'style.md')).writeAsStringSync(
        '---\ntrigger: always_on\ndescription: Style guide\n---\n\nAlways format cleanly v2.\n',
      );

      final overview = await service.inspect(env: env, agentsDir: agentsDir);
      final byId = <String, DiffFile>{
        for (final d in overview.driftFiles) d.id: d,
      };

      expect(byId['cursor:instruction:primary']?.driftKind, DiffDriftKind.symlinkMismatch);
      expect(byId['agy:instruction:primary']?.driftKind, DiffDriftKind.contentDrifted);
      expect(byId['claude:instruction:primary']?.driftKind, DiffDriftKind.contentDrifted);
      expect(
        byId['claude:instruction:primary']?.canonicalPath,
        p.normalize(claudeOverride.path),
      );
      expect(byId['cursor:rule:style']?.isLocallyEdited, isTrue);
      expect(byId['cursor:rule:style']?.isCanonicalNewer, isTrue);
    });

    test('inspectSync reports zero agentErrors and zero rule drift after CLI sync of bracketed unquoted glob rules', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      await engine.sync(agentsDir: agentsDir);

      File(p.join(agentsDir, 'rules', 'flow.md')).writeAsStringSync(
        '---\n'
        'trigger: glob\n'
        'paths: [*.ts, src/**/*.tsx]\n'
        'description: Unquoted bracketed glob list\n'
        '---\n\n'
        'Use strict TS types.\n',
      );
      File(p.join(agentsDir, 'rules', 'charclass.md')).writeAsStringSync(
        '---\n'
        'trigger: glob\n'
        'paths: [a-z]/*.tsx\n'
        'description: Leading character class glob\n'
        '---\n\n'
        'Follow component naming.\n',
      );

      final check = await engine.checkAll(agentsDir: agentsDir);
      expect(check.passed, isTrue, reason: check.allViolations.join('\n'));

      final syncRes = await engine.sync(
        agentsDir: agentsDir,
        scope: SyncScope.rules,
      );
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      final overview = service.inspectSync(env: env, agentsDir: agentsDir);
      expect(overview.agentErrors, isEmpty);
      expect(
        overview.driftFiles.where(
          (d) =>
              d.category == DiffCategory.rule ||
              d.id.contains('rule-extra'),
        ),
        isEmpty,
      );
      expect(overview.isClean, isTrue);
    });
  });
}

Map<String, String> _snapshotTree(String rootPath) {
  final snapshot = <String, String>{};
  void walk(Directory dir) {
    final entries = dir.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final e in entries) {
      final type = FileSystemEntity.typeSync(e.path, followLinks: false);
      if (type == FileSystemEntityType.link) {
        snapshot[e.path] = 'L:${Link(e.path).targetSync()}';
      } else if (type == FileSystemEntityType.directory) {
        snapshot[e.path] = 'D';
        walk(Directory(e.path));
      } else if (type == FileSystemEntityType.file) {
        final stat = File(e.path).statSync();
        snapshot[e.path] = 'F:${stat.size}:${stat.modified.microsecondsSinceEpoch}';
      }
    }
  }

  walk(Directory(rootPath));
  return snapshot;
}

String _findRepoToolDir() {
  var dir = Directory.current;
  for (var i = 0; i < 8; i++) {
    if (File(p.join(dir.path, 'bin', 'agent-sync')).existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root with bin/agent-sync');
}
