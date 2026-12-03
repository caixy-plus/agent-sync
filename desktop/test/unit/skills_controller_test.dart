import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/features/skills/skills_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

class _FakeEngine implements AgentSyncEngine {
  int syncCalls = 0;
  bool failNextSync = false;
  bool throwLockBusyOnSync = false;
  Completer<void>? syncStarted;
  Completer<void>? syncGate;

  @override
  Future<CliRuntimeStatus> checkRuntimeAvailable() async =>
      const CliRuntimeStatus(isAvailable: true, shellPath: '/bin/bash');

  @override
  Future<EngineResult> sync({
    required String agentsDir,
    SyncScope scope = SyncScope.all,
    bool verbose = false,
    bool quiet = false,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async {
    syncCalls++;
    syncStarted?.complete();
    if (syncGate != null) {
      await syncGate!.future;
    }
    if (throwLockBusyOnSync) {
      throw SyncLockBusyException(p.join(agentsDir, '.generated', 'sync.lock'));
    }
    return EngineResult(
      exitCode: failNextSync ? 1 : 0,
      stdout: failNextSync ? '' : 'ok\n',
      stderr: failNextSync ? 'sync error\n' : '',
      duration: Duration.zero,
      executable: '/bin/bash',
      arguments: const <String>[],
    );
  }

  @override
  Future<DoctorReport> doctor({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async =>
      DoctorReport(
        toolDir: '/tool',
        configDir: agentsDir,
        homeDir: '/home',
        items: const <DoctorCheckItem>[],
        failureCount: 0,
        warningCount: 0,
        okCount: 1,
        exitCode: 0,
        rawOutput: 'ok',
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('SkillsController', () {
    late Directory tempRoot;
    late String homeDir;
    late String agentsDir;
    late String stateDir;
    late EnvContext env;
    late _FakeEngine engine;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_skills_unit_');
      homeDir = p.join(tempRoot.path, 'home');
      agentsDir = p.join(tempRoot.path, 'agents');
      stateDir = p.join(tempRoot.path, 'state');

      Directory(p.join(agentsDir, 'global')).createSync(recursive: true);
      File(p.join(agentsDir, 'global', 'instructions.md'))
          .writeAsStringSync('# Global\nStay concise.\n');
      Directory(p.join(agentsDir, 'skills', 'alpha-skill'))
          .createSync(recursive: true);
      File(p.join(agentsDir, 'skills', 'alpha-skill', 'SKILL.md'))
          .writeAsStringSync(
        '---\nname: alpha-skill\ndescription: Alpha skill\n---\nBody\n',
      );
      Directory(p.join(agentsDir, 'skills', 'beta-skill'))
          .createSync(recursive: true);
      File(p.join(agentsDir, 'skills', 'beta-skill', 'SKILL.md'))
          .writeAsStringSync(
        '---\nname: beta-skill\ndescription: Beta skill\n---\nBody\n',
      );
      File(p.join(agentsDir, 'skills', 'skills-exclude.md')).writeAsStringSync(
        '# Skill Exclusions (Per-Agent)\n'
        '# Keep this header comment intact\n\n'
        '## all\n'
        '- `alpha-skill` — heavy tool\n\n'
        '## codex\n'
        '<!-- preserve placeholder -->\n',
      );

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: agentsDir,
        appDataDirOverride: stateDir,
        isIsolatedTestModeOverride: true,
      );
      engine = _FakeEngine();
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('expands ## all when unchecking single agent, preserves comments, and saves+syncs', () async {
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();

      final initial = container.read(skillsControllerProvider);
      expect(initial.totalCount, 2);
      expect(initial.excludedCount, 1);

      final ctrl = container.read(skillsControllerProvider.notifier);
      // Uncheck claude on an `## all` excluded skill -> expands into agy, codex, public
      ctrl.toggleTarget('alpha-skill', ExclusionTarget.claude);

      final afterToggle = container.read(skillsControllerProvider);
      final alphaRule = afterToggle.allRules
          .firstWhere((ExclusionRule r) => r.skillName == 'alpha-skill');
      expect(alphaRule.targets.contains(ExclusionTarget.all), isFalse);
      expect(alphaRule.isExcludedFor(ExclusionTarget.claude), isFalse);
      expect(alphaRule.isExcludedFor(ExclusionTarget.agy), isTrue);
      expect(alphaRule.isExcludedFor(ExclusionTarget.codex), isTrue);
      expect(alphaRule.isExcludedFor(ExclusionTarget.public), isTrue);
      expect(alphaRule.primaryReason, 'heavy tool');

      await Future<void>.delayed(Duration.zero);
      expect(container.read(unsavedChangesGuardProvider).isDirty, isTrue);

      // Update inline reason
      ctrl.updateReason('alpha-skill', 'updated reason');
      final afterReason = container.read(skillsControllerProvider);
      expect(
        afterReason.allRules
            .firstWhere((ExclusionRule r) => r.skillName == 'alpha-skill')
            .primaryReason,
        'updated reason',
      );

      final saved = await ctrl.saveAndSync();
      expect(saved, isTrue);
      expect(engine.syncCalls, 1);
      expect(container.read(unsavedChangesGuardProvider).isDirty, isFalse);

      final diskContent =
          File(p.join(agentsDir, 'skills', 'skills-exclude.md'))
              .readAsStringSync();
      expect(diskContent, contains('# Keep this header comment intact'));
      expect(diskContent, contains('<!-- preserve placeholder -->'));
      expect(diskContent, contains('updated reason'));
      expect(diskContent, isNot(contains('\r')));
    });

    test('discardChanges reverts draftDoc and clears unsaved guard', () async {
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();

      final ctrl = container.read(skillsControllerProvider.notifier);
      ctrl.toggleTarget('beta-skill', ExclusionTarget.codex);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(unsavedChangesGuardProvider).isDirty, isTrue);

      ctrl.discardChanges();
      expect(container.read(unsavedChangesGuardProvider).isDirty, isFalse);
      final betaRule = container
          .read(skillsControllerProvider)
          .allRules
          .firstWhere((ExclusionRule r) => r.skillName == 'beta-skill');
      expect(betaRule.hasAnyExclusion, isFalse);
    });

    test('BUG-1: preserves dirty Tab 0 draftDoc & pendingReasons across repairHooksSync and watcher syncCompleted', () async {
      final watchControllers = <String, StreamController<WatchEvent>>{};
      addTearDown(() async {
        for (final c in watchControllers.values) {
          await c.close();
        }
      });

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          directoryWatcherEnabledProvider.overrideWithValue(true),
          directoryWatcherFactoryProvider.overrideWithValue(
            (String dir) => watchControllers
                .putIfAbsent(dir, () => StreamController<WatchEvent>.broadcast())
                .stream,
          ),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();

      final ctrl = container.read(skillsControllerProvider.notifier);
      final parser = container.read(skillsExcludeParserProvider);
      ctrl.toggleTarget('beta-skill', ExclusionTarget.codex);
      ctrl.updateReason('beta-skill', 'local draft reason');
      await Future<void>.delayed(Duration.zero);

      expect(container.read(unsavedChangesGuardProvider).isDirty, isTrue);
      expect(
        container.read(skillsControllerProvider).computeDirtyCount(parser),
        1,
      );

      // 1. repairHooksSync (SyncScope.hooks) must not wipe dirty Tab 0 edits.
      final hooksOk = await ctrl.repairHooksSync();
      expect(hooksOk, isTrue);
      expect(engine.syncCalls, 1);

      var afterHooks = container.read(skillsControllerProvider);
      expect(afterHooks.computeDirtyCount(parser), 1);
      expect(
        afterHooks.allRules
            .firstWhere((ExclusionRule r) => r.skillName == 'beta-skill')
            .isExcludedFor(ExclusionTarget.codex),
        isTrue,
      );
      expect(afterHooks.pendingReasons['beta-skill'], 'local draft reason');
      expect(container.read(unsavedChangesGuardProvider).isDirty, isTrue);

      // 2. Background DirectoryWatcherService syncCompleted must refresh
      // underlying workspace data (e.g. a newly added rule) without wiping draftDoc.
      Directory(p.join(agentsDir, 'rules')).createSync(recursive: true);
      File(p.join(agentsDir, 'rules', 'new-rule.md')).writeAsStringSync(
        '---\ntrigger: always_on\ndescription: New rule\n---\n# New\n',
      );
      final streamCtrl = watchControllers[p.normalize(agentsDir)];
      expect(streamCtrl, isNotNull);
      streamCtrl!.add(
        WatchEvent(
          ChangeType.ADD,
          p.join(agentsDir, 'rules', 'new-rule.md'),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 700));

      expect(engine.syncCalls, 2);
      final afterWatcher = container.read(skillsControllerProvider);
      expect(
        afterWatcher.rules.any((RuleFile r) => r.fileName == 'new-rule.md'),
        isTrue,
      );
      expect(afterWatcher.computeDirtyCount(parser), 1);
      expect(
        afterWatcher.allRules
            .firstWhere((ExclusionRule r) => r.skillName == 'beta-skill')
            .isExcludedFor(ExclusionTarget.codex),
        isTrue,
      );
      expect(afterWatcher.pendingReasons['beta-skill'], 'local draft reason');
      expect(container.read(unsavedChangesGuardProvider).isDirty, isTrue);
    });

    test('BUG-3: non-lock failed saveAndSync preserves pendingSyncAfterSave & unsaved guard and recovers on retry', () async {
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();

      final ctrl = container.read(skillsControllerProvider.notifier);
      final parser = container.read(skillsExcludeParserProvider);
      ctrl.toggleTarget('beta-skill', ExclusionTarget.codex);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(unsavedChangesGuardProvider).isDirty, isTrue);

      engine.failNextSync = true;
      final firstAttempt = await ctrl.saveAndSync();
      expect(firstAttempt, isFalse);

      final afterFail = container.read(skillsControllerProvider);
      expect(afterFail.pendingSyncAfterSave, isTrue);
      expect(afterFail.hasPendingChanges(parser), isTrue);
      expect(afterFail.errorMessage, isNotNull);
      expect(container.read(unsavedChangesGuardProvider).isDirty, isTrue);
      expect(
        File(p.join(agentsDir, 'skills', 'skills-exclude.md'))
            .readAsStringSync(),
        contains('beta-skill'),
      );

      // Retry after sync recovers succeeds and clears guard + pendingSyncAfterSave.
      engine.failNextSync = false;
      final secondAttempt = await ctrl.saveAndSync();
      expect(secondAttempt, isTrue);
      expect(container.read(skillsControllerProvider).pendingSyncAfterSave, isFalse);
      expect(container.read(unsavedChangesGuardProvider).isDirty, isFalse);
    });

    test('held SyncLock prevents saveAndSync disk write, keeps savedDoc unchanged, and discardChanges leaves disk unmutated', () async {
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();

      final excludeFile = File(p.join(agentsDir, 'skills', 'skills-exclude.md'));
      final diskBefore = excludeFile.readAsStringSync();

      final ctrl = container.read(skillsControllerProvider.notifier);
      final parser = container.read(skillsExcludeParserProvider);
      ctrl.toggleTarget('beta-skill', ExclusionTarget.codex);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(unsavedChangesGuardProvider).isDirty, isTrue);

      final externalLock = SyncLock(agentsDir: agentsDir);
      expect(await externalLock.acquire(), isTrue);

      final savedWhileLocked = await ctrl.saveAndSync();
      expect(savedWhileLocked, isFalse);
      expect(engine.syncCalls, 0);
      expect(excludeFile.readAsStringSync(), equals(diskBefore));

      final afterFail = container.read(skillsControllerProvider);
      expect(afterFail.pendingSyncAfterSave, isFalse);
      expect(afterFail.computeDirtyCount(parser), 1);
      expect(afterFail.hasUnsavedChanges(parser), isTrue);
      expect(afterFail.errorMessage, isNotNull);
      expect(container.read(workspaceControllerProvider).lockBusy, isTrue);
      expect(
        container.read(workspaceControllerProvider).errorCommand,
        contains('sync.lock'),
      );
      expect(container.read(unsavedChangesGuardProvider).isDirty, isTrue);

      // Discarding changes after lock failure leaves disk completely unmutated.
      ctrl.discardChanges();
      expect(excludeFile.readAsStringSync(), equals(diskBefore));
      expect(container.read(unsavedChangesGuardProvider).isDirty, isFalse);
      expect(container.read(skillsControllerProvider).computeDirtyCount(parser), 0);

      await externalLock.release();
    });

    test('SyncLockBusyException race during syncNow rolls back skills-exclude.md and deletes newly created file', () async {
      final excludeFile = File(p.join(agentsDir, 'skills', 'skills-exclude.md'));
      final diskBefore = excludeFile.readAsStringSync();

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();

      final ctrl = container.read(skillsControllerProvider.notifier);
      final parser = container.read(skillsExcludeParserProvider);
      ctrl.toggleTarget('beta-skill', ExclusionTarget.codex);
      await Future<void>.delayed(Duration.zero);

      engine.throwLockBusyOnSync = true;
      final raceFail = await ctrl.saveAndSync();
      expect(raceFail, isFalse);
      expect(excludeFile.readAsStringSync(), equals(diskBefore));
      expect(container.read(skillsControllerProvider).pendingSyncAfterSave, isFalse);
      expect(container.read(skillsControllerProvider).computeDirtyCount(parser), 1);
      expect(container.read(workspaceControllerProvider).lockBusy, isTrue);
      expect(container.read(unsavedChangesGuardProvider).isDirty, isTrue);

      // Retry after lock race clears writes and syncs cleanly.
      engine.throwLockBusyOnSync = false;
      expect(await ctrl.saveAndSync(), isTrue);
      expect(excludeFile.readAsStringSync(), contains('beta-skill'));
      expect(container.read(unsavedChangesGuardProvider).isDirty, isFalse);

      // Also verify rollback deletes skills-exclude.md if it did not exist prior.
      excludeFile.deleteSync();
      ctrl.reload();
      ctrl.toggleTarget('beta-skill', ExclusionTarget.agy);
      await Future<void>.delayed(Duration.zero);
      engine.throwLockBusyOnSync = true;
      expect(await ctrl.saveAndSync(), isFalse);
      expect(excludeFile.existsSync(), isFalse);
      ctrl.discardChanges();
      expect(excludeFile.existsSync(), isFalse);
    });

    test('saveAndSync releases probeLock and exits cleanly if disposed mid-await', () async {
      final container1 = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      await container1.read(workspaceControllerProvider.notifier).bootstrap();

      final ctrl1 = container1.read(skillsControllerProvider.notifier);
      ctrl1.toggleTarget('beta-skill', ExclusionTarget.codex);
      await Future<void>.delayed(Duration.zero);

      // Dispose immediately while `await probeLock.acquire()` is in flight.
      final future1 = ctrl1.saveAndSync();
      container1.dispose();
      expect(await future1, isFalse);
      expect(
        Directory(p.join(agentsDir, '.generated', 'sync.lock')).existsSync(),
        isFalse,
      );

      // Also verify disposal while `syncNow()` is in flight returns cleanly without StateError.
      engine.syncStarted = Completer<void>();
      engine.syncGate = Completer<void>();
      final container2 = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      await container2.read(workspaceControllerProvider.notifier).bootstrap();

      final ctrl2 = container2.read(skillsControllerProvider.notifier);
      ctrl2.toggleTarget('beta-skill', ExclusionTarget.agy);
      await Future<void>.delayed(Duration.zero);

      final future2 = ctrl2.saveAndSync();
      await engine.syncStarted!.future;
      container2.dispose();
      engine.syncGate!.complete();
      expect(await future2, isTrue);
    });
  });
}
