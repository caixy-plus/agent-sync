import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/features/diff/diff_controller.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/features/diff/widgets/handoff_card.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 2 — F10: Unmanaged Skill Discovery Boundaries', () {
    test('E2E-T2-F10-01: ignores README.md, dotfiles, *.bak-*, *.conflict-*, and folders lacking SKILL.md', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f10_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final publicSkills = p.join(sandbox.homeDir, '.agents', 'skills');

      await File(p.join(publicSkills, 'README.md')).writeAsString('# readme\n');
      await writeSkillDir(publicSkills, '.hidden-skill');
      await writeSkillDir(publicSkills, 'foo.bak-20260101');
      await writeSkillDir(publicSkills, 'bar.conflict-20260101');
      await Directory(p.join(publicSkills, 'empty-folder')).create(recursive: true);

      final canonicalSkills = p.join(sandbox.agentsDir, 'skills');
      await File(p.join(canonicalSkills, 'README.md')).writeAsString('# readme\n');
      await writeSkillDir(canonicalSkills, '.hidden-skill');
      await writeSkillDir(canonicalSkills, 'foo.bak-20260101');
      await writeSkillDir(canonicalSkills, 'bar.conflict-20260101');
      await Directory(p.join(canonicalSkills, 'empty-folder')).create(recursive: true);

      const parser = AgentTargetParser();
      expect(parser.countSharedPublicSkills(sandbox.envContext), 14);
      expect(
        const FrontmatterParser().loadSkillsDir(canonicalSkills).length,
        14,
      );
      expect(
        const DiffInspectionService().scanUnmanagedSkills(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        ),
        isEmpty,
      );
    });

    test('E2E-T2-F10-02: dangling symlinks in target skill dirs are tolerated by DiffInspectionService and preserved when outside the managed source', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f10_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final claudeDangling = Link(p.join(sandbox.homeDir, '.claude', 'skills', 'dangling-a'));
      final codexDangling = Link(p.join(sandbox.homeDir, '.codex', 'skills', 'dangling-b'));
      await claudeDangling.parent.create(recursive: true);
      await codexDangling.parent.create(recursive: true);
      await claudeDangling.create(p.join(sandbox.rootDir, 'missing-target-a'));
      await codexDangling.create(p.join(sandbox.rootDir, 'missing-target-b'));

      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(overview.unmanagedSkills, isEmpty);

      final statuses = const AgentTargetParser().inspectAll(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(statuses.length, 5);

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);
      expect(
        FileSystemEntity.typeSync(claudeDangling.path, followLinks: false),
        FileSystemEntityType.link,
      );
      expect(
        FileSystemEntity.typeSync(codexDangling.path, followLinks: false),
        FileSystemEntityType.link,
      );
    });

    testWidgets('E2E-T2-F10-03: unreadable target skill dir does not abort DiffInspectionService scan and surfaces ErrorBanner on DiffScreen', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late Directory cursorSkills;
      late bool isNonRootPosix;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f10_03_');
        await initAndSync(sandbox, template: TemplateKind.standard);
        cursorSkills = Directory(p.join(sandbox.homeDir, '.cursor', 'skills'));
        await cursorSkills.create(recursive: true);
        await writeSkillDir(p.join(sandbox.homeDir, '.claude', 'skills'), 'healthy-unmanaged');

        isNonRootPosix = !Platform.isWindows &&
            Process.runSync('id', <String>['-u']).stdout.toString().trim() != '0';
        if (!Platform.isWindows) {
          Process.runSync('chmod', <String>['000', cursorSkills.path]);
        }
      });
      addTearDown(() => tester.runAsync(() async {
            if (!Platform.isWindows && cursorSkills.existsSync()) {
              Process.runSync('chmod', <String>['755', cursorSkills.path]);
            }
            await sandbox.verifyHostUntouchedAndDispose();
          }));

      final overview = await tester.runAsync(
        () => const DiffInspectionService().inspect(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        ),
      );
      expect(
        overview!.unmanagedSkills.map((UnmanagedSkill s) => s.name),
        contains('healthy-unmanaged'),
      );
      if (isNonRootPosix) {
        expect(
          overview.agentErrors.any((DiffAgentError e) => e.scope == 'skills:cursor'),
          isTrue,
        );
      }

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.diff,
      );
      expect(find.byType(DiffScreen), findsOneWidget);
      expect(find.text('healthy-unmanaged'), findsNothing);
      await tester.tap(find.text('查看本机技能与规则'));
      await tester.pumpAndSettle();
      expect(find.text('healthy-unmanaged'), findsOneWidget);
      if (isNonRootPosix) {
        expect(find.byType(ErrorBanner), findsOneWidget);
        expect(find.text('部分目录或文件只读探测异常 (1)'), findsOneWidget);
      }
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['755', cursorSkills.path]);
      }
      expect(sandbox.snapshotTree(Directory(sandbox.homeDir)), isNotEmpty);
    });

    test('E2E-T2-F10-04: non-existent target skill dirs are skipped cleanly by DiffInspectionService', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f10_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      const parser = AgentTargetParser();
      final dirs = parser.allSkillTargetDirs(sandbox.envContext);

      expect(
        Directory(p.join(sandbox.homeDir, '.gemini', 'antigravity-cli', 'skills'))
            .existsSync(),
        isFalse,
      );

      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(overview.agentErrors, isEmpty);
      expect(parser.inspectAll(env: sandbox.envContext, agentsDir: sandbox.agentsDir).length, 5);
      for (final d in dirs) {
        expect(const FrontmatterParser().loadSkillsDir(d), isA<List<SkillItem>>());
      }
    });

    testWidgets('E2E-T2-F10-05: real dir colliding with canonical skill name flags conflict read-only on DiffScreen without overwriting SSOT', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late CliEngineAdapter engine;
      late File canonicalCodeReview;
      late Map<String, String> canonicalSnapBefore;
      late Map<String, String> beforeCollisionSnap;
      late String claudeCodeReview;
      late DiffOverview overview;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f10_05_');
        engine = await initAndSync(sandbox, template: TemplateKind.standard);
        canonicalCodeReview = File(
          p.join(sandbox.agentsDir, 'skills', 'code-review', 'SKILL.md'),
        );
        canonicalSnapBefore = sandbox.snapshotTree(canonicalCodeReview.parent);

        claudeCodeReview = p.join(sandbox.homeDir, '.claude', 'skills', 'code-review');
        await Link(claudeCodeReview).delete();
        await writeSkillDir(
          p.join(sandbox.homeDir, '.claude', 'skills'),
          'code-review',
          description: 'Use when overriding locally in Claude.',
        );

        beforeCollisionSnap = sandbox.snapshotTree(Directory(claudeCodeReview));
        overview = await const DiffInspectionService().inspect(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        );
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final collision = overview.unmanagedSkills.firstWhere(
        (UnmanagedSkill s) => s.name == 'code-review',
      );
      expect(collision.conflictsWithCanonical, isTrue);
      expect(
        sandbox.snapshotTree(Directory(claudeCodeReview)),
        equals(beforeCollisionSnap),
      );

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.diff,
      );
      expect(find.text('SSOT 同名冲突'), findsOneWidget);
      expect(find.textContaining('一键归并'), findsNothing);
      expect(find.textContaining('--adopt'), findsNothing);

      late EngineResult syncRes;
      await tester.runAsync(() async {
        syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      });
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);
      expect(
        sandbox.snapshotTree(canonicalCodeReview.parent),
        equals(canonicalSnapBefore),
      );
      final backupDirs = Directory(p.join(sandbox.homeDir, '.claude', 'skills'))
          .listSync(followLinks: false)
          .where((FileSystemEntity e) => p.basename(e.path).startsWith('code-review.bak-'))
          .toList();
      expect(backupDirs, isEmpty);
      expect(sandbox.snapshotTree(Directory(claudeCodeReview)), equals(beforeCollisionSnap));
    });
  });

  group('Tier 2 — F11: Cross-Agent Config Diff Boundaries', () {
    test('E2E-T2-F11-01: zero-drift baseline has all 5 agents healthy and empty DiffOverview', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f11_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final before = sandbox.snapshotTree(Directory(sandbox.rootDir));

      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(overview.isClean, isTrue);
      expect(overview.driftFiles, isEmpty);
      expect(overview.unmanagedSkills, isEmpty);

      final statuses = const AgentTargetParser().inspectAll(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(statuses.every((AgentTargetStatus s) => s.health == HealthSeverity.healthy), isTrue);
      expect(sandbox.snapshotTree(Directory(sandbox.rootDir)), equals(before));
    });

    testWidgets('E2E-T2-F11-02: missing target .mdc and broken instruction symlink are detected read-only by DiffInspectionService and UnifiedDiffPanel', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late Map<String, String> before;
      late DiffOverview overview;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f11_02_');
        await initAndSync(sandbox, template: TemplateKind.standard);
        final mdcFile = File(p.join(sandbox.homeDir, '.cursor', 'rules', 'frontend-ui.mdc'));
        await mdcFile.delete();

        final codexLink = Link(p.join(sandbox.homeDir, '.codex', 'AGENTS.md'));
        await codexLink.delete();
        await codexLink.create(p.join(sandbox.rootDir, 'deleted-instructions.md'));

        before = sandbox.snapshotTree(Directory(sandbox.homeDir));
        overview = await const DiffInspectionService().inspect(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        );
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(
        overview.driftFiles.any(
          (DiffFile d) =>
              d.agent == AgentKind.cursor &&
              d.driftKind == DiffDriftKind.missingTarget,
        ),
        isTrue,
      );
      expect(
        overview.driftFiles.any(
          (DiffFile d) =>
              d.agent == AgentKind.codex &&
              d.driftKind == DiffDriftKind.brokenSymlink,
        ),
        isTrue,
      );

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.diff,
      );
      expect(find.text('配置漂移文件 (2)'), findsOneWidget);
      expect(find.text('目标缺失'), findsOneWidget);
      expect(find.text('软链损坏'), findsOneWidget);
      expect(find.text('只读对比 · 不自动修改'), findsOneWidget);
      expect(sandbox.snapshotTree(Directory(sandbox.homeDir)), equals(before));
    });

    test('E2E-T2-F11-03: unmanaged .mdc without marker and tampered SHA marker parse and inspect safely', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f11_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      const fm = FrontmatterParser();

      final unmanagedMdc = File(p.join(sandbox.homeDir, '.cursor', 'rules', 'custom.mdc'));
      await unmanagedMdc.writeAsString(
        '---\n'
        'description: Custom unmanaged cursor rule\n'
        'alwaysApply: true\n'
        '---\n\n'
        'Do not crash parser.\n',
      );
      final parsedUnmanaged = fm.parseRule(
        unmanagedMdc.readAsStringSync(),
        path: unmanagedMdc.path,
        isCursorMdc: true,
      );
      expect(parsedUnmanaged.renderSha256, isNull);
      expect(parsedUnmanaged.sourceSha256, isNull);
      expect(parsedUnmanaged.trigger, RuleTrigger.alwaysOn);

      final tamperedMdc = File(p.join(sandbox.homeDir, '.cursor', 'rules', 'rust.mdc'));
      await tamperedMdc.writeAsString(
        tamperedMdc.readAsStringSync().replaceFirst(
              RegExp(r'source-sha256: [0-9a-f]{12}'),
              'source-sha256: deadbeef0000',
            ),
      );
      final parsedTampered = fm.parseRule(
        tamperedMdc.readAsStringSync(),
        path: tamperedMdc.path,
        isCursorMdc: true,
      );
      expect(parsedTampered.sourceSha256, 'deadbeef0000');

      final drifts = const DiffInspectionService().computeConfigDiffs(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(drifts, isNotEmpty);
    });

    testWidgets('E2E-T2-F11-04: non-UTF-8 binary bytes in target instruction file surface ErrorBanner & empty-drift notice on DiffScreen', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late DiffOverview overview;
      const binaryPayload = <int>[0xFF, 0xFE, 0x00, 0x80, 0xC3, 0x28];
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f11_04_');
        await initAndSync(sandbox, template: TemplateKind.standard);
        final cursorAgents = File(p.join(sandbox.homeDir, '.cursor', 'AGENTS.md'));
        await Link(cursorAgents.path).delete();
        await cursorAgents.writeAsBytes(binaryPayload);

        overview = await const DiffInspectionService().inspect(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        );
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(
        overview.agentErrors.any((DiffAgentError e) => e.scope == 'diff:cursor:instruction:primary'),
        isTrue,
      );
      final status = const AgentTargetParser().inspectAgent(
        AgentKind.cursor,
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(status.instructionState, InstructionLinkState.drifted);
      expect(status.health, HealthSeverity.warning);
      expect(PureSha256.hex12(binaryPayload).length, 12);

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.diff,
      );
      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(find.text('部分目录或文件只读探测异常 (1)'), findsOneWidget);
      expect(find.text('未检测到文件内容漂移'), findsOneWidget);
    });

    test('E2E-T2-F11-05: 0-rule workspace links Codex and OpenCode directly to global/instructions.md read-only', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f11_05_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final initRes = await engine.initConfig(
        targetDir: sandbox.agentsDir,
        template: TemplateKind.minimal,
      );
      expect(initRes.isSuccess, isTrue, reason: initRes.combinedOutput);

      await File(p.join(sandbox.agentsDir, 'rules', 'tool-guidance.md')).delete();
      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      final before = sandbox.snapshotTree(Directory(sandbox.rootDir));
      const parser = AgentTargetParser();
      final codex = parser.inspectAgent(
        AgentKind.codex,
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      final opencode = parser.inspectAgent(
        AgentKind.opencode,
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );

      expect(codex.rulesConsolidated, isFalse);
      expect(codex.instructionState, InstructionLinkState.linked);
      expect(opencode.rulesConsolidated, isFalse);
      expect(opencode.instructionState, InstructionLinkState.linked);
      expect(
        const DiffInspectionService().computeConfigDiffs(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        ),
        isEmpty,
      );
      expect(sandbox.snapshotTree(Directory(sandbox.rootDir)), equals(before));
    });
  });

  group('Tier 2 — F12: Handoff Prompt & AI Delegation Boundaries', () {
    test('E2E-T2-F12-01: clean workspace AgentHandoffPromptBuilder sets isZeroDiff=true without dangling bullets', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f12_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      final result = const AgentHandoffPromptBuilder().build(
        activeProfilePath: sandbox.agentsDir,
        diffOverview: overview,
      );

      expect(result.isZeroDiff, isTrue);
      expect(result.unmanagedSkillCount, 0);
      expect(result.driftFileCount, 0);
      expect(result.budgetViolationCount, 0);
      expect(result.prompt, contains(sandbox.agentsDir));
      expect(result.prompt, isNot(contains('null')));
      expect(result.prompt, isNot(contains('- \n')));
      expect(result.prompt, isNot(contains(': ,')));
    });

    test('E2E-T2-F12-02: missing or non-executable AI CLI binary fails cleanly via AgentCliLauncher without mutating workspace', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f12_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final before = sandbox.snapshotTree(Directory(sandbox.agentsDir));
      final launcher = createSandboxCliLauncher(sandbox);

      final missingRes = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.claude,
          activeProfilePath: sandbox.agentsDir,
          inTerminal: false,
        ),
      );
      expect(missingRes.launched, isFalse);
      expect(missingRes.errorMessage, contains('not found'));

      if (!Platform.isWindows) {
        final nonExec = File(p.join(sandbox.binDir, 'claude'));
        await nonExec.writeAsString('#!/bin/sh\necho hi\n');
        Process.runSync('chmod', <String>['644', nonExec.path]);
        final nonExecRes = await launcher.launch(
          CliLaunchRequest(
            agent: AgentKind.claude,
            activeProfilePath: sandbox.agentsDir,
            inTerminal: false,
          ),
        );
        expect(nonExecRes.launched, isFalse);
      }

      expect(sandbox.fakeCliTraceFile('claude').existsSync(), isFalse);
      expect(sandbox.snapshotTree(Directory(sandbox.agentsDir)), equals(before));
    });

    test('E2E-T2-F12-03: AGENTS_DIR with spaces and parentheses works across CLI sync and AgentCliLauncher', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f12_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final spacedAgentsDir = p.join(sandbox.rootDir, 'team config (v2)');
      final engine = CliEngineAdapter(env: sandbox.envContext);
      final initRes = await engine.initConfig(
        targetDir: spacedAgentsDir,
        template: TemplateKind.minimal,
      );
      expect(initRes.isSuccess, isTrue, reason: initRes.combinedOutput);

      final syncRes = await engine.sync(agentsDir: spacedAgentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      sandbox.createFakeCliBinary('opencode');
      final launcher = createSandboxCliLauncher(sandbox);
      final res = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.opencode,
          activeProfilePath: spacedAgentsDir,
          prompt: 'Inspect $spacedAgentsDir',
          inTerminal: false,
        ),
      );
      expect(res.launched, isTrue);
      final trace = sandbox.fakeCliTraceFile('opencode').readAsStringSync();
      expect(trace, contains('team config (v2)'));
    });

    test('E2E-T2-F12-04: handoff prompt and childEnv stay isolated from real host home and secrets', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f12_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);
      final childEnv = sandbox.envContext.childEnv(agentsDir: sandbox.agentsDir);
      expect(childEnv['HOME'], sandbox.homeDir);
      if (sandbox.realHomeDir != null && sandbox.realHomeDir != sandbox.homeDir) {
        expect(childEnv['HOME'], isNot(equals(sandbox.realHomeDir)));
        expect(childEnv['AGENTS_DIR']!.startsWith(sandbox.realHomeDir!), isFalse);
      }

      final overview = await const DiffInspectionService().inspect(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      final prompt = const AgentHandoffPromptBuilder()
          .build(activeProfilePath: sandbox.agentsDir, diffOverview: overview)
          .prompt;
      expect(prompt, contains(sandbox.agentsDir));
      if (sandbox.realHomeDir != null) {
        expect(prompt, isNot(contains(sandbox.realHomeDir!)));
      }
    });

    testWidgets('E2E-T2-F12-05: DiffScreen renders clean state, supports prompt reset, unavailable CLI SnackBar->Settings, and launch error banner', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f12_05_');
        await initAndSync(sandbox, template: TemplateKind.standard);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.diff,
      );

      expect(tester.takeException(), isNull);
      expect(handle.env.defaultAgentsDir, sandbox.agentsDir);
      expect(find.byType(DiffScreen), findsOneWidget);
      expect(find.text('5 个智能体配置完全一致'), findsOneWidget);
      expect(find.textContaining(sandbox.agentsDir), findsWidgets);

      final ruleText = File(p.join(sandbox.agentsDir, 'rules', 'rust.md')).readAsStringSync();
      final fmBody = ruleText.split('---')[1];
      final yamlNode = loadYaml(fmBody);
      expect(yamlNode, isA<YamlMap>());

      // Edit prompt TextField and verify '恢复生成内容' restores generated prompt.
      await tester.enterText(find.byType(TextField).last, 'manual edit');
      await tester.pumpAndSettle();
      expect(find.text('恢复生成内容'), findsOneWidget);

      await tester.tap(find.text('恢复生成内容'));
      await tester.pumpAndSettle();
      expect(find.text('恢复生成内容'), findsNothing);
      expect(find.textContaining(sandbox.agentsDir), findsWidgets);

      // Failed launch sets ErrorBanner('操作未完成').
      await handle.container
          .read(diffControllerProvider.notifier)
          .launchHandoff(AgentKind.claude);
      await tester.pumpAndSettle();
      expect(find.text('操作未完成'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();

      // Tapping unavailable CLI button in AiHandoffCard shows SnackBar with '去配置' -> SettingsScreen.
      final claudeBtn = find.descendant(
        of: find.byType(AiHandoffCard),
        matching: find.text('Claude Code'),
      );
      await tester.ensureVisible(claudeBtn);
      await tester.tap(claudeBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('未检测到 claude CLI'), findsOneWidget);
      expect(find.text('去配置'), findsOneWidget);
      await tester.tap(find.text('去配置'));
      await pumpUntilSettled(tester);

      expect(find.byType(SettingsScreen), findsOneWidget);
    });
  });
}
