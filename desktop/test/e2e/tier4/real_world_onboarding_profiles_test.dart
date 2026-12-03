import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/features/backup/backup_screen.dart';
import 'package:agent_sync_desktop/features/backup/widgets/git_backup_card.dart';
import 'package:agent_sync_desktop/features/onboarding/onboarding_screen.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/agent_status_grid.dart';
import 'package:agent_sync_desktop/features/overview/widgets/budget_health_card.dart';
import 'package:agent_sync_desktop/features/overview/widgets/cli_quick_launcher_bar.dart';
import 'package:agent_sync_desktop/features/profiles/profiles_screen.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/git_branch_dialog.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/profile_card.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/profile_modals.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/template_card.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/features/settings/widgets/cli_and_watcher_card.dart';
import 'package:agent_sync_desktop/features/skills/skills_screen.dart';
import 'package:agent_sync_desktop/features/skills/widgets/hooks_tab.dart';
import 'package:agent_sync_desktop/features/skills/widgets/rules_budget_tab.dart';
import 'package:agent_sync_desktop/features/skills/widgets/subagents_tab.dart';
import 'package:agent_sync_desktop/shared/widgets/app_toggle.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

ProfileManager _createProfileManager(IsolatedSandbox sandbox) {
  return ProfileManager(
    env: sandbox.envContext,
    engine: CliEngineAdapter(env: sandbox.envContext),
  );
}

void main() {
  group('Tier 4 Part 1: Real-World Onboarding, Multi-Profile & Branch Workflows', () {
    testWidgets(
      'E2E-T4-APP-01 [F1,F2,F3,F7,F20]: Fresh developer onboarding from empty dir to minimal+git then upgrading to standard via ProfilesScreen',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app01_');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(tester, sandbox: sandbox);

        expect(find.byType(OnboardingScreen), findsOneWidget);
        expect(find.text('欢迎使用 agent-sync'), findsOneWidget);
        expect(
          find.widgetWithText(TextField, sandbox.agentsDir),
          findsOneWidget,
        );

        await tester.ensureVisible(find.text('minimal（极简模板）'));
        await tester.tap(find.text('minimal（极简模板）'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.bySemanticsLabel('同时初始化本地 Git'));
        await tester.tap(find.bySemanticsLabel('同时初始化本地 Git'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('初始化并一键同步 5 个智能体'));
        await tester.tap(find.text('初始化并一键同步 5 个智能体'));
        await pumpUntilSettled(tester);

        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(find.byType(AgentStatusGrid), findsOneWidget);
        expect(find.byType(BudgetHealthCard), findsOneWidget);
        expect(find.text('Antigravity (AGY)'), findsOneWidget);
        expect(find.text('Cursor'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(BudgetHealthCard),
            matching: find.text('达标'),
          ),
          findsOneWidget,
        );
        expect(
          Directory(p.join(sandbox.agentsDir, '.git')).existsSync(),
          isTrue,
        );

        // Upgrade minimal -> standard through ProfilesScreen TemplateCard UI (F7).
        await tester.tap(find.text(AppTab.profiles.label));
        await pumpUntilSettled(tester);
        expect(find.byType(ProfilesScreen), findsOneWidget);

        final standardCard = find.ancestor(
          of: find.text('standard（标准工程模板）'),
          matching: find.byType(TemplateCard),
        );
        final applyBtn = find.descendant(
          of: standardCard,
          matching: find.text('套用并一键同步'),
        );
        await tester.ensureVisible(applyBtn);
        await tester.tap(applyBtn);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('套用并一键同步'),
          ),
        );
        await pumpUntilSettled(tester);

        // Return to OverviewScreen to verify live 5-agent cards (F2) and 3D Budget (F3).
        await tester.tap(find.text(AppTab.overview.label));
        await pumpUntilSettled(tester);
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(BudgetHealthCard),
            matching: find.text('达标'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Rules: 3 条'), findsOneWidget);

        final snap = handle.container.read(workspaceControllerProvider);
        expect(snap.agentStatuses, hasLength(5));
        expect(
          snap.agentStatuses.every((AgentTargetStatus s) => s.health == HealthSeverity.healthy),
          isTrue,
        );
        expect(snap.budgetMetrics?.allPassed, isTrue);

        // Verify isolation contract (F20) and real CLI doctor + canonical files.
        final childEnv = sandbox.envContext.childEnv(agentsDir: sandbox.agentsDir);
        expect(childEnv['HOME'], sandbox.homeDir);
        expect(childEnv['AGENTS_DIR'], p.normalize(sandbox.agentsDir));
        expect(childEnv['AGENTS_NO_NOTIFY'], '1');
        expect(childEnv['AGENTS_NO_SCHEDULE_LOAD'], '1');

        final doctorAfter = await tester.runAsync(
          () => CliEngineAdapter(env: sandbox.envContext).doctor(agentsDir: sandbox.agentsDir),
        );
        expect(doctorAfter!.isHealthy, isTrue, reason: doctorAfter.rawOutput);
        for (final skill in kStandardSkills) {
          expect(
            File(p.join(sandbox.agentsDir, 'skills', skill, 'SKILL.md')).existsSync(),
            isTrue,
          );
        }
        for (final agent in kStandardSubagents) {
          expect(
            File(p.join(sandbox.agentsDir, 'agents', agent)).existsSync(),
            isTrue,
          );
        }
      },
    );

    testWidgets(
      'E2E-T4-APP-02 [F2,F4,F5,F17,F20]: Multi-profile agency consultant creates, clones, switches via UI under lock, probes CLI, and launches in active cwd',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String workDir;
        late String personalDir;
        late String clientDir;
        late String fakeClaudePath;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app02_');
          workDir = p.join(sandbox.homeDir, 'profiles', 'work-rust');
          personalDir = p.join(sandbox.homeDir, 'profiles', 'personal');
          clientDir = p.join(sandbox.homeDir, 'profiles', 'work-rust-client');

          final manager = _createProfileManager(sandbox);
          await manager.createFromBuiltInTemplate(
            name: 'work-rust',
            template: TemplateKind.standard,
            targetPath: workDir,
            setActive: true,
          );
          final workInstr = File(p.join(workDir, 'global', 'instructions.md'));
          await workInstr.writeAsString(
            '${await workInstr.readAsString()}\n- Agency rule: WORK_RUST_PRIMARY\n',
          );
          await manager.dispose();
          fakeClaudePath = sandbox.createFakeCliBinary('claude');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final runner = E2ESyncProcessRunner(interceptTerminalCommands: true);
        final launcher = createSandboxCliLauncher(sandbox, processRunner: runner);
        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.profiles,
          processRunner: runner,
          cliLauncher: launcher,
        );
        expect(find.byType(ProfilesScreen), findsOneWidget);

        // 1. Create 'personal' (minimal, inactive) via NewOrCloneProfileDialog.
        await tester.tap(find.text('新建配置套'));
        await tester.pumpAndSettle();
        expect(find.byType(NewOrCloneProfileDialog), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(NewOrCloneProfileDialog),
            matching: find.text('Minimal'),
          ),
        );
        await tester.enterText(
          find.widgetWithText(TextField, '例如：work-project'),
          'personal',
        );
        handle.filePicker.nextDirectory = personalDir;
        await tester.tap(find.text('浏览...'));
        await tester.pumpAndSettle();

        // Turn off immediate activation toggle before creating.
        await tester.tap(
          find.descendant(
            of: find.byType(NewOrCloneProfileDialog),
            matching: find.byType(AppToggle),
          ).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('创建配置套'));
        await pumpUntilSettled(tester);

        expect(find.text('personal'), findsWidgets);

        // 2. Clone 'work-rust' -> 'work-rust-client' (inactive first to assert .generated excluded).
        final workCard = find.ancestor(
          of: find.text('work-rust'),
          matching: find.byType(ProfileCard),
        );
        await tester.tap(
          find.descendant(of: workCard, matching: find.text('复制')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(NewOrCloneProfileDialog), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, '例如：work-project'),
          'work-rust-client',
        );
        handle.filePicker.nextDirectory = clientDir;
        await tester.tap(find.text('浏览...'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(NewOrCloneProfileDialog),
            matching: find.byType(AppToggle),
          ).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('创建配置套'));
        await pumpUntilSettled(tester);

        expect(
          File(p.join(sandbox.stateDir, 'profiles.json')).existsSync(),
          isTrue,
        );
        expect(
          Directory(p.join(clientDir, '.generated')).existsSync(),
          isFalse,
        );

        final clientInstr = File(p.join(clientDir, 'global', 'instructions.md'));
        await tester.runAsync(() async {
          await clientInstr.writeAsString(
            '${await clientInstr.readAsString()}\n- Client marker: CLIENT_RUST_V2\n',
          );
        });

        // 3. Switch via AppShell dropdown switcher (F5) under SyncLock.
        await tester.tap(find.byTooltip('切换配置套或管理分支'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('work-rust-client').last);
        await pumpUntilSettled(tester);

        expect(SyncLock(agentsDir: clientDir).isLocked, isFalse);
        expect(
          handle.container.read(workspaceControllerProvider).activeProfile?.name,
          'work-rust-client',
        );
        expect(
          File(p.join(sandbox.homeDir, '.codex', 'AGENTS.md')).readAsStringSync(),
          contains('CLIENT_RUST_V2'),
        );

        // 4. Verify SettingsScreen CliAndWatcherCard probes fake claude binary (F17).
        await tester.tap(find.text(AppTab.settings.label));
        await pumpUntilSettled(tester);
        expect(find.byType(SettingsScreen), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(CliAndWatcherCard),
            matching: find.text('重新探测'),
          ),
        );
        await pumpUntilSettled(tester);
        expect(find.textContaining(fakeClaudePath), findsOneWidget);

        // 5. Navigate to OverviewScreen (F2) and launch Claude Code via CliQuickLauncherBar (F4).
        await tester.tap(find.text(AppTab.overview.label));
        await pumpUntilSettled(tester);
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(find.byType(AgentStatusGrid), findsOneWidget);

        final launchBtn = find.descendant(
          of: find.byType(CliQuickLauncherBar),
          matching: find.text('Claude Code'),
        );
        await tester.tap(launchBtn);
        await pumpUntilSettled(tester);

        expect(
          runner.calls.any(
            (call) =>
                call.cwd == p.normalize(clientDir) &&
                call.env?['HOME'] == sandbox.homeDir &&
                call.env?['AGENTS_DIR'] == p.normalize(clientDir) &&
                call.args.any((String a) => a.contains('claude')),
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'E2E-T4-APP-03 [F5,F6,F9,F13]: Git branch experimentation with Rules/Subagents/Hooks tabs, dirty-tree checkout protection, and Git backup push',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app03_');
          final manager = _createProfileManager(sandbox);
          await manager.createFromBuiltInTemplate(
            name: 'branch-exp',
            template: TemplateKind.standard,
            targetPath: sandbox.agentsDir,
            initGit: true,
            setActive: true,
          );
          await bindBareGitOrigin(sandbox, remoteName: 'app03');
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
          expect(
            (await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'chore: initial standard'])).exitCode,
            0,
          );
          await manager.dispose();
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.profiles,
        );
        expect(find.byType(ProfilesScreen), findsOneWidget);
        expect(find.text('branch: main'), findsOneWidget);

        // 1. Create & switch to 'exp-rules' via GitBranchDialog (F6).
        await tester.tap(find.byTooltip('点击切换或新建 Git 分支').first);
        await tester.pumpAndSettle();
        expect(find.byType(GitBranchDialog), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, '输入新分支名 (checkout -b)...'),
          'exp-rules',
        );
        await tester.tap(find.text('新建并切换'));
        await pumpUntilSettled(tester);

        expect(find.byType(GitBranchDialog), findsNothing);
        expect(find.text('branch: exp-rules'), findsOneWidget);

        // 2. Add strict-rust.md rule on exp-rules and resync via ProfileCard '重同步' (F5).
        final expRuleFile = File(p.join(sandbox.agentsDir, 'rules', 'strict-rust.md'));
        await tester.runAsync(() async {
          await expRuleFile.writeAsString(
            '---\n'
            'trigger: glob\n'
            'paths: ["*.rs"]\n'
            '---\n\n'
            '# Strict Rust Rule\n'
            '- Always enforce cargo clippy marker EXP_RUST_RULE\n',
          );
        });
        await tester.tap(find.text('重同步'));
        await pumpUntilSettled(tester);

        final cursorMdc = File(p.join(sandbox.homeDir, '.cursor', 'rules', 'strict-rust.mdc'));
        expect(cursorMdc.existsSync(), isTrue);
        expect(cursorMdc.readAsStringSync(), contains('alwaysApply: false'));
        expect(cursorMdc.readAsStringSync(), contains('EXP_RUST_RULE'));

        // 3. Inspect Rules, Subagents, and Hooks tabs in SkillsScreen (F9).
        await tester.tap(find.text(AppTab.skills.label));
        await pumpUntilSettled(tester);
        expect(find.byType(SkillsScreen), findsOneWidget);

        final rulesTab = find.textContaining('全局指令 & Rules');
        await tester.ensureVisible(rulesTab);
        await tester.tap(rulesTab);
        await tester.pumpAndSettle();
        expect(find.byType(RulesBudgetTab), findsOneWidget);
        expect(find.text('strict-rust.md'), findsOneWidget);
        expect(find.text('3D 预算全部达标'), findsOneWidget);

        final subagentsTab = find.textContaining('Subagents');
        await tester.ensureVisible(subagentsTab);
        await tester.tap(subagentsTab);
        await tester.pumpAndSettle();
        expect(find.byType(SubagentsTab), findsOneWidget);
        expect(find.text('diff-auditor.md'), findsOneWidget);
        expect(find.text('分发目标: AGY · Claude'), findsNWidgets(3));

        final hooksTab = find.textContaining('Hooks');
        await tester.ensureVisible(hooksTab);
        await tester.tap(hooksTab);
        await tester.pumpAndSettle();
        expect(find.byType(HooksTab), findsOneWidget);
        expect(find.text('5 个智能体均已挂载'), findsOneWidget);
        expect(find.textContaining('hooks.json'), findsWidgets);

        // 4. Commit exp-rules changes, then create uncommitted dirty conflict & verify GitBranchDialog abort (F6).
        final instrFile = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
        final baseInstr = instrFile.readAsStringSync();
        await tester.runAsync(() async {
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
          expect(
            (await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'feat: add strict-rust'])).exitCode,
            0,
          );
          await instrFile.writeAsString('$baseInstr\n- Committed on exp-rules\n');
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
          expect(
            (await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'feat: update instructions'])).exitCode,
            0,
          );
          await instrFile.writeAsString('$baseInstr\n- Dirty uncommitted local change\n');
        });

        await tester.tap(find.text(AppTab.profiles.label));
        await pumpUntilSettled(tester);
        await tester.tap(find.byTooltip('点击切换或新建 Git 分支').first);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(of: find.byType(GitBranchDialog), matching: find.text('main')),
        );
        await pumpUntilSettled(tester);

        expect(find.byType(GitBranchDialog), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(GitBranchDialog),
            matching: find.byType(ErrorBanner),
          ),
          findsOneWidget,
        );
        expect(find.text('工作区存在未提交改动，已安全中止切换'), findsOneWidget);

        await tester.tap(
          find.descendant(of: find.byType(GitBranchDialog), matching: find.text('关闭')),
        );
        await tester.pumpAndSettle();

        // Commit dirty file, switch cleanly back to main, verify strict-rust.mdc removed.
        await tester.runAsync(() async {
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
          expect(
            (await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'feat: commit dirty change'])).exitCode,
            0,
          );
        });

        await tester.tap(find.byTooltip('点击切换或新建 Git 分支').first);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: find.byType(GitBranchDialog), matching: find.text('main')),
        );
        await pumpUntilSettled(tester);

        expect(find.byType(GitBranchDialog), findsNothing);
        expect(find.text('branch: main'), findsOneWidget);
        expect(cursorMdc.existsSync(), isFalse);

        // 5. Verify Git backup push on BackupScreen (F13).
        await tester.tap(find.text(AppTab.backup.label));
        await pumpUntilSettled(tester);
        expect(find.byType(BackupScreen), findsOneWidget);
        expect(find.byType(GitBackupCard), findsOneWidget);

        await tester.tap(find.text('立即安全备份'));
        await pumpUntilSettled(tester);
        expect(find.textContaining('已推送至 origin/main'), findsOneWidget);
      },
    );
  });
}
