import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('ProfileManager Git Branching & Custom Templates', () {
    late Directory tempRoot;
    late String homeDir;
    late String defaultAgentsDir;
    late String appDataDir;
    late String toolDir;
    late EnvContext env;
    late CliEngineAdapter engine;
    late ProfileManager manager;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_prof_gt_');
      homeDir = p.join(tempRoot.path, 'home');
      defaultAgentsDir = p.join(homeDir, '.agent-config');
      appDataDir = p.join(tempRoot.path, 'app_data');
      Directory(homeDir).createSync(recursive: true);
      Directory(appDataDir).createSync(recursive: true);
      toolDir = _findRepoToolDir();

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: defaultAgentsDir,
        appDataDirOverride: appDataDir,
        toolDirOverride: toolDir,
        isIsolatedTestModeOverride: true,
      );
      engine = CliEngineAdapter(env: env);
      manager = ProfileManager(env: env, engine: engine);
    });

    tearDown(() async {
      await manager.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('checkoutBranch handles branch create/switch, dirty conflict abort, and inactive profile isolation', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
        initGit: true,
      );
      await manager.loadRegistry();
      await manager.switchProfile('default');

      // Initial commit on default branch.
      _git(defaultAgentsDir, const <String>['config', 'user.email', 'test@example.com']);
      _git(defaultAgentsDir, const <String>['config', 'user.name', 'Test User']);
      _git(defaultAgentsDir, const <String>['add', '-A']);
      _git(defaultAgentsDir, const <String>['commit', '-m', 'init']);

      // Create new branch on active profile.
      final createdRes = await manager.checkoutBranch(
        profileId: 'default',
        branchName: 'feat/test',
        createNew: true,
      );
      expect(createdRes.success, isTrue, reason: createdRes.errorMessage);
      expect(createdRes.currentBranch, 'feat/test');
      expect(createdRes.checkReport?.passed, isTrue);
      expect(createdRes.syncResult?.isSuccess, isTrue);

      // Modify global/instructions.md and commit on feat/test, then dirty it on main.
      final instrFile = File(p.join(defaultAgentsDir, 'global', 'instructions.md'));
      final originalContent = instrFile.readAsStringSync();
      instrFile.writeAsStringSync('$originalContent\n# Feat branch line\n');
      _git(defaultAgentsDir, const <String>['add', '-A']);
      _git(defaultAgentsDir, const <String>['commit', '-m', 'feat change']);

      final statusBefore = await manager.inspectGit('default');
      final baseBranch = statusBefore.localBranches.firstWhere((b) => b != 'feat/test');
      final backRes = await manager.checkoutBranch(
        profileId: 'default',
        branchName: baseBranch,
      );
      expect(backRes.success, isTrue);

      // Dirty conflicting modification on baseBranch -> checkout must abort cleanly.
      instrFile.writeAsStringSync('$originalContent\n# Conflicting uncommitted edit\n');
      final conflictRes = await manager.checkoutBranch(
        profileId: 'default',
        branchName: 'feat/test',
      );
      expect(conflictRes.success, isFalse);
      expect(conflictRes.conflictDetected, isTrue);
      expect(conflictRes.dirtyFiles, isNotEmpty);

      // Inactive profile branch switch must NOT hijack active agent symlinks.
      final inactive = await manager.createFromBuiltInTemplate(
        name: 'InactiveRepo',
        template: TemplateKind.minimal,
        initGit: true,
      );
      _git(inactive.path, const <String>['config', 'user.email', 'test@example.com']);
      _git(inactive.path, const <String>['config', 'user.name', 'Test User']);
      _git(inactive.path, const <String>['add', '-A']);
      _git(inactive.path, const <String>['commit', '-m', 'init']);

      final inactiveSwitch = await manager.checkoutBranch(
        profileId: inactive.id,
        branchName: 'feat/inactive',
        createNew: true,
      );
      expect(inactiveSwitch.success, isTrue);
      expect(inactiveSwitch.checkReport?.passed, isTrue);
      expect(inactiveSwitch.syncResult, isNull);

      final agyLink = Link(p.join(homeDir, '.gemini', 'config', 'AGENTS.md'));
      expect(
        p.normalize(agyLink.resolveSymbolicLinksSync()),
        p.normalize(File(p.join(defaultAgentsDir, 'global', 'instructions.md')).resolveSymbolicLinksSync()),
      );
    }, timeout: Platform.isWindows ? const Timeout(Duration(minutes: 3)) : null);

    test('custom templates: saveAsTemplate, applyTemplate (addMissingOnly & overwriteCanonical), createFromCustomTemplate, deleteCustomTemplate', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      await manager.loadRegistry();

      // Add a custom rule to default profile before saving template.
      final ruleFile = File(p.join(defaultAgentsDir, 'rules', 'custom-rule.md'));
      ruleFile.parent.createSync(recursive: true);
      ruleFile.writeAsStringSync(
        '---\ntrigger: always_on\n---\n\nAlways follow custom rule.\n',
      );

      final saved = await manager.saveAsTemplate(
        profileId: 'default',
        templateName: 'Team Baseline',
        description: 'Custom baseline',
      );
      expect(saved.isBuiltIn, isFalse);
      expect(saved.id, 'team-baseline');

      final templates = await manager.listTemplates();
      expect(templates.map((t) => t.id), containsAll(<String>['standard', 'minimal', 'team-baseline']));

      // Create new profile from custom template.
      final fromCustom = await manager.createFromCustomTemplate(
        name: 'From Custom',
        templateId: 'team-baseline',
      );
      expect(
        File(p.join(fromCustom.path, 'rules', 'custom-rule.md')).existsSync(),
        isTrue,
      );
      final check = await engine.checkAll(agentsDir: fromCustom.path);
      expect(check.passed, isTrue, reason: check.allViolations.join('\n'));
      final syncRes = await engine.sync(agentsDir: fromCustom.path);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);
      final doctor = await engine.doctor(agentsDir: fromCustom.path);
      expect(doctor.isHealthy, isTrue, reason: doctor.rawOutput);

      // Modify target profile and test addMissingOnly vs overwriteCanonical.
      final targetInstr = File(p.join(fromCustom.path, 'global', 'instructions.md'));
      targetInstr.writeAsStringSync('# Modified local instructions\n');
      File(p.join(fromCustom.path, 'rules', 'custom-rule.md')).deleteSync();

      final addRes = await manager.applyTemplate(
        profileId: fromCustom.id,
        templateId: 'team-baseline',
        mode: TemplateApplyMode.addMissingOnly,
      );
      expect(addRes.createdCount, 1);
      expect(addRes.skippedCount, greaterThan(0));
      expect(targetInstr.readAsStringSync(), '# Modified local instructions\n');
      expect(addRes.syncResult, isNull); // Inactive profile does not sync.

      final overwriteRes = await manager.applyTemplate(
        profileId: fromCustom.id,
        templateId: 'team-baseline',
        mode: TemplateApplyMode.overwriteCanonical,
      );
      expect(overwriteRes.overwrittenCount, greaterThan(0));
      expect(
        targetInstr.readAsStringSync(),
        File(p.join(defaultAgentsDir, 'global', 'instructions.md')).readAsStringSync(),
      );

      // Delete guards for built-in templates vs custom templates.
      await expectLater(
        manager.deleteCustomTemplate('standard'),
        throwsA(isA<ProfileValidationException>()),
      );
      await manager.deleteCustomTemplate('team-baseline');
      final afterDelete = await manager.listTemplates();
      expect(afterDelete.any((t) => t.id == 'team-baseline'), isFalse);
    });

    test('createFromCustomTemplate supports initGit + setActive and rejects non-empty targetDir', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      await manager.loadRegistry();
      await manager.saveAsTemplate(
        profileId: 'default',
        templateName: 'Custom Base',
      );

      final nonEmptyDir = Directory(p.join(tempRoot.path, 'non_empty_target'))
        ..createSync(recursive: true);
      File(p.join(nonEmptyDir.path, 'existing.txt')).writeAsStringSync('keep');
      await expectLater(
        manager.createFromCustomTemplate(
          name: 'Should Fail',
          templateId: 'custom-base',
          targetPath: nonEmptyDir.path,
        ),
        throwsA(isA<ProfileConflictException>()),
      );

      final created = await manager.createFromCustomTemplate(
        name: 'Custom Git Active',
        templateId: 'custom-base',
        initGit: true,
        setActive: true,
      );
      expect(Directory(p.join(created.path, '.git')).existsSync(), isTrue);
      expect((await manager.getActiveProfile())?.id, created.id);
      final gitStatus = await manager.inspectGit(created.id);
      expect(gitStatus.isGitRepo, isTrue);
    });

    test('saveAsTemplate enforces reserved names & overwrite, and listTemplates skips malformed entries', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      await manager.loadRegistry();

      await expectLater(
        manager.saveAsTemplate(profileId: 'default', templateName: 'Standard'),
        throwsA(isA<ProfileConflictException>()),
      );
      await expectLater(
        manager.saveAsTemplate(profileId: 'default', templateName: 'minimal'),
        throwsA(isA<ProfileConflictException>()),
      );

      await manager.saveAsTemplate(
        profileId: 'default',
        templateName: 'My Team',
        description: 'v1',
      );
      await expectLater(
        manager.saveAsTemplate(
          profileId: 'default',
          templateName: 'My Team',
          overwrite: false,
        ),
        throwsA(isA<ProfileConflictException>()),
      );

      final overwritten = await manager.saveAsTemplate(
        profileId: 'default',
        templateName: 'My Team',
        description: 'v2',
        overwrite: true,
      );
      expect(overwritten.description, 'v2');

      // Add malformed template.json and missing payload/ dir
      final badJsonDir = Directory(p.join(appDataDir, 'templates', 'bad-json'))
        ..createSync(recursive: true);
      Directory(p.join(badJsonDir.path, 'payload')).createSync();
      File(p.join(badJsonDir.path, 'template.json')).writeAsStringSync('{corrupt');

      final noPayloadDir = Directory(p.join(appDataDir, 'templates', 'no-payload'))
        ..createSync(recursive: true);
      File(p.join(noPayloadDir.path, 'template.json'))
          .writeAsStringSync('{"id":"no-payload","name":"No Payload"}');

      final listed = await manager.listTemplates();
      expect(listed.map((t) => t.id), containsAll(<String>['standard', 'minimal', 'my-team']));
      expect(listed.any((t) => t.id == 'bad-json' || t.id == 'no-payload'), isFalse);
    });

    test('applyTemplate on active profile runs sync and respects SyncLock contention', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      await manager.loadRegistry();
      await manager.switchProfile('default');

      final source = await manager.createFromBuiltInTemplate(
        name: 'Source',
        template: TemplateKind.minimal,
      );
      File(p.join(source.path, 'global', 'instructions.md'))
          .writeAsStringSync('# Updated via Active Apply\n');
      await manager.saveAsTemplate(
        profileId: source.id,
        templateName: 'Active Pack',
      );

      final applyRes = await manager.applyTemplate(
        profileId: 'default',
        templateId: 'active-pack',
        mode: TemplateApplyMode.overwriteCanonical,
      );
      expect(applyRes.overwrittenCount, greaterThan(0));
      expect(applyRes.syncResult?.isSuccess, isTrue);

      final agyLink = File(p.join(homeDir, '.gemini', 'config', 'AGENTS.md'));
      expect(agyLink.readAsStringSync(), '# Updated via Active Apply\n');

      // Hold SyncLock externally -> SyncLockBusyException
      final extLock = SyncLock(
        agentsDir: defaultAgentsDir,
        maxAttempts: 1,
        retryDelay: Duration.zero,
      );
      expect(await extLock.acquire(), isTrue);
      final busyManager = ProfileManager(
        env: env,
        engine: engine,
        lockFactory: (dir) => SyncLock(
          agentsDir: dir,
          maxAttempts: 1,
          retryDelay: Duration.zero,
        ),
      );
      addTearDown(busyManager.dispose);

      await expectLater(
        busyManager.applyTemplate(
          profileId: 'default',
          templateId: 'active-pack',
        ),
        throwsA(isA<SyncLockBusyException>()),
      );
      await extLock.release();
    });

    test('ProfileGitService.inspectGit detects diverged commits, unmerged conflicts, and mid-rebase state', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
        initGit: true,
      );
      final bareRemote = p.join(tempRoot.path, 'origin.git');
      final cloneDir = p.join(tempRoot.path, 'remote-clone');
      final initBare = Process.runSync('git', <String>['init', '--bare', bareRemote]);
      expect(initBare.exitCode, 0);

      _git(defaultAgentsDir, const <String>['config', 'user.email', 'test@example.com']);
      _git(defaultAgentsDir, const <String>['config', 'user.name', 'Test User']);
      _git(defaultAgentsDir, <String>['remote', 'add', 'origin', bareRemote]);
      _git(defaultAgentsDir, const <String>['add', '-A']);
      _git(defaultAgentsDir, const <String>['commit', '-m', 'base commit']);
      final branchRes = Process.runSync(
        'git',
        <String>['-C', defaultAgentsDir, 'symbolic-ref', '--short', 'HEAD'],
      );
      final branch = branchRes.stdout.toString().trim();
      _git(defaultAgentsDir, <String>['push', '-u', 'origin', branch]);

      // Clone and push a conflicting remote commit.
      final cloneRes = Process.runSync(
        'git',
        <String>['clone', '--branch', branch, bareRemote, cloneDir],
      );
      expect(cloneRes.exitCode, 0);
      _git(cloneDir, const <String>['config', 'user.email', 'other@example.com']);
      _git(cloneDir, const <String>['config', 'user.name', 'Other User']);
      final readmeFile = File(p.join(defaultAgentsDir, 'README.md'));
      final baseReadme = readmeFile.existsSync() ? readmeFile.readAsStringSync() : '';
      File(p.join(cloneDir, 'README.md')).writeAsStringSync('$baseReadme\n# Remote line\n');
      _git(cloneDir, const <String>['add', '-A']);
      _git(cloneDir, const <String>['commit', '-m', 'remote edit']);
      _git(cloneDir, <String>['push', 'origin', branch]);

      // Create a conflicting local commit and fetch origin.
      readmeFile.writeAsStringSync('$baseReadme\n# Local line\n');
      _git(defaultAgentsDir, const <String>['add', '-A']);
      _git(defaultAgentsDir, const <String>['commit', '-m', 'local edit']);
      _git(defaultAgentsDir, <String>['fetch', 'origin', branch]);

      final gitService = ProfileGitService(env: env);
      final diverged = await gitService.inspectGit(defaultAgentsDir);
      expect(diverged.isGitRepo, isTrue);
      expect(diverged.aheadCount, 1);
      expect(diverged.behindCount, 1);
      expect(diverged.isDiverged, isTrue);
      expect(diverged.hasGitConflictOrDivergence, isTrue);
      expect(diverged.aheadCommits.single, contains('local edit'));
      expect(diverged.behindCommits.single, contains('remote edit'));
      expect(diverged.pullRebaseCommand, contains('pull --rebase origin "$branch"'));

      // Start a conflicting rebase and inspect mid-rebase conflict state.
      final rebaseRes = Process.runSync(
        'git',
        <String>['-C', defaultAgentsDir, 'rebase', 'origin/$branch'],
      );
      expect(rebaseRes.exitCode, isNot(0));

      final rebasing = await gitService.inspectGit(defaultAgentsDir);
      expect(rebasing.rebaseInProgress, isTrue);
      expect(rebasing.rebaseBranch, branch);
      expect(rebasing.effectiveBranch, branch);
      expect(rebasing.hasUnmergedConflicts, isTrue);
      expect(rebasing.conflictedFiles, contains('README.md'));
      expect(rebasing.hasGitConflictOrDivergence, isTrue);

      _git(defaultAgentsDir, const <String>['rebase', '--abort']);
    });

    test('readRecentCommitHistory handles non-ASCII paths and ++/-- hunk lines, and checkoutBranchRaw enforces -- disambiguation', () async {
      Directory(defaultAgentsDir).createSync(recursive: true);
      _git(defaultAgentsDir, const <String>['init', '-b', 'main']);
      _git(defaultAgentsDir, const <String>['config', 'user.email', 't@example.com']);
      _git(defaultAgentsDir, const <String>['config', 'user.name', 'Test']);
      Directory(p.join(defaultAgentsDir, 'rules')).createSync(recursive: true);
      File(p.join(defaultAgentsDir, 'rules', '工程规范.md'))
          .writeAsStringSync('line 1\n-- old flag\n');
      _git(defaultAgentsDir, const <String>['add', '-A']);
      _git(defaultAgentsDir, const <String>['commit', '-m', 'init']);

      File(p.join(defaultAgentsDir, 'rules', '工程规范.md'))
          .writeAsStringSync('line 1\n++ new flag\n');
      _git(defaultAgentsDir, const <String>['add', '-A']);
      _git(defaultAgentsDir, const <String>['commit', '-m', 'update']);

      final gitService = ProfileGitService(env: env);
      final commits = await gitService.readRecentCommitHistory(
        defaultAgentsDir,
        limit: 2,
      );
      expect(commits.first.fileChanges.single.relativePath, 'rules/工程规范.md');
      expect(commits.first.fileChanges.single.addedLines, 1);
      expect(commits.first.fileChanges.single.removedLines, 1);

      // Branch name matching directory name "rules" must switch cleanly via --.
      final branchRes = await gitService.checkoutBranchRaw(
        profileDir: defaultAgentsDir,
        branchName: 'rules',
        createNew: true,
      );
      expect(branchRes.success, isTrue);

      // Non-existent path-like branch name must not overwrite working tree.
      File(p.join(defaultAgentsDir, 'rules', '工程规范.md'))
          .writeAsStringSync('dirty edit\n');
      final missingBranch = await gitService.checkoutBranchRaw(
        profileDir: defaultAgentsDir,
        branchName: 'rules/工程规范.md',
        createNew: false,
      );
      expect(missingBranch.success, isFalse);
      expect(
        File(p.join(defaultAgentsDir, 'rules', '工程规范.md')).readAsStringSync(),
        'dirty edit\n',
      );
    });
  });
}

void _git(String dir, List<String> args) {
  final res = Process.runSync('git', <String>['-C', dir, ...args]);
  if (res.exitCode != 0) {
    throw StateError('git ${args.join(' ')} failed: ${res.stderr}');
  }
}

String _findRepoToolDir() {
  var dir = Directory.current;
  for (var i = 0; i < 8; i++) {
    if (File(p.join(dir.path, 'bin', 'agent-sync')).existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root with bin/agent-sync');
}
