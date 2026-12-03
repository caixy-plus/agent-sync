import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/core_providers.dart';
import 'package:agent_sync_desktop/features/skills/skills_screen.dart';
import 'package:agent_sync_desktop/features/skills/widgets/hooks_tab.dart';
import 'package:agent_sync_desktop/features/skills/widgets/rules_budget_tab.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 2 — F08: Skills Exclusion Matrix Boundaries', () {
    test('E2E-T2-F08-01: heading aliases antigravity, claude-code, codex-cli, shared, agents, global, * match CLI', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f08_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');
      const rawContent = '# Custom Alias Exclusions\n\n'
          '## antigravity\n'
          '- `code-review`\n\n'
          '## claude-code\n'
          '- `diagnosing-bugs`\n\n'
          '## codex-cli\n'
          '- `harness-reflect`\n\n'
          '## shared\n'
          '- `setup-agents`\n\n'
          '## agents\n'
          '- `update-agents`\n\n'
          '## global\n'
          '- `using-git-worktrees`\n\n'
          '## *\n'
          '- `writing-plans`\n';
      await File(excludePath).writeAsString(rawContent);

      const parser = SkillsExcludeParser();
      expect(
        parser.loadExcludedSkills(rawContent, target: ExclusionTarget.agy),
        containsAll(<String>['code-review', 'using-git-worktrees', 'writing-plans']),
      );
      expect(
        parser.loadExcludedSkills(rawContent, target: ExclusionTarget.claude),
        containsAll(<String>['diagnosing-bugs', 'using-git-worktrees', 'writing-plans']),
      );
      expect(
        parser.loadExcludedSkills(rawContent, target: ExclusionTarget.codex),
        containsAll(<String>['harness-reflect', 'using-git-worktrees', 'writing-plans']),
      );
      expect(
        parser.loadExcludedSkills(rawContent, target: ExclusionTarget.public),
        containsAll(<String>['setup-agents', 'update-agents', 'using-git-worktrees', 'writing-plans']),
      );

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      expect(
        Directory(p.join(sandbox.homeDir, '.gemini', 'config', 'skills', 'code-review'))
            .existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'diagnosing-bugs'))
            .existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(sandbox.homeDir, '.agents', 'skills', 'setup-agents'))
            .existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(sandbox.homeDir, '.agents', 'skills', 'update-agents'))
            .existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'using-git-worktrees'))
            .existsSync(),
        isFalse,
      );
      expect(
        File(p.join(sandbox.homeDir, '.codex', 'config.toml')).readAsStringSync(),
        contains('name = "harness-reflect"'),
      );
    });

    test('E2E-T2-F08-02: multi-target headings and split-on-unexclude preserve remaining targets', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f08_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');
      const rawContent = '# Multi-Target Test\n\n'
          '## agy, claude — team policy\n'
          '- `code-review` — excluded for AGY & Claude\n\n'
          '## codex/public (legacy)\n'
          '- `setup-agents` -- skip shared\n';
      await File(excludePath).writeAsString(rawContent);

      const parser = SkillsExcludeParser();
      final doc = parser.parse(rawContent);
      expect(doc.excludedSkillsFor(ExclusionTarget.agy), contains('code-review'));
      expect(doc.excludedSkillsFor(ExclusionTarget.claude), contains('code-review'));
      expect(doc.excludedSkillsFor(ExclusionTarget.codex), contains('setup-agents'));
      expect(doc.excludedSkillsFor(ExclusionTarget.public), contains('setup-agents'));

      final syncRes1 = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes1.isSuccess, isTrue, reason: syncRes1.combinedOutput);
      expect(
        Directory(p.join(sandbox.homeDir, '.gemini', 'config', 'skills', 'code-review'))
            .existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'code-review'))
            .existsSync(),
        isFalse,
      );

      final splitDoc = parser.setSkillExclusion(
        doc,
        skillName: 'code-review',
        target: ExclusionTarget.claude,
        excluded: false,
      );
      parser.writeFile(excludePath, splitDoc);
      final syncRes2 = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes2.isSuccess, isTrue, reason: syncRes2.combinedOutput);

      expect(
        Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'code-review'))
            .existsSync(),
        isTrue,
      );
      expect(
        Directory(p.join(sandbox.homeDir, '.gemini', 'config', 'skills', 'code-review'))
            .existsSync(),
        isFalse,
      );
    });

    test('E2E-T2-F08-03: CRLF, inline # comments, backticks, and plain names parse identically and format LF', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f08_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');
      final crlf = '\r\n';
      final crlfContent = '# CRLF Header$crlf'
          '> Quote line$crlf$crlf'
          '## claude$crlf'
          '- `code-review` # inline comment$crlf'
          '* diagnosing-bugs -- dash reason # comment$crlf'
          'setup-agents # bare skill name$crlf'
          '  <!-- commented out -->$crlf'
          'not a valid skill line$crlf';
      await File(excludePath).writeAsString(crlfContent);

      const parser = SkillsExcludeParser();
      final parsed = parser.loadExcludedSkills(
        crlfContent,
        target: ExclusionTarget.claude,
      );
      expect(
        parsed,
        equals(<String>{'code-review', 'diagnosing-bugs', 'setup-agents'}),
      );

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);
      for (final sk in parsed) {
        expect(
          Directory(p.join(sandbox.homeDir, '.claude', 'skills', sk)).existsSync(),
          isFalse,
        );
      }

      final doc = parser.parse(crlfContent);
      final formatted = parser.format(doc);
      expect(formatted.contains('\r'), isFalse);
      expect(formatted, contains('# inline comment'));
      expect(formatted, contains('<!-- commented out -->'));
    });

    testWidgets(
      'E2E-T2-F08-04: user-authored AGY skills.json is never overwritten and SkillsExclusionTab handles discard, empty search, and sync.lock',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late File skillsJson;
        late String excludePath;
        const userJsonContent = '{\n'
            '  "customFlag": true,\n'
            '  "exclude": [\n'
            '    "user-custom-skill"\n'
            '  ]\n'
            '}\n';
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f08_04_');
          final engine = await initAndSync(sandbox, template: TemplateKind.standard);
          skillsJson = File(
            p.join(sandbox.homeDir, '.gemini', 'config', 'skills.json'),
          );
          await skillsJson.writeAsString(userJsonContent);

          const parser = SkillsExcludeParser();
          excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');
          final doc = parser.parseFile(excludePath);
          final updated = parser.setSkillExclusion(
            doc,
            skillName: 'code-review',
            target: ExclusionTarget.agy,
            excluded: true,
            reason: 'Skip in AGY',
          );
          parser.writeFile(excludePath, updated);

          final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
          expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        expect(skillsJson.readAsStringSync(), equals(userJsonContent));
        expect(
          Directory(p.join(sandbox.homeDir, '.gemini', 'config', 'skills', 'code-review'))
              .existsSync(),
          isFalse,
        );

        final fastEngine = CliEngineAdapter(
          env: sandbox.envContext,
          processRunner: E2ESyncProcessRunner(),
          lockFactory: (String dir) => SyncLock(
            agentsDir: dir,
            maxAttempts: 2,
            retryDelay: const Duration(milliseconds: 50),
          ),
        );
        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.skills,
          initialSkillsSubTab: 0,
          extraOverrides: <Override>[
            agentSyncEngineProvider.overrideWithValue(fastEngine),
          ],
        );
        expect(find.byType(SkillsScreen), findsOneWidget);

        final excludeBefore = File(excludePath).readAsStringSync();
        await tester.tap(find.byTooltip('AGY').first);
        await tester.pumpAndSettle();
        expect(find.text('放弃修改'), findsOneWidget);
        expect(find.text('保存并立即同步'), findsOneWidget);

        await tester.tap(find.text('放弃修改'));
        await tester.pumpAndSettle();
        expect(find.text('放弃修改'), findsNothing);
        expect(File(excludePath).readAsStringSync(), excludeBefore);

        // Search with zero matches renders '没有匹配的技能条目'.
        await tester.enterText(find.byType(TextField).first, 'no-such-skill-xyz');
        await tester.pumpAndSettle();
        expect(find.text('没有匹配的技能条目'), findsOneWidget);

        await tester.enterText(find.byType(TextField).first, '');
        await tester.pumpAndSettle();

        // Hold sync.lock and tap '保存并立即同步' -> surfaces lock ErrorBanner + '重试同步'.
        await tester.tap(find.byTooltip('Claude Code').first);
        await tester.pumpAndSettle();
        final lockDir = Directory(p.join(sandbox.agentsDir, '.generated', 'sync.lock'))
          ..createSync(recursive: true);

        await tester.tap(find.text('保存并立即同步'));
        await pumpUntilSettled(tester);

        expect(find.byType(ErrorBanner), findsOneWidget);
        expect(find.text('同步锁被占用 (sync.lock)'), findsOneWidget);
        expect(find.text('重试同步'), findsOneWidget);

        lockDir.deleteSync(recursive: true);
        await tester.tap(find.text('重试同步'));
        await pumpUntilSettled(tester);
        expect(find.text('同步锁被占用 (sync.lock)'), findsNothing);
      },
    );

    testWidgets(
      'E2E-T2-F08-05: missing skills-exclude.md, legacy Codex TOML migration, and orphan rule badge',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late File codexToml;
        late File excludeFile;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f08_05_');
          final engine = await initAndSync(sandbox, template: TemplateKind.standard);
          excludeFile = File(p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md'));
          await excludeFile.delete();

          const parser = SkillsExcludeParser();
          final emptyDoc = parser.parseFile(excludeFile.path);
          expect(emptyDoc.sections, isEmpty);
          expect(emptyDoc.excludedSkillsFor(ExclusionTarget.agy), isEmpty);

          codexToml = File(p.join(sandbox.homeDir, '.codex', 'config.toml'));
          await codexToml.parent.create(recursive: true);
          await codexToml.writeAsString(
            'approval_policy = "on-request"\n\n'
            '# BEGIN managed-by: ~/.agent-config/scripts/sync-agent-links.sh (skills-exclude)\n'
            '[[skills.config]]\n'
            'name = "old-skill"\n'
            'enabled = false\n'
            '# END managed-by: ~/.agent-config/scripts/sync-agent-links.sh (skills-exclude)\n',
          );

          final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
          expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

          await excludeFile.writeAsString('## agy\n- `ghost-orphan-skill` — removed\n');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final afterToml = codexToml.readAsStringSync();
        expect(afterToml, contains('approval_policy = "on-request"'));
        expect(afterToml, isNot(contains('old-skill')));

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.skills,
          initialSkillsSubTab: 0,
        );
        await tester.enterText(find.byType(TextField).first, 'ghost-orphan-skill');
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(ListView),
            matching: find.text('ghost-orphan-skill'),
          ),
          findsOneWidget,
        );
        expect(find.text('仅规则记录'), findsOneWidget);
      },
    );
  });

  group('Tier 2 — F09: Rules, Subagents & Hooks Boundaries', () {
    testWidgets(
      'E2E-T2-F09-01: missing frontmatter, missing trigger, and invalid trigger fail parseRule, checkAll, and RulesBudgetTab',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f09_01_');
          final engine = await initAndSync(sandbox, template: TemplateKind.standard);
          final rulesDir = p.join(sandbox.agentsDir, 'rules');
          const fm = FrontmatterParser();

          final noFm = File(p.join(rulesDir, 'no-fm.md'));
          await noFm.writeAsString('# Missing frontmatter\n');
          expect(
            fm.parseRule(noFm.readAsStringSync(), path: noFm.path).validationErrors,
            isNotEmpty,
          );
          expect((await engine.checkAll(agentsDir: sandbox.agentsDir)).passed, isFalse);
          await noFm.delete();

          final noTrig = File(p.join(rulesDir, 'no-trig.md'));
          await noTrig.writeAsString('---\ndescription: Missing trigger\n---\n\nBody.\n');
          expect(
            fm.parseRule(noTrig.readAsStringSync(), path: noTrig.path).validationErrors,
            isNotEmpty,
          );
          expect((await engine.checkAll(agentsDir: sandbox.agentsDir)).passed, isFalse);
          await noTrig.delete();

          final badTrig = File(p.join(rulesDir, 'bad-trig.md'));
          await badTrig.writeAsString('---\ntrigger: on_demand\n---\n\nBody.\n');
          final badParsed = fm.parseRule(badTrig.readAsStringSync(), path: badTrig.path);
          expect(badParsed.isValid, isFalse);
          expect(badParsed.validationErrors.first, contains('invalid frontmatter trigger'));
          expect((await engine.checkAll(agentsDir: sandbox.agentsDir)).passed, isFalse);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.skills,
          initialSkillsSubTab: 1,
        );
        expect(find.byType(RulesBudgetTab), findsOneWidget);
        expect(find.text('YAML 错误'), findsOneWidget);
        expect(find.text('unknown'), findsOneWidget);
      },
    );

    test('E2E-T2-F09-02: glob without paths and model_decision without description fail; CSV globs pass', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f09_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final rulesDir = p.join(sandbox.agentsDir, 'rules');
      const fm = FrontmatterParser();

      final globNoPaths = File(p.join(rulesDir, 'glob-empty.md'));
      await globNoPaths.writeAsString('---\ntrigger: glob\n---\n\nBody.\n');
      expect(
        fm.parseRule(globNoPaths.readAsStringSync(), path: globNoPaths.path).isValid,
        isFalse,
      );
      expect((await engine.checkAll(agentsDir: sandbox.agentsDir)).passed, isFalse);
      await globNoPaths.delete();

      final modelNoDesc = File(p.join(rulesDir, 'model-empty.md'));
      await modelNoDesc.writeAsString('---\ntrigger: model_decision\n---\n\nBody.\n');
      expect(
        fm.parseRule(modelNoDesc.readAsStringSync(), path: modelNoDesc.path).isValid,
        isFalse,
      );
      expect((await engine.checkAll(agentsDir: sandbox.agentsDir)).passed, isFalse);
      await modelNoDesc.delete();

      final csvGlob = File(p.join(rulesDir, 'csv-glob.md'));
      await csvGlob.writeAsString(
        '---\n'
        'trigger: glob\n'
        'paths: ["*.dart", "pubspec.yaml"]\n'
        'description: Dart files\n'
        '---\n\n'
        '# Dart rule\n',
      );
      final parsedCsv = fm.parseRule(csvGlob.readAsStringSync(), path: csvGlob.path);
      expect(parsedCsv.isValid, isTrue);
      expect(parsedCsv.globs, equals(<String>['*.dart', 'pubspec.yaml']));
      expect((await engine.checkAll(agentsDir: sandbox.agentsDir)).passed, isTrue);
    });

    testWidgets(
      'E2E-T2-F09-03: rule byte cap BVA — 24000 bytes passes, 24001 bytes fails and flags RulesBudgetTab',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f09_03_');
          final engine = await initAndSync(sandbox, template: TemplateKind.standard);
          final ruleFile = File(p.join(sandbox.agentsDir, 'rules', 'bva-rule.md'));
          const header = '---\ntrigger: always_on\n---\n\n';
          final headerBytes = utf8.encode(header).length;

          final exact24k = '$header${'a' * (24000 - headerBytes)}';
          expect(utf8.encode(exact24k).length, 24000);
          await ruleFile.writeAsString(exact24k);

          const fm = FrontmatterParser();
          const calc = BudgetCalculator();
          expect(fm.parseRule(exact24k, path: ruleFile.path).isValid, isTrue);
          expect(
            calc.evaluateWorkspace(
              sandbox.agentsDir,
              includeConsolidatedIfPresent: false,
            ).allPassed,
            isTrue,
          );
          expect((await engine.checkAll(agentsDir: sandbox.agentsDir)).passed, isTrue);

          final over24k = '$header${'a' * (24001 - headerBytes)}';
          expect(utf8.encode(over24k).length, 24001);
          await ruleFile.writeAsString(over24k);

          expect(fm.parseRule(over24k, path: ruleFile.path).isValid, isFalse);
          expect(
            calc.evaluateWorkspace(
              sandbox.agentsDir,
              includeConsolidatedIfPresent: false,
            ).allPassed,
            isFalse,
          );
          expect((await engine.checkAll(agentsDir: sandbox.agentsDir)).passed, isFalse);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.skills,
          initialSkillsSubTab: 1,
        );
        expect(find.byType(RulesBudgetTab), findsOneWidget);
        expect(find.text('超出预算'), findsOneWidget);
        expect(find.text('YAML 错误'), findsOneWidget);
      },
    );

    test('E2E-T2-F09-04: rules/ and agents/ ignore README.md, dotfiles, *.bak-*, and *.conflict-*', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f09_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final rulesDir = p.join(sandbox.agentsDir, 'rules');
      final agentsSubdir = p.join(sandbox.agentsDir, 'agents');

      for (final name in <String>[
        'README.md',
        '.hidden.md',
        'tool-guidance.md.bak-20260101',
        'rust.md.conflict-20260101',
      ]) {
        await File(p.join(rulesDir, name)).writeAsString('# ignored\n');
        await File(p.join(agentsSubdir, name)).writeAsString('# ignored\n');
      }

      const fm = FrontmatterParser();
      expect(fm.loadRulesDir(rulesDir).length, 3);
      expect(fm.loadSubagentsDir(agentsSubdir).length, 3);
      expect(const BudgetCalculator().evaluateWorkspace(sandbox.agentsDir).ruleFiles.length, 3);

      final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);
      expect(
        File(p.join(sandbox.homeDir, '.gemini', 'config', 'rules', 'README.md'))
            .existsSync(),
        isFalse,
      );
      expect(
        File(p.join(sandbox.homeDir, '.claude', 'agents', '.hidden.md')).existsSync(),
        isFalse,
      );
    });

    testWidgets(
      'E2E-T2-F09-05: corrupt hook JSON, missing hook, dangling OpenCode plugin, and non-exec skill script fail inspection & HooksTab',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f09_05_');
          final engine = await initAndSync(sandbox, template: TemplateKind.standard);
          await File(p.join(sandbox.homeDir, '.claude', 'settings.json'))
              .writeAsString('{invalid json');
          await File(p.join(sandbox.homeDir, '.codex', 'hooks.json'))
              .writeAsString('{"hooks": {"Stop": []}}');
          final openCodePlugin = Link(
            p.join(sandbox.homeDir, '.config', 'opencode', 'plugins', 'agents-md-guard.js'),
          );
          await openCodePlugin.delete();
          await openCodePlugin.create(p.join(sandbox.rootDir, 'nonexistent.js'));

          final statuses = const AgentTargetParser().inspectAll(
            env: sandbox.envContext,
            agentsDir: sandbox.agentsDir,
          );
          final claude = statuses.firstWhere((AgentTargetStatus s) => s.agent == AgentKind.claude);
          final codex = statuses.firstWhere((AgentTargetStatus s) => s.agent == AgentKind.codex);
          final opencode = statuses.firstWhere((AgentTargetStatus s) => s.agent == AgentKind.opencode);

          expect(claude.hookStatus.registered, isFalse);
          expect(claude.hookStatus.error, contains('Invalid JSON'));
          expect(codex.hookStatus.registered, isFalse);
          expect(opencode.hookStatus.registered, isFalse);

          if (!Platform.isWindows) {
            await writeSkillDir(
              p.join(sandbox.agentsDir, 'skills'),
              'nonexec-skill',
              withScript: true,
              executableScript: false,
            );
            final skills = const FrontmatterParser().loadSkillsDir(
              p.join(sandbox.agentsDir, 'skills'),
            );
            final badSkill = skills.firstWhere((SkillItem s) => s.name == 'nonexec-skill');
            expect(badSkill.frontmatterValid, isFalse);
            expect(badSkill.validationErrors.first, contains('not executable'));

            final check = await engine.checkAll(agentsDir: sandbox.agentsDir);
            expect(check.passed, isFalse);
            expect(check.skillsResult?.passed, isFalse);
          }
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.skills,
          initialSkillsSubTab: 3,
        );
        expect(find.byType(HooksTab), findsOneWidget);
        expect(find.text('3 个待修复'), findsOneWidget);
        expect(find.text('缺失'), findsNWidgets(3));
        expect(find.text('立即修复同步'), findsOneWidget);
      },
    );
  });
}
