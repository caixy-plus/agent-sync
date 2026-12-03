import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/features/backup/backup_controller.dart';
import 'package:archive/archive_io.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../widget/test_harness.dart';

void _runGitSync(String workingDir, List<String> args) {
  final res = Process.runSync('git', args, workingDirectory: workingDir);
  if (res.exitCode != 0) {
    throw StateError('git ${args.join(' ')} failed: ${res.stderr}');
  }
}

class _BackupEngineDouble extends StubAgentSyncEngine {
  _BackupEngineDouble({required super.env});

  BackupPreview? previewOverride;
  BackupResult? pushOverride;
  bool throwLockBusyOnPush = false;
  Completer<void>? dryRunStarted;
  Completer<void>? dryRunGate;

  @override
  Future<BackupPreview> backupDryRun({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async {
    if (dryRunStarted != null && !dryRunStarted!.isCompleted) {
      dryRunStarted!.complete();
    }
    if (dryRunGate != null) {
      await dryRunGate!.future;
    }
    return previewOverride ??
        const BackupPreview(
          status: BackupStatus.pendingChanges,
          isGitRepo: true,
          hasOriginRemote: true,
          branch: 'main',
          detachedHead: false,
          uncommittedFiles: <String>['M global/instructions.md'],
          unpushedCommits: <String>[],
          isClean: false,
          rawOutput: 'M global/instructions.md',
        );
  }

  @override
  Future<BackupResult> backupPush({
    required String agentsDir,
    required String message,
    bool syncBefore = true,
    bool verifyBefore = true,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async {
    if (throwLockBusyOnPush) {
      throw SyncLockBusyException(p.join(agentsDir, '.generated', 'sync.lock'));
    }
    return pushOverride ??
        const BackupResult(
          status: BackupStatus.pushed,
          success: true,
          branch: 'main',
          commitSha: 'abc1234',
          wasNoOp: false,
          isDiverged: false,
          aheadCount: 0,
          behindCount: 0,
          rawResult: EngineResult(
            exitCode: 0,
            stdout: 'pushed abc1234',
            stderr: '',
            duration: Duration.zero,
            executable: '/bin/bash',
            arguments: <String>['backup'],
          ),
        );
  }
}

void main() {
  group('BackupController', () {
    test('handles No-Git -> initGitAndBindRemote -> dryRun -> backupNow success, diverged, and sync.lock busy', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final bareRemote = Directory(p.join(sandbox.tempRoot.path, 'remote.git'))
        ..createSync(recursive: true);
      _runGitSync(bareRemote.path, const <String>['init', '--bare']);

      final engine = _BackupEngineDouble(env: sandbox.env);
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final backupCtrl = container.read(backupControllerProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      await backupCtrl.refreshPreview();

      expect(container.read(backupControllerProvider).isGitReady, isFalse);

      // Initialize git + bind bare remote
      final initOk = await backupCtrl.initGitAndBindRemote(
        remoteUrl: bareRemote.path,
      );
      expect(initOk, isTrue);
      _runGitSync(sandbox.defaultAgentsDir, const <String>[
        'config',
        'user.name',
        'Test User',
      ]);
      _runGitSync(sandbox.defaultAgentsDir, const <String>[
        'config',
        'user.email',
        'test@example.com',
      ]);
      await backupCtrl.refreshPreview();
      expect(container.read(backupControllerProvider).isGitReady, isTrue);

      // Push success
      final pushed = await backupCtrl.backupNow('chore: test backup');
      expect(pushed?.success, isTrue);
      expect(pushed?.commitSha, 'abc1234');

      // Diverged abort alert
      engine.pushOverride = const BackupResult(
        status: BackupStatus.behindOrDiverged,
        success: false,
        branch: 'main',
        wasNoOp: false,
        isDiverged: true,
        aheadCount: 1,
        behindCount: 2,
        pullRebaseHint: 'git -C "/sandbox" pull --rebase origin "main"',
        rawResult: EngineResult(
          exitCode: 1,
          stdout: '',
          stderr: 'diverged',
          duration: Duration.zero,
          executable: '/bin/bash',
          arguments: <String>['backup'],
        ),
      );
      final divergedRes = await backupCtrl.backupNow('chore: diverged');
      expect(divergedRes?.status, BackupStatus.behindOrDiverged);
      expect(container.read(backupControllerProvider).isDiverged, isTrue);
      expect(
        container.read(backupControllerProvider).divergedCommand,
        contains('pull --rebase'),
      );

      // Lock busy handling
      engine.throwLockBusyOnPush = true;
      await backupCtrl.backupNow('chore: locked');
      final lockState = container.read(backupControllerProvider);
      expect(lockState.lockBusy, isTrue);
      expect(lockState.errorCommand, contains('rmdir'));
    });

    test('validates schedule cron/timeOfDay and exports/imports .zip archives with setActive=false and zip-slip guard', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(sandbox.engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final backupCtrl = container.read(backupControllerProvider.notifier);

      // Invalid HH:MM returns validation error without throwing
      final badTimeErr = await backupCtrl.updateSchedule(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.daily,
          timeOfDay: '99:99',
        ),
      );
      expect(badTimeErr, isNotNull);

      final badCronErr = await backupCtrl.updateSchedule(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.customCron,
          cronExpression: 'bad cron',
        ),
      );
      expect(badCronErr, isNotNull);

      final validWeeklyErr = await backupCtrl.updateSchedule(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.weekly,
          timeOfDay: '21:30',
          weekday: DateTime.friday,
        ),
      );
      expect(validWeeklyErr, isNull);

      // Export single profile & all profiles
      final singleZip = p.join(sandbox.tempRoot.path, 'single.zip');
      final singleRes = await backupCtrl.exportActiveProfile(singleZip);
      expect(singleRes?.profileCount, 1);
      expect(File(singleZip).existsSync(), isTrue);

      final allZip = p.join(sandbox.tempRoot.path, 'all.zip');
      final allRes = await backupCtrl.exportAllProfiles(allZip);
      expect(allRes?.profileCount, 1);
      final inspectedAll = await backupCtrl.inspectZip(allZip);
      expect(inspectedAll?.isMultiProfile, isTrue);

      // Import as inactive new profile (setActive: false)
      final activeBefore =
          container.read(workspaceControllerProvider).activeProfile?.id;
      final importTarget = p.join(sandbox.homeDir, 'imported-profile');
      final importedOk = await backupCtrl.importZipAsProfile(
        zipPath: singleZip,
        targetDir: importTarget,
        profileName: 'imported-copy',
        setActive: false,
      );
      expect(importedOk, isTrue);
      final afterState = container.read(workspaceControllerProvider);
      expect(afterState.activeProfile?.id, activeBefore);
      expect(
        afterState.registry.profiles.any((pr) => pr.name == 'imported-copy'),
        isTrue,
      );

      // Zip-slip rejection
      final evilZip = p.join(sandbox.tempRoot.path, 'evil.zip');
      final evilArchive = Archive()
        ..addFile(ArchiveFile.bytes('../escape.txt', 'evil'.codeUnits))
        ..addFile(ArchiveFile.bytes('global/instructions.md', '# ok'.codeUnits));
      File(evilZip).writeAsBytesSync(ZipEncoder().encode(evilArchive));

      final evilInspection = await backupCtrl.inspectZip(evilZip);
      expect(evilInspection, isNull);
      expect(
        container.read(backupControllerProvider).errorMessage,
        isNotNull,
      );
    });

    test('refreshPreview preserves Git inspection and surfaces warning when backup_schedule.json is corrupt', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final schedFile = File(p.join(sandbox.stateDir, 'backup_schedule.json'));
      schedFile.parent.createSync(recursive: true);
      schedFile.writeAsStringSync('[]');

      final engine = _BackupEngineDouble(env: sandbox.env);
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final backupCtrl = container.read(backupControllerProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      await backupCtrl.refreshPreview();

      final state = container.read(backupControllerProvider);
      expect(state.isLoadingPreview, isFalse);
      expect(state.inspection, isNotNull);
      expect(state.preview, isNotNull);
      expect(state.errorTitle, contains('backup_schedule.json'));
      expect(schedFile.readAsStringSync(), '[]');
    });

    test('runScheduledNow preserves lockBusy error across refreshPreview', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final bareRemote = Directory(p.join(sandbox.tempRoot.path, 'remote2.git'))
        ..createSync(recursive: true);
      _runGitSync(bareRemote.path, const <String>['init', '--bare']);

      final engine = _BackupEngineDouble(env: sandbox.env);
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
          backupSchedulerProvider.overrideWith((Ref ref) {
            final holder = ref.watch(activeAgentsDirHolderProvider);
            final s = BackupScheduler(
              env: ref.watch(envContextProvider),
              engine: ref.watch(agentSyncEngineProvider),
              gitHelper: ref.watch(gitBackupHelperProvider),
              activeAgentsDirProvider: () async => holder.value,
              lockFactory: (String dir) => SyncLock(
                agentsDir: dir,
                maxAttempts: 1,
                retryDelay: Duration.zero,
              ),
            );
            ref.onDispose(() => s.dispose());
            return s;
          }),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final backupCtrl = container.read(backupControllerProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      await backupCtrl.initGitAndBindRemote(remoteUrl: bareRemote.path);

      final lock = SyncLock(agentsDir: sandbox.defaultAgentsDir);
      expect(await lock.acquire(), isTrue);
      addTearDown(lock.release);

      final res = await backupCtrl.runScheduledNow();
      expect(res?.skippedLocked, isTrue);
      final state = container.read(backupControllerProvider);
      expect(state.lockBusy, isTrue);
      expect(state.errorTitle, '定时备份跳过：同步锁被占用');
    });

    test('refreshes BackupPageState on active Git branch checkout and clears diverged schedule on backupNow success', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final bareRemote = Directory(p.join(sandbox.tempRoot.path, 'remote3.git'))
        ..createSync(recursive: true);
      _runGitSync(bareRemote.path, const <String>['init', '--bare']);

      final engine = _BackupEngineDouble(env: sandbox.env);
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final backupCtrl = container.read(backupControllerProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      await backupCtrl.initGitAndBindRemote(remoteUrl: bareRemote.path);
      _runGitSync(sandbox.defaultAgentsDir, const <String>['config', 'user.name', 'Test']);
      _runGitSync(sandbox.defaultAgentsDir, const <String>['config', 'user.email', 'test@example.com']);
      _runGitSync(sandbox.defaultAgentsDir, const <String>['add', '-A']);
      _runGitSync(sandbox.defaultAgentsDir, const <String>['commit', '-m', 'init']);
      _runGitSync(sandbox.defaultAgentsDir, const <String>['push', '-u', 'origin', 'main']);

      await container.read(workspaceControllerProvider.notifier).refreshSnapshotOnly();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(backupControllerProvider).inspection?.branch, 'main');

      final active = container.read(workspaceControllerProvider).activeProfile!;
      final co = await container
          .read(workspaceControllerProvider.notifier)
          .checkoutBranch(
            profileId: active.id,
            branchName: 'feat/backup-refresh',
            createNew: true,
          );
      expect(co.success, isTrue);
      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final st = container.read(backupControllerProvider);
        if (!st.isLoadingPreview && st.inspection?.branch == 'feat/backup-refresh') {
          break;
        }
      }
      expect(
        container.read(backupControllerProvider).inspection?.branch,
        'feat/backup-refresh',
      );

      // Push feat/backup-refresh to bareRemote, simulate diverged scheduler state,
      // then verify backupNow() success refreshes scheduler and clears behindOrDiverged.
      _runGitSync(sandbox.defaultAgentsDir, const <String>['push', '-u', 'origin', 'feat/backup-refresh']);
      final scheduler = container.read(backupSchedulerProvider);
      await scheduler.updateConfig(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.hourly,
          skipIfClean: false,
        ),
      );
      engine.pushOverride = const BackupResult(
        status: BackupStatus.behindOrDiverged,
        success: false,
        branch: 'feat/backup-refresh',
        wasNoOp: false,
        isDiverged: true,
        aheadCount: 1,
        behindCount: 1,
        pullRebaseHint: 'git pull --rebase origin feat/backup-refresh',
        rawResult: EngineResult(
          exitCode: 1,
          stdout: '',
          stderr: 'diverged',
          duration: Duration.zero,
          executable: '/bin/bash',
          arguments: <String>['backup'],
        ),
      );
      await scheduler.triggerNow(ignoreSkipIfClean: true);
      expect(scheduler.currentState?.lastStatus, BackupStatus.behindOrDiverged);

      engine.pushOverride = null;
      final ok = await backupCtrl.backupNow('chore: resolved');
      expect(ok?.success, isTrue);
      expect(scheduler.currentState?.lastStatus, isNull);
    });

    test('backupNow exits cleanly without StateError if disposed during post-push refreshPreview', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final engine = _BackupEngineDouble(env: sandbox.env);
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
        ],
      );

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final backupCtrl = container.read(backupControllerProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      // Arm dryRun gate after initial bootstrap refresh settles.
      engine.dryRunStarted = Completer<void>();
      engine.dryRunGate = Completer<void>();

      final pushFut = backupCtrl.backupNow('chore: mid-await dispose');
      await engine.dryRunStarted!.future;
      container.dispose();
      engine.dryRunGate!.complete();

      final result = await pushFut;
      expect(result?.success, isTrue);
    });
  });
}
