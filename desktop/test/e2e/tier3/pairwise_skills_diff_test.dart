import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/diff/diff_controller.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/features/diff/widgets/handoff_card.dart';
import 'package:agent_sync_desktop/features/diff/widgets/unmanaged_skills_card.dart';
import 'package:agent_sync_desktop/features/diff/widgets/unified_diff_panel.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/budget_health_card.dart';
import 'package:agent_sync_desktop/features/skills/skills_screen.dart';
import 'package:agent_sync_desktop/features/skills/widgets/rules_budget_tab.dart';
import 'package:agent_sync_desktop/features/skills/widgets/skills_exclusion_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 3 Part 2: Skills, Rules, Diff & Handoff (PW-07..PW-12)', () {
    testWidgets(
      'E2E-T3-PW-07 [F8 x F2]: SkillsExclusionTab save & sync updates skills.json/config.toml and OverviewScreen counts',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw07_');
          await initAndSync(sandbox, template: TemplateKind.standard);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.skills,
        );
        expect(find.byType(SkillsScreen), findsOneWidget);
        expect(find.byType(SkillsExclusionTab), findsOneWidget);

        // Exclude code-review for AGY, then filter/search to diagnosing-bugs and exclude for Codex.
        final searchField = find.widgetWithText(TextField, '搜索技能名称或排除原因...');
        await tester.enterText(searchField, 'code-review');
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('AGY').first);
        await tester.pumpAndSettle();

        await tester.enterText(searchField, 'diagnosing-bugs');
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Codex').first);
        await tester.pumpAndSettle();

        expect(find.text('保存并立即同步'), findsOneWidget);
        await tester.tap(find.text('保存并立即同步'));
        await pumpUntilSettled(tester);

        final agyJson = jsonDecode(
          File(p.join(sandbox.homeDir, '.gemini', 'config', 'skills.json')).readAsStringSync(),
        ) as Map<String, dynamic>;
        final agyExcl = (agyJson['exclude'] as List<dynamic>).cast<String>();
        expect(agyExcl, containsAll(<String>['writing-plans', 'executing-plans', 'code-review']));

        final codexToml = File(
          p.join(sandbox.homeDir, '.codex', 'config.toml'),
        ).readAsStringSync();
        expect(codexToml, contains('name = "diagnosing-bugs"'));
        expect(codexToml, contains('enabled = false'));

        // Navigate to OverviewScreen and verify live 5-agent summary updates.
        await tester.tap(find.text(AppTab.overview.label));
        await pumpUntilSettled(tester);
        expect(find.byType(OverviewScreen), findsOneWidget);

        const targetParser = AgentTargetParser();
        final statuses = targetParser.inspectAll(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        );
        final agy = statuses.firstWhere((AgentTargetStatus s) => s.agent == AgentKind.agy);
        final codex = statuses.firstWhere((AgentTargetStatus s) => s.agent == AgentKind.codex);
        expect(agy.excludedSkillsCount, 3);
        expect(agy.skillsCount, 11);
        expect(codex.excludedSkillsCount, 1);

        // Returning to Skills tab preserves visible search text matching searchQuery.
        await tester.tap(find.text(AppTab.skills.label));
        await pumpUntilSettled(tester);
        final restoredSearch = tester.widget<EditableText>(
          find.descendant(
            of: find.widgetWithText(TextField, '搜索技能名称或排除原因...'),
            matching: find.byType(EditableText),
          ),
        );
        expect(restoredSearch.controller.text, 'diagnosing-bugs');
      },
    );

    testWidgets(
      'E2E-T3-PW-08 [F8 x F10]: public exclusion vs unmanaged skill surfaces in DiffScreen & AppShell badge without adopting',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late Directory unmanagedDir;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw08_');
          await initAndSync(sandbox, template: TemplateKind.standard);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.skills,
        );

        final searchField = find.widgetWithText(TextField, '搜索技能名称或排除原因...');
        await tester.enterText(searchField, 'code-review');
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Public (~/.agents/skills)').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('保存并立即同步'));
        await pumpUntilSettled(tester);

        await tester.runAsync(() async {
          unmanagedDir = await writeSkillDir(
            p.join(sandbox.homeDir, '.claude', 'skills'),
            'local-sql-helper',
          );
        });

        await tester.tap(find.text(AppTab.diff.label));
        await pumpUntilSettled(tester);
        await tester.tap(find.text('重新扫描'));
        await pumpUntilSettled(tester);

        expect(find.byType(DiffScreen), findsOneWidget);
        await tester.tap(find.text('查看本机技能与规则'));
        await tester.pumpAndSettle();
        expect(find.byType(UnmanagedSkillsCard), findsOneWidget);
        expect(find.text('local-sql-helper'), findsOneWidget);
        expect(
          handle.container.read(workspaceControllerProvider).diffBadgeCount,
          0,
        );

        expect(
          Directory(p.join(sandbox.homeDir, '.agents', 'skills', 'code-review')).existsSync(),
          isFalse,
        );
        expect(
          FileSystemEntity.typeSync(
            p.join(sandbox.homeDir, '.claude', 'skills', 'code-review'),
            followLinks: false,
          ),
          FileSystemEntityType.link,
        );

        await tester.runAsync(
          () => CliEngineAdapter(env: sandbox.envContext).sync(agentsDir: sandbox.agentsDir),
        );
        expect(
          Directory(p.join(sandbox.agentsDir, 'skills', 'local-sql-helper')).existsSync(),
          isFalse,
        );
        expect(unmanagedDir.existsSync(), isTrue);
      },
    );

    testWidgets(
      'E2E-T3-PW-09 [F9 x F3]: exceeding 200 lines or 24000 rule bytes flips BudgetHealthCard, RulesBudgetTab, and Tray to error',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw09_');
          await initAndSync(sandbox, template: TemplateKind.standard);

          final instrFile = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
          final lines = List<String>.generate(201, (int i) => 'line ${i + 1}');
          instrFile.writeAsStringSync('${lines.join('\n')}\n');

          final oversizedRule = File(p.join(sandbox.agentsDir, 'rules', 'oversized.md'));
          final payload = List<String>.filled(
            600,
            'rule line padding 0123456789abcdef0123456789',
          ).join('\n');
          oversizedRule.writeAsStringSync(
            '---\n'
            'trigger: always_on\n'
            'description: Oversized rule\n'
            '---\n\n'
            '$payload\n',
          );
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(tester, sandbox: sandbox);
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(find.byType(BudgetHealthCard), findsOneWidget);

        final snap = handle.container.read(workspaceControllerProvider);
        expect(snap.overallHealth, HealthSeverity.error);
        expect(snap.budgetMetrics?.overallStatus, BudgetStatus.error);
        expect(snap.budgetMetrics?.primaryFile?.lines, 201);
        expect(handle.coordinator.status, TrayHealthStatus.error);
        expect(handle.trayBridge.lastIconPath, 'assets/icons/tray_error.${Platform.isMacOS ? 'pdf' : 'ico'}');

        // Navigate into Skills -> RulesBudgetTab to inspect oversized.md violation.
        await tester.tap(find.text(AppTab.skills.label));
        await pumpUntilSettled(tester);
        await tester.tap(find.textContaining('全局指令 & Rules'));
        await tester.pumpAndSettle();
        expect(find.byType(RulesBudgetTab), findsOneWidget);
        expect(find.text('oversized.md'), findsOneWidget);

        final checkReport = await tester.runAsync(
          () => CliEngineAdapter(env: sandbox.envContext).checkAll(agentsDir: sandbox.agentsDir),
        );
        expect(checkReport!.passed, isFalse);
        expect(checkReport.instructionAndRuleResult.passed, isFalse);
      },
    );

    testWidgets(
      'E2E-T3-PW-10 [F9 x F11]: modifying rendered ~/.cursor/rules/*.mdc shows drift in DiffScreen while rules/*.md stays SSOT',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String canonicalPath;
        late String canonicalRaw;
        late String targetMdcPath;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw10_');
          await initAndSync(sandbox, template: TemplateKind.standard);

          canonicalPath = p.join(sandbox.agentsDir, 'rules', 'frontend-ui.md');
          canonicalRaw = File(canonicalPath).readAsStringSync();
          targetMdcPath = p.join(
            sandbox.homeDir,
            '.cursor',
            'rules',
            'frontend-ui.mdc',
          );
          final originalMdc = File(targetMdcPath).readAsStringSync();
          expect(
            const FrontmatterParser()
                .parseRule(originalMdc, path: targetMdcPath, isCursorMdc: true)
                .sourceSha256,
            PureSha256.stringHex12(canonicalRaw),
          );
          File(targetMdcPath).writeAsStringSync('$originalMdc\n# Local Cursor override\n');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.diff,
        );
        expect(find.byType(DiffScreen), findsOneWidget);
        expect(find.byType(UnifiedDiffPanel), findsOneWidget);
        expect(
          handle.container.read(workspaceControllerProvider).diffBadgeCount,
          greaterThanOrEqualTo(1),
        );
        expect(find.textContaining('frontend-ui.mdc'), findsWidgets);
        expect(find.textContaining('Local Cursor override'), findsWidgets);

        await tester.tap(find.text(AppTab.skills.label));
        await pumpUntilSettled(tester);
        await tester.tap(find.textContaining('全局指令 & Rules'));
        await tester.pumpAndSettle();
        expect(find.byType(RulesBudgetTab), findsOneWidget);
        expect(find.text('frontend-ui.md'), findsOneWidget);
        expect(File(canonicalPath).readAsStringSync(), canonicalRaw);
      },
    );

    testWidgets(
      'E2E-T3-PW-11 [F10 x F12]: DiffScreen unmanaged skills populate AiHandoffCard read-only without mutating filesystem',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late Directory claudeSkill;
        late Directory codexSkill;
        late Map<String, String> preSnap;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw11_');
          await initAndSync(sandbox, template: TemplateKind.minimal);
          claudeSkill = await writeSkillDir(
            p.join(sandbox.homeDir, '.claude', 'skills'),
            'sql-helper',
          );
          codexSkill = await writeSkillDir(
            p.join(sandbox.homeDir, '.codex', 'skills'),
            'rust-lint',
          );
          preSnap = sandbox.snapshotTree(Directory(sandbox.homeDir));
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.diff,
        );

        await tester.tap(find.text('查看本机技能与规则'));
        await tester.pumpAndSettle();
        expect(find.byType(UnmanagedSkillsCard), findsOneWidget);
        expect(find.byType(AiHandoffCard), findsOneWidget);
        expect(find.text('sql-helper'), findsOneWidget);
        expect(find.text('rust-lint'), findsOneWidget);

        await tester.tap(find.text('重新扫描'));
        await pumpUntilSettled(tester);

        final snapshot = handle.container.read(workspaceControllerProvider);
        final prompt = handle.container
            .read(diffControllerProvider.notifier)
            .effectivePrompt(snapshot);
        expect(prompt, contains(p.normalize(claudeSkill.path)));
        expect(prompt, contains(p.normalize(codexSkill.path)));
        expect(prompt, contains('agent-sync sync'));
        expect(prompt, contains('agent-sync doctor'));

        final postSnap = sandbox.snapshotTree(Directory(sandbox.homeDir));
        expect(postSnap, equals(preSnap));
      },
    );

    testWidgets(
      'E2E-T3-PW-12 [F11 x F12]: UnifiedDiffPanel + AiHandoffCard launches CLI and resets DiffController on profile switch',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String mdcPath;
        late AgentProfile otherProfile;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw12_');
          final manager = ProfileManager(
            env: sandbox.envContext,
            engine: CliEngineAdapter(env: sandbox.envContext),
          );
          await manager.createFromBuiltInTemplate(
            name: 'default',
            template: TemplateKind.standard,
            targetPath: sandbox.agentsDir,
            setActive: true,
          );
          otherProfile = await manager.createFromBuiltInTemplate(
            name: 'other-prof',
            template: TemplateKind.minimal,
            targetPath: p.join(sandbox.rootDir, 'profiles', 'other-prof'),
          );
          await manager.dispose();

          mdcPath = p.join(sandbox.homeDir, '.cursor', 'rules', 'frontend-ui.mdc');
          File(mdcPath).writeAsStringSync('${File(mdcPath).readAsStringSync()}\nDrifted line.\n');
          sandbox.createFakeCliBinary('claude');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final runner = E2ESyncProcessRunner(interceptTerminalCommands: true);
        final launcher = createSandboxCliLauncher(sandbox, processRunner: runner);
        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.diff,
          processRunner: runner,
          cliLauncher: launcher,
        );

        expect(find.byType(UnifiedDiffPanel), findsOneWidget);
        expect(find.byType(AiHandoffCard), findsOneWidget);
        expect(find.textContaining('frontend-ui.mdc'), findsWidgets);

        final diffCtrl = handle.container.read(diffControllerProvider.notifier);
        diffCtrl.selectDrift('drift-ui');
        diffCtrl.setSearchQuery('frontend');
        diffCtrl.setCustomNote('Focus on frontend-ui.mdc');

        final launchBtn = find.descendant(
          of: find.byType(AiHandoffCard),
          matching: find.text('Claude Code'),
        );
        await tester.ensureVisible(launchBtn);
        await tester.tap(launchBtn);
        await pumpUntilSettled(tester);

        expect(
          runner.calls.any(
            (call) =>
                call.args.any((String a) => a.contains(p.normalize(sandbox.agentsDir))) &&
                call.args.any((String a) => a.contains('claude')) &&
                call.args.any((String a) => a.contains('frontend-ui.mdc')),
          ),
          isTrue,
        );

        // Switching profiles must reset stale DiffController prompt/drift/search state.
        diffCtrl.setEditedPrompt('stale prompt from default');
        await handle.container
            .read(workspaceControllerProvider.notifier)
            .switchProfile(otherProfile.id);
        await pumpUntilSettled(tester);

        final resetDiff = handle.container.read(diffControllerProvider);
        expect(resetDiff.editedPrompt, isNull);
        expect(resetDiff.selectedDriftId, isNull);
        expect(resetDiff.searchQuery, isEmpty);
        expect(resetDiff.customNote, isEmpty);
        expect(resetDiff.lastError, isNull);
      },
    );
  });
}
