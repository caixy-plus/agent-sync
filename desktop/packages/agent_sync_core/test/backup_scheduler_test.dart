import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('CronExpression', () {
    test('parses and computes deterministic nextAfter for hourly, daily, weekly, and custom cron', () {
      final base = DateTime.utc(2026, 12, 3, 10, 15); // Thursday

      final hourly = CronExpression.fromConfig(
        const BackupScheduleConfig(frequency: BackupFrequency.hourly),
      );
      expect(hourly.nextAfter(base), DateTime.utc(2026, 12, 3, 11, 0));

      final daily = CronExpression.fromConfig(
        const BackupScheduleConfig(
          frequency: BackupFrequency.daily,
          timeOfDay: '09:30',
        ),
      );
      expect(daily.nextAfter(base), DateTime.utc(2026, 12, 4, 9, 30));

      final weekly = CronExpression.fromConfig(
        const BackupScheduleConfig(
          frequency: BackupFrequency.weekly,
          timeOfDay: '08:00',
          weekday: DateTime.sunday,
        ),
      );
      expect(weekly.nextAfter(base), DateTime.utc(2026, 12, 6, 8, 0));

      // Both 0 and 7 represent Sunday.
      final sundayZero = CronExpression.parse('0 0 * * 0');
      final sundaySeven = CronExpression.parse('0 0 * * 7');
      expect(sundayZero.nextAfter(base), sundaySeven.nextAfter(base));

      final stepped = CronExpression.parse('*/15 9-17 * * 1-5');
      expect(stepped.nextAfter(base), DateTime.utc(2026, 12, 3, 10, 30));
    });

    test('rejects invalid syntax and impossible calendar dates', () {
      expect(() => CronExpression.parse(''), throwsFormatException);
      expect(() => CronExpression.parse('* * *'), throwsFormatException);
      expect(() => CronExpression.parse('60 * * * *'), throwsFormatException);
      expect(() => CronExpression.parse('0 0 31 2 *'), throwsFormatException);
    });
  });

  group('GitBackupHelper & BackupScheduler', () {
    late Directory tempRoot;
    late String homeDir;
    late String agentsDir;
    late String bareRemoteDir;
    late String appDataDir;
    late EnvContext env;
    late CliEngineAdapter engine;
    late GitBackupHelper gitHelper;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_backup_test_');
      homeDir = p.join(tempRoot.path, 'home');
      agentsDir = p.join(homeDir, '.agent-config');
      bareRemoteDir = p.join(tempRoot.path, 'remote.git');
      appDataDir = p.join(tempRoot.path, 'app_data');
      Directory(homeDir).createSync(recursive: true);
      Directory(appDataDir).createSync(recursive: true);

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: agentsDir,
        appDataDirOverride: appDataDir,
        toolDirOverride: _findRepoToolDir(),
        isIsolatedTestModeOverride: true,
      );
      engine = CliEngineAdapter(env: env);
      gitHelper = GitBackupHelper(env: env, engine: engine);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('GitBackupHelper detects notGitRepo, noRemote, detachedHead, and initializes/pushes to bare remote', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );

      final noGit = await gitHelper.inspectRepo(agentsDir);
      expect(noGit.isGitRepo, isFalse);
      expect(noGit.canSchedule, isFalse);

      _run('git', <String>['init', '--bare', bareRemoteDir]);
      final withGit = await gitHelper.initGitAndBindRemote(
        agentsDir: agentsDir,
        defaultBranch: 'main',
        remoteUrl: bareRemoteDir,
      );
      expect(withGit.isGitRepo, isTrue);
      expect(withGit.hasOriginRemote, isTrue);
      expect(withGit.branch, 'main');
      expect(withGit.detachedHead, isFalse);
      expect(withGit.canSchedule, isTrue);

      _run('git', <String>['-C', agentsDir, 'config', 'user.email', 'test@example.com']);
      _run('git', <String>['-C', agentsDir, 'config', 'user.name', 'Test User']);

      final preview = await gitHelper.dryRun(agentsDir: agentsDir);
      expect(preview.status, BackupStatus.pendingChanges);

      final pushed = await gitHelper.push(
        agentsDir: agentsDir,
        message: 'chore: initial backup',
      );
      expect(pushed.success, isTrue);
      expect(pushed.status, BackupStatus.pushed);
      expect(pushed.commitSha, isNotNull);

      // Detached HEAD detection.
      final headSha = _run('git', <String>['-C', agentsDir, 'rev-parse', 'HEAD']).trim();
      _run('git', <String>['-C', agentsDir, 'checkout', '--detach', headSha]);
      final detached = await gitHelper.inspectRepo(agentsDir);
      expect(detached.detachedHead, isTrue);
      expect(detached.canSchedule, isFalse);
    });

    test('weekly backup uses the local calendar and catches up after restart', () async {
      Directory(agentsDir).createSync(recursive: true);
      _run('git', ['init', '-b', 'main', agentsDir]);
      _run('git', ['-C', agentsDir, 'remote', 'add', 'origin', bareRemoteDir]);
      var clock = DateTime(2026, 12, 6, 20, 59);
      BackupScheduler create() => BackupScheduler(
            env: env,
            engine: engine,
            gitHelper: gitHelper,
            activeAgentsDirProvider: () async => agentsDir,
            now: () => clock,
          );
      final first = create();
      final state = await first.updateConfig(const BackupScheduleConfig(
        enabled: true,
        frequency: BackupFrequency.weekly,
        timeOfDay: '21:00',
      ));
      final deadline = DateTime(2026, 12, 6, 21).toUtc();
      expect(state.nextRunAt, deadline);
      await first.dispose();
      clock = clock.add(const Duration(days: 2));
      final restarted = create();
      addTearDown(restarted.dispose);
      expect((await restarted.load()).nextRunAt, deadline);

      // A previous time zone stored Sunday 21:00 at a different instant.
      // Keep the just-missed local slot available to catch up.
      clock = DateTime(2026, 12, 6, 22);
      final persisted = File(restarted.scheduleFilePath);
      final json = jsonDecode(persisted.readAsStringSync()) as Map<String, dynamic>;
      json['calendarOffsetMinutes'] = deadline.toLocal().timeZoneOffset.inMinutes - 180;
      json['nextRunAt'] = deadline.add(const Duration(hours: 3)).toIso8601String();
      persisted.writeAsStringSync(jsonEncode(json));
      expect((await restarted.load()).nextRunAt, deadline);
    });

    test('BackupScheduler activation gate, skipIfClean, lock contention, checkAll gate, and diverged remote', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      _run('git', <String>['init', '--bare', bareRemoteDir]);
      await gitHelper.initGitAndBindRemote(
        agentsDir: agentsDir,
        defaultBranch: 'main',
        remoteUrl: bareRemoteDir,
      );
      _run('git', <String>['-C', agentsDir, 'config', 'user.email', 'test@example.com']);
      _run('git', <String>['-C', agentsDir, 'config', 'user.name', 'Test User']);

      var fakeNow = DateTime.utc(2026, 12, 3, 12, 0);
      final scheduler = BackupScheduler(
        env: env,
        engine: engine,
        gitHelper: gitHelper,
        activeAgentsDirProvider: () async => agentsDir,
        lockFactory: (dir) => SyncLock(
          agentsDir: dir,
          maxAttempts: 1,
          retryDelay: Duration.zero,
        ),
        now: () => fakeNow,
      );
      addTearDown(scheduler.dispose);

      // Disabled initially.
      final initialState = await scheduler.load();
      expect(initialState.isActive, isFalse);

      // Enable -> active because git + origin + main exist.
      final enabledState = await scheduler.updateConfig(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.hourly,
          skipIfClean: true,
        ),
      );
      expect(enabledState.isActive, isTrue);
      expect(enabledState.nextRunAt, DateTime.utc(2026, 12, 3, 13, 0));

      // Lock busy skips cleanly.
      final lock = SyncLock(agentsDir: agentsDir, maxAttempts: 1, retryDelay: Duration.zero);
      expect(await lock.acquire(), isTrue);
      final lockedRun = await scheduler.triggerNow();
      expect(lockedRun.skippedLocked, isTrue);
      expect(lockedRun.executed, isFalse);
      expect(scheduler.currentState!.nextRunAt, fakeNow.add(const Duration(minutes: 15)));
      await lock.release();

      // First real run pushes initial commit.
      final firstRun = await scheduler.triggerNow();
      expect(firstRun.executed, isTrue);
      expect(firstRun.status, BackupStatus.pushed);
      expect(firstRun.commitSha, isNotNull);

      // Second run with skipIfClean=true skips cleanly without running checkAll/push.
      final cleanRun = await scheduler.triggerNow();
      expect(cleanRun.skippedClean, isTrue);
      expect(cleanRun.wasNoOp, isTrue);
      expect(cleanRun.status, BackupStatus.clean);

      // Pre-backup checkAll failure (>200 lines in global/instructions.md) aborts push.
      final instrFile = File(p.join(agentsDir, 'global', 'instructions.md'));
      final originalInstr = instrFile.readAsStringSync();
      instrFile.writeAsStringSync(
        List<String>.generate(210, (i) => 'Line ${i + 1}').join('\n'),
      );
      final failedCheckRun = await scheduler.triggerNow();
      expect(failedCheckRun.status, BackupStatus.checkFailed);
      expect(scheduler.currentState?.lastStatus, BackupStatus.checkFailed);

      // Restore valid instructions and simulate diverged bare remote from another clone.
      instrFile.writeAsStringSync('$originalInstr\n# Local edit\n');
      final secondClone = p.join(tempRoot.path, 'second_clone');
      _run('git', <String>['clone', '--branch', 'main', bareRemoteDir, secondClone]);
      _run('git', <String>['-C', secondClone, 'config', 'user.email', 'other@example.com']);
      _run('git', <String>['-C', secondClone, 'config', 'user.name', 'Other']);
      File(p.join(secondClone, 'README.md')).writeAsStringSync('# Remote divergence\n');
      _run('git', <String>['-C', secondClone, 'add', '-A']);
      _run('git', <String>['-C', secondClone, 'commit', '-m', 'remote commit']);
      _run('git', <String>['-C', secondClone, 'push', 'origin', 'HEAD:main']);

      final remoteMain = _run('git', ['--git-dir', bareRemoteDir, 'rev-parse', 'main']).trim();
      final divergedRun = await scheduler.triggerNow();
      final localHead = _run('git', ['-C', agentsDir, 'rev-parse', 'HEAD']).trim();
      expect(_run('git', ['--git-dir', bareRemoteDir, 'rev-parse', 'refs/heads/backup/$localHead']).trim(), localHead);
      expect(_run('git', ['--git-dir', bareRemoteDir, 'rev-parse', 'main']).trim(), remoteMain);
      expect(divergedRun.status, BackupStatus.behindOrDiverged);
      expect(divergedRun.pullRebaseHint, contains('pull --rebase origin "main"'));
      expect(scheduler.currentState?.lastPullRebaseHint, contains('pull --rebase origin "main"'));
      expect(File(p.join(appDataDir, 'backup_schedule.json')).existsSync(), isTrue);

      // refreshSchedule preserves behindOrDiverged while remote is still ahead.
      final stillDiverged = await scheduler.refreshSchedule();
      expect(stillDiverged.lastStatus, BackupStatus.behindOrDiverged);

      // Resolving divergence via pull --rebase clears behindOrDiverged on refreshSchedule.
      _run('git', <String>['-C', agentsDir, 'pull', '--rebase', 'origin', 'main']);
      final cleared = await scheduler.refreshSchedule();
      expect(cleared.lastStatus, isNull);
      expect(cleared.lastError, isNull);
      expect(cleared.lastPullRebaseHint, isNull);

      // runIfDue skips before nextRunAt, start/stop arm & disarm timer, invalid cron throws FormatException.
      var clock = DateTime.utc(2026, 12, 3, 14, 10);
      final lifecycleScheduler = BackupScheduler(
        env: env,
        engine: engine,
        gitHelper: gitHelper,
        activeAgentsDirProvider: () async => agentsDir,
        now: () => clock,
      );
      addTearDown(lifecycleScheduler.dispose);

      await lifecycleScheduler.updateConfig(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.hourly,
        ),
      );
      await lifecycleScheduler.start();
      expect(lifecycleScheduler.isTimerArmed, isTrue);

      final beforeDue = await lifecycleScheduler.runIfDue();
      expect(beforeDue.executed, isFalse);
      expect(beforeDue.wasNoOp, isTrue);

      await expectLater(
        lifecycleScheduler.updateConfig(
          const BackupScheduleConfig(
            enabled: true,
            frequency: BackupFrequency.customCron,
            cronExpression: 'invalid cron',
          ),
        ),
        throwsFormatException,
      );

      await lifecycleScheduler.stop();
      expect(lifecycleScheduler.isTimerArmed, isFalse);
    }, timeout: Platform.isWindows ? const Timeout(Duration(minutes: 3)) : null);

    test('late activation refresh preserves the latest profile and run state', () async {
      Directory(agentsDir).createSync(recursive: true);
      _run('git', ['-C', agentsDir, 'init']);
      _run('git', ['-C', agentsDir, 'remote', 'add', 'origin', bareRemoteDir]);

      final pending = Completer<String?>();
      var active = Future<String?>.value(agentsDir);
      final scheduler = BackupScheduler(
        env: env,
        engine: engine,
        gitHelper: gitHelper,
        activeAgentsDirProvider: () => active,
      );
      addTearDown(scheduler.dispose);
      await scheduler.updateConfig(const BackupScheduleConfig(enabled: true));
      await scheduler.start();
      active = pending.future;
      final earlierRefresh = scheduler.refreshSchedule();
      active = Future<String?>.value(agentsDir);
      await scheduler.refreshSchedule();
      final run = await scheduler.triggerNow();
      expect(run.skippedClean, isTrue);
      pending.complete(null);
      await earlierRefresh;
      expect(scheduler.currentState!.isActive, isTrue);
      expect(scheduler.currentState!.lastStatus, BackupStatus.clean);
      expect(scheduler.isTimerArmed, isTrue);

      final slow = Completer<String?>();
      active = slow.future;
      final duringRun = scheduler.refreshSchedule();
      active = Future<String?>.value(null);
      await scheduler.triggerNow();
      slow.complete(agentsDir);
      await duringRun;
      expect(scheduler.currentState!.lastStatus, BackupStatus.error);
    });

    test('BackupScheduleConfig/State.fromJson and BackupScheduler.load handle type-mismatched JSON fields without TypeError', () async {
      final badJson = <String, dynamic>{
        'schemaVersion': '1',
        'enabled': 'true',
        'frequency': 123,
        'timeOfDay': 900,
        'weekday': 'sunday',
        'cronExpression': false,
        'skipIfClean': 1,
        'commitMessage': 42,
        'lastRunAt': 123456,
        'lastSuccessAt': <dynamic>[],
        'lastCommitSha': 123,
        'lastStatus': 123,
        'lastError': 456,
        'lastPullRebaseHint': 789,
        'nextRunAt': true,
      };
      final config = BackupScheduleConfig.fromJson(badJson);
      expect(config.schemaVersion, 1);
      expect(config.enabled, isFalse);
      expect(config.frequency, BackupFrequency.daily);
      expect(config.timeOfDay, '09:00');
      expect(config.weekday, DateTime.sunday);
      expect(config.cronExpression, '0 9 * * 0');
      expect(config.skipIfClean, isTrue);
      expect(config.commitMessage, 'chore(agent-config): scheduled backup');

      final state = BackupScheduleState.fromJson(badJson);
      expect(state.config.frequency, BackupFrequency.daily);
      expect(state.lastCommitSha, isNull);
      expect(state.lastStatus, isNull);
      expect(state.lastError, isNull);
      expect(state.lastPullRebaseHint, isNull);
      expect(state.lastRunAt, isNull);
      expect(state.lastSuccessAt, isNull);
      expect(state.nextRunAt, isNull);

      File(p.join(appDataDir, 'backup_schedule.json')).writeAsStringSync(
        '{"frequency": 123, "lastCommitSha": 123, "lastStatus": 456}',
      );
      final scheduler = BackupScheduler(
        env: env,
        engine: engine,
        gitHelper: gitHelper,
        activeAgentsDirProvider: () async => agentsDir,
      );
      addTearDown(scheduler.dispose);

      final loaded = await scheduler.load();
      expect(loaded.config.frequency, BackupFrequency.daily);
      expect(loaded.lastCommitSha, isNull);
      expect(loaded.lastStatus, isNull);
      expect(loaded.isActive, isFalse);
    });

    test('BackupScheduler.load throws BackupScheduleException (not FormatException) for enabled invalid timeOfDay, weekday, and cronExpression on Git+origin profile', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      _run('git', <String>['init', '--bare', bareRemoteDir]);
      await gitHelper.initGitAndBindRemote(
        agentsDir: agentsDir,
        defaultBranch: 'main',
        remoteUrl: bareRemoteDir,
      );
      _run('git', <String>['-C', agentsDir, 'config', 'user.email', 'test@example.com']);
      _run('git', <String>['-C', agentsDir, 'config', 'user.name', 'Test User']);

      final schedFile = File(p.join(appDataDir, 'backup_schedule.json'));
      final invalidPayloads = <String>[
        '{"enabled": true, "frequency": "daily", "timeOfDay": "not-hh-mm"}',
        '{"enabled": true, "frequency": "weekly", "weekday": 99}',
        '{"enabled": true, "frequency": "customCron", "cronExpression": "bad"}',
        '{"enabled": true, "frequency": "daily", "timeOfDay": "not-hh-mm", "nextRunAt": "2026-12-04T09:00:00Z"}',
      ];

      for (final payload in invalidPayloads) {
        schedFile.writeAsStringSync(payload);
        final scheduler = BackupScheduler(
          env: env,
          engine: engine,
          gitHelper: gitHelper,
          activeAgentsDirProvider: () async => agentsDir,
        );
        try {
          await expectLater(
            scheduler.load(),
            throwsA(
              allOf(
                isA<BackupScheduleException>(),
                isNot(isA<FormatException>()),
              ),
            ),
            reason: 'Expected BackupScheduleException for payload: $payload',
          );
          expect(schedFile.readAsStringSync(), payload);
        } finally {
          await scheduler.dispose();
        }
      }
    });

    test('BackupScheduler.updateConfig heals corrupt backup_schedule.json instead of failing', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      _run('git', <String>['init', '--bare', bareRemoteDir]);
      await gitHelper.initGitAndBindRemote(
        agentsDir: agentsDir,
        defaultBranch: 'main',
        remoteUrl: bareRemoteDir,
      );

      final schedFile = File(p.join(appDataDir, 'backup_schedule.json'));
      schedFile.parent.createSync(recursive: true);
      schedFile.writeAsStringSync('{corrupt json!!!');

      final scheduler = BackupScheduler(
        env: env,
        engine: engine,
        gitHelper: gitHelper,
        activeAgentsDirProvider: () async => agentsDir,
      );
      addTearDown(scheduler.dispose);

      await expectLater(scheduler.load(), throwsA(isA<BackupScheduleException>()));

      final healed = await scheduler.updateConfig(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.hourly,
        ),
      );
      expect(healed.isActive, isTrue);
      expect(healed.config.enabled, isTrue);
      expect(healed.config.frequency, BackupFrequency.hourly);

      final reloaded = await scheduler.load();
      expect(reloaded.isActive, isTrue);
      expect(reloaded.config.enabled, isTrue);
    });

    test('mid-run updateConfig(enabled: false) and dispose() do not clobber config or write backup_schedule.json after dispose', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      _run('git', <String>['init', '--bare', bareRemoteDir]);
      await gitHelper.initGitAndBindRemote(
        agentsDir: agentsDir,
        defaultBranch: 'main',
        remoteUrl: bareRemoteDir,
      );
      _run('git', <String>['-C', agentsDir, 'config', 'user.email', 'test@example.com']);
      _run('git', <String>['-C', agentsDir, 'config', 'user.name', 'Test User']);

      final pushStarted = Completer<void>();
      final pushGate = Completer<void>();
      final blockingEngine = _BlockingPushEngine(
        delegate: engine,
        onBackupPushStarted: () {
          if (!pushStarted.isCompleted) pushStarted.complete();
          return pushGate.future;
        },
      );

      final scheduler = BackupScheduler(
        env: env,
        engine: blockingEngine,
        gitHelper: gitHelper,
        activeAgentsDirProvider: () async => agentsDir,
      );
      await scheduler.updateConfig(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.hourly,
          skipIfClean: false,
        ),
      );
      await scheduler.start();
      expect(scheduler.isTimerArmed, isTrue);

      final runFuture = scheduler.triggerNow(ignoreSkipIfClean: true);
      await Future.any<void>([
        pushStarted.future,
        runFuture.then<void>((result) {
          if (!pushStarted.isCompleted) {
            fail('Backup finished before reaching the push gate: ${result.status}');
          }
        }),
      ]);

      await scheduler.updateConfig(
        const BackupScheduleConfig(
          enabled: false,
          frequency: BackupFrequency.hourly,
        ),
      );
      expect(scheduler.isTimerArmed, isFalse);

      pushGate.complete();
      final res = await runFuture;
      expect(res.executed, isTrue);
      expect(scheduler.currentState!.config.enabled, isFalse);
      expect(scheduler.currentState!.isActive, isFalse);
      expect(scheduler.isTimerArmed, isFalse);

      final schedFile = File(p.join(appDataDir, 'backup_schedule.json'));
      expect(schedFile.readAsStringSync(), contains('"enabled": false'));
      await scheduler.dispose();

      // Case 2: dispose() mid-run must prevent any post-dispose file creation.
      schedFile.deleteSync();
      final pushStarted2 = Completer<void>();
      final pushGate2 = Completer<void>();
      final blockingEngine2 = _BlockingPushEngine(
        delegate: engine,
        onBackupPushStarted: () {
          if (!pushStarted2.isCompleted) pushStarted2.complete();
          return pushGate2.future;
        },
      );
      final scheduler2 = BackupScheduler(
        env: env,
        engine: blockingEngine2,
        gitHelper: gitHelper,
        activeAgentsDirProvider: () async => agentsDir,
      );
      await scheduler2.updateConfig(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.hourly,
          skipIfClean: false,
        ),
      );
      schedFile.deleteSync();

      final runFuture2 = scheduler2.triggerNow(ignoreSkipIfClean: true);
      await Future.any<void>([
        pushStarted2.future,
        runFuture2.then<void>((result) {
          if (!pushStarted2.isCompleted) {
            fail('Backup finished before reaching the push gate: ${result.status}');
          }
        }),
      ]);
      await scheduler2.dispose();
      pushGate2.complete();
      await runFuture2;
      expect(schedFile.existsSync(), isFalse);
    }, timeout: Platform.isWindows ? const Timeout(Duration(minutes: 3)) : null);

    test('preserves behindOrDiverged without 15-minute retry when recovery snapshot push fails, and clears failure on manual success', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      _run('git', <String>['init', '--bare', bareRemoteDir]);
      await gitHelper.initGitAndBindRemote(
        agentsDir: agentsDir,
        defaultBranch: 'main',
        remoteUrl: bareRemoteDir,
      );
      _run('git', <String>['-C', agentsDir, 'config', 'user.email', 'test@example.com']);
      _run('git', <String>['-C', agentsDir, 'config', 'user.name', 'Test User']);
      _run('git', <String>['-C', agentsDir, 'add', '-A']);
      _run('git', <String>['-C', agentsDir, 'commit', '-m', 'init']);

      final fakeNow = DateTime.utc(2026, 12, 20, 13, 0);
      final fakeEngine = _DivergedBackupEngine(delegate: engine);
      final failingSnapshotHelper = _FailingSnapshotGitBackupHelper(
        env: env,
        engine: fakeEngine,
      );
      final scheduler = BackupScheduler(
        env: env,
        engine: fakeEngine,
        gitHelper: failingSnapshotHelper,
        activeAgentsDirProvider: () async => agentsDir,
        lockFactory: (dir) => SyncLock(
          agentsDir: dir,
          maxAttempts: 1,
          retryDelay: Duration.zero,
        ),
        now: () => fakeNow,
      );
      addTearDown(scheduler.dispose);

      await scheduler.updateConfig(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.weekly,
          weekday: DateTime.sunday,
          timeOfDay: '21:00',
          skipIfClean: false,
        ),
      );
      final expectedRegularNext = BackupScheduler.computeNextRun(
        scheduler.currentState!.config,
        fakeNow.toLocal(),
      ).toUtc();

      final runRes = await scheduler.triggerNow(ignoreSkipIfClean: true);
      expect(runRes.status, BackupStatus.behindOrDiverged);
      expect(scheduler.currentState?.lastStatus, BackupStatus.behindOrDiverged);
      expect(scheduler.currentState?.lastError, contains('远端分支 origin/main 已分叉'));
      expect(
        scheduler.currentState?.lastPullRebaseHint,
        contains('pull --rebase origin "main"'),
      );
      // Must NOT fall back to 15-minute error retry deadline.
      expect(scheduler.currentState?.nextRunAt, expectedRegularNext);

      final cleared = await scheduler.clearFailureAfterManualSuccess(
        commitSha: 'abc1234',
      );
      expect(cleared?.lastStatus, BackupStatus.pushed);
      expect(cleared?.lastError, isNull);
      expect(cleared?.lastPullRebaseHint, isNull);
      expect(cleared?.lastCommitSha, 'abc1234');
    });

    test('load() persists updated nextRunAt and active git conflicts block scheduled backups', () async {
      _run('git', <String>['init', '-b', 'main', agentsDir]);
      _run('git', <String>['-C', agentsDir, 'config', 'user.email', 't@example.com']);
      _run('git', <String>['-C', agentsDir, 'config', 'user.name', 'Test']);
      File(p.join(agentsDir, 'README.md')).writeAsStringSync('base\n');
      _run('git', <String>['-C', agentsDir, 'add', '-A']);
      _run('git', <String>['-C', agentsDir, 'commit', '-m', 'init']);
      final bare = p.join(tempRoot.path, 'conflict-remote.git');
      _run('git', <String>['init', '--bare', bare]);
      _run('git', <String>['-C', agentsDir, 'remote', 'add', 'origin', bare]);

      // Write persisted schedule with enabled=true and nextRunAt=null.
      final scheduleFile = File(p.join(appDataDir, 'backup_schedule.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode(<String, dynamic>{
            'schemaVersion': 1,
            'enabled': true,
            'frequency': 'daily',
            'timeOfDay': '09:00',
            'weekday': 7,
            'cronExpression': '0 9 * * 0',
            'skipIfClean': true,
            'commitMessage': 'chore: backup',
            'nextRunAt': null,
          }),
        );

      final scheduler = BackupScheduler(
        env: env,
        engine: engine,
        gitHelper: gitHelper,
        activeAgentsDirProvider: () async => agentsDir,
        now: () => DateTime.utc(2026, 12, 22, 1, 0),
      );
      addTearDown(scheduler.dispose);

      final loaded = await scheduler.load();
      expect(loaded.isActive, isTrue);
      expect(loaded.nextRunAt, isNotNull);
      final persisted =
          jsonDecode(scheduleFile.readAsStringSync()) as Map<String, dynamic>;
      expect(persisted['nextRunAt'], isNotNull);

      // Simulate an in-progress merge conflict (MERGE_HEAD marker).
      File(p.join(agentsDir, '.git', 'MERGE_HEAD'))
          .writeAsStringSync('${'0' * 40}\n');
      final conflictRun = await scheduler.triggerNow(ignoreSkipIfClean: true);
      expect(conflictRun.executed, isFalse);
      expect(conflictRun.errorMessage, contains('conflict'));

      // CronExpression preserves instant/sub-minute truncation.
      final expr = CronExpression.parse('*/15 * * * *');
      final t = DateTime.utc(2026, 11, 1, 6, 0, 5);
      expect(expr.nextAfter(t).isAfter(t), isTrue);
    });
  });
}

class _DivergedBackupEngine implements AgentSyncEngine {
  _DivergedBackupEngine({required this.delegate});

  final AgentSyncEngine delegate;

  @override
  Future<CheckReport> checkAll({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) =>
      delegate.checkAll(agentsDir: agentsDir, cancelToken: cancelToken);

  @override
  Future<BackupResult> backupPush({
    required String agentsDir,
    required String message,
    bool syncBefore = true,
    bool verifyBefore = true,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async =>
      const BackupResult(
        status: BackupStatus.behindOrDiverged,
        success: false,
        branch: 'main',
        wasNoOp: false,
        isDiverged: true,
        aheadCount: 1,
        behindCount: 1,
        pullRebaseHint: 'git -C "/tmp" pull --rebase origin "main"',
        rawResult: EngineResult(
          exitCode: 1,
          stdout: '',
          stderr: 'diverged',
          duration: Duration.zero,
          executable: '/bin/bash',
          arguments: <String>['backup'],
        ),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingSnapshotGitBackupHelper extends GitBackupHelper {
  _FailingSnapshotGitBackupHelper({
    required super.env,
    required super.engine,
  });

  @override
  Future<String> pushRecoverySnapshot(String agentsDir) async {
    throw const BackupScheduleException('fatal: authentication failed');
  }
}

class _BlockingPushEngine implements AgentSyncEngine {
  _BlockingPushEngine({
    required this.delegate,
    required this.onBackupPushStarted,
  });

  final AgentSyncEngine delegate;
  final Future<void> Function() onBackupPushStarted;

  @override
  Future<CheckReport> checkAll({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) =>
      delegate.checkAll(agentsDir: agentsDir, cancelToken: cancelToken);

  @override
  Future<BackupResult> backupPush({
    required String agentsDir,
    required String message,
    bool syncBefore = true,
    bool verifyBefore = true,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async {
    await onBackupPushStarted();
    return delegate.backupPush(
      agentsDir: agentsDir,
      message: message,
      syncBefore: syncBefore,
      verifyBefore: verifyBefore,
      acquireLock: acquireLock,
      cancelToken: cancelToken,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

String _run(String exe, List<String> args) {
  final res = Process.runSync(exe, args);
  if (res.exitCode != 0) {
    throw StateError('$exe ${args.join(' ')} failed: ${res.stdout}\n${res.stderr}');
  }
  return res.stdout.toString();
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
