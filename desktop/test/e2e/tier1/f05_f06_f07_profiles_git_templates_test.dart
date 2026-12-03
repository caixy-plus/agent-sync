import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/features/profiles/profiles_screen.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/profile_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/isolated_sandbox.dart';

ProfileManager _createProfileManager(IsolatedSandbox sandbox) {
  final engine = CliEngineAdapter(env: sandbox.envContext);
  return ProfileManager(env: sandbox.envContext, engine: engine);
}

void main() {
  group('Tier 1 Group A — F05 Multi-Profile Registry & Switching', () {
    test('E2E-T1-F05-01 persists multi-profile registry JSON strictly under stateDir via ProfileManager', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final defaultProfile = await manager.createFromBuiltInTemplate(
        name: 'default-config',
        template: TemplateKind.minimal,
        targetPath: sandbox.agentsDir,
        setActive: true,
      );
      final workDir = p.join(sandbox.rootDir, 'profiles', 'work-rust-team');
      final workProfile = await manager.createFromBuiltInTemplate(
        name: 'work-rust-team',
        template: TemplateKind.standard,
        targetPath: workDir,
        initGit: true,
      );

      final registryFile = File(p.join(sandbox.stateDir, 'profiles.json'));
      expect(registryFile.existsSync(), isTrue);
      expect(p.isWithin(sandbox.stateDir, registryFile.path), isTrue);

      final loaded = await manager.loadRegistry(autoDiscoverDefault: false);
      expect(loaded.activeProfileId, defaultProfile.id);
      expect(loaded.profiles.length, 2);
      expect(loaded.profiles[1].id, workProfile.id);
      expect(loaded.profiles[1].path, workDir);
      expect(loaded.profiles[1].isDefault, isFalse);

      final decoded =
          jsonDecode(await registryFile.readAsString()) as Map<String, Object?>;
      expect(decoded['activeProfileId'], defaultProfile.id);
    });

    test('E2E-T1-F05-02 switching active profile via ProfileManager acquires sync.lock and re-syncs 5 agents', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profileA = p.join(sandbox.rootDir, 'profiles', 'profile-a');
      final profileB = p.join(sandbox.rootDir, 'profiles', 'profile-b');

      final a = await manager.createFromBuiltInTemplate(
        name: 'A',
        template: TemplateKind.minimal,
        targetPath: profileA,
      );
      final b = await manager.createFromBuiltInTemplate(
        name: 'B',
        template: TemplateKind.standard,
        targetPath: profileB,
      );

      await File(p.join(profileA, 'global', 'instructions.md')).writeAsString(
        '# Profile A Canonical\n\nMarker: PROFILE_A_ACTIVE\n',
      );
      await File(p.join(profileB, 'global', 'instructions.md')).writeAsString(
        '# Profile B Canonical\n\nMarker: PROFILE_B_ACTIVE\n',
      );

      final switchA = await manager.switchProfile(a.id);
      expect(switchA.success, isTrue, reason: switchA.errorMessage);

      final agyAgents = File(p.join(sandbox.homeDir, '.gemini', 'config', 'AGENTS.md'));
      expect(await agyAgents.readAsString(), contains('PROFILE_A_ACTIVE'));
      expect(
        Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'code-review')).existsSync(),
        isFalse,
      );

      final switchB = await manager.switchProfile(b.id);
      expect(switchB.success, isTrue, reason: switchB.errorMessage);
      expect(switchB.previousProfileId, a.id);
      expect(switchB.activeProfile?.id, b.id);
      expect(Directory(p.join(profileB, '.generated', 'sync.lock')).existsSync(), isFalse);
      expect(await agyAgents.readAsString(), contains('PROFILE_B_ACTIVE'));
      expect(
        File(p.join(sandbox.homeDir, '.claude', 'skills', 'code-review', 'SKILL.md')).existsSync(),
        isTrue,
      );
      expect((await sandbox.runCli(<String>['doctor'], agentsDir: profileB)).exitCode, 0);
    });

    test('E2E-T1-F05-03 ProfileManager.cloneProfile excludes .generated and locks and passes sync + doctor', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final sourcePath = p.join(sandbox.rootDir, 'profiles', 'source');
      final clonedPath = p.join(sandbox.rootDir, 'profiles', 'cloned');

      final source = await manager.createFromBuiltInTemplate(
        name: 'source',
        template: TemplateKind.standard,
        targetPath: sourcePath,
        setActive: true,
      );
      final sourceGenerated = Directory(p.join(sourcePath, '.generated'));
      expect(await sourceGenerated.exists(), isTrue);
      await File(p.join(sourceGenerated.path, 'stale.lock')).writeAsString('locked');

      final cloned = await manager.cloneProfile(
        sourceProfileId: source.id,
        newName: 'cloned',
        targetPath: clonedPath,
        setActive: true,
      );

      expect(cloned.path, clonedPath);
      expect(Directory(p.join(clonedPath, '.generated', 'stale.lock')).existsSync(), isFalse);
      expect(File(p.join(clonedPath, '.generated', 'stale.lock')).existsSync(), isFalse);
      expect(File(p.join(clonedPath, 'global', 'instructions.md')).existsSync(), isTrue);
      expect(File(p.join(clonedPath, 'rules', 'frontend-ui.md')).existsSync(), isTrue);
      expect((await sandbox.runCli(<String>['doctor'], agentsDir: clonedPath)).exitCode, 0);
      expect(
        File(p.join(clonedPath, '.generated', 'AGENTS.consolidated.md')).existsSync(),
        isTrue,
      );
    });

    test('E2E-T1-F05-04 ProfileManager.updateProfile renames metadata preserving path and passes re-sync', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profileDir = p.join(sandbox.rootDir, 'profiles', 'team-alpha');
      final created = await manager.createFromBuiltInTemplate(
        name: 'team-alpha',
        template: TemplateKind.minimal,
        targetPath: profileDir,
        setActive: true,
      );

      final renamed = await manager.updateProfile(
        profileId: created.id,
        name: 'rust-platform',
        notes: 'Renamed in E2E',
      );
      expect(renamed.name, 'rust-platform');
      expect(renamed.path, profileDir);
      expect(renamed.notes, 'Renamed in E2E');

      final reloaded = await manager.loadRegistry(autoDiscoverDefault: false);
      expect(reloaded.findById(created.id)?.name, 'rust-platform');
      expect(reloaded.findById(created.id)?.path, profileDir);

      expect((await sandbox.runCli(<String>['sync'], agentsDir: profileDir)).exitCode, 0);
      expect((await sandbox.runCli(<String>['doctor'], agentsDir: profileDir)).exitCode, 0);
    });

    testWidgets('E2E-T1-F05-05 ProfilesScreen deletes inactive profile via UI confirmation and updates disk & profiles.json', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late String activeDir;
      late String inactiveDir;
      late String activeId;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        final manager = _createProfileManager(sandbox);
        activeDir = p.join(sandbox.rootDir, 'profiles', 'active');
        inactiveDir = p.join(sandbox.rootDir, 'profiles', 'inactive');

        final active = await manager.createFromBuiltInTemplate(
          name: 'Active',
          template: TemplateKind.minimal,
          targetPath: activeDir,
          setActive: true,
        );
        activeId = active.id;
        await manager.createFromBuiltInTemplate(
          name: 'Inactive',
          template: TemplateKind.minimal,
          targetPath: inactiveDir,
        );
        await manager.dispose();
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(Directory(inactiveDir).existsSync(), isTrue);

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.profiles,
      );
      expect(find.byType(ProfilesScreen), findsOneWidget);
      expect(find.text('Active'), findsWidgets);
      expect(find.text('Inactive'), findsOneWidget);

      final inactiveCard = find.ancestor(
        of: find.text('Inactive'),
        matching: find.byType(ProfileCard),
      );
      final deleteBtn = find.descendant(
        of: inactiveCard,
        matching: find.text('删除'),
      );
      await tester.ensureVisible(deleteBtn);
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();

      await tester.tap(find.text('同时删除磁盘目录及所有文件（不可恢复）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认删除'));
      await pumpUntilSettled(tester);

      expect(find.text('Active'), findsWidgets);
      expect(find.text('Inactive'), findsNothing);
      expect(Directory(inactiveDir).existsSync(), isFalse);

      final registryFile = File(p.join(sandbox.stateDir, 'profiles.json'));
      final decoded =
          jsonDecode(registryFile.readAsStringSync()) as Map<String, Object?>;
      expect(decoded['activeProfileId'], activeId);
      final profilesJson = decoded['profiles']! as List<Object?>;
      expect(profilesJson, hasLength(1));
      expect((profilesJson.single as Map<String, Object?>)['name'], 'Active');
    });
  });

  group('Tier 1 Group A — F06 Git Branch Switch & Create', () {
    test('E2E-T1-F06-01 ProfileManager.inspectGit detects .git repo and lists local branches accurately', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profile = await manager.createFromBuiltInTemplate(
        name: 'git-prof',
        template: TemplateKind.minimal,
        targetPath: sandbox.agentsDir,
        initGit: true,
      );
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'chore: init'])).exitCode, 0);
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['checkout', '-b', 'feat/strict-rules'])).exitCode, 0);
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['checkout', 'main'])).exitCode, 0);

      final gitStatus = await manager.inspectGit(profile.id);
      expect(gitStatus.isGitRepo, isTrue);
      expect(gitStatus.detachedHead, isFalse);
      expect(gitStatus.currentBranch, 'main');
      expect(gitStatus.localBranches, containsAll(<String>['main', 'feat/strict-rules']));
    });

    test('E2E-T1-F06-02 ProfileManager.checkoutBranch(createNew: true) creates branch and auto-runs check + sync', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profile = await manager.createFromBuiltInTemplate(
        name: 'branch-prof',
        template: TemplateKind.minimal,
        targetPath: sandbox.agentsDir,
        initGit: true,
        setActive: true,
      );
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'chore: init'])).exitCode, 0);

      final branchRes = await manager.checkoutBranch(
        profileId: profile.id,
        branchName: 'feat/exp-rule',
        createNew: true,
      );
      expect(branchRes.success, isTrue, reason: branchRes.errorMessage);
      expect(branchRes.currentBranch, 'feat/exp-rule');
      expect(branchRes.checkReport?.passed, isTrue);
      expect(branchRes.syncResult?.isSuccess, isTrue);

      await File(p.join(sandbox.agentsDir, 'rules', 'exp.md')).writeAsString(
        '---\n'
        'trigger: always_on\n'
        'description: Experimental rule on branch\n'
        '---\n\n'
        '# Experimental Rule\n'
        '- Always log branch rule marker: EXP_BRANCH_RULE_OK\n',
      );
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'feat: add exp rule'])).exitCode, 0);

      final switchRes = await manager.checkoutBranch(
        profileId: profile.id,
        branchName: 'feat/exp-rule',
      );
      expect(switchRes.success, isTrue);

      final codexAgents = File(p.join(sandbox.homeDir, '.codex', 'AGENTS.md'));
      expect(await codexAgents.readAsString(), contains('EXP_BRANCH_RULE_OK'));
      expect(File(p.join(sandbox.homeDir, '.cursor', 'rules', 'exp.mdc')).existsSync(), isTrue);
    });

    test('E2E-T1-F06-03 switching back from feature branch to main via ProfileManager prunes removed branch rules', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profile = await manager.createFromBuiltInTemplate(
        name: 'prune-prof',
        template: TemplateKind.minimal,
        targetPath: sandbox.agentsDir,
        initGit: true,
        setActive: true,
      );
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'chore: init'])).exitCode, 0);

      expect(
        (await manager.checkoutBranch(
          profileId: profile.id,
          branchName: 'feat/exp-rule',
          createNew: true,
        ))
            .success,
        isTrue,
      );
      await File(p.join(sandbox.agentsDir, 'rules', 'exp.md')).writeAsString(
        '---\ntrigger: always_on\n---\n\nBranch-only marker: EXP_ONLY\n',
      );
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
      expect((await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'feat: exp'])).exitCode, 0);
      expect((await sandbox.runCli(<String>['sync'])).exitCode, 0);
      expect(File(p.join(sandbox.homeDir, '.gemini', 'config', 'rules', 'exp.md')).existsSync(), isTrue);

      final backMain = await manager.checkoutBranch(
        profileId: profile.id,
        branchName: 'main',
      );
      expect(backMain.success, isTrue, reason: backMain.errorMessage);
      expect(backMain.checkReport?.passed, isTrue);
      expect(backMain.syncResult?.isSuccess, isTrue);
      expect((await sandbox.runCli(<String>['doctor'])).exitCode, 0);

      expect(File(p.join(sandbox.homeDir, '.gemini', 'config', 'rules', 'exp.md')).existsSync(), isFalse);
      expect(File(p.join(sandbox.homeDir, '.claude', 'rules', 'exp.md')).existsSync(), isFalse);
      expect(File(p.join(sandbox.homeDir, '.cursor', 'rules', 'exp.mdc')).existsSync(), isFalse);
      expect(
        await File(p.join(sandbox.homeDir, '.codex', 'AGENTS.md')).readAsString(),
        isNot(contains('EXP_ONLY')),
      );
    });

    test('E2E-T1-F06-04 non-Git profile reports isGitRepo=false via ProfileManager.inspectGit while sync + doctor succeed', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profile = await manager.createFromBuiltInTemplate(
        name: 'no-git',
        template: TemplateKind.minimal,
        targetPath: sandbox.agentsDir,
        setActive: true,
      );
      expect(Directory(p.join(sandbox.agentsDir, '.git')).existsSync(), isFalse);

      final status = await manager.inspectGit(profile.id);
      expect(status.isGitRepo, isFalse);
      expect(status.localBranches, isEmpty);
      expect((await sandbox.runCli(<String>['doctor'])).exitCode, 0);
    });

    test('E2E-T1-F06-05 branch switch in non-default profile updates agent targets when active', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final clientProfilePath = p.join(sandbox.rootDir, 'profiles', 'client-a');
      final clientProfile = await manager.createFromBuiltInTemplate(
        name: 'client-a',
        template: TemplateKind.minimal,
        targetPath: clientProfilePath,
        initGit: true,
        setActive: true,
      );
      expect((await sandbox.runGit(clientProfilePath, <String>['add', '-A'])).exitCode, 0);
      expect((await sandbox.runGit(clientProfilePath, <String>['commit', '-m', 'init'])).exitCode, 0);

      expect(
        (await manager.checkoutBranch(
          profileId: clientProfile.id,
          branchName: 'client-b',
          createNew: true,
        ))
            .success,
        isTrue,
      );
      await File(p.join(clientProfilePath, 'global', 'instructions.md')).writeAsString(
        '# Client B Instructions\n\nMarker: CLIENT_B_BRANCH\n',
      );
      expect((await sandbox.runGit(clientProfilePath, <String>['add', '-A'])).exitCode, 0);
      expect((await sandbox.runGit(clientProfilePath, <String>['commit', '-m', 'client-b instructions'])).exitCode, 0);

      final switchRes = await manager.checkoutBranch(
        profileId: clientProfile.id,
        branchName: 'client-b',
      );
      expect(switchRes.success, isTrue);
      expect(switchRes.syncResult?.isSuccess, isTrue);
      expect((await sandbox.runCli(<String>['doctor'], agentsDir: clientProfilePath)).exitCode, 0);

      expect(
        await File(p.join(sandbox.homeDir, '.gemini', 'config', 'AGENTS.md')).readAsString(),
        contains('CLIENT_B_BRANCH'),
      );
    });
  });

  group('Tier 1 Group A — F07 Template Library Apply & Custom Templates', () {
    test('E2E-T1-F07-01 built-in templates resolve via ProfileManager.listTemplates and stay unmodified', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final builtInTemplates = Directory(p.join(sandbox.toolDir, 'templates'));
      final before = sandbox.snapshotTree(builtInTemplates);

      final templates = await manager.listTemplates();
      final builtInIds = templates.where((t) => t.isBuiltIn).map((t) => t.id).toSet();
      expect(builtInIds, containsAll(<String>['standard', 'minimal']));

      await manager.createFromBuiltInTemplate(
        name: 'std-check',
        template: TemplateKind.standard,
        targetPath: sandbox.agentsDir,
        setActive: true,
      );
      expect(sandbox.snapshotTree(builtInTemplates), equals(before));
    });

    test('E2E-T1-F07-02 ProfileManager.applyTemplate upgrades minimal profile to standard cleanly', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profile = await manager.createFromBuiltInTemplate(
        name: 'upgrade-target',
        template: TemplateKind.minimal,
        targetPath: sandbox.agentsDir,
        setActive: true,
      );
      expect(Directory(p.join(sandbox.agentsDir, 'agents')).existsSync(), isFalse);

      final applyRes = await manager.applyTemplate(
        profileId: profile.id,
        templateId: 'standard',
        mode: TemplateApplyMode.addMissingOnly,
      );
      expect(applyRes.createdCount, greaterThan(0));
      expect(applyRes.syncResult?.isSuccess, isTrue);
      expect((await sandbox.runCli(<String>['doctor'])).exitCode, 0);

      for (final skill in kStandardSkills) {
        expect(
          File(p.join(sandbox.homeDir, '.claude', 'skills', skill, 'SKILL.md')).existsSync(),
          isTrue,
        );
      }
      for (final agent in kStandardSubagents) {
        expect(
          File(p.join(sandbox.homeDir, '.claude', 'agents', agent)).existsSync(),
          isTrue,
        );
      }
    });

    test('E2E-T1-F07-03 ProfileManager.saveAsTemplate excludes .git, .generated, and locks under stateDir', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final profile = await manager.createFromBuiltInTemplate(
        name: 'src-std',
        template: TemplateKind.standard,
        targetPath: sandbox.agentsDir,
        initGit: true,
        setActive: true,
      );
      await File(p.join(sandbox.agentsDir, 'rules', 'team-ui.md')).writeAsString(
        '---\ntrigger: glob\npaths: ["*.tsx"]\n---\n\n# Frontend Team Rule\n',
      );
      await File(p.join(sandbox.agentsDir, '.generated', 'temp.lock')).writeAsString('lock');

      final saved = await manager.saveAsTemplate(
        profileId: profile.id,
        templateName: 'frontend-team',
        description: 'Frontend engineering preset',
      );

      expect(saved.isBuiltIn, isFalse);
      expect(p.isWithin(sandbox.stateDir, saved.payloadPath), isTrue);
      expect(File(p.join(saved.payloadPath, 'global', 'instructions.md')).existsSync(), isTrue);
      expect(File(p.join(saved.payloadPath, 'rules', 'team-ui.md')).existsSync(), isTrue);
      expect(Directory(p.join(saved.payloadPath, '.git')).existsSync(), isFalse);
      expect(Directory(p.join(saved.payloadPath, '.generated')).existsSync(), isFalse);
      expect(File(p.join(saved.payloadPath, 'temp.lock')).existsSync(), isFalse);
    });

    test('E2E-T1-F07-04 ProfileManager.createFromCustomTemplate instantiates synced healthy profile', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final seedDir = p.join(sandbox.rootDir, 'profiles', 'seed');
      final seedProfile = await manager.createFromBuiltInTemplate(
        name: 'seed-rust',
        template: TemplateKind.minimal,
        targetPath: seedDir,
      );
      await File(p.join(seedDir, 'global', 'instructions.md')).writeAsString(
        '# Custom Rust Template\n\nMarker: CUSTOM_RUST_TEMPLATE\n',
      );
      await File(p.join(seedDir, 'rules', 'custom-rust.md')).writeAsString(
        '---\ntrigger: always_on\n---\n\n# Custom Rust Rule\n',
      );

      final customTpl = await manager.saveAsTemplate(
        profileId: seedProfile.id,
        templateName: 'custom-rust',
      );

      final newProfileDir = p.join(sandbox.rootDir, 'profiles', 'from-custom');
      await manager.createFromCustomTemplate(
        name: 'from-custom',
        templateId: customTpl.id,
        targetPath: newProfileDir,
        setActive: true,
      );

      expect((await sandbox.runCli(<String>['check', newProfileDir])).exitCode, 0);
      expect((await sandbox.runCli(<String>['doctor'], agentsDir: newProfileDir)).exitCode, 0);
      expect(
        await File(p.join(sandbox.homeDir, '.gemini', 'config', 'AGENTS.md')).readAsString(),
        contains('CUSTOM_RUST_TEMPLATE'),
      );
    });

    test('E2E-T1-F07-05 ProfileManager.deleteCustomTemplate leaves derived profile and built-in templates intact', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = _createProfileManager(sandbox);
      addTearDown(manager.dispose);

      final baseProfile = await manager.createFromBuiltInTemplate(
        name: 'base',
        template: TemplateKind.minimal,
        targetPath: sandbox.agentsDir,
      );
      final tpl = await manager.saveAsTemplate(
        profileId: baseProfile.id,
        templateName: 'ephemeral-tpl',
      );

      final derivedDir = p.join(sandbox.rootDir, 'profiles', 'derived');
      await manager.createFromCustomTemplate(
        name: 'derived',
        templateId: tpl.id,
        targetPath: derivedDir,
        setActive: true,
      );

      await manager.deleteCustomTemplate(tpl.id);
      expect(Directory(tpl.payloadPath).existsSync(), isFalse);
      final remaining = await manager.listTemplates();
      expect(remaining.any((t) => t.id == tpl.id), isFalse);
      expect((await sandbox.runCli(<String>['doctor'], agentsDir: derivedDir)).exitCode, 0);
      expect(Directory(p.join(sandbox.toolDir, 'templates', 'minimal')).existsSync(), isTrue);
      expect(Directory(p.join(sandbox.toolDir, 'templates', 'standard')).existsSync(), isTrue);
    });
  });
}
