import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('AgentTargetParser', () {
    late Directory tempRoot;
    late EnvContext env;
    late String agentsDir;
    late CliEngineAdapter adapter;
    const parser = AgentTargetParser();

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_target_test_');
      final homeDir = p.join(tempRoot.path, 'home');
      agentsDir = p.join(tempRoot.path, 'agents');
      Directory(homeDir).createSync(recursive: true);

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: agentsDir,
        appDataDirOverride: p.join(tempRoot.path, 'state'),
        mcodeDataDirOverride: p.join(homeDir, '.minimax'),
        isIsolatedTestModeOverride: true,
      );
      adapter = CliEngineAdapter(env: env);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('inspects all 6 synced agents in isolated HOME without mutating targets', () async {
      final initRes = await adapter.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.standard,
      );
      expect(initRes.isSuccess, isTrue, reason: initRes.combinedOutput);

      final syncRes = await adapter.sync(agentsDir: agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      final statuses = parser.inspectAll(env: env, agentsDir: agentsDir);
      expect(statuses, hasLength(6));

      final agy = statuses.firstWhere((s) => s.agent == AgentKind.agy);
      expect(agy.instructionState, InstructionLinkState.linked);
      expect(agy.secondaryInstructionState, InstructionLinkState.linked);
      expect(agy.excludedSkillsCount, 2); // writing-plans, executing-plans
      expect(agy.rulesCount, greaterThan(0));
      expect(agy.subagentsCount, greaterThan(0));
      expect(agy.health, HealthSeverity.healthy);

      final claude = statuses.firstWhere((s) => s.agent == AgentKind.claude);
      expect(claude.instructionState, InstructionLinkState.linked);
      expect(claude.rulesCount, greaterThan(0));
      expect(claude.subagentsCount, greaterThan(0));
      expect(claude.health, HealthSeverity.healthy);

      final codex = statuses.firstWhere((s) => s.agent == AgentKind.codex);
      expect(codex.instructionState, InstructionLinkState.consolidated);
      expect(codex.rulesConsolidated, isTrue);
      expect(codex.health, HealthSeverity.healthy);

      final cursor = statuses.firstWhere((s) => s.agent == AgentKind.cursor);
      expect(cursor.instructionState, InstructionLinkState.linked);
      expect(cursor.rulesCount, greaterThan(0));
      expect(cursor.health, HealthSeverity.healthy);

      final opencode = statuses.firstWhere((s) => s.agent == AgentKind.opencode);
      expect(opencode.instructionState, InstructionLinkState.consolidated);
      expect(opencode.health, HealthSeverity.healthy);

      final mcode = statuses.firstWhere((s) => s.agent == AgentKind.mcode);
      expect(mcode.displayName, 'MiniMax Code');
      expect(mcode.configRoot, p.join(env.homeDir, '.minimax'));
      expect(mcode.instructionPath, p.join(env.homeDir, '.minimax', 'AGENTS.md'));
      expect(
        mcode.instructionState,
        Platform.isWindows
            ? isIn([InstructionLinkState.linked, InstructionLinkState.copied])
            : InstructionLinkState.linked,
      );
      expect(mcode.rulesDir, isNull);
      expect(mcode.rulesCount, 0);
      expect(mcode.rulesConsolidated, isFalse);
      expect(mcode.skillsDir, p.join(env.homeDir, '.minimax', 'skills'));
      expect(mcode.skillsCount, greaterThan(0));
      expect(mcode.subagentsCount, greaterThan(0));
      expect(mcode.health, HealthSeverity.healthy);
      expect(mcode.summaryLine, contains('Skills'));

      expect(parser.countSharedPublicSkills(env), greaterThan(0));
    });

    test('detects copied fallback, drifted content, and broken symlink', () {
      final canonicalDir = Directory(p.join(agentsDir, 'global'))
        ..createSync(recursive: true);
      final canonicalFile = File(p.join(canonicalDir.path, 'instructions.md'))
        ..writeAsStringSync('# Canonical\n');

      // Windows-style copied fallback on Cursor.
      final cursorAgents = File(p.join(env.homeDir, '.cursor', 'AGENTS.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('# Canonical\n');

      final copiedStatus = parser.inspectAgent(
        AgentKind.cursor,
        env: env,
        agentsDir: agentsDir,
      );
      expect(copiedStatus.instructionState, InstructionLinkState.copied);

      // Drift Cursor copy.
      cursorAgents.writeAsStringSync('# Diverged content\n');
      final driftedStatus = parser.inspectAgent(
        AgentKind.cursor,
        env: env,
        agentsDir: agentsDir,
      );
      expect(driftedStatus.instructionState, InstructionLinkState.drifted);
      expect(driftedStatus.health, HealthSeverity.warning);

      // Broken symlink on AGY.
      final agyLink = Link(p.join(env.homeDir, '.gemini', 'config', 'AGENTS.md'))
        ..parent.createSync(recursive: true)
        ..createSync(p.join(tempRoot.path, 'nonexistent.md'));
      expect(agyLink.existsSync(), isTrue);
      expect(File(agyLink.path).existsSync(), isFalse);
      final brokenAgy = parser.inspectAgent(
        AgentKind.agy,
        env: env,
        agentsDir: agentsDir,
      );
      expect(brokenAgy.instructionState, InstructionLinkState.broken);
      expect(brokenAgy.health, HealthSeverity.error);

      expect(canonicalFile.existsSync(), isTrue);
    });

    test('survives directory-as-CLAUDE.md, and non-UTF-8 Codex config.toml without throwing FileSystemException', () {
      Directory(p.join(agentsDir, 'global')).createSync(recursive: true);
      File(p.join(agentsDir, 'global', 'instructions.md'))
          .writeAsStringSync('# Canonical\n');

      // Directory placed where CLAUDE.md should be.
      Directory(p.join(env.homeDir, '.claude', 'CLAUDE.md'))
          .createSync(recursive: true);

      final codexToml = File(p.join(env.homeDir, '.codex', 'config.toml'))
        ..parent.createSync(recursive: true);
      codexToml.writeAsBytesSync(<int>[0xff, 0xfe, 0x81]);

      final statuses = parser.inspectAll(env: env, agentsDir: agentsDir);
      expect(statuses, hasLength(6));

      final claude = statuses.firstWhere((s) => s.agent == AgentKind.claude);
      expect(claude.instructionState, InstructionLinkState.drifted);
      expect(claude.health, HealthSeverity.warning);
      expect(claude.issues.any((i) => i.contains('CLAUDE.md')), isTrue);

      final codex = statuses.firstWhere((s) => s.agent == AgentKind.codex);
      expect(codex.excludedSkillsCount, 0);
    });
  });
}
