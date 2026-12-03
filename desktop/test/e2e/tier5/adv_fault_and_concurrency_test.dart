import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/core_providers.dart';
import 'package:agent_sync_desktop/app/providers/workspace_inspector.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/skills/skills_screen.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 5 Adversarial — Fault Recovery, Concurrency & Lifecycle Races', () {
    testWidgets(
      'E2E-T5-ADV-02: survives invalid UTF-8 in rules/agents/opencode plugin and directory-as-CLAUDE.md across checkAll, Overview, Skills tabs, and DiffScreen',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late CheckReport checkReport;
        late List<AgentTargetStatus> parsedTargets;
        late BudgetMetrics budget;

        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t5_adv_02_');
          final engine = await initAndSync(sandbox, template: TemplateKind.standard);

          // 1. Seed invalid UTF-8 bytes in rules/, agents/, and OpenCode plugin.
          await File(p.join(sandbox.agentsDir, 'rules', 'bad-utf8.md'))
              .writeAsBytes(<int>[0xff, 0xfe, 0x80, 0x81]);
          await File(p.join(sandbox.agentsDir, 'agents', 'bad-utf8.md'))
              .writeAsBytes(<int>[0xff, 0xfe, 0x82]);

          final opencodePlugin = File(
            p.join(sandbox.homeDir, '.config', 'opencode', 'plugins', 'agents-md-guard.js'),
          );
          if (await opencodePlugin.exists() ||
              FileSystemEntity.typeSync(opencodePlugin.path, followLinks: false) !=
                  FileSystemEntityType.notFound) {
            await opencodePlugin.delete();
          }
          await opencodePlugin.create(recursive: true);
          await opencodePlugin.writeAsBytes(<int>[0xff, 0xfe, 0x83]);

          // 2. Replace ~/.claude/CLAUDE.md with a directory collision.
          final claudeMdPath = p.join(sandbox.homeDir, '.claude', 'CLAUDE.md');
          if (FileSystemEntity.typeSync(claudeMdPath, followLinks: false) !=
              FileSystemEntityType.notFound) {
            await File(claudeMdPath).delete();
          }
          await Directory(claudeMdPath).create(recursive: true);

          checkReport = await engine.checkAll(agentsDir: sandbox.agentsDir);
          parsedTargets = const AgentTargetParser().inspectAll(
            env: sandbox.envContext,
            agentsDir: sandbox.agentsDir,
          );
          budget = const BudgetCalculator().evaluateWorkspace(sandbox.agentsDir);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        expect(checkReport.passed, isFalse);
        expect(parsedTargets, hasLength(5));
        expect(
          parsedTargets.firstWhere((s) => s.agent == AgentKind.claude).instructionState,
          InstructionLinkState.drifted,
        );
        expect(
          parsedTargets.firstWhere((s) => s.agent == AgentKind.opencode).hookStatus.registered,
          isFalse,
        );
        expect(budget.overallStatus, BudgetStatus.error);
        expect(budget.violations.any((v) => v.contains('bad-utf8.md')), isTrue);

        // 3. Boot full AgentSyncApp and navigate Overview -> Skills (4 tabs) -> Diff.
        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.overview,
        );
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(tester.takeException(), isNull);

        handle.container.read(navigationProvider.notifier).goTo(AppTab.skills);
        await pumpUntilSettled(tester);
        expect(find.byType(SkillsScreen), findsOneWidget);

        for (var i = 0; i < 4; i++) {
          handle.container.read(skillsSubTabProvider.notifier).select(i);
          await pumpUntilSettled(tester);
          expect(tester.takeException(), isNull);
        }

        handle.container.read(navigationProvider.notifier).goTo(AppTab.diff);
        await pumpUntilSettled(tester);
        expect(find.byType(DiffScreen), findsOneWidget);
        expect(find.byType(ErrorBanner), findsAtLeastNWidgets(1));
        expect(
          handle.container.read(workspaceControllerProvider).diffOverview?.agentErrors,
          isNotEmpty,
        );
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'E2E-T5-ADV-03: BackupScheduler mid-run updateConfig(enabled: false) and dispose() prevent stale config clobber and post-dispose disk writes',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t5_adv_03_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final engine = await initAndSync(
          sandbox,
          template: TemplateKind.minimal,
          initGit: true,
        );
        await bindBareGitOrigin(sandbox, remoteName: 'adv03_remote');
        final helper = GitBackupHelper(env: sandbox.envContext, engine: engine);

        // Case A: updateConfig(enabled: false) while backupPush is in-flight.
        final pushStarted = Completer<void>();
        final pushGate = Completer<void>();
        final blockingEngine = _BlockingBackupEngine(
          delegate: engine,
          onPushStarted: () {
            if (!pushStarted.isCompleted) pushStarted.complete();
            return pushGate.future;
          },
        );

        final scheduler = BackupScheduler(
          env: sandbox.envContext,
          engine: blockingEngine,
          gitHelper: helper,
          activeAgentsDirProvider: () async => sandbox.agentsDir,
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
        await pushStarted.future;

        await scheduler.updateConfig(
          const BackupScheduleConfig(
            enabled: false,
            frequency: BackupFrequency.hourly,
          ),
        );
        expect(scheduler.isTimerArmed, isFalse);

        pushGate.complete();
        final runResult = await runFuture;
        expect(runResult.executed, isTrue);
        expect(scheduler.currentState!.config.enabled, isFalse);
        expect(scheduler.currentState!.isActive, isFalse);
        expect(scheduler.isTimerArmed, isFalse);

        final scheduleFile = File(p.join(sandbox.stateDir, 'backup_schedule.json'));
        expect(scheduleFile.existsSync(), isTrue);
        expect(scheduleFile.readAsStringSync(), contains('"enabled": false'));
        await scheduler.dispose();

        // Case B: dispose() mid-run produces 0 post-dispose writes & 0 stream errors.
        scheduleFile.deleteSync();
        final pushStarted2 = Completer<void>();
        final pushGate2 = Completer<void>();
        final blockingEngine2 = _BlockingBackupEngine(
          delegate: engine,
          onPushStarted: () {
            if (!pushStarted2.isCompleted) pushStarted2.complete();
            return pushGate2.future;
          },
        );
        final scheduler2 = BackupScheduler(
          env: sandbox.envContext,
          engine: blockingEngine2,
          gitHelper: helper,
          activeAgentsDirProvider: () async => sandbox.agentsDir,
        );
        final stateEvents = <BackupScheduleState>[];
        final eventSub = scheduler2.stateStream.listen(stateEvents.add);
        addTearDown(eventSub.cancel);

        await scheduler2.updateConfig(
          const BackupScheduleConfig(
            enabled: true,
            frequency: BackupFrequency.hourly,
            skipIfClean: false,
          ),
        );
        scheduleFile.deleteSync();

        final runFuture2 = scheduler2.triggerNow(ignoreSkipIfClean: true);
        await pushStarted2.future;
        await scheduler2.dispose();
        pushGate2.complete();

        final runResult2 = await runFuture2;
        expect(runResult2.executed, isFalse);
        expect(scheduleFile.existsSync(), isFalse);
      },
    );

    test(
      'E2E-T5-ADV-04: WorkspaceController.refreshSnapshotOnly slow inspection on Profile A never reverts activeProfile/metrics/diff after switchProfile(Profile B)',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t5_adv_04_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final engine = await initAndSync(sandbox, template: TemplateKind.minimal);
        final profileBDir = p.join(sandbox.homeDir, 'profiles', 'profile-b');

        // Make Profile A and Profile B distinguishable in instructions, rules, and diff.
        await File(p.join(sandbox.agentsDir, 'global', 'instructions.md'))
            .writeAsString('# Profile A\nLine 2\n');
        final pm = ProfileManager(env: sandbox.envContext, engine: engine);
        await pm.loadRegistry(autoDiscoverDefault: true);
        final profileB = await pm.createFromBuiltInTemplate(
          name: 'Profile B',
          targetPath: profileBDir,
          template: TemplateKind.minimal,
          setActive: false,
        );
        final extraRuleFile = File(p.join(profileBDir, 'rules', 'extra.md'));
        extraRuleFile.parent.createSync(recursive: true);
        await extraRuleFile.writeAsString(
          '---\ntrigger: always_on\n---\nExtra rule B\n',
        );
        // Seed a drift relative to Profile A before switching to Profile B;
        // switchProfile(B) runs sync and clears the drift, so Profile A's stale
        // inspection (with driftFiles) must NOT overwrite Profile B's clean diffOverview.
        await File(p.join(sandbox.homeDir, '.cursor', 'AGENTS.md'))
            .writeAsString('# Stale drift on A\n');

        final slowStarted = Completer<void>();
        final slowRelease = Completer<void>();
        var inspectCalls = 0;

        final container = ProviderContainer(
          overrides: <Override>[
            envContextProvider.overrideWithValue(sandbox.envContext),
            agentSyncEngineProvider.overrideWithValue(engine),
            workspaceAutoBootstrapProvider.overrideWithValue(false),
            workspaceInspectorProvider.overrideWith(
              (Ref ref) => _ControlledInspector(
                ref,
                onInspect: () async {
                  inspectCalls++;
                  if (inspectCalls == 2) {
                    if (!slowStarted.isCompleted) slowStarted.complete();
                    await slowRelease.future;
                  }
                },
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(workspaceControllerProvider.notifier);
        await ctrl.bootstrap();
        expect(container.read(workspaceControllerProvider).activeProfile?.id, 'default');

        final slowRefresh = ctrl.refreshSnapshotOnly();
        await slowStarted.future;

        final switchRes = await ctrl.switchProfile(profileB.id);
        expect(switchRes.success, isTrue);

        slowRelease.complete();
        await slowRefresh;

        final finalSnap = container.read(workspaceControllerProvider);
        expect(finalSnap.activeProfile?.id, profileB.id);
        expect(finalSnap.activeProfile?.path, p.normalize(profileBDir));
        expect(
          finalSnap.budgetMetrics?.primaryFile?.path,
          p.join(p.normalize(profileBDir), 'global', 'instructions.md'),
        );
        expect(
          finalSnap.budgetMetrics?.ruleFiles.any((r) => r.fileName == 'extra.md'),
          isTrue,
        );
        expect(finalSnap.agentStatuses, hasLength(5));
        expect(finalSnap.diffOverview, isNotNull);
        expect(finalSnap.diffOverview!.driftFiles, isEmpty);
      },
    );

    testWidgets(
      'E2E-T5-ADV-05: WindowTrayCoordinator.quit() awaits TraySyncHost._disposeSidecars() -> DirectoryWatcherService.dispose() until in-flight SyncLock is released',
      timeout: const Timeout(Duration(seconds: 15)),
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        final syncStarted = Completer<void>();
        final syncGate = Completer<void>();
        final watcherStream = StreamController<WatchEvent>.broadcast();

        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t5_adv_05_');
          await initAndSync(sandbox, template: TemplateKind.minimal);
        });
        addTearDown(() async {
          await watcherStream.close();
          await tester.runAsync(sandbox.verifyHostUntouchedAndDispose);
        });

        final blockingEngine = _BlockingWatcherSyncEngine(
          delegate: CliEngineAdapter(env: sandbox.envContext),
          onSyncStarted: () {
            if (!syncStarted.isCompleted) syncStarted.complete();
            return syncGate.future;
          },
        );

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          directoryWatcherEnabled: true,
          watcherFactory: (String dir) => watcherStream.stream,
          extraOverrides: <Override>[
            agentSyncEngineProvider.overrideWithValue(blockingEngine),
          ],
        );

        // Emit a canonical change and advance FakeAsync past the 500ms debounce
        // so DirectoryWatcherService acquires SyncLock.
        watcherStream.add(
          WatchEvent(
            ChangeType.MODIFY,
            p.join(sandbox.agentsDir, 'global', 'instructions.md'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(syncStarted.isCompleted, isTrue);

        final lock = SyncLock(agentsDir: sandbox.agentsDir);
        expect(lock.isLocked, isTrue);

        var quitFinished = false;
        final quitFuture = handle.coordinator.quit().then((_) {
          quitFinished = true;
        });
        await tester.pump(const Duration(milliseconds: 50));
        expect(quitFinished, isFalse);
        expect(lock.isLocked, isTrue);

        syncGate.complete();
        // Shutdown can finish between frames. Let real callbacks and the widget
        // microtask queue progress while the sidecars close their streams.
        final elapsed = Stopwatch()..start();
        while (!quitFinished && elapsed.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(quitFinished, isTrue);
        await quitFuture;
        expect(lock.isLocked, isFalse);
        expect(handle.trayBridge.isDestroyed, isTrue);
        expect(handle.windowBridge.isDestroyed, isTrue);
      },
    );
  });
}

class _BlockingBackupEngine implements AgentSyncEngine {
  _BlockingBackupEngine({
    required this.delegate,
    required this.onPushStarted,
  });

  final AgentSyncEngine delegate;
  final Future<void> Function() onPushStarted;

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
    await onPushStarted();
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

class _BlockingWatcherSyncEngine implements AgentSyncEngine {
  _BlockingWatcherSyncEngine({
    required this.delegate,
    required this.onSyncStarted,
  });

  final AgentSyncEngine delegate;
  final Future<void> Function() onSyncStarted;

  @override
  Future<CliRuntimeStatus> checkRuntimeAvailable() =>
      delegate.checkRuntimeAvailable();

  @override
  Future<EngineResult> sync({
    required String agentsDir,
    SyncScope scope = SyncScope.all,
    bool verbose = false,
    bool quiet = false,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async {
    await onSyncStarted();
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

class _ControlledInspector extends WorkspaceInspector {
  _ControlledInspector(super.ref, {required this.onInspect});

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
