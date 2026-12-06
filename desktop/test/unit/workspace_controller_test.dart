import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/providers/workspace_inspector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

class _FakeEngine implements AgentSyncEngine {
  int initCalls = 0;
  int syncCalls = 0;
  int doctorCalls = 0;
  bool throwLockBusyOnSync = false;
  bool failNextSync = false;

  @override
  Future<CliRuntimeStatus> checkRuntimeAvailable() async =>
      const CliRuntimeStatus(isAvailable: true, shellPath: '/bin/bash');

  @override
  Future<EngineResult> initConfig({
    required String targetDir,
    required TemplateKind template,
    bool initGit = false,
    bool force = false,
    CancellationToken? cancelToken,
  }) async {
    initCalls++;
    Directory(p.join(targetDir, 'global')).createSync(recursive: true);
    Directory(p.join(targetDir, 'rules')).createSync(recursive: true);
    Directory(p.join(targetDir, 'skills')).createSync(recursive: true);
    Directory(p.join(targetDir, 'agents')).createSync(recursive: true);
    Directory(p.join(targetDir, '.generated')).createSync(recursive: true);
    File(p.join(targetDir, 'global', 'instructions.md'))
        .writeAsStringSync('# Instructions\nKeep it short.\n');
    // Write oversized consolidated file to prove BudgetCalculator is called with
    // includeConsolidatedIfPresent: false on Overview!
    File(p.join(targetDir, '.generated', 'AGENTS.consolidated.md'))
        .writeAsStringSync('line\n' * 250);
    return const EngineResult(
      exitCode: 0,
      stdout: 'init ok\n',
      stderr: '',
      duration: Duration.zero,
      executable: '/bin/bash',
      arguments: <String>[],
    );
  }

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
    if (throwLockBusyOnSync) {
      throw SyncLockBusyException(p.join(agentsDir, '.generated', 'sync.lock'));
    }
    if (failNextSync) {
      failNextSync = false;
      return const EngineResult(
        exitCode: 1,
        stdout: '',
        stderr: 'template sync error\n',
        duration: Duration.zero,
        executable: '/bin/bash',
        arguments: <String>[],
      );
    }
    return const EngineResult(
      exitCode: 0,
      stdout: 'sync ok\n',
      stderr: '',
      duration: Duration.zero,
      executable: '/bin/bash',
      arguments: <String>[],
    );
  }

  @override
  Future<DoctorReport> doctor({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async {
    doctorCalls++;
    return DoctorReport(
      toolDir: '/tool',
      configDir: agentsDir,
      homeDir: '/home',
      items: const <DoctorCheckItem>[
        DoctorCheckItem(
          section: 'Environment',
          status: DoctorItemStatus.ok,
          message: 'All good',
        ),
      ],
      failureCount: 0,
      warningCount: 0,
      okCount: 1,
      exitCode: 0,
      rawOutput: 'All good',
    );
  }

  @override
  Future<CheckReport> checkAll({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async =>
      const CheckReport(
        passed: true,
        instructionAndRuleResult: CheckPhaseResult(
          phase: 'check',
          exitCode: 0,
          passed: true,
          stdout: 'ok',
          stderr: '',
          violations: <String>[],
        ),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('WorkspaceController', () {
    late Directory tempRoot;
    late String homeDir;
    late String defaultAgentsDir;
    late String stateDir;
    late EnvContext env;
    late _FakeEngine engine;
    late Map<String, StreamController<WatchEvent>> watchControllers;

    setUp(() {
      tempRoot =
          Directory.systemTemp.createTempSync('agent_sync_ws_ctrl_unit_');
      homeDir = p.join(tempRoot.path, 'home');
      defaultAgentsDir = p.join(homeDir, '.agent-config');
      stateDir = p.join(tempRoot.path, 'state');
      Directory(homeDir).createSync(recursive: true);

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: defaultAgentsDir,
        appDataDirOverride: stateDir,
        isIsolatedTestModeOverride: true,
      );
      engine = _FakeEngine();
      watchControllers = <String, StreamController<WatchEvent>>{};
    });

    tearDown(() async {
      for (final c in watchControllers.values) {
        await c.close();
      }
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    Stream<WatchEvent> fakeWatcher(String dir) => watchControllers
        .putIfAbsent(dir, () => StreamController<WatchEvent>.broadcast())
        .stream;

    test('sets needsOnboarding=true when defaultAgentsDir is absent and transitions after initializeFromTemplate', () async {
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          directoryWatcherEnabledProvider.overrideWithValue(true),
          directoryWatcherFactoryProvider.overrideWithValue(fakeWatcher),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.bootstrap();

      final initial = container.read(workspaceControllerProvider);
      expect(initial.needsOnboarding, isTrue);

      final ok = await ws.initializeFromTemplate(
        template: TemplateKind.standard,
        targetDir: defaultAgentsDir,
        initGit: false,
      );
      expect(ok, isTrue);
      expect(engine.initCalls, 1);
      expect(engine.syncCalls, 1);
      expect(engine.doctorCalls, 1);

      final after = container.read(workspaceControllerProvider);
      expect(after.needsOnboarding, isFalse);
      expect(after.activeProfile?.path, p.normalize(defaultAgentsDir));
      expect(after.agentStatuses, hasLength(6));
      // Consolidated 250-line file was ignored (includeConsolidatedIfPresent: false)
      expect(after.budgetMetrics?.overallStatus, BudgetStatus.healthy);
      expect(
        container.read(directoryWatcherServiceProvider).activeAgentsDir,
        p.normalize(defaultAgentsDir),
      );
    });

    test('surfaces registryCorrupt without overwriting corrupt profiles.json', () async {
      Directory(stateDir).createSync(recursive: true);
      final regFile = File(p.join(stateDir, 'profiles.json'));
      regFile.writeAsStringSync('{not valid json');

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final snap = container.read(workspaceControllerProvider);
      expect(snap.registryCorrupt, isTrue);
      expect(snap.errorTitle, contains('profiles.json'));
      expect(regFile.readAsStringSync(), '{not valid json');
    });

    test('syncNow keeps mounted cards during sync (anti-CLS) and reports SyncLockBusyException', () async {
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.bootstrap();
      await ws.initializeFromTemplate(
        template: TemplateKind.minimal,
        targetDir: defaultAgentsDir,
        initGit: false,
      );

      engine.throwLockBusyOnSync = true;
      final ok = await ws.syncNow();
      expect(ok, isFalse);

      final snap = container.read(workspaceControllerProvider);
      expect(snap.lockBusy, isTrue);
      expect(snap.agentStatuses, hasLength(6));
      expect(snap.errorCommand, contains('sync.lock'));
    });

    test('importFromZip cleans up targetDir if profile registration fails', () async {
      // Prepare valid zip archive from a temporary source dir.
      final srcDir = p.join(tempRoot.path, 'zip-src');
      Directory(p.join(srcDir, 'global')).createSync(recursive: true);
      File(p.join(srcDir, 'global', 'instructions.md'))
          .writeAsStringSync('# Zip\nHello\n');
      final zipPath = p.join(tempRoot.path, 'bundle.zip');
      await LocalArchiveExporter(env: env).exportProfile(
        profile: AgentProfile(
          id: 'zip-src',
          name: 'zip-src',
          path: srcDir,
          createdAt: DateTime.utc(2026, 1, 1),
        ),
        outputZipPath: zipPath,
      );

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.bootstrap();
      await ws.initializeFromTemplate(
        template: TemplateKind.minimal,
        targetDir: defaultAgentsDir,
        initGit: false,
      );

      // Registering a second profile with duplicate name 'default' will fail
      // after extraction; importFromZip must delete targetDir cleanly.
      final secondTarget = p.join(tempRoot.path, 'imported-dup');
      final ok = await ws.importFromZip(
        zipPath: zipPath,
        targetDir: secondTarget,
        profileName: 'default',
      );
      expect(ok, isFalse);
      expect(Directory(secondTarget).existsSync(), isFalse);
    });

    test('surfaces syncResult failure when applyTemplate sync fails and recovers registryCorrupt on bootstrap retry', () async {
      Directory(stateDir).createSync(recursive: true);
      final regFile = File(p.join(stateDir, 'profiles.json'));
      regFile.writeAsStringSync('{corrupt');

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.bootstrap();
      expect(container.read(workspaceControllerProvider).registryCorrupt, isTrue);

      // Repair by removing corrupt registry and initializing cleanly.
      regFile.deleteSync();
      await ws.bootstrap();
      expect(container.read(workspaceControllerProvider).registryCorrupt, isFalse);
      expect(container.read(workspaceControllerProvider).errorMessage, isNull);

      await ws.initializeFromTemplate(
        template: TemplateKind.standard,
        targetDir: defaultAgentsDir,
        initGit: false,
      );
      final active = container.read(workspaceControllerProvider).activeProfile!;
      final beforeSyncedAt =
          container.read(workspaceControllerProvider).lastSyncedAt;

      engine.failNextSync = true;
      final res = await ws.applyTemplate(
        profileId: active.id,
        templateId: 'minimal',
      );
      expect(res, isNotNull);
      expect(res!.syncResult?.isSuccess, isFalse);

      final after = container.read(workspaceControllerProvider);
      expect(after.errorTitle, contains('套用模板后同步失败'));
      expect(after.errorMessage, contains('template sync error'));
      expect(after.lastSyncedAt, beforeSyncedAt);
    });

    test('bootstrap completes without hanging when backup_schedule.json is corrupt', () async {
      Directory(stateDir).createSync(recursive: true);
      final schedFile = File(p.join(stateDir, 'backup_schedule.json'));
      schedFile.writeAsStringSync('{not valid json');

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.initializeFromTemplate(
        template: TemplateKind.minimal,
        targetDir: defaultAgentsDir,
        initGit: false,
      );
      await ws.bootstrap();

      final snap = container.read(workspaceControllerProvider);
      expect(snap.isInitialLoading, isFalse);
      expect(snap.needsOnboarding, isFalse);
      expect(snap.activeProfile, isNotNull);
      expect(schedFile.readAsStringSync(), '{not valid json');
      expect(
        container.read(appLogServiceProvider).entries.any(
              (LogEntry e) =>
                  e.level == LogLevel.warn &&
                  e.category == LogCategory.schedule,
            ),
        isTrue,
      );
    });

    test('initializeFromTemplate and importFromZip reject whitespace-only targetDir without touching CWD', () async {
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.bootstrap();

      final initOk = await ws.initializeFromTemplate(
        template: TemplateKind.minimal,
        targetDir: '   ',
        initGit: false,
      );
      expect(initOk, isFalse);
      expect(engine.initCalls, 0);
      expect(container.read(workspaceControllerProvider).errorTitle, '目标目录不能为空');

      final zipOk = await ws.importFromZip(
        zipPath: p.join(tempRoot.path, 'missing.zip'),
        targetDir: '   ',
      );
      expect(zipOk, isFalse);
      expect(container.read(workspaceControllerProvider).errorTitle, '导入参数不完整');
    });

    test('bootstrap completes cleanly when backup_schedule.json and settings.json have type-mismatched JSON fields', () async {
      Directory(stateDir).createSync(recursive: true);
      final schedFile = File(p.join(stateDir, 'backup_schedule.json'));
      schedFile.writeAsStringSync('{"frequency": 123, "lastCommitSha": 123}');
      final settingsFile = File(p.join(stateDir, 'settings.json'));
      settingsFile.writeAsStringSync(
        '{"themeMode": 123, "defaultTerminal": 123, "watcherDebounceMs": 99999}',
      );

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.initializeFromTemplate(
        template: TemplateKind.minimal,
        targetDir: defaultAgentsDir,
        initGit: false,
      );
      await ws.bootstrap();

      final snap = container.read(workspaceControllerProvider);
      expect(snap.isInitialLoading, isFalse);
      expect(snap.needsOnboarding, isFalse);
      expect(snap.activeProfile, isNotNull);
      final settings = container.read(settingsControllerProvider);
      expect(settings.themePreference, AppThemePreference.system);
      expect(settings.defaultTerminal, TerminalKind.system);
      expect(settings.watcherDebounceMs, 500);
    });

    test('bootstrap completes without hanging when active Git+origin profile has enabled backup_schedule.json with invalid timeOfDay', () async {
      Directory(stateDir).createSync(recursive: true);
      final bareRemote = p.join(tempRoot.path, 'remote.git');
      expect(Process.runSync('git', <String>['init', '--bare', bareRemote]).exitCode, 0);

      final seedContainer = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      await seedContainer
          .read(workspaceControllerProvider.notifier)
          .initializeFromTemplate(
            template: TemplateKind.minimal,
            targetDir: defaultAgentsDir,
            initGit: false,
          );
      seedContainer.dispose();

      expect(
        Process.runSync(
          'git',
          <String>['-C', defaultAgentsDir, 'init', '-b', 'main'],
        ).exitCode,
        0,
      );
      expect(
        Process.runSync(
          'git',
          <String>['-C', defaultAgentsDir, 'remote', 'add', 'origin', bareRemote],
        ).exitCode,
        0,
      );
      expect(
        Process.runSync(
          'git',
          <String>['-C', defaultAgentsDir, 'config', 'user.email', 'test@example.com'],
        ).exitCode,
        0,
      );
      expect(
        Process.runSync(
          'git',
          <String>['-C', defaultAgentsDir, 'config', 'user.name', 'Test'],
        ).exitCode,
        0,
      );
      expect(
        Process.runSync(
          'git',
          <String>['-C', defaultAgentsDir, 'add', '-A'],
        ).exitCode,
        0,
      );
      expect(
        Process.runSync(
          'git',
          <String>['-C', defaultAgentsDir, 'commit', '-m', 'init'],
        ).exitCode,
        0,
      );

      final schedFile = File(p.join(stateDir, 'backup_schedule.json'));
      schedFile.writeAsStringSync(
        '{"enabled": true, "frequency": "daily", "timeOfDay": "not-hh-mm"}',
      );

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();

      final snap = container.read(workspaceControllerProvider);
      expect(snap.isInitialLoading, isFalse);
      expect(snap.needsOnboarding, isFalse);
      expect(snap.activeProfile, isNotNull);
      expect(schedFile.readAsStringSync(), contains('not-hh-mm'));
      expect(
        container.read(appLogServiceProvider).entries.any(
              (LogEntry e) =>
                  e.level == LogLevel.warn &&
                  e.category == LogCategory.schedule,
            ),
        isTrue,
      );
    });

    test('bootstrap completes without hanging when custom template.json has type-mismatched optional fields', () async {
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.initializeFromTemplate(
        template: TemplateKind.minimal,
        targetDir: defaultAgentsDir,
        initGit: false,
      );

      final badTplDir = Directory(p.join(stateDir, 'templates', 'bad-tpl'));
      Directory(p.join(badTplDir.path, 'payload', 'global'))
          .createSync(recursive: true);
      File(p.join(badTplDir.path, 'payload', 'global', 'instructions.md'))
          .writeAsStringSync('# Custom\n');
      File(p.join(badTplDir.path, 'template.json')).writeAsStringSync(
        '{"id": "bad-tpl", "name": "Bad Template", "description": 123, "sourceProfileId": 456, "sourceProfileName": []}',
      );

      await ws.bootstrap();

      final snap = container.read(workspaceControllerProvider);
      expect(snap.isInitialLoading, isFalse);
      expect(snap.needsOnboarding, isFalse);
      expect(snap.activeProfile, isNotNull);
      final badTpl = snap.templates.where((t) => t.id == 'bad-tpl').single;
      expect(badTpl.name, 'Bad Template');
      expect(badTpl.description, isNull);
      expect(badTpl.sourceProfileId, isNull);
      expect(badTpl.sourceProfileName, isNull);
    });

    test('forwards BackupScheduler events to AppLogService, elevates overallHealth, and propagates checkoutBranch sync failures', () async {
      final bareRemote = p.join(tempRoot.path, 'sched-remote.git');
      expect(Process.runSync('git', <String>['init', '--bare', bareRemote]).exitCode, 0);

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.bootstrap();
      await ws.initializeFromTemplate(
        template: TemplateKind.minimal,
        targetDir: defaultAgentsDir,
        initGit: true,
      );

      expect(Process.runSync('git', <String>['-C', defaultAgentsDir, 'init', '-b', 'main']).exitCode, 0);
      expect(Process.runSync('git', <String>['-C', defaultAgentsDir, 'config', 'user.email', 'test@example.com']).exitCode, 0);
      expect(Process.runSync('git', <String>['-C', defaultAgentsDir, 'config', 'user.name', 'Test']).exitCode, 0);
      expect(Process.runSync('git', <String>['-C', defaultAgentsDir, 'remote', 'add', 'origin', bareRemote]).exitCode, 0);
      expect(Process.runSync('git', <String>['-C', defaultAgentsDir, 'add', '-A']).exitCode, 0);
      expect(Process.runSync('git', <String>['-C', defaultAgentsDir, 'commit', '-m', 'init']).exitCode, 0);
      expect(Process.runSync('git', <String>['-C', defaultAgentsDir, 'push', '-u', 'origin', 'main']).exitCode, 0);

      await ws.bootstrap();
      final scheduler = container.read(backupSchedulerProvider);
      await scheduler.updateConfig(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.hourly,
          skipIfClean: true,
        ),
      );
      await scheduler.triggerNow();
      await Future<void>.delayed(Duration.zero);

      final schedLogs = container
          .read(appLogServiceProvider)
          .entries
          .where((LogEntry e) => e.category == LogCategory.schedule && e.source == 'scheduler')
          .toList();
      expect(schedLogs, isNotEmpty);

      // Snapshot overallHealth elevates for active schedule warning/error states.
      final healthyBase = container.read(workspaceControllerProvider).copyWith(
            agentStatuses: const <AgentTargetStatus>[],
            clearBudgetMetrics: true,
            clearDiffOverview: true,
            clearError: true,
          );
      final divergedSnap = healthyBase.copyWith(
        backupSchedule: BackupScheduleState(
          config: const BackupScheduleConfig(enabled: true),
          isActive: true,
          lastStatus: BackupStatus.behindOrDiverged,
        ),
      );
      expect(divergedSnap.overallHealth, HealthSeverity.warning);

      final checkFailedSnap = healthyBase.copyWith(
        backupSchedule: BackupScheduleState(
          config: const BackupScheduleConfig(enabled: true),
          isActive: true,
          lastStatus: BackupStatus.checkFailed,
        ),
      );
      expect(checkFailedSnap.overallHealth, HealthSeverity.warning);

      final errorSnap = healthyBase.copyWith(
        backupSchedule: BackupScheduleState(
          config: const BackupScheduleConfig(enabled: true),
          isActive: true,
          lastStatus: BackupStatus.error,
        ),
      );
      expect(errorSnap.overallHealth, HealthSeverity.error);

      // checkoutBranch post-checkout sync failure propagates to WorkspaceError.
      final active = container.read(workspaceControllerProvider).activeProfile!;
      final prevSyncedAt = container.read(workspaceControllerProvider).lastSyncedAt;
      engine.failNextSync = true;
      final coRes = await ws.checkoutBranch(
        profileId: active.id,
        branchName: 'feat/sync-fail',
        createNew: true,
      );
      expect(coRes.success, isTrue);
      expect(coRes.syncResult?.isSuccess, isFalse);

      final afterCo = container.read(workspaceControllerProvider);
      expect(afterCo.errorTitle, contains('切换分支后同步失败'));
      expect(afterCo.errorMessage, contains('template sync error'));
      expect(afterCo.lastSyncedAt, prevSyncedAt);
    });

    test('refreshSnapshotOnly discards stale inspection after switchProfile', () async {
      final profileADir = defaultAgentsDir;
      final profileBDir = p.join(tempRoot.path, 'profile-b');

      await engine.initConfig(
        targetDir: profileADir,
        template: TemplateKind.minimal,
      );
      await engine.initConfig(
        targetDir: profileBDir,
        template: TemplateKind.minimal,
      );

      final pm = ProfileManager(env: env, engine: engine);
      final regA = await pm.loadRegistry(autoDiscoverDefault: true);
      final profileB = await pm.createFromBuiltInTemplate(
        name: 'Profile B',
        targetPath: profileBDir,
        template: TemplateKind.minimal,
        setActive: false,
      );
      expect(regA.activeProfile?.id, 'default');

      final firstInspectEntered = Completer<void>();
      final firstInspectRelease = Completer<void>();
      var inspectCount = 0;

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(engine),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
          workspaceInspectorProvider.overrideWith(
            (Ref ref) => _StallFirstInspectWorkspaceInspector(
              ref,
              onInspect: () async {
                inspectCount++;
                if (inspectCount == 2) {
                  if (!firstInspectEntered.isCompleted) {
                    firstInspectEntered.complete();
                  }
                  await firstInspectRelease.future;
                }
              },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.bootstrap();
      expect(container.read(workspaceControllerProvider).activeProfile?.id, 'default');

      // Start slow refreshSnapshotOnly() while profile A ('default') is active.
      final slowRefresh = ws.refreshSnapshotOnly();
      await firstInspectEntered.future;

      // Switch to Profile B while slow refresh is in flight.
      final switchRes = await ws.switchProfile(profileB.id);
      expect(switchRes.success, isTrue);
      expect(container.read(workspaceControllerProvider).activeProfile?.id, profileB.id);

      // Now let the stale Profile A inspection complete — must be discarded!
      firstInspectRelease.complete();
      await slowRefresh;

      expect(
        container.read(workspaceControllerProvider).activeProfile?.id,
        profileB.id,
      );
    });
  });
}

class _StallFirstInspectWorkspaceInspector extends WorkspaceInspector {
  _StallFirstInspectWorkspaceInspector(
    super.ref, {
    required this.onInspect,
  });

  final Future<void> Function() onInspect;

  @override
  Future<WorkspaceInspectionData> inspectWorkspace({
    ProfileRegistry? preloadedRegistry,
    CliRuntimeStatus? preloadedRuntimeStatus,
    List<ProfileTemplate>? preloadedTemplates,
    List<CliProbeStatus>? preloadedCliStatuses,
    bool autoDiscoverDefault = true,
  }) async {
    final data = await super.inspectWorkspace(
      preloadedRegistry: preloadedRegistry,
      preloadedRuntimeStatus: preloadedRuntimeStatus,
      preloadedTemplates: preloadedTemplates,
      preloadedCliStatuses: preloadedCliStatuses,
      autoDiscoverDefault: autoDiscoverDefault,
    );
    await onInspect();
    return data;
  }
}
