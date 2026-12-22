import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('ProfileManager', () {
    late Directory tempRoot;
    late String homeDir;
    late String defaultAgentsDir;
    late String appDataDir;
    late String toolDir;
    late EnvContext env;
    late CliEngineAdapter engine;
    late ProfileManager manager;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_prof_test_');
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

    test('auto-discovers defaultAgentsDir once without duplicates and rejects corrupt JSON', () async {
      final initRes = await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      expect(initRes.isSuccess, isTrue, reason: initRes.combinedOutput);

      final reg1 = await manager.loadRegistry();
      expect(reg1.profiles.length, 1);
      expect(reg1.activeProfileId, 'default');
      expect(reg1.profiles.first.isDefault, isTrue);
      expect(reg1.profiles.first.path, p.normalize(defaultAgentsDir));

      // Second load must not duplicate default profile.
      final reg2 = await manager.loadRegistry();
      expect(reg2.profiles.length, 1);

      // Corrupt JSON must throw ProfileRegistryException without wiping file.
      final registryFile = File(p.join(appDataDir, 'profiles.json'));
      const corruptContent = '{not valid json';
      registryFile.writeAsStringSync(corruptContent);

      await expectLater(
        manager.loadRegistry(),
        throwsA(isA<ProfileRegistryException>()),
      );
      expect(registryFile.readAsStringSync(), corruptContent);
    });

    test('creates, clones (excluding .generated/.git/locks/bak/conflict, preserving +x & dotfiles), updates, opens, and deletes profiles', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.standard,
      );
      await manager.loadRegistry();

      // Add transient artifacts to default profile to verify clone exclusions.
      Directory(p.join(defaultAgentsDir, '.generated')).createSync(recursive: true);
      File(p.join(defaultAgentsDir, '.generated', 'sync.log')).writeAsStringSync('log');
      Directory(p.join(defaultAgentsDir, '.generated', 'sync.lock')).createSync(recursive: true);
      Directory(p.join(defaultAgentsDir, '.git')).createSync(recursive: true);
      File(p.join(defaultAgentsDir, '.git', 'HEAD')).writeAsStringSync('ref: refs/heads/main\n');
      File(p.join(defaultAgentsDir, 'global', 'instructions.md.bak-123')).writeAsStringSync('bak');
      File(p.join(defaultAgentsDir, 'global', 'instructions.md.conflict-456')).writeAsStringSync('conf');
      File(p.join(defaultAgentsDir, '.DS_Store')).writeAsStringSync('ds');

      final work = await manager.createFromBuiltInTemplate(
        name: 'Work Profile',
        template: TemplateKind.minimal,
        notes: 'Work setup',
      );
      expect(work.name, 'Work Profile');
      expect(work.isDefault, isFalse);
      expect(File(p.join(work.path, 'global', 'instructions.md')).existsSync(), isTrue);

      final cloned = await manager.cloneProfile(
        sourceProfileId: 'default',
        newName: 'Cloned Standard',
      );
      expect(Directory(p.join(cloned.path, '.generated')).existsSync(), isFalse);
      expect(Directory(p.join(cloned.path, '.git')).existsSync(), isFalse);
      expect(File(p.join(cloned.path, 'global', 'instructions.md.bak-123')).existsSync(), isFalse);
      expect(File(p.join(cloned.path, 'global', 'instructions.md.conflict-456')).existsSync(), isFalse);
      expect(File(p.join(cloned.path, '.DS_Store')).existsSync(), isFalse);

      // Dotfiles and empty dirs preserved.
      expect(File(p.join(cloned.path, '.gitignore')).existsSync(), isTrue);
      expect(Directory(p.join(cloned.path, 'experience', 'entries')).existsSync(), isTrue);

      // POSIX +x preserved on both extensionless and .sh skill scripts.
      final extlessScript = File(
        p.join(cloned.path, 'skills', 'executing-plans', 'scripts', 'task-start'),
      );
      final shScript = File(
        p.join(cloned.path, 'skills', 'code-review', 'scripts', 'diff-triage.sh'),
      );
      expect(extlessScript.existsSync(), isTrue);
      expect(shScript.existsSync(), isTrue);
      if (!Platform.isWindows) {
        expect(extlessScript.statSync().mode & 0x49, isNonZero);
        expect(shScript.statSync().mode & 0x49, isNonZero);
      }

      // Update profile metadata.
      final updated = await manager.updateProfile(
        profileId: cloned.id,
        name: 'Renamed Clone',
        notes: 'Updated notes',
      );
      expect(updated.name, 'Renamed Clone');
      expect(updated.notes, 'Updated notes');

      // Delete guards: default, active, and unknown IDs rejected.
      await expectLater(
        manager.deleteProfile('default'),
        throwsA(isA<ProfileConflictException>()),
      );
      await expectLater(
        manager.deleteProfile('missing-id'),
        throwsA(isA<ProfileNotFoundException>()),
      );

      // Delete non-default inactive profile with directory cleanup.
      await manager.deleteProfile(work.id, deleteDirectory: true);
      expect(Directory(work.path).existsSync(), isFalse);

      // registerExistingProfile validates directory & global/instructions.md and prevents duplicates.
      final invalidDir = Directory(p.join(tempRoot.path, 'missing_instr'))
        ..createSync(recursive: true);
      await expectLater(
        manager.registerExistingProfile(name: 'Bad', path: invalidDir.path),
        throwsA(isA<ProfileValidationException>()),
      );
      await expectLater(
        manager.registerExistingProfile(name: 'Duplicate', path: cloned.path),
        throwsA(isA<ProfileConflictException>()),
      );
    });

    test('openProfileFolder handles macOS open and Windows explorer.exe exit 1 quirk', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      await manager.loadRegistry();

      final recorded = <String>[];
      final macRunner = _RecordingRunner((exe, args) {
        recorded.add('$exe ${args.join(' ')}');
        return EngineResult(
          exitCode: 0,
          stdout: '',
          stderr: '',
          duration: Duration.zero,
          executable: exe,
          arguments: args,
        );
      });
      final macManager = ProfileManager(
        env: env,
        engine: engine,
        processRunner: macRunner,
        isWindowsOverride: false,
        isMacOSOverride: true,
      );
      addTearDown(macManager.dispose);

      final macRes = await macManager.openProfileFolder('default');
      expect(macRes.isSuccess, isTrue);
      expect(recorded.single, 'open ${p.normalize(defaultAgentsDir)}');

      final winRunner = _RecordingRunner((exe, args) {
        return EngineResult(
          exitCode: 1,
          stdout: '',
          stderr: '',
          duration: Duration.zero,
          executable: exe,
          arguments: args,
        );
      });
      final winManager = ProfileManager(
        env: env,
        engine: engine,
        processRunner: winRunner,
        isWindowsOverride: true,
        isMacOSOverride: false,
      );
      addTearDown(winManager.dispose);

      final winRes = await winManager.openProfileFolder('default');
      expect(winRes.isSuccess, isTrue);
    });

    test('switchProfile respects SyncLock contention, missing paths, and updates live symlinks', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      await manager.loadRegistry();
      final second = await manager.createFromBuiltInTemplate(
        name: 'Second',
        template: TemplateKind.minimal,
      );

      // Hold SyncLock externally on second profile.
      final externalLock = SyncLock(
        agentsDir: second.path,
        maxAttempts: 1,
        retryDelay: Duration.zero,
      );
      expect(await externalLock.acquire(), isTrue);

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

      final busyResult = await busyManager.switchProfile(second.id);
      expect(busyResult.success, isFalse);
      expect(busyResult.lockBusy, isTrue);
      expect((await busyManager.getActiveProfile())?.id, 'default');

      await externalLock.release();

      // Valid switch updates activeProfileId and runs real agent-sync sync.
      final okResult = await busyManager.switchProfile(second.id);
      expect(okResult.success, isTrue, reason: okResult.errorMessage);
      expect((await busyManager.getActiveProfile())?.id, second.id);

      final agyLink = Link(p.join(homeDir, '.gemini', 'config', 'AGENTS.md'));
      expect(agyLink.existsSync(), isTrue);
      expect(
        p.normalize(agyLink.resolveSymbolicLinksSync()),
        p.normalize(File(p.join(second.path, 'global', 'instructions.md')).resolveSymbolicLinksSync()),
      );

      // Active profile cannot be deleted.
      await expectLater(
        busyManager.deleteProfile(second.id),
        throwsA(isA<ProfileConflictException>()),
      );

      // Missing target path leaves activeProfileId unchanged.
      final third = await busyManager.createFromBuiltInTemplate(
        name: 'Third',
        template: TemplateKind.minimal,
      );
      Directory(third.path).deleteSync(recursive: true);
      final missingRes = await busyManager.switchProfile(third.id);
      expect(missingRes.success, isFalse);
      expect(missingRes.lockBusy, isFalse);
      expect((await busyManager.getActiveProfile())?.id, second.id);
    });

    test('deleteProfile refuses symlink-aliased ancestors and symlinks pointing to protected directories', () async {
      if (Platform.isWindows) return;

      final sbRoot = Directory(p.join(tempRoot.path, 'symlink_guard_sb'))
        ..createSync(recursive: true);
      final realBase = Directory(p.join(sbRoot.path, 'real_base'))
        ..createSync(recursive: true);
      final realAnc = Directory(p.join(realBase.path, 'anc'))
        ..createSync(recursive: true);
      final isolatedHome = Directory(p.join(realAnc.path, 'home'))
        ..createSync(recursive: true);
      final isolatedDefaultAgents = Directory(p.join(isolatedHome.path, '.agent-config'))
        ..createSync(recursive: true);
      final isolatedAppData = Directory(p.join(sbRoot.path, 'app_data'))
        ..createSync(recursive: true);

      // Initialize default profile inside isolated home.
      final resolvedHomePath = isolatedHome.resolveSymbolicLinksSync();
      final resolvedDefaultPath = isolatedDefaultAgents.resolveSymbolicLinksSync();
      final resolvedEnv = EnvContext.fromEnvironment(
        homeDirOverride: resolvedHomePath,
        defaultAgentsDirOverride: resolvedDefaultPath,
        appDataDirOverride: isolatedAppData.resolveSymbolicLinksSync(),
        toolDirOverride: toolDir,
        isIsolatedTestModeOverride: true,
      );
      final resolvedEngine = CliEngineAdapter(env: resolvedEnv);
      await resolvedEngine.initConfig(
        targetDir: resolvedDefaultPath,
        template: TemplateKind.minimal,
      );

      final guardManager = ProfileManager(env: resolvedEnv, engine: resolvedEngine);
      addTearDown(guardManager.dispose);
      await guardManager.loadRegistry();

      // Case 1: Unresolved symlinked ancestor (alias_base -> real_base) vs resolved env.homeDir.
      final aliasBaseLink = Link(p.join(sbRoot.path, 'alias_base'))
        ..createSync(realBase.path);
      final unresolvedAncPath = p.join(aliasBaseLink.path, 'anc');
      Directory(p.join(unresolvedAncPath, 'global')).createSync(recursive: true);
      File(p.join(unresolvedAncPath, 'global', 'instructions.md'))
          .writeAsStringSync('# Ancestor marker\n');

      final aliasAncProfile = await guardManager.registerExistingProfile(
        name: 'Symlink Alias Ancestor',
        path: unresolvedAncPath,
      );

      await expectLater(
        guardManager.deleteProfile(aliasAncProfile.id, deleteDirectory: true),
        throwsA(isA<ProfileConflictException>()),
      );
      expect(Directory(resolvedHomePath).existsSync(), isTrue);
      expect(Directory(resolvedDefaultPath).existsSync(), isTrue);

      // Case 2: Symlink pointing directly to protected homeDir.
      final linkToHome = Link(p.join(sbRoot.path, 'link_to_home'))
        ..createSync(resolvedHomePath);
      Directory(p.join(resolvedHomePath, 'global')).createSync(recursive: true);
      final homeInstr = File(p.join(resolvedHomePath, 'global', 'instructions.md'))
        ..writeAsStringSync('# Home marker\n');
      addTearDown(() {
        if (homeInstr.existsSync()) homeInstr.deleteSync();
      });

      final directLinkProfile = await guardManager.registerExistingProfile(
        name: 'Symlink Direct To Home',
        path: linkToHome.path,
      );

      await expectLater(
        guardManager.deleteProfile(directLinkProfile.id, deleteDirectory: true),
        throwsA(isA<ProfileConflictException>()),
      );
      expect(Directory(resolvedHomePath).existsSync(), isTrue);
      expect(linkToHome.existsSync(), isTrue);

      // Case 3: Symlink pointing to an ancestor of protected homeDir.
      final linkToAnc = Link(p.join(sbRoot.path, 'link_to_anc'))
        ..createSync(realAnc.resolveSymbolicLinksSync());
      final ancLinkProfile = await guardManager.registerExistingProfile(
        name: 'Symlink To Ancestor',
        path: linkToAnc.path,
      );

      await expectLater(
        guardManager.deleteProfile(ancLinkProfile.id, deleteDirectory: true),
        throwsA(isA<ProfileConflictException>()),
      );
      expect(Directory(resolvedHomePath).existsSync(), isTrue);
      expect(linkToAnc.existsSync(), isTrue);

      // Case 4: OS-level symlink alias (e.g. macOS /var vs /private/var).
      if (sbRoot.path != sbRoot.resolveSymbolicLinksSync()) {
        final macAnc = Directory(p.join(sbRoot.path, 'mac_anc'))
          ..createSync(recursive: true);
        Directory(p.join(macAnc.path, 'global')).createSync(recursive: true);
        File(p.join(macAnc.path, 'global', 'instructions.md'))
            .writeAsStringSync('# macOS alias anc\n');
        final macHome = Directory(p.join(macAnc.path, 'home'))
          ..createSync(recursive: true);
        final macResolvedHome = macHome.resolveSymbolicLinksSync();
        final macDefaultAgents =
            Directory(p.join(macResolvedHome, '.agent-config'))
              ..createSync(recursive: true);
        final macAppData = Directory(p.join(sbRoot.path, 'mac_app_data'))
          ..createSync(recursive: true);
        final macEnv = EnvContext.fromEnvironment(
          homeDirOverride: macResolvedHome,
          defaultAgentsDirOverride: macDefaultAgents.path,
          appDataDirOverride: macAppData.resolveSymbolicLinksSync(),
          toolDirOverride: toolDir,
          isIsolatedTestModeOverride: true,
        );
        final macEngine = CliEngineAdapter(env: macEnv);
        await macEngine.initConfig(
          targetDir: macDefaultAgents.path,
          template: TemplateKind.minimal,
        );
        final macGuardManager = ProfileManager(env: macEnv, engine: macEngine);
        addTearDown(macGuardManager.dispose);
        await macGuardManager.loadRegistry();

        final macAliasProfile = await macGuardManager.registerExistingProfile(
          name: 'macOS Unresolved Ancestor',
          path: macAnc.path,
        );
        await expectLater(
          macGuardManager.deleteProfile(
            macAliasProfile.id,
            deleteDirectory: true,
          ),
          throwsA(isA<ProfileConflictException>()),
        );
        expect(Directory(macResolvedHome).existsSync(), isTrue);
      }

      // Case 5: Symlink to a harmless non-protected dir unlinks only the symlink, preserving target contents.
      final harmlessTarget = Directory(p.join(sbRoot.path, 'harmless_target'))
        ..createSync(recursive: true);
      Directory(p.join(harmlessTarget.path, 'global')).createSync(recursive: true);
      final harmlessInstr =
          File(p.join(harmlessTarget.path, 'global', 'instructions.md'))
            ..writeAsStringSync('# Harmless target\n');
      final harmlessLink = Link(p.join(sbRoot.path, 'harmless_link'))
        ..createSync(harmlessTarget.path);
      final harmlessProfile = await guardManager.registerExistingProfile(
        name: 'Harmless Symlink Profile',
        path: harmlessLink.path,
      );
      await guardManager.deleteProfile(harmlessProfile.id, deleteDirectory: true);
      expect(harmlessLink.existsSync(), isFalse);
      expect(harmlessTarget.existsSync(), isTrue);
      expect(harmlessInstr.existsSync(), isTrue);
    });

    test('changes stream emits on discovery, create, clone, update, switch, delete and closes on dispose', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      final events = <ProfileRegistry>[];
      var streamDone = false;
      final sub = manager.changes.listen(
        events.add,
        onDone: () => streamDone = true,
      );
      addTearDown(sub.cancel);

      await manager.loadRegistry(); // auto-discover -> 1
      final work = await manager.createFromBuiltInTemplate(
        name: 'Stream Work',
        template: TemplateKind.minimal,
      ); // create -> 2
      final cloned = await manager.cloneProfile(
        sourceProfileId: 'default',
        newName: 'Stream Clone',
      ); // clone -> 3
      await manager.updateProfile(
        profileId: cloned.id,
        name: 'Stream Clone 2',
      ); // update -> 4
      await manager.switchProfile(work.id); // switch -> 5
      await manager.deleteProfile(cloned.id); // delete -> 6

      await Future<void>.delayed(Duration.zero);
      expect(events, hasLength(6));
      expect(events[0].profiles, hasLength(1));
      expect(events[1].profiles, hasLength(2));
      expect(events[2].profiles, hasLength(3));
      expect(events[3].findById(cloned.id)?.name, 'Stream Clone 2');
      expect(events[4].activeProfileId, work.id);
      expect(events[5].profiles, hasLength(2));

      await manager.dispose();
      expect(streamDone, isTrue);
    });

    test('updateProfile rejects case-insensitive duplicate names and clears notes with whitespace', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      await manager.loadRegistry();
      final p1 = await manager.createFromBuiltInTemplate(
        name: 'Alpha',
        template: TemplateKind.minimal,
        notes: 'initial note',
      );
      await manager.createFromBuiltInTemplate(
        name: 'Beta',
        template: TemplateKind.minimal,
      );

      await expectLater(
        manager.updateProfile(profileId: p1.id, name: 'beta'),
        throwsA(isA<ProfileConflictException>()),
      );

      final keptName = await manager.updateProfile(
        profileId: p1.id,
        name: 'Alpha',
        notes: 'updated note',
      );
      expect(keptName.notes, 'updated note');

      final cleared = await manager.updateProfile(
        profileId: p1.id,
        notes: '   ',
      );
      expect(cleared.notes, isNull);
    });

    test('deleteProfile enforces Windows case-insensitive protected-dir guard when isWindowsOverride is true', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      final winManager = ProfileManager(
        env: env,
        engine: engine,
        isWindowsOverride: true,
      );
      addTearDown(winManager.dispose);
      await winManager.loadRegistry();

      // Register a path differing only in case from env.homeDir
      Directory(p.join(homeDir, 'global')).createSync(recursive: true);
      final homeInstr = File(p.join(homeDir, 'global', 'instructions.md'))
        ..writeAsStringSync('# Home marker\n');
      addTearDown(() {
        if (homeInstr.existsSync()) homeInstr.deleteSync();
      });

      final mixedCaseHome = homeDir.toUpperCase();
      // Only proceed if uppercase path resolves on the current filesystem (e.g. case-insensitive macOS/Windows).
      if (Directory(mixedCaseHome).existsSync() && mixedCaseHome != homeDir) {
        final mixedProfile = await winManager.registerExistingProfile(
          name: 'MixedCaseHome',
          path: mixedCaseHome,
        );
        await expectLater(
          winManager.deleteProfile(mixedProfile.id, deleteDirectory: true),
          throwsA(isA<ProfileConflictException>()),
        );
        expect(Directory(homeDir).existsSync(), isTrue);
      }
    });

    test('deleteProfile with deleteDirectory unlinks symlink without locking target and handles missing dir cleanly', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      await manager.loadRegistry();

      if (!Platform.isWindows) {
        final realTarget = Directory(p.join(tempRoot.path, 'real-target'))
          ..createSync(recursive: true);
        Directory(p.join(realTarget.path, 'global')).createSync(recursive: true);
        File(p.join(realTarget.path, 'global', 'instructions.md'))
            .writeAsStringSync('# Target\n');
        final linkPath = p.join(tempRoot.path, 'linked-profile');
        Link(linkPath).createSync(realTarget.path);

        final linked = await manager.registerExistingProfile(
          name: 'LinkedProfile',
          path: linkPath,
        );
        await manager.deleteProfile(linked.id, deleteDirectory: true);
        expect(
          FileSystemEntity.typeSync(linkPath, followLinks: false),
          FileSystemEntityType.notFound,
        );
        expect(Directory(realTarget.path).existsSync(), isTrue);
        expect(
          Directory(p.join(realTarget.path, '.generated')).existsSync(),
          isFalse,
        );
      }

      final missingDir = Directory(p.join(tempRoot.path, 'vanished-profile'))
        ..createSync(recursive: true);
      Directory(p.join(missingDir.path, 'global')).createSync(recursive: true);
      File(p.join(missingDir.path, 'global', 'instructions.md'))
          .writeAsStringSync('# Temp\n');
      final vanished = await manager.registerExistingProfile(
        name: 'VanishedProfile',
        path: missingDir.path,
      );
      missingDir.deleteSync(recursive: true);
      await manager.deleteProfile(vanished.id, deleteDirectory: true);
      expect(missingDir.existsSync(), isFalse);
      expect((await manager.loadRegistry()).findById(vanished.id), isNull);
    });

    test('switchProfile serializes concurrent cross-profile switches and keeps profiles.json in sync with HOME symlinks', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      await manager.loadRegistry();

      final profiles = <AgentProfile>[];
      for (var i = 0; i < 6; i++) {
        final created = await manager.createFromBuiltInTemplate(
          name: 'Concurrent $i',
          template: TemplateKind.minimal,
        );
        profiles.add(created);
      }

      // Wrap real CLI runner with a brief pre-sync stagger that previously
      // triggered `ln: ...: File exists` races across distinct profile locks.
      final staggeredRunner = _DelayedSyncRunner(
        inner: const DartIoProcessRunner(),
        syncDelay: const Duration(milliseconds: 25),
      );
      final concurrentEngine = CliEngineAdapter(
        env: env,
        processRunner: staggeredRunner,
      );
      final concurrentManager = ProfileManager(
        env: env,
        engine: concurrentEngine,
      );
      addTearDown(concurrentManager.dispose);

      final results = await Future.wait(
        profiles.map((prof) => concurrentManager.switchProfile(prof.id)),
      );

      for (final res in results) {
        expect(res.success, isTrue, reason: res.errorMessage);
        expect(res.lockBusy, isFalse);
      }

      final finalActive = await concurrentManager.getActiveProfile();
      expect(finalActive, isNotNull);
      expect(finalActive!.id, results.last.activeProfile?.id);

      final expectedInstr = p.normalize(
        File(p.join(finalActive.path, 'global', 'instructions.md'))
            .resolveSymbolicLinksSync(),
      );
      final expectedConsolidated = p.normalize(
        File(p.join(finalActive.path, '.generated', 'AGENTS.consolidated.md'))
            .resolveSymbolicLinksSync(),
      );
      final agyLink = Link(p.join(homeDir, '.gemini', 'config', 'AGENTS.md'));
      final codexLink = Link(p.join(homeDir, '.codex', 'AGENTS.md'));
      expect(agyLink.existsSync(), isTrue);
      expect(codexLink.existsSync(), isTrue);
      expect(
        p.normalize(agyLink.resolveSymbolicLinksSync()),
        expectedInstr,
      );
      expect(
        p.normalize(codexLink.resolveSymbolicLinksSync()),
        expectedConsolidated,
      );
    }, timeout: Platform.isWindows ? const Timeout(Duration(minutes: 3)) : null);

    test('switchProfile leaves activeProfileId unchanged when engine.sync fails', () async {
      await engine.initConfig(
        targetDir: defaultAgentsDir,
        template: TemplateKind.minimal,
      );
      await manager.loadRegistry();
      final firstSwitch = await manager.switchProfile('default');
      expect(firstSwitch.success, isTrue);

      final second = await manager.createFromBuiltInTemplate(
        name: 'Failing Target',
        template: TemplateKind.minimal,
      );
      final failingRunner = _RecordingRunner((exe, args) {
        return EngineResult(
          exitCode: 1,
          stdout: '',
          stderr: 'simulated sync failure',
          duration: Duration.zero,
          executable: exe,
          arguments: args,
        );
      });
      final failingManager = ProfileManager(
        env: env,
        engine: CliEngineAdapter(env: env, processRunner: failingRunner),
      );
      addTearDown(failingManager.dispose);

      final res = await failingManager.switchProfile(second.id);
      expect(res.success, isFalse);
      expect(res.lockBusy, isFalse);
      expect(res.errorMessage, contains('simulated sync failure'));
      expect((await failingManager.getActiveProfile())?.id, 'default');
    });

    test('CanonicalFileCopier refuses to traverse or overwrite destination symlinks in addMissingOnly and unlinks before write in overwriteCanonical', () {
      if (Platform.isWindows) return;
      final outsideDir = Directory(p.join(tempRoot.path, 'outside'))
        ..createSync(recursive: true);
      final outsideTarget = File(p.join(outsideDir.path, 'victim.md'))
        ..writeAsStringSync('KEEP_ME');
      final srcDir = Directory(p.join(tempRoot.path, 'tpl'))
        ..createSync(recursive: true);
      File(p.join(srcDir.path, 'doc.md')).writeAsStringSync('FROM_TPL');

      final dstDir = Directory(p.join(tempRoot.path, 'dst'))
        ..createSync(recursive: true);
      final dstLink = p.join(dstDir.path, 'doc.md');
      Link(dstLink).createSync(outsideTarget.path);

      final copier = CanonicalFileCopier();
      final addRes = copier.copyDirectory(
        sourceDir: srcDir.path,
        destDir: dstDir.path,
        mode: TemplateApplyMode.addMissingOnly,
      );
      expect(addRes.skippedCount, 1);
      expect(outsideTarget.readAsStringSync(), 'KEEP_ME');

      copier.copyDirectory(
        sourceDir: srcDir.path,
        destDir: dstDir.path,
        mode: TemplateApplyMode.overwriteCanonical,
      );
      expect(
        FileSystemEntity.typeSync(dstLink, followLinks: false),
        FileSystemEntityType.file,
      );
      expect(File(dstLink).readAsStringSync(), 'FROM_TPL');
      expect(outsideTarget.readAsStringSync(), 'KEEP_ME');
    });
  });
}

class _DelayedSyncRunner implements ProcessRunner {
  _DelayedSyncRunner({required this.inner, required this.syncDelay});

  final ProcessRunner inner;
  final Duration syncDelay;

  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  }) async {
    if (arguments.contains('sync')) {
      await Future<void>.delayed(syncDelay);
    }
    return inner.run(
      executable: executable,
      arguments: arguments,
      environment: environment,
      workingDirectory: workingDirectory,
      timeout: timeout,
      cancelToken: cancelToken,
    );
  }
}

class _RecordingRunner implements ProcessRunner {
  _RecordingRunner(this.handler);

  final EngineResult Function(String executable, List<String> arguments) handler;

  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  }) async {
    return handler(executable, arguments);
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
