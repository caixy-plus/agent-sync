import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/features/backup/backup_screen.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/features/diff/widgets/handoff_card.dart';
import 'package:agent_sync_desktop/features/diff/widgets/unmanaged_skills_card.dart';
import 'package:agent_sync_desktop/features/diff/widgets/unified_diff_panel.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/agent_status_grid.dart';
import 'package:agent_sync_desktop/features/overview/widgets/budget_health_card.dart';
import 'package:agent_sync_desktop/features/overview/widgets/doctor_report_drawer.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/features/settings/widgets/live_logs_card.dart';
import 'package:agent_sync_desktop/features/skills/skills_screen.dart';
import 'package:agent_sync_desktop/features/skills/widgets/rules_budget_tab.dart';
import 'package:agent_sync_desktop/features/skills/widgets/skills_exclusion_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 4 Part 2: Real-World Skills Curation, 3D Budget & Diff Handoff', () {
    testWidgets(
      'E2E-T4-APP-04 [F2,F8,F18,F19]: Team skill curation across all/agy/claude/codex/public with discard vs save+sync, Overview counts, logs, and Tray',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String excludePath;
        late String initialExcludeRaw;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app04_');
          await initAndSync(sandbox, template: TemplateKind.standard);
          excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');
          initialExcludeRaw = File(excludePath).readAsStringSync();
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.skills,
        );
        expect(find.byType(SkillsScreen), findsOneWidget);
        expect(find.byType(SkillsExclusionTab), findsOneWidget);

        // 1. Exercise filter chips in SkillsExclusionTab (F8).
        await tester.tap(find.textContaining('含排除项'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('全平台启用'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('全部 ('));
        await tester.pumpAndSettle();

        final searchField = find.widgetWithText(TextField, '搜索技能名称或排除原因...');

        // 2. Toggle code-review -> all, add inline reason, then test '放弃修改' (discardChanges).
        await tester.enterText(searchField, 'code-review');
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('全部排除 (## all)').first);
        await tester.pumpAndSettle();

        await tester.tap(find.text('添加排除原因备注...').first);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, '输入排除原因备注...'),
          'Draft discard test',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        expect(find.text('放弃修改'), findsOneWidget);
        expect(find.text('保存并立即同步'), findsOneWidget);

        await tester.tap(find.text('放弃修改'));
        await tester.pumpAndSettle();

        expect(find.text('保存并立即同步'), findsNothing);
        expect(File(excludePath).readAsStringSync(), initialExcludeRaw);
        expect(
          Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'code-review')).existsSync(),
          isTrue,
        );

        // 3. Curate exclusions across all, agy, claude, codex, and public, then '保存并立即同步'.
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey<String>('code-review')),
            matching: find.byTooltip('全部排除 (## all)'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey<String>('code-review')),
            matching: find.text('添加排除原因备注...'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, '输入排除原因备注...'),
          'Disabled across all agents',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        await tester.enterText(searchField, 'requesting-code-review');
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey<String>('requesting-code-review')),
            matching: find.byTooltip('AGY'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(searchField, 'using-git-worktrees');
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey<String>('using-git-worktrees')),
            matching: find.byTooltip('Claude Code'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(searchField, 'test-driven-development');
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey<String>('test-driven-development')),
            matching: find.byTooltip('Codex'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(searchField, 'diagnosing-bugs');
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey<String>('diagnosing-bugs')),
            matching: find.byTooltip('Public (~/.agents/skills)'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('保存并立即同步'));
        await pumpUntilSettled(tester);

        expect(find.text('保存并立即同步'), findsNothing);
        expect(
          Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'code-review')).existsSync(),
          isFalse,
        );
        expect(
          Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'using-git-worktrees')).existsSync(),
          isFalse,
        );
        expect(
          Directory(p.join(sandbox.homeDir, '.agents', 'skills', 'diagnosing-bugs')).existsSync(),
          isFalse,
        );

        final skillsJson = jsonDecode(
          File(p.join(sandbox.homeDir, '.gemini', 'config', 'skills.json')).readAsStringSync(),
        ) as Map<String, dynamic>;
        expect(
          (skillsJson['exclude'] as List<dynamic>).cast<String>(),
          containsAll(<String>['code-review', 'requesting-code-review']),
          reason: 'exclude:\n${File(excludePath).readAsStringSync()}\njson: $skillsJson',
        );

        final codexToml = File(p.join(sandbox.homeDir, '.codex', 'config.toml')).readAsStringSync();
        expect(codexToml, contains('name = "test-driven-development"'));
        expect(codexToml, contains('enabled = false'));

        // 4. Verify OverviewScreen updated counts (F2), SettingsScreen LiveLogsCard (F18), and Tray (F19).
        await tester.tap(find.text(AppTab.overview.label));
        await pumpUntilSettled(tester);
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(find.byType(AgentStatusGrid), findsOneWidget);
        final agyStatus = handle.container
            .read(workspaceControllerProvider)
            .agentStatuses
            .firstWhere((AgentTargetStatus s) => s.agent == AgentKind.agy);
        expect(agyStatus.excludedSkillsCount, greaterThanOrEqualTo(4));

        await tester.tap(find.text(AppTab.settings.label));
        await pumpUntilSettled(tester);
        expect(find.byType(LiveLogsCard), findsOneWidget);
        expect(find.textContaining('Manual sync succeeded'), findsWidgets);

        expect(handle.trayBridge.lastIconPath, contains('tray_healthy'));
      },
    );

    testWidgets(
      'E2E-T4-APP-05 [F2,F3,F9,F12,F13,F19]: 3D budget overflow surfaces in Overview/Doctor/Rules/Diff/Backup/Tray and recovers after trim',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String originalInstructions;
        late File instructionsFile;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app05_');
          await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
          await bindBareGitOrigin(sandbox, remoteName: 'app05');
          instructionsFile = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
          originalInstructions = instructionsFile.readAsStringSync();
          final overflowBuffer = StringBuffer()
            ..writeln('# Overflow Instructions')
            ..writeln('X' * 340);
          for (var i = 1; i <= 215; i++) {
            overflowBuffer.writeln('- Padding rule line $i for 3D budget test');
          }
          await instructionsFile.writeAsString(overflowBuffer.toString());
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(tester, sandbox: sandbox);
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(BudgetHealthCard),
            matching: find.text('超限'),
          ),
          findsOneWidget,
        );
        expect(
          handle.trayBridge.lastIconPath,
          anyOf(contains('tray_error'), contains('tray_warning')),
        );

        // 1. Open DoctorReportDrawer from OverviewScreen (F2, F3).
        await tester.tap(find.text('健康检查'));
        await pumpUntilSettled(tester);
        expect(find.byType(DoctorReportDrawer), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(DoctorReportDrawer),
            matching: find.text('关闭'),
          ),
        );
        await tester.pumpAndSettle();

        // 2. Inspect RulesBudgetTab error status (F9).
        await tester.tap(find.text(AppTab.skills.label));
        await pumpUntilSettled(tester);
        await tester.tap(find.textContaining('全局指令 & Rules'));
        await tester.pumpAndSettle();
        expect(find.byType(RulesBudgetTab), findsOneWidget);
        expect(find.text('超出预算'), findsOneWidget);

        // 3. Check AiHandoffCard '精简 3D 预算' preset in DiffScreen (F12).
        await tester.tap(find.text(AppTab.diff.label));
        await pumpUntilSettled(tester);
        expect(find.byType(AiHandoffCard), findsOneWidget);
        final trimChip = find.descendant(
          of: find.byType(AiHandoffCard),
          matching: find.text('精简 3D 预算'),
        );
        await tester.ensureVisible(trimChip);
        await tester.tap(trimChip);
        await tester.pumpAndSettle();
        expect(find.textContaining('200'), findsWidgets);

        // 4. Verify BackupScreen blocks push when 3D check fails (F13).
        await tester.tap(find.text(AppTab.backup.label));
        await pumpUntilSettled(tester);
        expect(find.byType(BackupScreen), findsOneWidget);
        await tester.tap(find.text('立即安全备份'));
        await pumpUntilSettled(tester);
        expect(find.text('备份前配置校验未通过'), findsOneWidget);

        // 5. Trim instructions.md, tap '立即同步' in OverviewScreen (no manual refresh), then push via BackupScreen.
        await tester.runAsync(() => instructionsFile.writeAsString(originalInstructions));
        await tester.tap(find.text(AppTab.overview.label));
        await pumpUntilSettled(tester);

        await tester.tap(find.text('立即同步'));
        await pumpUntilSettled(tester);
        expect(
          find.descendant(
            of: find.byType(BudgetHealthCard),
            matching: find.text('达标'),
          ),
          findsOneWidget,
        );
        expect(handle.trayBridge.lastIconPath, contains('tray_healthy'));

        await tester.tap(find.text(AppTab.backup.label));
        await pumpUntilSettled(tester);
        await tester.tap(find.text('立即安全备份'));
        await pumpUntilSettled(tester);
        expect(find.textContaining('已推送至 origin/main'), findsOneWidget);
        expect(handle.trayBridge.lastIconPath, contains('tray_healthy'));
      },
    );

    testWidgets(
      'E2E-T4-APP-06 [F10,F11,F12,F17,F19]: Tray open_diff -> DiffScreen read-only discovery, diff copy, AGY handoff launch, and redacted diagnostics',
      (WidgetTester tester) async {
        installMockClipboard();

        late IsolatedSandbox sandbox;
        late String claudeUnmanaged;
        late String publicUnmanaged;
        late String driftedMdc;
        late Map<String, String> preCanonical;
        late Map<String, String> preClaude;
        late Map<String, String> prePublic;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app06_');
          await initAndSync(sandbox, template: TemplateKind.standard);

          claudeUnmanaged = p.join(sandbox.homeDir, '.claude', 'skills', 'third-party-sql');
          await writeSkillDir(
            p.join(sandbox.homeDir, '.claude', 'skills'),
            'third-party-sql',
            withScript: true,
          );
          publicUnmanaged = p.join(sandbox.homeDir, '.agents', 'skills', 'team-lint');
          await writeSkillDir(
            p.join(sandbox.homeDir, '.agents', 'skills'),
            'team-lint',
          );

          driftedMdc = p.join(sandbox.homeDir, '.cursor', 'rules', 'frontend-ui.mdc');
          await File(driftedMdc).writeAsString(
            '${File(driftedMdc).readAsStringSync()}\n# Manual drift edit\n',
          );

          sandbox.createFakeCliBinary('agy');

          preCanonical = sandbox.snapshotTree(Directory(sandbox.agentsDir));
          preClaude = sandbox.snapshotTree(Directory(claudeUnmanaged));
          prePublic = sandbox.snapshotTree(Directory(publicUnmanaged));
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

        // 1. Tray reflects diff/unmanaged warning; click tray 'open_diff' (F19).
        expect(handle.trayBridge.lastIconPath, contains('tray_warning'));
        expect(
          handle.container.read(workspaceControllerProvider).diffBadgeCount,
          1,
        );
        handle.coordinator.onTrayMenuItemClick(
          handle.trayBridge.findMenuItem('open_diff')!,
        );
        await pumpUntilSettled(tester);

        expect(find.byType(DiffScreen), findsOneWidget);
        await tester.tap(find.text('查看本机技能与规则'));
        await tester.pumpAndSettle();
        expect(find.byType(UnmanagedSkillsCard), findsOneWidget);
        expect(find.byType(UnifiedDiffPanel), findsOneWidget);

        // 2. UnmanagedSkillsCard: verify skills & '打开目录' (F10).
        expect(find.text('third-party-sql'), findsOneWidget);
        expect(find.text('team-lint'), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(UnmanagedSkillsCard),
            matching: find.text('打开目录'),
          ).first,
        );
        await tester.pump();
        expect(
          handle.desktopOpener.openedDirs,
          anyElement(anyOf(equals(claudeUnmanaged), equals(publicUnmanaged))),
        );

        // 3. UnifiedDiffPanel: verify drift hunk & '复制路径' (F11).
        expect(find.textContaining('frontend-ui.mdc'), findsWidgets);
        expect(find.textContaining('Manual drift edit'), findsWidgets);
        final copyPathBtn = find.descendant(
          of: find.byType(UnifiedDiffPanel),
          matching: find.text('复制路径'),
        );
        await tester.ensureVisible(copyPathBtn);
        await tester.tap(copyPathBtn);
        await tester.pump();
        final copiedPath = await tester.runAsync(
          () => Clipboard.getData('text/plain'),
        );
        expect(copiedPath?.text, driftedMdc);

        // 4. AiHandoffCard: add note and launch AGY CLI in active profile cwd (F12).
        final noteField = find.widgetWithText(
          TextField,
          '补充给智能体的附加说明（可选，例如保留某段本地配置）...',
        );
        await tester.ensureVisible(noteField);
        await tester.enterText(noteField, 'Preserve third-party-sql script');
        await tester.pumpAndSettle();

        final agyBtn = find.descendant(
          of: find.byType(AiHandoffCard),
          matching: find.text('AGY'),
        );
        await tester.ensureVisible(agyBtn);
        await tester.tap(agyBtn);
        await pumpUntilSettled(tester);

        expect(
          runner.calls.any(
            (call) =>
                call.cwd == p.normalize(sandbox.agentsDir) &&
                call.args.any((String a) => a.contains('agy')) &&
                call.args.any((String a) => a.contains('third-party-sql')) &&
                call.args.any((String a) => a.contains('Preserve third-party-sql script')),
          ),
          isTrue,
        );

        // 5. SettingsScreen: verify CLI probe + copy diagnostic bundle (F17).
        await tester.tap(find.text(AppTab.settings.label));
        await pumpUntilSettled(tester);
        expect(find.byType(SettingsScreen), findsOneWidget);
        await tester.tap(find.text('复制诊断信息'));
        await tester.pump();
        final diagClip = await tester.runAsync(
          () => Clipboard.getData('text/plain'),
        );
        expect(diagClip?.text, contains('- AGY: healthy'));
        expect(diagClip?.text, contains('- agy: available'));

        // Strictly read-only: canonical and unmanaged skill trees untouched.
        expect(sandbox.snapshotTree(Directory(sandbox.agentsDir)), equals(preCanonical));
        expect(sandbox.snapshotTree(Directory(claudeUnmanaged)), equals(preClaude));
        expect(sandbox.snapshotTree(Directory(publicUnmanaged)), equals(prePublic));
      },
    );
  });
}
