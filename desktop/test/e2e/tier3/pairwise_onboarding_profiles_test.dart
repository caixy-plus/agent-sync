import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/onboarding/onboarding_screen.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/agent_status_grid.dart';
import 'package:agent_sync_desktop/features/overview/widgets/budget_health_card.dart';
import 'package:agent_sync_desktop/features/overview/widgets/cli_quick_launcher_bar.dart';
import 'package:agent_sync_desktop/features/overview/widgets/overview_header_banner.dart';
import 'package:agent_sync_desktop/features/overview/widgets/quick_diff_summary_card.dart';
import 'package:agent_sync_desktop/features/profiles/profiles_controller.dart';
import 'package:agent_sync_desktop/features/profiles/profiles_screen.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/git_branch_dialog.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/template_card.dart';
import 'package:agent_sync_desktop/features/skills/skills_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 3 Part 1: Onboarding, Overview, Profiles & Templates (PW-01..PW-06)', () {
    testWidgets(
      'E2E-T3-PW-01 [F1 x F20]: OnboardingScreen init under custom AGENTS_DIR and STATE_DIR isolates all writes from real HOME',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw01_');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final customAgentsDir = p.join(sandbox.rootDir, 'custom-team-config');
        final customEnv = EnvContext.fromEnvironment(
          homeDirOverride: sandbox.homeDir,
          defaultAgentsDirOverride: customAgentsDir,
          toolDirOverride: sandbox.toolDir,
          appDataDirOverride: sandbox.stateDir,
          isIsolatedTestModeOverride: true,
        );

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          envContext: customEnv,
        );

        expect(find.byType(OnboardingScreen), findsOneWidget);
        expect(find.text(customAgentsDir), findsOneWidget);

        await tester.ensureVisible(find.text('初始化并一键同步 5 个智能体'));
        await tester.tap(find.text('初始化并一键同步 5 个智能体'));
        await pumpUntilSettled(tester);

        expect(find.byType(OnboardingScreen), findsNothing);
        expect(find.byType(OverviewScreen), findsOneWidget);

        final childEnv = customEnv.childEnv(agentsDir: customAgentsDir);
        expect(childEnv['HOME'], sandbox.homeDir);
        expect(childEnv['AGENTS_DIR'], p.normalize(customAgentsDir));
        expect(childEnv['AGENTS_NO_NOTIFY'], '1');
        expect(childEnv['AGENTS_NO_SCHEDULE_LOAD'], '1');

        expect(
          File(p.join(sandbox.stateDir, 'profiles.json')).existsSync(),
          isTrue,
        );
        expect(
          File(p.join(customAgentsDir, 'global', 'instructions.md')).existsSync(),
          isTrue,
        );
        expect(
          Directory(p.join(sandbox.homeDir, '.agent-config')).existsSync(),
          isFalse,
        );
        expect(
          resolvedFilePath(p.join(sandbox.homeDir, '.gemini', 'config', 'AGENTS.md')),
          resolvedFilePath(p.join(customAgentsDir, 'global', 'instructions.md')),
        );
        expect(
          handle.container.read(workspaceControllerProvider).activeProfile?.path,
          p.normalize(customAgentsDir),
        );
      },
    );

    testWidgets(
      'E2E-T3-PW-02 [F1 x F2]: OnboardingScreen init standard transitions into 5-card healthy OverviewScreen and Tray',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw02_');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(tester, sandbox: sandbox);
        expect(find.byType(OnboardingScreen), findsOneWidget);

        await tester.tap(find.text('standard（标准工程模板）'));
        await tester.pump();
        await tester.ensureVisible(find.text('初始化并一键同步 5 个智能体'));
        await tester.tap(find.text('初始化并一键同步 5 个智能体'));
        await pumpUntilSettled(tester);

        expect(find.byType(OnboardingScreen), findsNothing);
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(find.byType(OverviewHeaderBanner), findsOneWidget);
        expect(find.byType(CliQuickLauncherBar), findsOneWidget);
        expect(find.byType(AgentStatusGrid), findsOneWidget);
        expect(find.byType(QuickDiffSummaryCard), findsOneWidget);
        expect(find.byType(BudgetHealthCard), findsOneWidget);

        expect(find.text('Antigravity (AGY)'), findsOneWidget);
        expect(find.text('Claude Code'), findsWidgets);
        expect(find.text('Codex'), findsWidgets);
        expect(find.text('Cursor'), findsOneWidget);
        expect(find.text('OpenCode'), findsWidgets);

        expect(handle.coordinator.status, TrayHealthStatus.healthy);
        expect(handle.trayBridge.lastIconPath, 'assets/icons/tray_healthy.${Platform.isMacOS ? 'pdf' : 'ico'}');

        const parser = AgentTargetParser();
        final statuses = parser.inspectAll(
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        );
        expect(statuses, hasLength(5));
        for (final status in statuses) {
          expect(status.health, HealthSeverity.healthy);
          expect(status.hookStatus.registered, isTrue);
        }
        final agy = statuses.firstWhere((AgentTargetStatus s) => s.agent == AgentKind.agy);
        final claude = statuses.firstWhere((AgentTargetStatus s) => s.agent == AgentKind.claude);
        final codex = statuses.firstWhere((AgentTargetStatus s) => s.agent == AgentKind.codex);
        expect(agy.skillsCount, 12);
        expect(agy.excludedSkillsCount, 2);
        expect(agy.rulesCount, 3);
        expect(agy.subagentsCount, 3);
        expect(claude.skillsCount, 14);
        expect(codex.rulesConsolidated, isTrue);
        expect(codex.skillsCount, 14);
      },
    );

    testWidgets(
      'E2E-T3-PW-03 [F5 x F2]: AppShell profile switcher acquires sync.lock, re-links 5 agents, and updates OverviewScreen + Tray',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String profileA;
        late String profileB;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw03_');
          final manager = ProfileManager(
            env: sandbox.envContext,
            engine: CliEngineAdapter(env: sandbox.envContext),
          );
          profileA = p.join(sandbox.rootDir, 'profiles', 'work-std');
          profileB = p.join(sandbox.rootDir, 'profiles', 'solo-min');
          await manager.createFromBuiltInTemplate(
            name: 'work-std',
            template: TemplateKind.standard,
            targetPath: profileA,
            setActive: true,
          );
          await manager.createFromBuiltInTemplate(
            name: 'solo-min',
            template: TemplateKind.minimal,
            targetPath: profileB,
          );
          await writeSkillDir(p.join(profileB, 'skills'), 'solo-helper');
          await manager.dispose();
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(tester, sandbox: sandbox);
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(
          handle.trayBridge.findMenuItem('status_summary')?.label,
          contains('work-std'),
        );
        expect(
          resolvedFilePath(p.join(sandbox.homeDir, '.claude', 'CLAUDE.md')),
          resolvedFilePath(p.join(profileA, 'global', 'claude', 'instructions.md')),
        );

        await tester.tap(find.byTooltip('切换配置套或管理分支'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('solo-min').last);
        await pumpUntilSettled(tester);

        expect(SyncLock(agentsDir: profileB).isLocked, isFalse);
        expect(
          handle.container.read(workspaceControllerProvider).activeProfile?.name,
          'solo-min',
        );
        expect(
          handle.trayBridge.findMenuItem('status_summary')?.label,
          contains('solo-min'),
        );
        expect(handle.coordinator.status, TrayHealthStatus.healthy);

        const parser = AgentTargetParser();
        final afterStatuses = parser.inspectAll(
          env: sandbox.envContext,
          agentsDir: profileB,
        );
        for (final status in afterStatuses) {
          expect(status.health, HealthSeverity.healthy);
        }
        expect(
          afterStatuses.firstWhere((AgentTargetStatus s) => s.agent == AgentKind.agy).rulesCount,
          1,
        );
        expect(
          resolvedFilePath(p.join(sandbox.homeDir, '.claude', 'CLAUDE.md')),
          resolvedFilePath(p.join(profileB, 'global', 'claude', 'instructions.md')),
        );
        expect(
          Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'solo-helper')).existsSync(),
          isTrue,
        );
      },
    );

    testWidgets(
      'E2E-T3-PW-04 [F5 x F6]: GitBranchDialog inside non-default active profile updates AppShell branch pill and target rules',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String nonDefaultProfile;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw04_');
          final manager = ProfileManager(
            env: sandbox.envContext,
            engine: CliEngineAdapter(env: sandbox.envContext),
          );
          nonDefaultProfile = p.join(sandbox.rootDir, 'profiles', 'team-git');
          final profile = await manager.createFromBuiltInTemplate(
            name: 'team-git',
            template: TemplateKind.minimal,
            targetPath: nonDefaultProfile,
            initGit: true,
            setActive: true,
          );
          expect((await sandbox.runGit(nonDefaultProfile, <String>['add', '-A'])).exitCode, 0);
          expect(
            (await sandbox.runGit(nonDefaultProfile, <String>['commit', '-m', 'init minimal'])).exitCode,
            0,
          );
          expect(
            (await manager.checkoutBranch(
              profileId: profile.id,
              branchName: 'feat/strict-rule',
              createNew: true,
            ))
                .success,
            isTrue,
          );
          File(p.join(nonDefaultProfile, 'rules', 'strict-rule.md')).writeAsStringSync(
            '---\n'
            'trigger: always_on\n'
            'description: Strict branch rule\n'
            '---\n\n'
            'Always enforce strict checks.\n',
          );
          expect((await sandbox.runGit(nonDefaultProfile, <String>['add', '-A'])).exitCode, 0);
          expect(
            (await sandbox.runGit(nonDefaultProfile, <String>['commit', '-m', 'add strict rule'])).exitCode,
            0,
          );
          await manager.dispose();
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.profiles,
        );
        expect(find.byType(ProfilesScreen), findsOneWidget);
        expect(find.text('branch: feat/strict-rule'), findsOneWidget);

        await tester.tap(find.byTooltip('点击切换或新建 Git 分支').first);
        await tester.pumpAndSettle();
        expect(find.byType(GitBranchDialog), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(GitBranchDialog),
            matching: find.text('main'),
          ),
        );
        await pumpUntilSettled(tester);

        expect(find.byType(GitBranchDialog), findsNothing);
        expect(find.text('branch: main'), findsOneWidget);
        expect(
          handle.container.read(workspaceControllerProvider).activeGitStatus?.currentBranch,
          'main',
        );
        const parser = AgentTargetParser();
        expect(
          parser.inspectAgent(
            AgentKind.cursor,
            env: sandbox.envContext,
            agentsDir: nonDefaultProfile,
          ).rulesCount,
          1,
        );
        expect(
          File(p.join(sandbox.homeDir, '.cursor', 'rules', 'strict-rule.mdc')).existsSync(),
          isFalse,
        );

        await tester.tap(find.byTooltip('点击切换或新建 Git 分支').first);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(GitBranchDialog),
            matching: find.text('feat/strict-rule'),
          ),
        );
        await pumpUntilSettled(tester);

        expect(find.text('branch: feat/strict-rule'), findsOneWidget);
        expect(
          handle.container.read(workspaceControllerProvider).activeGitStatus?.currentBranch,
          'feat/strict-rule',
        );
        expect(
          parser.inspectAgent(
            AgentKind.cursor,
            env: sandbox.envContext,
            agentsDir: nonDefaultProfile,
          ).rulesCount,
          2,
        );
        expect(
          File(p.join(sandbox.homeDir, '.cursor', 'rules', 'strict-rule.mdc')).existsSync(),
          isTrue,
        );
      },
    );

    testWidgets(
      'E2E-T3-PW-05 [F5 x F7]: ProfilesController saveAsTemplate + createFromTemplate inherits skills/rules and syncs via UI',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String sourceDir;
        late AgentProfile sourceProfile;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw05_');
          final manager = ProfileManager(
            env: sandbox.envContext,
            engine: CliEngineAdapter(env: sandbox.envContext),
          );
          sourceDir = p.join(sandbox.rootDir, 'profiles', 'source');
          sourceProfile = await manager.createFromBuiltInTemplate(
            name: 'source',
            template: TemplateKind.minimal,
            targetPath: sourceDir,
            initGit: true,
            setActive: true,
          );
          File(p.join(sourceDir, 'rules', 'team-style.md')).writeAsStringSync(
            '---\n'
            'trigger: glob\n'
            'paths: ["*.dart"]\n'
            'description: Team Dart rules\n'
            '---\n\n'
            'Use strict Dart lints.\n',
          );
          await writeSkillDir(p.join(sourceDir, 'skills'), 'team-audit');
          await manager.dispose();
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.profiles,
        );
        final profilesCtrl = handle.container.read(profilesControllerProvider.notifier);

        final savedTpl = await profilesCtrl.saveAsTemplate(
          profileId: sourceProfile.id,
          templateName: 'team-tpl',
        );
        await pumpUntilSettled(tester);

        expect(savedTpl, isNotNull);
        expect(Directory(p.join(savedTpl!.payloadPath, '.git')).existsSync(), isFalse);
        expect(Directory(p.join(savedTpl.payloadPath, '.generated')).existsSync(), isFalse);
        expect(find.text('team-tpl'), findsOneWidget);

        final derivedDir = p.join(sandbox.rootDir, 'profiles', 'derived');
        final created = await profilesCtrl.createFromTemplate(
          name: 'derived',
          templateId: savedTpl.id,
          isBuiltIn: false,
          targetPath: derivedDir,
          initGit: false,
          setActive: true,
        );
        await pumpUntilSettled(tester);

        expect(created, isNotNull);
        expect(
          handle.container.read(workspaceControllerProvider).activeProfile?.name,
          'derived',
        );

        final doctor = await tester.runAsync(
          () => CliEngineAdapter(env: sandbox.envContext).doctor(agentsDir: derivedDir),
        );
        expect(doctor!.isHealthy, isTrue, reason: doctor.rawOutput);
        expect(
          File(p.join(sandbox.homeDir, '.cursor', 'rules', 'team-style.mdc')).existsSync(),
          isTrue,
        );
        expect(
          resolvedDirPath(p.join(sandbox.homeDir, '.claude', 'skills', 'team-audit')),
          resolvedDirPath(p.join(derivedDir, 'skills', 'team-audit')),
        );
      },
    );

    testWidgets(
      'E2E-T3-PW-06 [F7 x F8]: ProfilesScreen applyTemplate enforces dirty guard and reloads SkillsController preserving skills-exclude.md',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw06_');
          final manager = ProfileManager(
            env: sandbox.envContext,
            engine: CliEngineAdapter(env: sandbox.envContext),
          );
          await manager.createFromBuiltInTemplate(
            name: 'minimal-excl',
            template: TemplateKind.minimal,
            targetPath: sandbox.agentsDir,
            setActive: true,
          );
          const parser = SkillsExcludeParser();
          final excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');
          var doc = parser.parseFile(excludePath);
          doc = parser.setSkillExclusion(
            doc,
            skillName: 'code-review',
            target: ExclusionTarget.claude,
            excluded: true,
            reason: 'team policy override',
          );
          parser.writeFile(excludePath, doc);
          await manager.dispose();
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.skills,
        );

        // Dirty Skills matrix first to exercise unsavedChangesGuardProvider.
        await tester.tap(find.byTooltip('Codex').first);
        await tester.pumpAndSettle();
        expect(handle.container.read(unsavedChangesGuardProvider).isDirty, isTrue);

        // Navigate via AppShell sidebar -> UnsavedChangesDialog intercepts.
        await tester.tap(find.text(AppTab.profiles.label));
        await tester.pumpAndSettle();
        expect(find.text('有未同步的 Skills 排除修改'), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('放弃修改'),
          ),
        );
        await pumpUntilSettled(tester);
        expect(find.byType(ProfilesScreen), findsOneWidget);

        // Apply 'standard' template via ProfilesScreen TemplateCard UI.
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

        // Confirm dialog apply action.
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('套用并一键同步'),
          ),
        );
        await pumpUntilSettled(tester);

        // SkillsController listener reloaded new template skills while preserving exclusions.
        final skillsState = handle.container.read(skillsControllerProvider);
        expect(
          skillsState.skills.any((SkillItem s) => s.name == 'diagnosing-bugs'),
          isTrue,
        );
        final reloaded = const SkillsExcludeParser().parseFile(
          p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md'),
        );
        expect(reloaded.excludedSkillsFor(ExclusionTarget.claude), contains('code-review'));
        expect(
          Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'code-review')).existsSync(),
          isFalse,
        );
        expect(
          Directory(p.join(sandbox.homeDir, '.agents', 'skills', 'code-review')).existsSync(),
          isTrue,
        );
        expect(
          Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'diagnosing-bugs')).existsSync(),
          isTrue,
        );
      },
    );
  });
}
