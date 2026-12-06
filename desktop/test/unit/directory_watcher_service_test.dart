import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/core/logs/app_log_service.dart';
import 'package:agent_sync_desktop/core/watcher/directory_watcher_service.dart';
import 'package:agent_sync_desktop/core/watcher/skill_directory_change.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

class _FakeEngine implements AgentSyncEngine {
  int syncCalls = 0;
  bool lastAcquireLock = true;
  bool failNextSync = false;
  final List<String> syncedDirs = <String>[];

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
    lastAcquireLock = acquireLock;
    syncedDirs.add(agentsDir);
    return EngineResult(
      exitCode: failNextSync ? 1 : 0,
      stdout: failNextSync ? '' : 'OK\n',
      stderr: failNextSync ? 'ERROR: failed\n' : '',
      duration: Duration.zero,
      executable: '/bin/bash',
      arguments: const <String>[],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('DirectoryWatcherService', () {
    late Directory tempRoot;
    late String homeDir;
    late String agentsDir;
    late EnvContext env;
    late _FakeEngine engine;
    late AppLogService logService;
    late Map<String, StreamController<WatchEvent>> controllers;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_watch_unit_');
      homeDir = p.join(tempRoot.path, 'home');
      agentsDir = p.join(tempRoot.path, 'agents');
      Directory(agentsDir).createSync(recursive: true);
      Directory(p.join(homeDir, '.claude', 'skills')).createSync(recursive: true);
      Directory(p.join(homeDir, '.cursor', 'rules')).createSync(recursive: true);

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: agentsDir,
        appDataDirOverride: p.join(tempRoot.path, 'state'),
        isIsolatedTestModeOverride: true,
      );
      engine = _FakeEngine();
      logService = AppLogService();
      controllers = <String, StreamController<WatchEvent>>{};
    });

    tearDown(() async {
      for (final c in controllers.values) {
        await c.close();
      }
      await logService.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    Stream<WatchEvent> fakeWatcherFactory(String dir) {
      return controllers
          .putIfAbsent(dir, () => StreamController<WatchEvent>.broadcast())
          .stream;
    }

    test('shouldIgnorePath filters internal/backup/conflict artifacts', () {
      expect(
        DirectoryWatcherService.shouldIgnorePath(
          p.join(agentsDir, '.generated', 'AGENTS.consolidated.md'),
        ),
        isTrue,
      );
      expect(
        DirectoryWatcherService.shouldIgnorePath(
          p.join(agentsDir, '.git', 'index'),
        ),
        isTrue,
      );
      expect(
        DirectoryWatcherService.shouldIgnorePath(
          p.join(agentsDir, '.generated', 'sync.lock'),
        ),
        isTrue,
      );
      expect(
        DirectoryWatcherService.shouldIgnorePath(
          p.join(agentsDir, 'rules', 'foo.md.bak-20261203'),
        ),
        isTrue,
      );
      expect(
        DirectoryWatcherService.shouldIgnorePath(
          p.join(agentsDir, 'rules', 'foo.md.conflict-20261203'),
        ),
        isTrue,
      );
      expect(
        DirectoryWatcherService.shouldIgnorePath(
          p.join(agentsDir, 'skills', 'foo.conflict-20261203', 'SKILL.md'),
        ),
        isTrue,
      );
      expect(
        DirectoryWatcherService.shouldIgnorePath(
          p.join(agentsDir, 'skills', 'foo.bak-20261203', 'SKILL.md'),
        ),
        isTrue,
      );
      expect(
        DirectoryWatcherService.shouldIgnorePath(
          p.join(agentsDir, '.DS_Store'),
        ),
        isTrue,
      );
      expect(
        DirectoryWatcherService.shouldIgnorePath(
          p.join(agentsDir, 'global', 'instructions.md'),
        ),
        isFalse,
      );
    });

    test('a stop supersedes a pending watcher start', () async {
      final enteredLegacyCheck = Completer<void>();
      final legacyResult = Completer<bool>();
      final service = DirectoryWatcherService(
        env: env,
        engine: engine,
        watcherFactory: fakeWatcherFactory,
        legacyWatcherLoaded: () {
          enteredLegacyCheck.complete();
          return legacyResult.future;
        },
      );
      addTearDown(service.dispose);
      final starting = service.start(agentsDir: agentsDir);
      await enteredLegacyCheck.future;
      await service.stop();
      legacyResult.complete(false);
      await starting;
      expect(service.isRunning, isFalse);
      expect(controllers, isEmpty);
    });

    test('the startup scan catches an auxiliary edit while SKILL.md stays unchanged', () {
      final shared = p.join(homeDir, '.agents', 'skills');
      final skill = p.join(shared, 'sample');
      final main = File(p.join(skill, 'SKILL.md'))..createSync(recursive: true);
      final script = File(p.join(skill, 'scripts', 'helper.sh'))
        ..createSync(recursive: true)
        ..writeAsStringSync('first');
      final inventory = SkillDirectoryInventory({shared}, agentsDir);
      final before = inventory.snapshotFiles(shared, DirectoryWatcherService.shouldIgnorePath);
      final mainStat = main.statSync().modified;

      script.writeAsStringSync('second version');

      expect(
        inventory.changesSince(shared, before, DirectoryWatcherService.shouldIgnorePath),
        {skill},
      );
      expect(main.statSync().modified, mainStat);
    });

    test('defers to the running legacy sync job and starts after it is unloaded', () async {
      var legacyLoaded = true;
      final service = DirectoryWatcherService(
        env: env,
        engine: engine,
        watcherFactory: fakeWatcherFactory,
        legacyWatcherLoaded: () async => legacyLoaded,
      );
      addTearDown(service.dispose);
      await service.start(agentsDir: agentsDir);
      expect(service.isRunning, isFalse);
      expect(controllers, isEmpty);
      legacyLoaded = false;
      await service.start(agentsDir: agentsDir);
      expect(service.isRunning, isTrue);
      expect(controllers, contains(p.normalize(agentsDir)));
    });

    test('debounces rapid canonical events into 1 sync (with acquireLock=false) and enforces cooldown', () async {
      var nowTime = DateTime(2026, 12, 3, 12, 0, 0);
      final service = DirectoryWatcherService(
        env: env,
        engine: engine,
        logService: logService,
        watcherFactory: fakeWatcherFactory,
        debounceDuration: const Duration(milliseconds: 60),
        cooldownDuration: const Duration(seconds: 1),
        now: () => nowTime,
      );
      addTearDown(service.dispose);

      await service.start(agentsDir: agentsDir);
      final canonicalCtrl = controllers[p.normalize(agentsDir)]!;

      // Burst of 3 rapid edits + 1 ignored .generated event.
      canonicalCtrl.add(
        WatchEvent(ChangeType.MODIFY, p.join(agentsDir, 'global', 'instructions.md')),
      );
      canonicalCtrl.add(
        WatchEvent(ChangeType.ADD, p.join(agentsDir, 'rules', 'dart.md')),
      );
      canonicalCtrl.add(
        WatchEvent(ChangeType.MODIFY, p.join(agentsDir, '.generated', 'sync.log')),
      );
      canonicalCtrl.add(
        WatchEvent(ChangeType.MODIFY, p.join(agentsDir, 'rules', 'dart.md')),
      );

      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(engine.syncCalls, 1);
      expect(engine.lastAcquireLock, isFalse);

      // Event within 1s cooldown must be suppressed.
      canonicalCtrl.add(
        WatchEvent(ChangeType.MODIFY, p.join(agentsDir, 'rules', 'dart.md')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(engine.syncCalls, 1);

      // Advance clock past cooldown and fire again.
      nowTime = nowTime.add(const Duration(seconds: 2));
      canonicalCtrl.add(
        WatchEvent(ChangeType.MODIFY, p.join(agentsDir, 'rules', 'dart.md')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(engine.syncCalls, 2);
    });

    test('emits skillDirectoryChanged on target skill dir change without calling sync or adopt', () async {
      final service = DirectoryWatcherService(
        env: env,
        engine: engine,
        logService: logService,
        watcherFactory: fakeWatcherFactory,
        debounceDuration: const Duration(milliseconds: 50),
      );
      addTearDown(service.dispose);

      final activities = <WatchActivity>[];
      final sub = service.activities.listen(activities.add);
      addTearDown(sub.cancel);

      await service.start(agentsDir: agentsDir);
      final claudeSkillsDir = p.normalize(p.join(homeDir, '.claude', 'skills'));
      controllers[claudeSkillsDir]!.add(
        WatchEvent(ChangeType.ADD, p.join(claudeSkillsDir, 'new-skill', 'SKILL.md')),
      );

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(engine.syncCalls, 0);
      expect(
        activities.any((a) => a.kind == WatchActivityKind.skillDirectoryChanged),
        isTrue,
      );
    });

    test(
      'batches skill installs from separate directories and ignores managed links',
      () async {
        final shared = p.join(homeDir, '.agents', 'skills');
        final claude = p.join(homeDir, '.claude', 'skills');
        final mcode = p.join(env.mcodeDataDir, 'skills');
        Directory(mcode).createSync(recursive: true);
        Directory(shared).createSync(recursive: true);
        final service = DirectoryWatcherService(
          env: env,
          engine: engine,
          watcherFactory: fakeWatcherFactory,
          debounceDuration: const Duration(milliseconds: 30),
        );
        addTearDown(service.dispose);
        final activities = <WatchActivity>[];
        final sub = service.activities.listen(activities.add);
        addTearDown(sub.cancel);
        await service.start(agentsDir: agentsDir);

        for (final (root, name) in [(shared, 'alpha'), (claude, 'beta'), (mcode, 'gamma')]) {
          final path = p.join(root, name, 'SKILL.md');
          File(path)
            ..createSync(recursive: true)
            ..writeAsStringSync('# $name');
          controllers[root]!.add(WatchEvent(ChangeType.ADD, path));
          controllers[root]!.add(WatchEvent(ChangeType.MODIFY, path));
        }
        final managed = p.join(agentsDir, 'skills', 'managed');
        File(p.join(managed, 'SKILL.md')).createSync(recursive: true);
        final managedLink = p.join(shared, 'managed');
        Link(managedLink).createSync(managed);
        controllers[shared]!.add(WatchEvent(ChangeType.ADD, managedLink));

        await Future<void>.delayed(const Duration(milliseconds: 100));
        final changes = activities
            .where(
              (activity) =>
                  activity.kind == WatchActivityKind.skillDirectoryChanged,
            )
            .single;
        expect(changes.path, isNull, reason: 'a batch covers multiple paths');
        expect(
          changes.skillChanges.map((record) => (record.name, record.kind.name)),
          unorderedEquals([('alpha', 'added'), ('beta', 'added'), ('gamma', 'added')]),
        );
        expect(engine.syncCalls, 0);
      },
    );

    test('tracks a new skill directory and reports its removal without a file event', () async {
      final shared = p.join(homeDir, '.agents', 'skills');
      final service = DirectoryWatcherService(
        env: env,
        engine: engine,
        watcherFactory: fakeWatcherFactory,
        debounceDuration: const Duration(milliseconds: 40),
        skillDirectoryPollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(service.dispose);
      await service.start(agentsDir: agentsDir);
      Future<WatchActivity> nextChange() => service.activities
          .firstWhere((activity) => activity.skillChanges.isNotEmpty)
          .timeout(const Duration(seconds: 1));

      File(p.join(agentsDir, 'skills', 'same-name', 'SKILL.md')).createSync(recursive: true);
      final path = p.join(shared, 'same-name', 'SKILL.md');
      final installed = nextChange();
      File(path).createSync(recursive: true);
      final added = (await installed).skillChanges.single;
      expect(added.kind.name, 'added');
      expect(added.hasSameName, isTrue);

      final modified = nextChange();
      File(path).writeAsStringSync('# updated');
      expect((await modified).skillChanges.single.kind.name, 'updated');

      final uninstalled = nextChange();
      Directory(shared).renameSync(p.join(tempRoot.path, 'uninstalled'));
      expect((await uninstalled).skillChanges.single.kind.name, 'removed');
      expect(engine.syncCalls, 0);
    });

    test('skips sync cleanly when SyncLock is held externally and tolerates stream errors', () async {
      final service = DirectoryWatcherService(
        env: env,
        engine: engine,
        logService: logService,
        watcherFactory: fakeWatcherFactory,
        debounceDuration: const Duration(milliseconds: 40),
      );
      addTearDown(service.dispose);

      final activities = <WatchActivity>[];
      final sub = service.activities.listen(activities.add);
      addTearDown(sub.cancel);

      await service.start(agentsDir: agentsDir);

      final externalLock = SyncLock(agentsDir: agentsDir);
      expect(await externalLock.acquire(), isTrue);

      final canonicalCtrl = controllers[p.normalize(agentsDir)]!;
      canonicalCtrl.addError(StateError('transient watcher error'));
      canonicalCtrl.add(
        WatchEvent(ChangeType.MODIFY, p.join(agentsDir, 'global', 'instructions.md')),
      );

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(engine.syncCalls, 0);
      expect(
        activities.any((a) => a.kind == WatchActivityKind.error),
        isTrue,
      );
      expect(
        activities.any((a) => a.kind == WatchActivityKind.syncSkippedLocked),
        isTrue,
      );
      await externalLock.release();
    });

    test('updateAgentsDir switches active profile cleanly', () async {
      final secondAgentsDir = p.join(tempRoot.path, 'agents-work');
      Directory(secondAgentsDir).createSync(recursive: true);

      final service = DirectoryWatcherService(
        env: env,
        engine: engine,
        watcherFactory: fakeWatcherFactory,
        debounceDuration: const Duration(milliseconds: 40),
      );
      addTearDown(service.dispose);

      await service.start(agentsDir: agentsDir);
      expect(service.activeAgentsDir, p.normalize(agentsDir));

      await service.updateAgentsDir(secondAgentsDir);
      expect(service.activeAgentsDir, p.normalize(secondAgentsDir));

      controllers[p.normalize(secondAgentsDir)]!.add(
        WatchEvent(
          ChangeType.MODIFY,
          p.join(secondAgentsDir, 'global', 'instructions.md'),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(engine.syncedDirs, <String>[p.normalize(secondAgentsDir)]);
    });

    test('ignores events inside nested .bak-* and .conflict-* directories without triggering sync', () async {
      final service = DirectoryWatcherService(
        env: env,
        engine: engine,
        logService: logService,
        watcherFactory: fakeWatcherFactory,
        debounceDuration: const Duration(milliseconds: 40),
      );
      addTearDown(service.dispose);

      await service.start(agentsDir: agentsDir);
      final canonicalCtrl = controllers[p.normalize(agentsDir)]!;
      canonicalCtrl.add(
        WatchEvent(
          ChangeType.ADD,
          p.join(agentsDir, 'skills', 'foo.conflict-20261203', 'SKILL.md'),
        ),
      );
      canonicalCtrl.add(
        WatchEvent(
          ChangeType.MODIFY,
          p.join(agentsDir, 'skills', 'foo.bak-20261203', 'SKILL.md'),
        ),
      );

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(engine.syncCalls, 0);
    });

    test('updateDebounceDuration reschedules active timer under new duration without restarting streams or firing when idle', () async {
      var nowTime = DateTime(2026, 12, 3, 12, 0, 0);
      final service = DirectoryWatcherService(
        env: env,
        engine: engine,
        logService: logService,
        watcherFactory: fakeWatcherFactory,
        debounceDuration: const Duration(milliseconds: 250),
        cooldownDuration: const Duration(milliseconds: 500),
        now: () => nowTime,
      );
      addTearDown(service.dispose);

      var startEvents = 0;
      final sub = service.activities.listen((WatchActivity a) {
        if (a.kind == WatchActivityKind.started) startEvents++;
      });
      addTearDown(sub.cancel);

      await service.start(agentsDir: agentsDir);
      await Future<void>.delayed(Duration.zero);
      expect(startEvents, 1);

      // Updating while idle (no pending timer) must not trigger sync.
      service.updateDebounceDuration(const Duration(milliseconds: 300));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(engine.syncCalls, 0);

      // Emit MODIFY under 300ms debounce, then tighten mid-window to 40ms.
      final canonicalCtrl = controllers[p.normalize(agentsDir)]!;
      canonicalCtrl.add(
        WatchEvent(ChangeType.MODIFY, p.join(agentsDir, 'global', 'instructions.md')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      service.updateDebounceDuration(const Duration(milliseconds: 40));
      expect(service.debounceDuration, const Duration(milliseconds: 40));
      expect(startEvents, 1);

      // Pending event must fire under the rescheduled 40ms window (not dropped).
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(engine.syncCalls, 1);
      expect(startEvents, 1);

      // Subsequent event after cooldown also uses the updated 40ms debounce.
      nowTime = nowTime.add(const Duration(seconds: 2));
      canonicalCtrl.add(
        WatchEvent(ChangeType.MODIFY, p.join(agentsDir, 'rules', 'dart.md')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(engine.syncCalls, 2);
      expect(startEvents, 1);
    });

    test('dispose() awaits in-flight sync completion and SyncLock release before returning', () async {
      final syncStarted = Completer<void>();
      final syncGate = Completer<void>();
      final blockingEngine = _BlockingSyncEngine(
        onSync: () {
          if (!syncStarted.isCompleted) syncStarted.complete();
          return syncGate.future;
        },
      );

      final service = DirectoryWatcherService(
        env: env,
        engine: blockingEngine,
        logService: logService,
        watcherFactory: fakeWatcherFactory,
        debounceDuration: const Duration(milliseconds: 10),
        cooldownDuration: const Duration(milliseconds: 50),
      );

      await service.start(agentsDir: agentsDir);
      final canonicalCtrl = controllers[p.normalize(agentsDir)]!;
      canonicalCtrl.add(
        WatchEvent(ChangeType.MODIFY, p.join(agentsDir, 'global', 'instructions.md')),
      );

      await syncStarted.future;
      final lock = SyncLock(agentsDir: agentsDir);
      expect(lock.isLocked, isTrue);

      var disposeCompleted = false;
      final disposeFuture = service.dispose().then((_) {
        disposeCompleted = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(disposeCompleted, isFalse);
      expect(lock.isLocked, isTrue);

      syncGate.complete();
      await disposeFuture;
      expect(disposeCompleted, isTrue);
      expect(lock.isLocked, isFalse);
    });
  });
}

class _BlockingSyncEngine implements AgentSyncEngine {
  _BlockingSyncEngine({required this.onSync});

  final Future<void> Function() onSync;

  @override
  Future<EngineResult> sync({
    required String agentsDir,
    SyncScope scope = SyncScope.all,
    bool verbose = false,
    bool quiet = false,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async {
    await onSync();
    return const EngineResult(
      exitCode: 0,
      stdout: 'OK\n',
      stderr: '',
      duration: Duration.zero,
      executable: '/bin/bash',
      arguments: <String>[],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
