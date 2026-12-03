import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/features/skills/skills_screen.dart';
import 'package:agent_sync_desktop/features/skills/widgets/hooks_tab.dart';
import 'package:agent_sync_desktop/features/skills/widgets/rules_budget_tab.dart';
import 'package:agent_sync_desktop/features/skills/widgets/subagents_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 1 — F08: Skills Exclusion Matrix', () {
    test('E2E-T1-F08-01: ## all excludes skill from all 5 agent targets', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f08_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      const parser = SkillsExcludeParser();
      final excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');

      final doc = parser.parseFile(excludePath);
      final updated = parser.setSkillExclusion(
        doc,
        skillName: 'code-review',
        target: ExclusionTarget.all,
        excluded: true,
        reason: 'Temporarily disabled everywhere',
      );
      parser.writeFile(excludePath, updated);

      expect(
        parser.loadExcludedSkills(
          File(excludePath).readAsStringSync(),
          target: ExclusionTarget.public,
        ),
        contains('code-review'),
      );

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      expect(
        Directory(p.join(sandbox.homeDir, '.agents', 'skills', 'code-review'))
            .existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'code-review'))
            .existsSync(),
        isFalse,
      );
      expect(
        Directory(
          p.join(sandbox.homeDir, '.gemini', 'config', 'skills', 'code-review'),
        ).existsSync(),
        isFalse,
      );

      final skillsJson = File(
        p.join(sandbox.homeDir, '.gemini', 'config', 'skills.json'),
      );
      expect(skillsJson.existsSync(), isTrue);
      final decodedJson =
          jsonDecode(skillsJson.readAsStringSync()) as Map<String, dynamic>;
      final agyExcl = (decodedJson['exclude'] as List<dynamic>).cast<String>();
      expect(agyExcl, contains('code-review'));

      final codexToml = File(p.join(sandbox.homeDir, '.codex', 'config.toml'));
      expect(codexToml.existsSync(), isTrue);
      expect(codexToml.readAsStringSync(), contains('name = "code-review"'));
      expect(codexToml.readAsStringSync(), contains('enabled = false'));

      expect(
        File(p.join(sandbox.agentsDir, 'skills', 'code-review', 'SKILL.md'))
            .existsSync(),
        isTrue,
      );
    });

    test('E2E-T1-F08-02: ## agy updates AGY skills links and skills.json only', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f08_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      const parser = SkillsExcludeParser();
      final excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');

      final doc = parser.parseFile(excludePath);
      final updated = parser.setSkillExclusion(
        doc,
        skillName: 'diagnosing-bugs',
        target: ExclusionTarget.agy,
        excluded: true,
        reason: 'AGY uses internal debugger',
      );
      parser.writeFile(excludePath, updated);

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      expect(
        Directory(
          p.join(
            sandbox.homeDir,
            '.gemini',
            'config',
            'skills',
            'diagnosing-bugs',
          ),
        ).existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'diagnosing-bugs'))
            .existsSync(),
        isTrue,
      );
      expect(
        Directory(p.join(sandbox.homeDir, '.agents', 'skills', 'diagnosing-bugs'))
            .existsSync(),
        isTrue,
      );

      final skillsJson = File(
        p.join(sandbox.homeDir, '.gemini', 'config', 'skills.json'),
      );
      final decoded =
          jsonDecode(skillsJson.readAsStringSync()) as Map<String, dynamic>;
      final excluded = (decoded['exclude'] as List<dynamic>).cast<String>();
      expect(
        excluded,
        containsAll(<String>['writing-plans', 'executing-plans', 'diagnosing-bugs']),
      );

      final agyStatus = const AgentTargetParser().inspectAgent(
        AgentKind.agy,
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(agyStatus.excludedSkillsCount, 3);
    });

    test('E2E-T1-F08-03: ## claude excludes skill from Claude Code only', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f08_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      const parser = SkillsExcludeParser();
      final excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');

      final doc = parser.parseFile(excludePath);
      final updated = parser.setSkillExclusion(
        doc,
        skillName: 'using-git-worktrees',
        target: ExclusionTarget.claude,
        excluded: true,
        reason: 'Claude uses native worktree flag',
      );
      parser.writeFile(excludePath, updated);

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      expect(
        Directory(
          p.join(sandbox.homeDir, '.claude', 'skills', 'using-git-worktrees'),
        ).existsSync(),
        isFalse,
      );
      expect(
        Directory(
          p.join(
            sandbox.homeDir,
            '.gemini',
            'config',
            'skills',
            'using-git-worktrees',
          ),
        ).existsSync(),
        isTrue,
      );
      expect(
        Directory(
          p.join(sandbox.homeDir, '.agents', 'skills', 'using-git-worktrees'),
        ).existsSync(),
        isTrue,
      );

      final claudeStatus = const AgentTargetParser().inspectAgent(
        AgentKind.claude,
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(claudeStatus.excludedSkillsCount, 1);
      expect(claudeStatus.skillsCount, 13);
    });

    test('E2E-T1-F08-04: ## codex writes managed config.toml block with 0600 mode', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f08_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final codexConfig = File(p.join(sandbox.homeDir, '.codex', 'config.toml'));
      expect(codexConfig.existsSync(), isFalse);

      const parser = SkillsExcludeParser();
      final excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');
      final doc = parser.parseFile(excludePath);
      final updated = parser.setSkillExclusion(
        doc,
        skillName: 'harness-reflect',
        target: ExclusionTarget.codex,
        excluded: true,
        reason: 'Skip heavy reflect in Codex',
      );
      parser.writeFile(excludePath, updated);

      final syncRes1 = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes1.isSuccess, isTrue, reason: syncRes1.combinedOutput);
      expect(codexConfig.existsSync(), isTrue);
      if (!Platform.isWindows) {
        expect(codexConfig.statSync().mode & 0x1FF, 0x180);
      }

      await codexConfig.writeAsString(
        'model = "gpt-5-codex"\n\n${codexConfig.readAsStringSync()}',
      );
      final syncRes2 = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes2.isSuccess, isTrue, reason: syncRes2.combinedOutput);

      final rawToml = codexConfig.readAsStringSync();
      expect(rawToml, contains('model = "gpt-5-codex"'));
      expect(rawToml, contains('# BEGIN managed-by: agent-sync (skills-exclude)'));
      expect(rawToml, contains('[[skills.config]]'));
      expect(rawToml, contains('name = "harness-reflect"'));
      expect(rawToml, contains('enabled = false'));
      expect(rawToml, contains('# END managed-by: agent-sync (skills-exclude)'));

      if (!Platform.isWindows) {
        final perm = codexConfig.statSync().mode & 0x1FF;
        expect(perm, 0x180);
      }

      final codexStatus = const AgentTargetParser().inspectAgent(
        AgentKind.codex,
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(codexStatus.excludedSkillsCount, 1);
    });

    testWidgets('E2E-T1-F08-05: SkillsScreen filters, toggles ## public, edits reason, saves & syncs preserving comments', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f08_05_');
        await initAndSync(sandbox, template: TemplateKind.standard);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.skills,
        initialSkillsSubTab: 0,
      );
      expect(find.byType(SkillsScreen), findsOneWidget);

      await tester.ensureVisible(find.textContaining('含排除项'));
      await tester.tap(find.textContaining('含排除项'));
      await tester.pumpAndSettle();
      expect(find.text('writing-plans'), findsOneWidget);
      expect(find.text('setup-agents'), findsNothing);

      await tester.ensureVisible(find.textContaining('全平台启用'));
      await tester.tap(find.textContaining('全平台启用'));
      await tester.pumpAndSettle();
      expect(find.text('agent-config-ops'), findsOneWidget);
      expect(find.text('writing-plans'), findsNothing);

      await tester.ensureVisible(find.textContaining('全部 ('));
      await tester.tap(find.textContaining('全部 ('));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'setup-agents');
      await tester.pumpAndSettle();

      final setupRow = find.byKey(const ValueKey<String>('setup-agents'));
      expect(setupRow, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: setupRow,
          matching: find.byTooltip('Public (~/.agents/skills)'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: setupRow,
          matching: find.text('添加排除原因备注...'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(of: setupRow, matching: find.byType(TextField)),
        'Manual bootstrap only',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: setupRow, matching: find.byIcon(Icons.check)),
      );
      await tester.pumpAndSettle();

      expect(find.text('有 1 项排除规则修改尚未同步至各智能体'), findsOneWidget);
      await tester.ensureVisible(find.text('保存并立即同步'));
      await tester.tap(find.text('保存并立即同步'));
      await pumpUntilSettled(tester);

      final excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');
      final written = File(excludePath).readAsStringSync();
      expect(written, contains('# Skill Exclusions (Per-Agent)'));
      expect(written, contains('<!-- - `some-skill-name` — optional reason -->'));
      expect(written, contains('- `setup-agents` — Manual bootstrap only'));

      expect(
        Directory(p.join(sandbox.homeDir, '.agents', 'skills', 'setup-agents'))
            .existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'setup-agents'))
            .existsSync(),
        isTrue,
      );
      expect(
        Directory(
          p.join(sandbox.homeDir, '.gemini', 'config', 'skills', 'setup-agents'),
        ).existsSync(),
        isTrue,
      );
      expect(
        const AgentTargetParser().countSharedPublicSkills(sandbox.envContext),
        13,
      );
    });
  });

  group('Tier 1 — F09: Rules (3D Budget), Subagents & Hooks', () {
    test('E2E-T1-F09-01: all 4 rule triggers parse, pass checkAll, and render across agents', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f09_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final rulesDir = p.join(sandbox.agentsDir, 'rules');

      await File(p.join(rulesDir, 'arch-model.md')).writeAsString(
        '---\n'
        'trigger: model_decision\n'
        'description: Apply when designing database schemas.\n'
        '---\n\n'
        '# Architecture Guidance\n\n'
        'Use explicit foreign keys.\n',
      );
      await File(p.join(rulesDir, 'release-manual.md')).writeAsString(
        '---\n'
        'trigger: manual\n'
        '---\n\n'
        '# Manual Release Rule\n\n'
        'Verify changelog before tagging.\n',
      );

      const fm = FrontmatterParser();
      final rules = fm.loadRulesDir(rulesDir);
      expect(rules.length, 5);
      expect(rules.every((RuleFile r) => r.isValid), isTrue);
      expect(
        rules.map((RuleFile r) => r.trigger).toSet(),
        containsAll(<RuleTrigger>{
          RuleTrigger.alwaysOn,
          RuleTrigger.glob,
          RuleTrigger.modelDecision,
          RuleTrigger.manual,
        }),
      );

      final check = await engine.checkAll(agentsDir: sandbox.agentsDir);
      expect(check.passed, isTrue, reason: check.allViolations.join('\n'));

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      expect(
        File(p.join(sandbox.homeDir, '.gemini', 'config', 'rules', 'arch-model.md'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(p.join(sandbox.homeDir, '.gemini', 'config', 'rules', 'release-manual.md'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(p.join(sandbox.homeDir, '.claude', 'rules', 'tool-guidance.md'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(p.join(sandbox.homeDir, '.claude', 'rules', 'arch-model.md'))
            .existsSync(),
        isFalse,
      );
      expect(
        File(p.join(sandbox.homeDir, '.claude', 'rules', 'release-manual.md'))
            .existsSync(),
        isFalse,
      );

      final cursorManual = File(
        p.join(sandbox.homeDir, '.cursor', 'rules', 'release-manual.mdc'),
      );
      expect(cursorManual.existsSync(), isTrue);
      final parsedCursor = fm.parseRule(
        cursorManual.readAsStringSync(),
        path: cursorManual.path,
        isCursorMdc: true,
      );
      expect(parsedCursor.trigger, RuleTrigger.manual);
      expect(parsedCursor.alwaysApply, isFalse);

      final consolidated = File(
        p.join(sandbox.agentsDir, '.generated', 'AGENTS.consolidated.md'),
      );
      expect(consolidated.existsSync(), isTrue);
      final consolidatedText = consolidated.readAsStringSync();
      expect(consolidatedText, contains('arch-model'));
      expect(consolidatedText, contains('release-manual'));
    });

    test('E2E-T1-F09-02: BudgetCalculator and checkAll enforce 3D and 24000-byte rule budgets', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f09_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      const calc = BudgetCalculator();

      final initialBudget = calc.evaluateWorkspace(
        sandbox.agentsDir,
        includeConsolidatedIfPresent: false,
      );
      expect(initialBudget.allPassed, isTrue);
      expect(initialBudget.overallStatus, BudgetStatus.healthy);
      expect(initialBudget.ruleFiles.length, 3);
      for (final item in initialBudget.ruleFiles) {
        expect(item.maxBytes, 24000);
        expect(item.status, BudgetStatus.healthy);
      }

      final check = await engine.checkAll(agentsDir: sandbox.agentsDir);
      expect(check.passed, isTrue, reason: check.allViolations.join('\n'));
    });

    test('E2E-T1-F09-03: checkAll runs check, check-skills, and check-links cleanly on standard template', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f09_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final check = await engine.checkAll(agentsDir: sandbox.agentsDir);

      expect(check.passed, isTrue, reason: check.allViolations.join('\n'));
      expect(check.instructionAndRuleResult.passed, isTrue);
      expect(check.skillsResult, isNotNull);
      expect(check.skillsResult!.passed, isTrue);
      expect(check.linksResult, isNotNull);
      expect(check.linksResult!.passed, isTrue);

      final skills = const FrontmatterParser().loadSkillsDir(
        p.join(sandbox.agentsDir, 'skills'),
      );
      expect(skills.length, 14);
      expect(skills.every((SkillItem s) => s.frontmatterValid), isTrue);
    });

    test('E2E-T1-F09-04: subagent tool mapping produces exact AGY and Claude Code tools', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f09_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final customSubagent = File(p.join(sandbox.agentsDir, 'agents', 'full-helper.md'));
      await customSubagent.writeAsString(
        '---\n'
        'name: full-helper\n'
        'description: Use when testing all canonical subagent tool mappings.\n'
        'tools: [read, shell, web, edit]\n'
        '---\n\n'
        'Assist cleanly.\n',
      );

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      const fm = FrontmatterParser();
      final subagents = fm.loadSubagentsDir(p.join(sandbox.agentsDir, 'agents'));
      expect(subagents.length, 4);

      final fullHelper = subagents.firstWhere((SubagentFile s) => s.name == 'full-helper');
      expect(
        fullHelper.mappedAgyTools,
        equals(<String>[
          'read_file',
          'run_command',
          'manage_task',
          'search_web',
          'edit_file',
          'write_file',
        ]),
      );
      expect(
        fullHelper.mappedClaudeTools,
        equals(<String>[
          'Read',
          'Grep',
          'Glob',
          'Bash',
          'WebSearch',
          'WebFetch',
          'Edit',
          'Write',
          'MultiEdit',
        ]),
      );

      final agyRendered = File(
        p.join(
          sandbox.homeDir,
          '.gemini',
          'config',
          'plugins',
          'agent-config-subagents',
          'agents',
          'full-helper.md',
        ),
      );
      final claudeRendered = File(
        p.join(sandbox.homeDir, '.claude', 'agents', 'full-helper.md'),
      );
      expect(agyRendered.existsSync(), isTrue);
      expect(claudeRendered.existsSync(), isTrue);
      expect(
        agyRendered.readAsStringSync(),
        contains('tools: [read_file, run_command, manage_task, search_web, edit_file, write_file]'),
      );
      expect(
        claudeRendered.readAsStringSync(),
        contains('tools: Read, Grep, Glob, Bash, WebSearch, WebFetch, Edit, Write, MultiEdit'),
      );
      final agyYaml = loadYaml(agyRendered.readAsStringSync().split('---')[1]) as YamlMap;
      expect(agyYaml['subagent'], isTrue);
      expect(agyYaml['mainAgent'], isFalse);
    });

    testWidgets('E2E-T1-F09-05: 5-agent hooks register cleanly and SkillsScreen renders all 4 segmented tabs', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f09_05_');
        await initAndSync(sandbox, template: TemplateKind.standard);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final statuses = const AgentTargetParser().inspectAll(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      expect(statuses.length, 5);
      for (final status in statuses) {
        expect(
          status.hookStatus.registered,
          isTrue,
          reason: '${status.agent.name} hook not registered: ${status.hookStatus.error}',
        );
        expect(status.hookStatus.events, isNotEmpty);
        expect(status.health, HealthSeverity.healthy);
      }

      if (!Platform.isWindows) {
        final claudeSettings = File(p.join(sandbox.homeDir, '.claude', 'settings.json'));
        expect(claudeSettings.existsSync(), isTrue);
        expect(claudeSettings.statSync().mode & 0x1FF, 0x180);
      }

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.skills,
      );
      expect(find.byType(SkillsScreen), findsOneWidget);
      expect(find.text('Skills 排除规则与内容校验'), findsOneWidget);
      expect(find.text('Skills 排除矩阵 (14)'), findsOneWidget);
      expect(find.text('全局指令 & Rules (3D 预算)'), findsOneWidget);
      expect(find.text('Subagents (3)'), findsOneWidget);
      expect(find.text('Hooks (5)'), findsOneWidget);

      await tester.ensureVisible(find.text('全局指令 & Rules (3D 预算)'));
      await tester.tap(find.text('全局指令 & Rules (3D 预算)'));
      await pumpUntilSettled(tester);
      expect(find.byType(RulesBudgetTab), findsOneWidget);
      expect(find.text('3D 预算全部达标'), findsOneWidget);
      expect(find.text('tool-guidance.md'), findsOneWidget);

      await tester.ensureVisible(find.text('Subagents (3)'));
      await tester.tap(find.text('Subagents (3)'));
      await pumpUntilSettled(tester);
      expect(find.byType(SubagentsTab), findsOneWidget);
      expect(find.text('diff-auditor.md'), findsOneWidget);
      expect(find.text('分发目标: AGY · Claude'), findsWidgets);

      await tester.ensureVisible(find.text('Hooks (5)'));
      await tester.tap(find.text('Hooks (5)'));
      await pumpUntilSettled(tester);
      expect(find.byType(HooksTab), findsOneWidget);
      expect(find.text('5 个智能体均已挂载'), findsOneWidget);
    });
  });
}
