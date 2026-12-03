import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/core_providers.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/profiles/profiles_screen.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/git_branch_dialog.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/profile_card.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/profile_modals.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/template_card.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

String _stdoutText(ProcessResult result) => '${result.stdout}';

String _stderrText(ProcessResult result) => '${result.stderr}';

String _formatTouchTimestamp(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}${two(dt.month)}${two(dt.day)}${two(dt.hour)}${two(dt.minute)}';
}

ProfileManager _createProfileManager(
  IsolatedSandbox sandbox, {
  SyncLock Function(String agentsDir)? lockFactory,
}) {
  final engine = CliEngineAdapter(env: sandbox.envContext);
  return ProfileManager(
    env: sandbox.envContext,
    engine: engine,
    lockFactory: lockFactory,
  );
}

void main() {
  group('Tier 2 Group A — F05 Lock Contention & Registry Boundaries', () {
    testWidgets('E2E-T2-F05-01 active fresh .generated/sync.lock blocks sync --triggered and OverviewScreen syncNow until lock cleared', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late File codexAgents;
      late File consolidated;
      late File syncLog;
      late File instructions;
      late Directory lockDir;
      late bool logExistedBefore;
      String? logContentBefore;
      late ProcessResult triggered;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        expect((await sandbox.runCli(<String>['init', '--template', 'minimal'])).exitCode, 0);
        expect((await sandbox.runCli(<String>['sync'])).exitCode, 0);

        codexAgents = File(p.join(sandbox.homeDir, '.codex', 'AGENTS.md'));
        consolidated = File(
          p.join(sandbox.agentsDir, '.generated', 'AGENTS.consolidated.md'),
        );
        expect(codexAgents.existsSync(), isTrue);
        expect(consolidated.existsSync(), isTrue);
        expect(codexAgents.readAsStringSync(), isNot(contains('SHOULD_NOT_SYNC_WHILE_LOCKED')));
        expect(consolidated.readAsStringSync(), isNot(contains('SHOULD_NOT_SYNC_WHILE_LOCKED')));

        syncLog = File(p.join(sandbox.agentsDir, '.generated', 'sync.log'));
        logExistedBefore = syncLog.existsSync();
        logContentBefore = logExistedBefore ? syncLog.readAsStringSync() : null;

        instructions = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
        await instructions.writeAsString('# Updated Under Lock\n\nMarker: SHOULD_NOT_SYNC_WHILE_LOCKED\n');

        lockDir = Directory(p.join(sandbox.agentsDir, '.generated', 'sync.lock'));
        await lockDir.create(recursive: true);

        triggered = await sandbox.runCli(<String>['sync', '--triggered']);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(triggered.exitCode, 0);
      expect(lockDir.existsSync(), isTrue);
      expect(codexAgents.existsSync(), isTrue);
      expect(codexAgents.readAsStringSync(), isNot(contains('SHOULD_NOT_SYNC_WHILE_LOCKED')));
      expect(consolidated.readAsStringSync(), isNot(contains('SHOULD_NOT_SYNC_WHILE_LOCKED')));
      expect(syncLog.existsSync(), logExistedBefore);
      if (logExistedBefore) {
        expect(syncLog.readAsStringSync(), logContentBefore);
      }
      expect(File(p.join(sandbox.homeDir, '.gemini', 'config', 'AGENTS.md')).existsSync(), isTrue);

      // Remove CLI lock before mounting app so initial bootstrap creates profiles.json cleanly.
      if (lockDir.existsSync()) {
        lockDir.deleteSync(recursive: true);
      }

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
        initialTab: AppTab.overview,
        extraOverrides: <Override>[
          agentSyncEngineProvider.overrideWithValue(fastEngine),
        ],
      );
      expect(find.byType(OverviewScreen), findsOneWidget);

      final profilesFile = File(p.join(sandbox.stateDir, 'profiles.json'));
      final profilesBefore = profilesFile.existsSync() ? profilesFile.readAsStringSync() : null;
      instructions.writeAsStringSync('# Updated Under UI Lock\n\nMarker: SHOULD_NOT_SYNC_WHILE_LOCKED_UI\n');
      lockDir.createSync(recursive: true);

      await tester.tap(find.text('立即同步'));
      await pumpUntilSettled(tester);

      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(find.text('同步锁被占用 (sync.lock)'), findsOneWidget);
      expect(find.text('rmdir "${lockDir.path}"'), findsOneWidget);
      expect(find.text('重试同步'), findsOneWidget);
      expect(codexAgents.readAsStringSync(), isNot(contains('SHOULD_NOT_SYNC_WHILE_LOCKED_UI')));
      expect(consolidated.readAsStringSync(), isNot(contains('SHOULD_NOT_SYNC_WHILE_LOCKED_UI')));
      if (profilesBefore != null) {
        expect(profilesFile.readAsStringSync(), profilesBefore);
      }

      // Delete sync.lock and tap '重试同步' -> verifies clean recovery.
      lockDir.deleteSync(recursive: true);
      await tester.tap(find.text('重试同步'));
      await pumpUntilSettled(tester);

      expect(find.text('同步锁被占用 (sync.lock)'), findsNothing);
      expect(codexAgents.readAsStringSync(), contains('SHOULD_NOT_SYNC_WHILE_LOCKED_UI'));
      expect(consolidated.readAsStringSync(), contains('SHOULD_NOT_SYNC_WHILE_LOCKED_UI'));
    });

    test('E2E-T2-F05-02 stale .generated/sync.lock (>300s) is automatically evicted and sync completes', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      expect((await sandbox.runCli(<String>['init', '--template', 'minimal'])).exitCode, 0);
      final instructions = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
      await instructions.writeAsString('# Stale Lock Recovery\n\nMarker: STALE_LOCK_EVICTED\n');

      final lockDir = Directory(p.join(sandbox.agentsDir, '.generated', 'sync.lock'));
      await lockDir.create(recursive: true);

      final tenMinutesAgo = DateTime.now().subtract(const Duration(minutes: 10));
      final touchRes = await Process.run(
        'touch',
        <String>['-t', _formatTouchTimestamp(tenMinutesAgo), lockDir.path],
      );
      expect(touchRes.exitCode, 0, reason: _stderrText(touchRes));

      final triggered = await sandbox.runCli(<String>['sync', '--triggered']);
      expect(triggered.exitCode, 0, reason: _stderrText(triggered));
      expect(await lockDir.exists(), isFalse);
      expect(
        await File(p.join(sandbox.homeDir, '.gemini', 'config', 'AGENTS.md')).readAsString(),
        contains('STALE_LOCK_EVICTED'),
      );
    });

    test('E2E-T2-F05-03 missing/deleted profile directory fails sync and doctor cleanly with exit 1', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final profileDir = p.join(sandbox.rootDir, 'profiles', 'vanished');
      expect((await sandbox.runCli(<String>['init', '--template', 'minimal'], agentsDir: profileDir)).exitCode, 0);
      expect((await sandbox.runCli(<String>['sync'], agentsDir: profileDir)).exitCode, 0);

      await Directory(profileDir).delete(recursive: true);

      final syncRes = await sandbox.runCli(<String>['sync'], agentsDir: profileDir);
      expect(syncRes.exitCode, 1);
      expect(_stderrText(syncRes), contains('not found'));

      final doctorRes = await sandbox.runCli(<String>['doctor'], agentsDir: profileDir);
      expect(doctorRes.exitCode, 1);
      expect(_stdoutText(doctorRes), contains('[FAIL]'));
    });

    testWidgets('E2E-T2-F05-04 corrupted/empty profiles.json preserves file, surfaces ErrorBanner in UI, and ProfileManager rejects duplicate/blank registrations', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late File registryFile;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        await initAndSync(sandbox, template: TemplateKind.minimal);
        registryFile = File(p.join(sandbox.stateDir, 'profiles.json'));
        await registryFile.writeAsString('{corrupted-json');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final manager = _createProfileManager(sandbox);
      addTearDown(() => tester.runAsync(manager.dispose));

      await tester.runAsync(() async {
        await expectLater(
          () => manager.loadRegistry(autoDiscoverDefault: true),
          throwsA(isA<ProfileRegistryException>()),
        );
      });
      expect(registryFile.readAsStringSync(), '{corrupted-json');

      final handle = await pumpAgentSyncApp(tester, sandbox: sandbox);
      expect(find.text('配置套注册表损坏 (profiles.json)'), findsOneWidget);
      expect(find.text('重新加载'), findsOneWidget);

      await tester.runAsync(() async {
        await registryFile.writeAsString('   ');
        await expectLater(
          () => manager.loadRegistry(autoDiscoverDefault: true),
          throwsA(isA<ProfileRegistryException>()),
        );

        // Remove corrupt file so autoDiscoverDefault registers default-config cleanly.
        await registryFile.delete();
        final discovered = await manager.loadRegistry(autoDiscoverDefault: true);
        expect(discovered.profiles, hasLength(1));

        // Duplicate name, duplicate path (with trailing slash), and blank name must fail.
        await expectLater(
          () => manager.createFromBuiltInTemplate(
            name: discovered.profiles.single.name,
            template: TemplateKind.minimal,
            targetPath: p.join(sandbox.rootDir, 'other'),
          ),
          throwsA(isA<ProfileConflictException>()),
        );
        await expectLater(
          () => manager.registerExistingProfile(
            name: 'unique',
            path: '${sandbox.agentsDir}/',
          ),
          throwsA(isA<ProfileConflictException>()),
        );
        await expectLater(
          () => manager.createFromBuiltInTemplate(
            name: '   ',
            template: TemplateKind.minimal,
            targetPath: p.join(sandbox.rootDir, 'blank-name'),
          ),
          throwsA(isA<ProfileValidationException>()),
        );

        final workProfile = await manager.createFromBuiltInTemplate(
          name: 'work',
          template: TemplateKind.minimal,
          targetPath: p.join(sandbox.rootDir, 'work'),
        );
        expect(workProfile.name, 'work');
      });

      // Recover via bootstrap and navigate to ProfilesScreen within the same ProviderScope.
      await handle.container
          .read(workspaceControllerProvider.notifier)
          .bootstrap();
      handle.container
          .read(navigationProvider.notifier)
          .goTo(AppTab.profiles);
      await pumpUntilSettled(tester);
      expect(find.byType(ProfilesScreen), findsOneWidget);

      await tester.tap(find.text('新建配置套'));
      await tester.pumpAndSettle();
      expect(find.byType(NewOrCloneProfileDialog), findsOneWidget);

      await tester.tap(find.text('创建并立即同步'));
      await tester.pumpAndSettle();
      expect(find.text('请输入配置套名称'), findsOneWidget);
      expect(find.byType(NewOrCloneProfileDialog), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'work');
      await tester.tap(find.text('创建并立即同步'));
      await pumpUntilSettled(tester);

      expect(find.text('配置套操作失败'), findsOneWidget);
      expect(registryFile.readAsStringSync(), contains('"work"'));
    });

    test('E2E-T2-F05-05 ProfileManager.switchProfile aborts cleanly under active SyncLock preserving previous activeProfileId and links', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(
        sandbox,
        lockFactory: (String dir) => SyncLock(
          agentsDir: dir,
          maxAttempts: 1,
          retryDelay: Duration.zero,
        ),
      );
      addTearDown(manager.dispose);

      final profileA = p.join(sandbox.rootDir, 'profiles', 'a');
      final profileB = p.join(sandbox.rootDir, 'profiles', 'b');
      final a = await manager.createFromBuiltInTemplate(
        name: 'A',
        template: TemplateKind.minimal,
        targetPath: profileA,
      );
      final b = await manager.createFromBuiltInTemplate(
        name: 'B',
        template: TemplateKind.minimal,
        targetPath: profileB,
      );
      await File(p.join(profileA, 'global', 'instructions.md')).writeAsString('# A\nMarker: STAY_ON_A\n');
      await File(p.join(profileB, 'global', 'instructions.md')).writeAsString('# B\nMarker: SWITCH_TO_B\n');

      expect((await manager.switchProfile(a.id)).success, isTrue);

      final profilesJsonBefore =
          await File(p.join(sandbox.stateDir, 'profiles.json')).readAsString();
      final targetLock = Directory(p.join(profileB, '.generated', 'sync.lock'));
      await targetLock.create(recursive: true);
      try {
        final switchRes = await manager.switchProfile(b.id);
        expect(switchRes.success, isFalse);
        expect(switchRes.lockBusy, isTrue);
        expect(switchRes.previousProfileId, a.id);
        expect(switchRes.activeProfile?.id, a.id);

        expect(
          await File(p.join(sandbox.stateDir, 'profiles.json')).readAsString(),
          profilesJsonBefore,
        );
        final registry = await manager.loadRegistry(autoDiscoverDefault: false);
        expect(registry.activeProfileId, a.id);
        expect(
          await File(p.join(sandbox.homeDir, '.gemini', 'config', 'AGENTS.md')).readAsString(),
          contains('STAY_ON_A'),
        );
      } finally {
        if (await targetLock.exists()) {
          await targetLock.delete(recursive: true);
        }
      }
    });
  });

  group('Tier 2 Group A — F06 Git Branch Boundaries', () {
    testWidgets('E2E-T2-F06-01 ProfileManager.checkoutBranch and GitBranchDialog abort on dirty conflicting working tree', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late File instructions;
      late GitBranchSwitchResult aborted;
      late ProfileGitStatus status;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        final manager = _createProfileManager(sandbox);
        try {
          final profile = await manager.createFromBuiltInTemplate(
            name: 'dirty-co',
            template: TemplateKind.minimal,
            targetPath: sandbox.agentsDir,
            initGit: true,
            setActive: true,
          );
          instructions = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
          await instructions.writeAsString('# Base v1\n');
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'v1'])).exitCode, 0);

          expect((await sandbox.runGit(sandbox.agentsDir, <String>['checkout', '-b', 'feature/v2'])).exitCode, 0);
          await instructions.writeAsString('# Feature v2\n');
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'v2'])).exitCode, 0);

          expect((await sandbox.runGit(sandbox.agentsDir, <String>['checkout', 'main'])).exitCode, 0);
          await instructions.writeAsString('# Uncommitted Local Edit\n');

          aborted = await manager.checkoutBranch(
            profileId: profile.id,
            branchName: 'feature/v2',
          );
          status = await manager.inspectGit(profile.id);
        } finally {
          await manager.dispose();
        }
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(aborted.success, isFalse);
      expect(aborted.conflictDetected, isTrue);
      expect(status.currentBranch, 'main');
      expect(instructions.readAsStringSync(), '# Uncommitted Local Edit\n');

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.profiles,
      );
      expect(find.byType(ProfilesScreen), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(ProfileCard),
          matching: find.text('main'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GitBranchDialog), findsOneWidget);

      await tester.tap(find.text('feature/v2'));
      await pumpUntilSettled(tester);

      expect(find.text('工作区存在未提交改动，已安全中止切换'), findsOneWidget);
      expect(find.textContaining('global/instructions.md'), findsWidgets);
    });

    testWidgets('E2E-T2-F06-02 detached HEAD is detected on ProfileCard & GitBranchDialog and recovers cleanly on checkoutBranch', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late ProfileGitStatus detachedStatus;
      late ProfileManager manager;
      late AgentProfile profile;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        manager = _createProfileManager(sandbox);
        profile = await manager.createFromBuiltInTemplate(
          name: 'detached-prof',
          template: TemplateKind.minimal,
          targetPath: sandbox.agentsDir,
          initGit: true,
          setActive: true,
        );
        expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
        expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'c1'])).exitCode, 0);
        await File(p.join(sandbox.agentsDir, 'global', 'instructions.md')).writeAsString('# Commit 2\n');
        expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
        expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'c2'])).exitCode, 0);

        expect((await sandbox.runGit(sandbox.agentsDir, <String>['checkout', '--detach', 'HEAD~1'])).exitCode, 0);
        detachedStatus = await manager.inspectGit(profile.id);
        expect((await sandbox.runCli(<String>['sync'])).exitCode, 0);
        expect((await sandbox.runCli(<String>['doctor'])).exitCode, 0);
      });
      addTearDown(() => tester.runAsync(() async {
            await manager.dispose();
            await sandbox.verifyHostUntouchedAndDispose();
          }));

      expect(detachedStatus.detachedHead, isTrue);
      expect(detachedStatus.headSha, isNotNull);

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.profiles,
      );
      expect(
        find.descendant(
          of: find.byType(ProfileCard),
          matching: find.text('detached'),
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(
          of: find.byType(ProfileCard),
          matching: find.text('detached'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GitBranchDialog), findsOneWidget);
      expect(find.textContaining('当前处于 Detached HEAD'), findsOneWidget);

      await tester.tap(find.text('main'));
      await pumpUntilSettled(tester);

      expect(find.byType(GitBranchDialog), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ProfileCard),
          matching: find.text('main'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('E2E-T2-F06-03 invalid and duplicate branch names are rejected cleanly in ProfileManager and GitBranchDialog', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late GitBranchSwitchResult duplicate;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        final manager = _createProfileManager(sandbox);
        try {
          final profile = await manager.createFromBuiltInTemplate(
            name: 'bad-branch-prof',
            template: TemplateKind.minimal,
            targetPath: sandbox.agentsDir,
            initGit: true,
            setActive: true,
          );
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'init'])).exitCode, 0);

          for (final invalid in <String>['bad branch', 'feat..broken', '@{bad}', '--option-like', '']) {
            var rejected = false;
            try {
              final res = await manager.checkoutBranch(
                profileId: profile.id,
                branchName: invalid,
                createNew: true,
              );
              rejected = !res.success;
            } on ProfileValidationException {
              rejected = true;
            }
            expect(rejected, isTrue, reason: 'Expected rejection for "$invalid"');
          }

          duplicate = await manager.checkoutBranch(
            profileId: profile.id,
            branchName: 'main',
            createNew: true,
          );
        } finally {
          await manager.dispose();
        }
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(duplicate.success, isFalse);
      expect(duplicate.errorMessage, contains('already exists'));

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.profiles,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(ProfileCard),
          matching: find.text('main'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GitBranchDialog), findsOneWidget);

      await tester.enterText(find.byType(TextField).last, 'main');
      await tester.tap(find.text('新建并切换'));
      await pumpUntilSettled(tester);

      expect(find.text('分支切换失败'), findsOneWidget);
      expect(find.textContaining('already exists'), findsWidgets);
    });

    test('E2E-T2-F06-04 ProfileManager.checkoutBranch fails cleanly on non-Git profile without breaking sync', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profile = await manager.createFromBuiltInTemplate(
        name: 'non-git-co',
        template: TemplateKind.minimal,
        targetPath: sandbox.agentsDir,
        setActive: true,
      );

      final co = await manager.checkoutBranch(
        profileId: profile.id,
        branchName: 'main',
      );
      expect(co.success, isFalse);
      expect(co.errorMessage, isNotNull);
      expect((await sandbox.runCli(<String>['doctor'])).exitCode, 0);
    });

    test('E2E-T2-F06-05 branch with budget-violating rule flags checkReport failure and recovers on main', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profile = await manager.createFromBuiltInTemplate(
        name: 'budget-branch',
        template: TemplateKind.minimal,
        targetPath: sandbox.agentsDir,
        initGit: true,
        setActive: true,
      );
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'init'])).exitCode, 0);

      expect(
        (await manager.checkoutBranch(
          profileId: profile.id,
          branchName: 'broken-budget',
          createNew: true,
        ))
            .success,
        isTrue,
      );
      final oversizedRule = File(p.join(sandbox.agentsDir, 'rules', 'too-big.md'));
      await oversizedRule.writeAsString('---\ntrigger: always_on\n---\n\n${'a' * 24100}\n');
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'oversized rule'])).exitCode, 0);

      final checkBroken = await sandbox.runCli(<String>['check', sandbox.agentsDir]);
      expect(checkBroken.exitCode, 1);

      final recoverMain = await manager.checkoutBranch(
        profileId: profile.id,
        branchName: 'main',
      );
      expect(recoverMain.success, isTrue);
      expect(recoverMain.checkReport?.passed, isTrue);
      expect(recoverMain.syncResult?.isSuccess, isTrue);
      expect((await sandbox.runCli(<String>['doctor'])).exitCode, 0);
    });
  });

  group('Tier 2 Group A — F07 Template Boundaries', () {
    test('E2E-T2-F07-01 ProfileManager.applyTemplate(addMissingOnly) preserves customized file while adding missing assets', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profile = await manager.createFromBuiltInTemplate(
        name: 'keep-custom',
        template: TemplateKind.minimal,
        targetPath: sandbox.agentsDir,
        setActive: true,
      );
      final instructions = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
      await instructions.writeAsString('# KEEP_CUSTOM_CONTENT\n');

      final res = await manager.applyTemplate(
        profileId: profile.id,
        templateId: 'standard',
        mode: TemplateApplyMode.addMissingOnly,
      );
      expect(res.createdCount, greaterThan(0));
      expect(res.syncResult?.isSuccess, isTrue);
      expect(await instructions.readAsString(), '# KEEP_CUSTOM_CONTENT\n');
      expect(File(p.join(sandbox.agentsDir, 'agents', 'diff-auditor.md')).existsSync(), isTrue);
      expect((await sandbox.runCli(<String>['doctor'])).exitCode, 0);
    });

    testWidgets('E2E-T2-F07-02 ProfileManager.saveAsTemplate and SaveAsTemplateDialog reject blank names and confine slugs under templatesRoot', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late String templatesRoot;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        final manager = _createProfileManager(sandbox);
        try {
          final profile = await manager.createFromBuiltInTemplate(
            name: 'tpl-src',
            template: TemplateKind.minimal,
            targetPath: sandbox.agentsDir,
            setActive: true,
          );
          templatesRoot = p.join(sandbox.stateDir, 'templates');

          for (final blankName in <String>['', '   ', '\n\t']) {
            await expectLater(
              () => manager.saveAsTemplate(profileId: profile.id, templateName: blankName),
              throwsA(isA<ProfileValidationException>()),
            );
          }
          expect(Directory(templatesRoot).existsSync(), isFalse);

          // Path-like names are sanitized via ProfileRegistryStore.slugify strictly inside templatesRoot.
          for (final rawName in <String>['../escape', 'a/b', r'a\b', '/absolute']) {
            final saved = await manager.saveAsTemplate(
              profileId: profile.id,
              templateName: rawName,
              overwrite: true,
            );
            expect(p.isWithin(templatesRoot, saved.payloadPath), isTrue);
            expect(File(p.join(sandbox.stateDir, 'escape')).existsSync(), isFalse);
          }
        } finally {
          await manager.dispose();
        }
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.profiles,
      );
      await tester.ensureVisible(find.text('保存当前为模板'));
      await tester.tap(find.text('保存当前为模板'));
      await tester.pumpAndSettle();
      expect(find.byType(SaveAsTemplateDialog), findsOneWidget);

      await tester.tap(find.text('保存模板'));
      await tester.pumpAndSettle();
      expect(find.text('请输入模板名称'), findsOneWidget);
      expect(find.byType(SaveAsTemplateDialog), findsOneWidget);
    });

    testWidgets('E2E-T2-F07-03 built-in standard and minimal templates are protected in ProfileManager and TemplateCard UI', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        final manager = _createProfileManager(sandbox);
        try {
          final profile = await manager.createFromBuiltInTemplate(
            name: 'protect-tpl',
            template: TemplateKind.minimal,
            targetPath: sandbox.agentsDir,
            setActive: true,
          );

          for (final builtIn in <String>['standard', 'minimal']) {
            await expectLater(
              () => manager.saveAsTemplate(
                profileId: profile.id,
                templateName: builtIn,
                overwrite: true,
              ),
              throwsA(isA<ProfileConflictException>()),
            );
            await expectLater(
              () => manager.deleteCustomTemplate(builtIn),
              throwsA(isA<ProfileValidationException>()),
            );
          }
        } finally {
          await manager.dispose();
        }
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final builtInDir = Directory(p.join(sandbox.toolDir, 'templates'));
      final before = sandbox.snapshotTree(builtInDir);
      expect(Directory(p.join(builtInDir.path, 'standard')).existsSync(), isTrue);
      expect(Directory(p.join(builtInDir.path, 'minimal')).existsSync(), isTrue);
      expect(sandbox.snapshotTree(builtInDir), equals(before));

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.profiles,
      );
      expect(
        find.descendant(
          of: find.byType(TemplateCard),
          matching: find.text('删除'),
        ),
        findsNothing,
      );

      await tester.ensureVisible(find.text('保存当前为模板'));
      await tester.tap(find.text('保存当前为模板'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'standard');
      await tester.tap(find.text('保存模板'));
      await pumpUntilSettled(tester);

      expect(find.text('配置套操作失败'), findsOneWidget);
    });

    testWidgets('E2E-T2-F07-04 custom template missing global/instructions.md fails validation, sync exits 1, and type-mismatched template.json does not hang bootstrap', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late ProfileManager manager;
      late String brokenProfile;
      late ProcessResult syncRes;
      late List<ProfileTemplate> listed;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        manager = _createProfileManager(sandbox);
        final base = await manager.createFromBuiltInTemplate(
          name: 'broken-tpl-base',
          template: TemplateKind.minimal,
          targetPath: sandbox.agentsDir,
          setActive: true,
        );
        final tpl = await manager.saveAsTemplate(
          profileId: base.id,
          templateName: 'broken-tpl',
        );
        // Delete canonical instructions.md from the saved template payload to simulate broken template.
        await File(p.join(tpl.payloadPath, 'global', 'instructions.md')).delete();

        brokenProfile = p.join(sandbox.rootDir, 'profiles', 'broken');
        await manager.createFromCustomTemplate(
          name: 'broken',
          templateId: tpl.id,
          targetPath: brokenProfile,
        );
        syncRes = await sandbox.runCli(<String>['sync'], agentsDir: brokenProfile);

        final badTplDir = Directory(p.join(sandbox.stateDir, 'templates', 'bad-tpl'));
        await Directory(p.join(badTplDir.path, 'payload', 'global')).create(recursive: true);
        await File(p.join(badTplDir.path, 'payload', 'global', 'instructions.md'))
            .writeAsString('# Bad Template\n');
        await File(p.join(badTplDir.path, 'template.json')).writeAsString(
          '{"id": "bad-tpl", "name": "Bad Template", "description": 123}',
        );
        listed = await manager.listTemplates();
      });
      addTearDown(() => tester.runAsync(() async {
            await manager.dispose();
            await sandbox.verifyHostUntouchedAndDispose();
          }));

      expect(syncRes.exitCode, 1);
      expect(_stderrText(syncRes), contains('not found'));
      expect(listed.any((ProfileTemplate t) => t.id == 'bad-tpl' && t.description == null), isTrue);

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.profiles,
      );
      expect(tester.takeException(), isNull);
      expect(handle.container.read(workspaceControllerProvider).isInitialLoading, isFalse);
      expect(find.byType(ProfilesScreen), findsOneWidget);
      expect(find.text('Bad Template'), findsOneWidget);
    });

    test('E2E-T2-F07-05 ProfileManager.saveAsTemplate strips .git, .generated, and lock files completely', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profile = await manager.createFromBuiltInTemplate(
        name: 'strip-src',
        template: TemplateKind.standard,
        targetPath: sandbox.agentsDir,
        initGit: true,
        setActive: true,
      );
      final lockDir = Directory(p.join(sandbox.agentsDir, '.generated', 'sync.lock'));
      await lockDir.create(recursive: true);

      final saved = await manager.saveAsTemplate(
        profileId: profile.id,
        templateName: 'clean-export',
      );

      final tree = sandbox.snapshotTree(Directory(saved.payloadPath));
      expect(tree.keys.any((String k) => k == '.git' || k.startsWith('.git/')), isFalse);
      expect(tree.keys.any((String k) => k.startsWith('.generated')), isFalse);
      expect(tree.keys.any((String k) => k.endsWith('.lock')), isFalse);
      expect(tree.containsKey('global/instructions.md'), isTrue);
      expect(tree.containsKey('rules/tool-guidance.md'), isTrue);
    });
  });
}
