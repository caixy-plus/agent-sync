import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/features/diff/widgets/handoff_card.dart';
import 'package:agent_sync_desktop/features/diff/widgets/unmanaged_skills_card.dart';
import 'package:agent_sync_desktop/features/diff/widgets/unified_diff_panel.dart';
import 'package:agent_sync_desktop/shared/widgets/app_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 1 — F10: Read-Only Unmanaged Skill Discovery', () {
    test('E2E-T1-F10-01: allSkillTargetDirs covers 7 dirs and sync without --adopt leaves unmanaged skills untouched', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f10_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      const parser = AgentTargetParser();
      final targetDirs = parser.allSkillTargetDirs(sandbox.envContext);
      expect(targetDirs.length, 7);
      expect(
        targetDirs,
        equals(<String>[
          p.join(sandbox.homeDir, '.agents', 'skills'),
          p.join(sandbox.homeDir, '.claude', 'skills'),
          p.join(sandbox.homeDir, '.gemini', 'config', 'skills'),
          p.join(sandbox.homeDir, '.codex', 'skills'),
          p.join(sandbox.homeDir, '.cursor', 'skills'),
          p.join(sandbox.homeDir, '.config', 'opencode', 'skills'),
          p.join(sandbox.homeDir, '.gemini', 'antigravity-cli', 'skills'),
        ]),
      );

      final claudeUnmanaged = p.join(sandbox.homeDir, '.claude', 'skills', 'sql-helper');
      final publicUnmanaged = p.join(sandbox.homeDir, '.agents', 'skills', 'docker-helper');
      await writeSkillDir(p.join(sandbox.homeDir, '.claude', 'skills'), 'sql-helper', withScript: true);
      await writeSkillDir(p.join(sandbox.homeDir, '.agents', 'skills'), 'docker-helper');

      final claudeSnapBefore = sandbox.snapshotTree(Directory(claudeUnmanaged));
      final publicSnapBefore = sandbox.snapshotTree(Directory(publicUnmanaged));
      final canonicalSnapBefore = sandbox.snapshotTree(
        Directory(p.join(sandbox.agentsDir, 'skills')),
      );

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      expect(sandbox.snapshotTree(Directory(claudeUnmanaged)), equals(claudeSnapBefore));
      expect(sandbox.snapshotTree(Directory(publicUnmanaged)), equals(publicSnapBefore));
      expect(
        sandbox.snapshotTree(Directory(p.join(sandbox.agentsDir, 'skills'))),
        equals(canonicalSnapBefore),
      );
      expect(
        Directory(p.join(sandbox.agentsDir, 'skills', 'sql-helper')).existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(sandbox.agentsDir, 'skills', 'docker-helper')).existsSync(),
        isFalse,
      );
    });

    test('E2E-T1-F10-02: native-discovery dirs preserve real unmanaged skill folders during sync', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f10_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final nativeDirs = <String>[
        p.join(sandbox.homeDir, '.gemini', 'config', 'skills'),
        p.join(sandbox.homeDir, '.codex', 'skills'),
        p.join(sandbox.homeDir, '.cursor', 'skills'),
        p.join(sandbox.homeDir, '.config', 'opencode', 'skills'),
        p.join(sandbox.homeDir, '.gemini', 'antigravity-cli', 'skills'),
      ];

      final beforeSnaps = <String, Map<String, String>>{};
      for (var i = 0; i < nativeDirs.length; i++) {
        final skillName = 'unmanaged-native-$i';
        final skillDir = await writeSkillDir(nativeDirs[i], skillName);
        beforeSnaps[skillDir.path] = sandbox.snapshotTree(skillDir);
      }

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      for (final entry in beforeSnaps.entries) {
        expect(
          sandbox.snapshotTree(Directory(entry.key)),
          equals(entry.value),
          reason: 'Unmanaged skill ${entry.key} was mutated by sync!',
        );
      }
    });

    test('E2E-T1-F10-03: DiffInspectionService.scanUnmanagedSkills discovers skill with scripts read-only', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f10_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final claudeSkills = p.join(sandbox.homeDir, '.claude', 'skills');
      await writeSkillDir(claudeSkills, 'sql-helper', withScript: true);

      final beforeTree = sandbox.snapshotTree(Directory(sandbox.homeDir));

      const diffService = DiffInspectionService();
      final errors = <DiffAgentError>[];
      final unmanaged = diffService.scanUnmanagedSkills(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
        errorsOut: errors,
      );

      expect(errors, isEmpty);
      final sqlHelper = unmanaged.firstWhere((UnmanagedSkill s) => s.name == 'sql-helper');
      expect(sqlHelper.hasScripts, isTrue);
      expect(sqlHelper.frontmatterValid, isTrue);
      expect(sqlHelper.conflictsWithCanonical, isFalse);

      final afterTree = sandbox.snapshotTree(Directory(sandbox.homeDir));
      expect(afterTree, equals(beforeTree));
    });

    test('E2E-T1-F10-04: real dir vs symlinked managed skill vs excluded skill are cleanly distinguished', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f10_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final claudeSkillsDir = p.join(sandbox.homeDir, '.claude', 'skills');
      await writeSkillDir(claudeSkillsDir, 'local-only-skill');

      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(
        overview.unmanagedSkills.map((UnmanagedSkill s) => s.name),
        equals(<String>['local-only-skill']),
      );

      final managedLink = Link(p.join(claudeSkillsDir, 'code-review'));
      expect(managedLink.existsSync(), isTrue);
      expect(
        FileSystemEntity.typeSync(managedLink.path, followLinks: false),
        FileSystemEntityType.link,
      );

      final agyExcludedPath = p.join(
        sandbox.homeDir,
        '.gemini',
        'config',
        'skills',
        'writing-plans',
      );
      expect(
        FileSystemEntity.typeSync(agyExcludedPath, followLinks: false),
        FileSystemEntityType.notFound,
      );
    });

    testWidgets('E2E-T1-F10-05: doctor, inspectAll, DiffInspectionService, and DiffScreen UnmanagedSkillsCard stay strictly read-only', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late String cursorLocalDir;
      late Map<String, String> beforeAgents;
      late Map<String, String> beforeCursorSkills;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f10_05_');
        final engine = await initAndSync(sandbox, template: TemplateKind.standard);
        final dir = await writeSkillDir(
          p.join(sandbox.homeDir, '.cursor', 'skills'),
          'cursor-local',
        );
        cursorLocalDir = dir.path;

        beforeAgents = sandbox.snapshotTree(Directory(sandbox.agentsDir));
        beforeCursorSkills = sandbox.snapshotTree(
          Directory(p.join(sandbox.homeDir, '.cursor', 'skills')),
        );

        final doctor = await engine.doctor(agentsDir: sandbox.agentsDir);
        expect(doctor.isHealthy, isTrue, reason: doctor.rawOutput);
        final statuses = const AgentTargetParser().inspectAll(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        );
        expect(statuses.length, 5);

        final overview = await const DiffInspectionService().inspect(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        );
        expect(overview.unmanagedSkills.map((s) => s.name), contains('cursor-local'));
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.diff,
      );

      expect(find.byType(DiffScreen), findsOneWidget);
      expect(find.text('cursor-local'), findsNothing);
      await tester.tap(find.text('查看本机技能与规则'));
      await tester.pumpAndSettle();
      expect(find.byType(UnmanagedSkillsCard), findsOneWidget);
      expect(find.text('自动探测到 1 个未纳管新技能（只读检查）'), findsOneWidget);
      expect(find.text('cursor-local'), findsOneWidget);

      final openDirBtn = find.descendant(
        of: find.byType(UnmanagedSkillsCard),
        matching: find.text('打开目录'),
      );
      await tester.ensureVisible(openDirBtn);
      await tester.tap(openDirBtn);
      await pumpUntilSettled(tester);

      expect(
        handle.desktopOpener.openedDirs.any(
          (String d) => p.normalize(d) == p.normalize(cursorLocalDir),
        ),
        isTrue,
      );
      expect(sandbox.snapshotTree(Directory(sandbox.agentsDir)), equals(beforeAgents));
      expect(
        sandbox.snapshotTree(Directory(p.join(sandbox.homeDir, '.cursor', 'skills'))),
        equals(beforeCursorSkills),
      );
    });
  });

  group('Tier 1 — F11: Read-Only Cross-Agent Config Diff', () {
    test('E2E-T1-F11-01: Cursor .mdc marker render-sha256 and source-sha256 match DiffInspectionService clean baseline', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f11_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      const fm = FrontmatterParser();

      final canonicalFile = File(p.join(sandbox.agentsDir, 'rules', 'frontend-ui.md'));
      final canonicalRaw = canonicalFile.readAsStringSync();
      final canonicalRule = fm.parseRule(canonicalRaw, path: canonicalFile.path);

      final mdcFile = File(p.join(sandbox.homeDir, '.cursor', 'rules', 'frontend-ui.mdc'));
      expect(mdcFile.existsSync(), isTrue);
      final mdcRaw = mdcFile.readAsStringSync();
      final mdcParsed = fm.parseRule(mdcRaw, path: mdcFile.path, isCursorMdc: true);

      final expectedRendered = fm.renderCursorMdc(
        canonicalRule,
        canonicalRawContent: canonicalRaw,
      );
      final expectedParsed = fm.parseRule(
        expectedRendered,
        path: mdcFile.path,
        isCursorMdc: true,
      );

      expect(mdcParsed.sourceSha256, PureSha256.stringHex12(canonicalRaw));
      expect(mdcParsed.renderSha256, isNotNull);
      expect(mdcParsed.renderSha256, expectedParsed.renderSha256);
      expect(mdcRaw, equals(expectedRendered));

      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(overview.driftFiles, isEmpty);
    });

    testWidgets('E2E-T1-F11-02: local edit to Cursor .mdc triggers UnifiedDiffPanel diff/hunks and copy-path read-only', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late File mdcFile;
      late Map<String, String> beforeAgents;
      late Map<String, String> beforeMdc;
      installMockClipboard();
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f11_02_');
        await initAndSync(sandbox, template: TemplateKind.standard);
        mdcFile = File(p.join(sandbox.homeDir, '.cursor', 'rules', 'frontend-ui.mdc'));
        final originalMdc = mdcFile.readAsStringSync();
        await mdcFile.writeAsString('$originalMdc\n- Extra local Cursor edit.\n');

        beforeAgents = sandbox.snapshotTree(Directory(sandbox.agentsDir));
        beforeMdc = sandbox.snapshotTree(mdcFile.parent);

        final drifts = const DiffInspectionService().computeConfigDiffs(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        );
        final mdcDrift = drifts.firstWhere(
          (DiffFile d) => p.normalize(d.targetPath) == p.normalize(mdcFile.path),
        );
        expect(mdcDrift.agent, AgentKind.cursor);
        expect(mdcDrift.isLocallyEdited, isTrue);
        expect(mdcDrift.unifiedDiff, contains('+'));
        expect(mdcDrift.unifiedDiff, contains('Extra local Cursor edit'));
        expect(mdcDrift.hunks, isNotEmpty);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.diff,
      );

      expect(find.byType(UnifiedDiffPanel), findsOneWidget);
      expect(find.text('配置漂移文件 (1)'), findsOneWidget);
      expect(find.text('本地有修改'), findsOneWidget);
      expect(find.textContaining('Extra local Cursor edit'), findsOneWidget);

      final copyPathBtn = find.descendant(
        of: find.byType(UnifiedDiffPanel),
        matching: find.text('复制路径'),
      );
      await tester.ensureVisible(copyPathBtn);
      await tester.tap(copyPathBtn);
      await tester.pumpAndSettle();

      expect(find.text('已复制目标文件路径到剪贴板'), findsOneWidget);
      final clip = await tester.runAsync(
        () => Clipboard.getData(Clipboard.kTextPlain),
      );
      expect(p.normalize(clip?.text ?? ''), p.normalize(mdcFile.path));

      expect(sandbox.snapshotTree(Directory(sandbox.agentsDir)), equals(beforeAgents));
      expect(sandbox.snapshotTree(mdcFile.parent), equals(beforeMdc));
    });

    test('E2E-T1-F11-03: editing canonical rule without sync causes DiffInspectionService canonicalNewer drift read-only', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f11_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final canonicalFile = File(p.join(sandbox.agentsDir, 'rules', 'rust.md'));
      await canonicalFile.writeAsString(
        '${canonicalFile.readAsStringSync()}\n- Prefer `Result` over `Option` for I/O.\n',
      );

      final beforeHome = sandbox.snapshotTree(Directory(sandbox.homeDir));

      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      final rustDrifts = overview.driftFiles.where(
        (DiffFile d) => d.targetPath.endsWith('rust.mdc') || d.targetPath.endsWith('rust.md'),
      );
      expect(rustDrifts, isNotEmpty);
      expect(
        rustDrifts.any(
          (DiffFile d) =>
              d.isCanonicalNewer ||
              d.driftKind == DiffDriftKind.staleConsolidated ||
              d.driftKind == DiffDriftKind.contentDrifted,
        ),
        isTrue,
      );
      expect(sandbox.snapshotTree(Directory(sandbox.homeDir)), equals(beforeHome));
    });

    test('E2E-T1-F11-04: DiffInspectionService & AgentTargetParser detect global instruction drift on Codex and Claude read-only', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f11_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final codexAgents = File(p.join(sandbox.homeDir, '.codex', 'AGENTS.md'));
      await Link(codexAgents.path).delete();
      await codexAgents.writeAsString('# Drifted Codex Instructions\n');

      final claudeMd = File(p.join(sandbox.homeDir, '.claude', 'CLAUDE.md'));
      await Link(claudeMd.path).delete();
      await claudeMd.writeAsString('# Drifted Claude Instructions\n');

      final beforeHome = sandbox.snapshotTree(Directory(sandbox.homeDir));

      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(
        overview.driftFiles.any((DiffFile d) => d.agent == AgentKind.codex),
        isTrue,
      );
      expect(
        overview.driftFiles.any((DiffFile d) => d.agent == AgentKind.claude),
        isTrue,
      );

      const parser = AgentTargetParser();
      final codexStatus = parser.inspectAgent(
        AgentKind.codex,
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      final claudeStatus = parser.inspectAgent(
        AgentKind.claude,
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(codexStatus.instructionState, InstructionLinkState.drifted);
      expect(codexStatus.health, HealthSeverity.warning);
      expect(claudeStatus.instructionState, InstructionLinkState.drifted);
      expect(claudeStatus.health, HealthSeverity.warning);

      expect(sandbox.snapshotTree(Directory(sandbox.homeDir)), equals(beforeHome));
    });

    test('E2E-T1-F11-05: AgentTargetParser detects OpenCode plugin drift read-only', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f11_05_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final pluginPath = p.join(
        sandbox.homeDir,
        '.config',
        'opencode',
        'plugins',
        'agents-md-guard.js',
      );
      await Link(pluginPath).delete();
      await File(pluginPath).writeAsString('// tampered plugin\n');

      final beforeHome = sandbox.snapshotTree(Directory(sandbox.homeDir));

      final status = const AgentTargetParser().inspectAgent(
        AgentKind.opencode,
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(status.hookStatus.registered, isFalse);
      expect(status.health, HealthSeverity.warning);
      expect(sandbox.snapshotTree(Directory(sandbox.homeDir)), equals(beforeHome));
    });
  });

  group('Tier 1 — F12: Handoff Prompt Builder & AI Delegation', () {
    test('E2E-T1-F12-01: AgentHandoffPromptBuilder embeds AGENTS_DIR, unmanaged/drifted paths, and delegates via AgentCliLauncher', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f12_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final unmanagedPath = p.join(sandbox.homeDir, '.claude', 'skills', 'sql-helper');
      await writeSkillDir(p.join(sandbox.homeDir, '.claude', 'skills'), 'sql-helper');
      final driftedMdc = p.join(sandbox.homeDir, '.cursor', 'rules', 'frontend-ui.mdc');
      await File(driftedMdc).writeAsString(
        '${File(driftedMdc).readAsStringSync()}\n- drifted line\n',
      );

      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      final built = const AgentHandoffPromptBuilder().build(
        activeProfilePath: sandbox.agentsDir,
        diffOverview: overview,
      );
      expect(built.isZeroDiff, isFalse);
      expect(built.unmanagedSkillCount, 1);
      expect(built.driftFileCount, greaterThanOrEqualTo(1));
      expect(built.prompt, contains(sandbox.agentsDir));
      expect(built.prompt, contains(unmanagedPath));
      expect(built.prompt, contains(driftedMdc));
      expect(built.prompt, contains('agent-sync sync'));
      expect(built.prompt, contains('agent-sync doctor'));

      sandbox.createFakeCliBinary('claude');
      final launcher = createSandboxCliLauncher(sandbox);
      final res = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.claude,
          activeProfilePath: sandbox.agentsDir,
          prompt: built.prompt,
          promptArgMode: PromptArgMode.printFlag,
          inTerminal: false,
        ),
      );
      expect(res.launched, isTrue, reason: res.errorMessage);

      final trace = sandbox.fakeCliTraceFile('claude').readAsStringSync();
      expect(trace, contains('cwd=${resolvedDirPath(sandbox.agentsDir)}'));
      expect(trace, contains('sql-helper'));
      expect(trace, contains('frontend-ui.mdc'));
    });

    test('E2E-T1-F12-02: launching all 4 AI CLIs via AgentCliLauncher passes isolated childEnv and active AGENTS_DIR cwd', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f12_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final expectedCwd = resolvedDirPath(sandbox.agentsDir);
      final launcher = createSandboxCliLauncher(sandbox);

      for (final agent in <AgentKind>[
        AgentKind.agy,
        AgentKind.claude,
        AgentKind.opencode,
        AgentKind.codex,
      ]) {
        sandbox.createFakeCliBinary(agent.cliCommand);
        final res = await launcher.launch(
          CliLaunchRequest(
            agent: agent,
            activeProfilePath: sandbox.agentsDir,
            prompt: 'Verify ${agent.cliCommand} in ${sandbox.agentsDir}',
            inTerminal: false,
          ),
        );
        expect(res.launched, isTrue, reason: res.errorMessage);
        expect(res.environment['HOME'], sandbox.homeDir);
        expect(res.environment['AGENTS_DIR'], sandbox.agentsDir);
        expect(res.environment['AGENTS_NO_NOTIFY'], '1');
        expect(res.environment['AGENTS_NO_SCHEDULE_LOAD'], '1');

        final trace =
            sandbox.fakeCliTraceFile(agent.cliCommand).readAsStringSync();
        expect(trace, contains('cwd=$expectedCwd'));
        expect(trace, contains(sandbox.agentsDir));
      }
    });

    test('E2E-T1-F12-03: 3D budget overflow triggers AgentHandoffPromptBuilder remediation prompt and recovers cleanly', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f12_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final instrFile = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
      final original = instrFile.readAsStringSync();

      final overflowLines = List<String>.generate(205, (int i) => '- Line ${i + 1}');
      await instrFile.writeAsString('${overflowLines.join('\n')}\n');

      final budget = const BudgetCalculator().evaluateWorkspace(sandbox.agentsDir);
      expect(budget.allPassed, isFalse);
      expect(budget.violations, isNotEmpty);

      final checkFail = await engine.checkAll(agentsDir: sandbox.agentsDir);
      expect(checkFail.passed, isFalse);

      final built = const AgentHandoffPromptBuilder().build(
        activeProfilePath: sandbox.agentsDir,
        budgetMetrics: budget,
        focus: HandoffTaskFocus.trim3DBudget,
      );
      expect(built.budgetViolationCount, greaterThan(0));
      expect(built.prompt, contains(sandbox.agentsDir));
      expect(built.prompt, contains('205 lines exceeds 200-line budget'));
      expect(built.prompt, contains('agent-sync sync'));
      expect(built.prompt, contains('agent-sync doctor'));

      sandbox.createFakeCliBinary('agy');
      final launcher = createSandboxCliLauncher(sandbox);
      final launchRes = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.agy,
          activeProfilePath: sandbox.agentsDir,
          prompt: built.prompt,
          inTerminal: false,
        ),
      );
      expect(launchRes.launched, isTrue);

      await instrFile.writeAsString(original);
      final checkPass = await engine.checkAll(agentsDir: sandbox.agentsDir);
      expect(checkPass.passed, isTrue);
      final doctor = await engine.doctor(agentsDir: sandbox.agentsDir);
      expect(doctor.isHealthy, isTrue);
    });

    test('E2E-T1-F12-04: unmanaged skill handoff keeps target untouched before manual merge and syncs cleanly after', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f12_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final unmanagedDir = p.join(sandbox.homeDir, '.claude', 'skills', 'sql-helper');
      await writeSkillDir(p.join(sandbox.homeDir, '.claude', 'skills'), 'sql-helper');

      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      final built = const AgentHandoffPromptBuilder().build(
        activeProfilePath: sandbox.agentsDir,
        diffOverview: overview,
      );

      sandbox.createFakeCliBinary('codex');
      final launcher = createSandboxCliLauncher(sandbox);
      final res = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.codex,
          activeProfilePath: sandbox.agentsDir,
          prompt: built.prompt,
          inTerminal: false,
        ),
      );
      expect(res.launched, isTrue);
      expect(sandbox.fakeCliTraceFile('codex').readAsStringSync(), contains('sql-helper'));

      final syncBefore = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncBefore.isSuccess, isTrue);
      expect(Directory(unmanagedDir).existsSync(), isTrue);
      expect(
        Directory(p.join(sandbox.agentsDir, 'skills', 'sql-helper')).existsSync(),
        isFalse,
      );
    });

    testWidgets('E2E-T1-F12-05: DiffScreen navigates via AppShell, builds preset/note prompt, copies, and delegates to CLI safely', (WidgetTester tester) async {
      late IsolatedSandbox sandbox;
      late String claudeBin;
      installMockClipboard();
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f12_05_');
        await initAndSync(sandbox, template: TemplateKind.standard);
        claudeBin = sandbox.createFakeCliBinary('claude');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final runner = E2ESyncProcessRunner(interceptTerminalCommands: true);
      final launcher = createSandboxCliLauncher(sandbox, processRunner: runner);
      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        processRunner: runner,
        cliLauncher: launcher,
      );
      expect(handle.env.defaultAgentsDir, sandbox.agentsDir);
      expect(handle.env.appDataDir, sandbox.stateDir);
      expect(find.byType(AppShell), findsOneWidget);

      await tester.tap(find.text(AppTab.diff.label));
      await pumpUntilSettled(tester);

      expect(find.byType(DiffScreen), findsOneWidget);
      expect(find.text('技能探测与跨智能体 Diff 检查'), findsOneWidget);
      expect(find.text('5 个智能体配置完全一致'), findsOneWidget);
      expect(find.text('复制提示词'), findsWidgets);
      expect(find.textContaining(sandbox.agentsDir), findsWidgets);

      await tester.ensureVisible(find.text('精简 3D 预算'));
      await tester.tap(find.text('精简 3D 预算'));
      await tester.pumpAndSettle();

      final noteField = find
          .descendant(
            of: find.byType(AiHandoffCard),
            matching: find.byType(TextField),
          )
          .first;
      await tester.ensureVisible(noteField);
      await tester.enterText(noteField, 'Keep custom rust rule intact');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('重新扫描'));
      await tester.tap(find.text('重新扫描'));
      await pumpUntilSettled(tester);

      final cardCopyBtn = find.descendant(
        of: find.byType(AiHandoffCard),
        matching: find.text('复制提示词'),
      );
      await tester.ensureVisible(cardCopyBtn);
      await tester.tap(cardCopyBtn);
      await tester.pumpAndSettle();
      expect(find.text('已复制转交提示词到剪贴板'), findsOneWidget);

      final clip = await tester.runAsync(
        () => Clipboard.getData(Clipboard.kTextPlain),
      );
      expect(clip?.text, contains(sandbox.agentsDir));
      expect(clip?.text, contains('Keep custom rust rule intact'));

      runner.calls.clear();
      final claudeBtn = find.descendant(
        of: find.byType(AiHandoffCard),
        matching: find.text('Claude Code'),
      );
      await tester.ensureVisible(claudeBtn);
      await tester.tap(claudeBtn);
      await pumpUntilSettled(tester);

      expect(runner.calls, hasLength(1));
      final launchCall = runner.calls.single;
      expect(launchCall.cwd, isNotNull);
      expect(resolvedDirPath(launchCall.cwd!), resolvedDirPath(sandbox.agentsDir));
      expect(launchCall.env?['HOME'], sandbox.homeDir);
      expect(launchCall.env?['AGENTS_DIR'], sandbox.agentsDir);
      final invoked = '${launchCall.exe} ${launchCall.args.join(' ')}';
      expect(invoked, contains(claudeBin));
      expect(invoked, contains('Keep custom rust rule intact'));
    });
  });
}
