import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/core_providers.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/features/backup/backup_screen.dart';
import 'package:agent_sync_desktop/features/backup/widgets/scheduled_backup_card.dart';
import 'package:agent_sync_desktop/features/backup/widgets/zip_import_dialog.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 2 Group D — F13 Boundaries: Git Backup & Divergence', () {
    testWidgets('E2E-T2-F13-01: missing .git shows No-Git guidance on BackupScreen while sync and doctor continue working', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f13_01_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: false);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final helper = GitBackupHelper(env: sandbox.envContext, engine: engine);

      late BackupPreview preview;
      late BackupResult push;
      late bool syncOk;
      late bool doctorOk;
      await tester.runAsync(() async {
        preview = await helper.dryRun(agentsDir: sandbox.agentsDir);
        push = await helper.push(agentsDir: sandbox.agentsDir, message: 'no git');
        syncOk = (await engine.sync(agentsDir: sandbox.agentsDir)).isSuccess;
        doctorOk = (await engine.doctor(agentsDir: sandbox.agentsDir)).isHealthy;
      });
      expect(preview.status, BackupStatus.notGitRepo);
      expect(preview.isGitRepo, isFalse);
      expect(preview.canBackup, isFalse);

      expect(push.success, isFalse);
      expect(push.status, BackupStatus.notGitRepo);
      expect(syncOk, isTrue);
      expect(doctorOk, isTrue);

      await pumpAgentSyncApp(tester, sandbox: sandbox, initialTab: AppTab.backup);
      expect(find.byType(BackupScreen), findsOneWidget);
      expect(find.text('未启用 Git 云端备份（不影响本地同步）'), findsOneWidget);
    });

    testWidgets('E2E-T2-F13-02: git repo without origin remote aborts backup with noRemote guidance', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f13_02_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final helper = GitBackupHelper(env: sandbox.envContext, engine: engine);

      late BackupPreview preview;
      late BackupResult push;
      await tester.runAsync(() async {
        preview = await helper.dryRun(agentsDir: sandbox.agentsDir);
        push = await helper.push(agentsDir: sandbox.agentsDir, message: 'no remote');
      });
      expect(preview.status, BackupStatus.noRemote);
      expect(preview.isGitRepo, isTrue);
      expect(preview.hasOriginRemote, isFalse);
      expect(preview.canBackup, isFalse);

      expect(push.success, isFalse);
      expect(push.status, BackupStatus.noRemote);

      await pumpAgentSyncApp(tester, sandbox: sandbox, initialTab: AppTab.backup);
      expect(find.text('已初始化本地 Git，尚未绑定 origin 远端'), findsOneWidget);
    });

    testWidgets('E2E-T2-F13-03: detached HEAD aborts backupDryRun and backupPush cleanly and renders Detached HEAD state', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f13_03_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
        await bindBareGitOrigin(sandbox, remoteName: 'f13_t2_03');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final helper = GitBackupHelper(env: sandbox.envContext, engine: engine);
      late ProcessResult detach;
      late BackupPreview preview;
      late BackupResult push;
      await tester.runAsync(() async {
        await helper.push(agentsDir: sandbox.agentsDir, message: 'seed');
        detach = await sandbox.runGit(sandbox.agentsDir, <String>['checkout', '--detach', 'HEAD']);
        preview = await helper.dryRun(agentsDir: sandbox.agentsDir);
        push = await helper.push(agentsDir: sandbox.agentsDir, message: 'detached');
      });
      expect(detach.exitCode, 0, reason: '${detach.stdout}\n${detach.stderr}');

      expect(preview.status, BackupStatus.detachedHead);
      expect(preview.detachedHead, isTrue);
      expect(preview.canBackup, isFalse);

      expect(push.success, isFalse);
      expect(push.status, BackupStatus.detachedHead);
      expect(push.errorMessage, contains('detached HEAD'));

      await pumpAgentSyncApp(tester, sandbox: sandbox, initialTab: AppTab.backup);
      expect(find.text('当前处于 Detached HEAD，已暂停自动推送'), findsOneWidget);
    });

    testWidgets('E2E-T2-F13-04: diverged origin (behind > 0) aborts without force-push and surfaces diverged banner on BackupScreen', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late String bareRemote;
      late String expectedRemoteSha;
      late BackupResult divergedRes;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f13_04_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
        bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f13_t2_04');

        final engine = CliEngineAdapter(env: sandbox.envContext);
        final helper = GitBackupHelper(env: sandbox.envContext, engine: engine);
        final seed = await helper.push(agentsDir: sandbox.agentsDir, message: 'seed commit');
        expect(seed.success, isTrue);

        final peerClone = p.join(sandbox.rootDir, 'peer_clone');
        expect((await sandbox.runGit(sandbox.rootDir, <String>['clone', bareRemote, peerClone])).exitCode, 0);
        await File(p.join(peerClone, 'experience', 'remote-note.md')).writeAsString('remote advance\n');
        expect((await sandbox.runGit(peerClone, <String>['add', '-A'])).exitCode, 0);
        expect((await sandbox.runGit(peerClone, <String>['commit', '-m', 'remote advance'])).exitCode, 0);
        expect((await sandbox.runGit(peerClone, <String>['push', 'origin', 'main'])).exitCode, 0);
        expectedRemoteSha =
            (await sandbox.runGit(bareRemote, <String>['rev-parse', 'main'])).stdout.toString().trim();
        expect(expectedRemoteSha, isNot(seed.commitSha));

        final localFile = File(p.join(sandbox.agentsDir, 'experience', 'INDEX.md'));
        await localFile.writeAsString('# Experience Index\n- Local divergent line\n');

        divergedRes = await helper.push(
          agentsDir: sandbox.agentsDir,
          message: 'local divergent commit',
        );
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(divergedRes.success, isFalse);
      expect(divergedRes.status, BackupStatus.behindOrDiverged);
      expect(divergedRes.isDiverged, isTrue);
      expect(divergedRes.behindCount, greaterThanOrEqualTo(1));
      expect(divergedRes.pullRebaseHint, contains('pull --rebase'));

      final actualRemoteSha =
          (await tester.runAsync(() => sandbox.runGit(bareRemote, <String>['rev-parse', 'main'])))!
              .stdout
              .toString()
              .trim();
      expect(actualRemoteSha, expectedRemoteSha);

      await pumpAgentSyncApp(tester, sandbox: sandbox, initialTab: AppTab.backup);
      expect(find.text('远端分支已分叉'), findsOneWidget);
      expect(find.text('Git 远端分支已分叉 — 已安全中止推送'), findsOneWidget);
      expect(find.textContaining('pull --rebase'), findsWidgets);
    });

    testWidgets('E2E-T2-F13-05: 3D budget check failure blocks GitBackupHelper and BackupScreen push before committing', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late String bareRemote;
      late String beforeSha;
      late BackupPreview preview;
      late BackupResult push;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f13_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
        bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f13_t2_05');

        final engine = CliEngineAdapter(env: sandbox.envContext);
        final helper = GitBackupHelper(env: sandbox.envContext, engine: engine);
        await helper.push(agentsDir: sandbox.agentsDir, message: 'healthy seed');
        beforeSha =
            (await sandbox.runGit(bareRemote, <String>['rev-parse', 'main'])).stdout.toString().trim();

        final instructions = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
        final overflowLines = List<String>.generate(201, (int i) => 'Line ${i + 1}').join('\n');
        await instructions.writeAsString('$overflowLines\n');

        preview = await helper.dryRun(agentsDir: sandbox.agentsDir);
        push = await helper.push(agentsDir: sandbox.agentsDir, message: 'must block');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(preview.status, BackupStatus.checkFailed);
      expect(preview.canBackup, isFalse);
      expect(push.success, isFalse);
      expect(push.status, BackupStatus.checkFailed);

      await pumpAgentSyncApp(tester, sandbox: sandbox, initialTab: AppTab.backup);
      await tester.ensureVisible(find.text('立即安全备份'));
      await tester.tap(find.text('立即安全备份'));
      await pumpUntilSettled(tester);

      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(find.text('备份前配置校验未通过'), findsOneWidget);

      final afterSha =
          (await tester.runAsync(() => sandbox.runGit(bareRemote, <String>['rev-parse', 'main'])))!
              .stdout
              .toString()
              .trim();
      expect(afterSha, beforeSha);
    });
  });

  group('Tier 2 Group D — F14 Boundaries: Scheduled Backup Guards', () {
    testWidgets('E2E-T2-F14-01: CronExpression.parse and ScheduledBackupCard reject invalid cron and HH:MM without saving', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f14_01_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: false);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      const invalidCrons = <String>[
        '',
        '* * *',
        '* * * * * *',
        '60 * * * *',
        '0 25 * * *',
        '0 0 32 * *',
        '0 0 * 13 *',
        '0 0 * * 9',
        'abc * * * *',
        '*/0 * * * *',
      ];
      for (final expr in invalidCrons) {
        expect(
          () => CronExpression.parse(expr),
          throwsFormatException,
          reason: 'Expected FormatException for cron: $expr',
        );
      }

      final valid = CronExpression.parse('*/15 23 * * 1-5');
      expect(valid.matches(DateTime(2026, 12, 4, 23, 15)), isTrue);
      expect(sandbox.envContext.isIsolatedTestMode, isTrue);

      await pumpAgentSyncApp(tester, sandbox: sandbox, initialTab: AppTab.backup);
      expect(find.byType(ScheduledBackupCard), findsOneWidget);

      await tester.ensureVisible(find.text('自定义 Cron'));
      await tester.tap(find.text('自定义 Cron'));
      await tester.pumpAndSettle();

      final schedCard = find.byType(ScheduledBackupCard);
      await tester.enterText(
        find.descendant(of: schedCard, matching: find.byType(TextField)),
        '60 * * * *',
      );
      await tester.tap(find.text('应用调度'));
      await tester.pumpAndSettle();

      expect(find.textContaining('out of bounds'), findsOneWidget);
      final schedFile = File(p.join(sandbox.stateDir, 'backup_schedule.json'));
      if (schedFile.existsSync()) {
        expect(schedFile.readAsStringSync(), isNot(contains('60 * * * *')));
      }

      await tester.tap(find.text('每日 HH:MM'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(of: schedCard, matching: find.byType(TextField)),
        '25:99',
      );
      await tester.tap(find.text('应用调度'));
      await tester.pumpAndSettle();
      expect(find.textContaining('HH:MM'), findsWidgets);

      // Persisted enabled invalid timeOfDay on Git+origin must not hang bootstrap.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        expect(
          (await sandbox.runGit(sandbox.agentsDir, <String>['init', '-b', 'main'])).exitCode,
          0,
        );
        expect(
          (await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode,
          0,
        );
        expect(
          (await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'init'])).exitCode,
          0,
        );
        await bindBareGitOrigin(sandbox, remoteName: 'f14_t2_01');
        await schedFile.writeAsString(
          '{"enabled": true, "frequency": "daily", "timeOfDay": "not-hh-mm"}',
        );
      });

      final invalidHandle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.backup,
      );
      expect(tester.takeException(), isNull);
      expect(
        invalidHandle.container.read(workspaceControllerProvider).isInitialLoading,
        isFalse,
      );
      expect(find.text('定时备份配置损坏 (backup_schedule.json)'), findsOneWidget);
      expect(schedFile.readAsStringSync(), contains('not-hh-mm'));
    });

    testWidgets('E2E-T2-F14-02: BackupScheduler stays inactive and ScheduledBackupCard shows warning when profile lacks .git or origin', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f14_02_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: false);
        final engine = CliEngineAdapter(env: sandbox.envContext);
        final helper = GitBackupHelper(env: sandbox.envContext, engine: engine);
        final scheduler = BackupScheduler(
          env: sandbox.envContext,
          engine: engine,
          gitHelper: helper,
          activeAgentsDirProvider: () async => sandbox.agentsDir,
        );
        try {
          final noGitState = await scheduler.updateConfig(
            const BackupScheduleConfig(enabled: true, frequency: BackupFrequency.hourly),
          );
          expect(noGitState.isActive, isFalse);

          await sandbox.runGit(sandbox.agentsDir, <String>['init', '-b', 'main']);
          final noRemoteState = await scheduler.refreshSchedule();
          expect(noRemoteState.isActive, isFalse);
        } finally {
          await scheduler.dispose();
        }
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      await pumpAgentSyncApp(tester, sandbox: sandbox, initialTab: AppTab.backup);
      expect(find.textContaining('当前未激活：'), findsOneWidget);
    });

    testWidgets('E2E-T2-F14-03: BackupScheduler and ScheduledBackupCard skip cleanly when SyncLock is held', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late SyncLock holder;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f14_03_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
        await bindBareGitOrigin(sandbox, remoteName: 'f14_t2_03');

        holder = SyncLock(agentsDir: sandbox.agentsDir);
        expect(await holder.acquire(), isTrue);

        final engine = CliEngineAdapter(env: sandbox.envContext);
        final scheduler = BackupScheduler(
          env: sandbox.envContext,
          engine: engine,
          gitHelper: GitBackupHelper(env: sandbox.envContext, engine: engine),
          activeAgentsDirProvider: () async => sandbox.agentsDir,
          lockFactory: (String dir) => SyncLock(
            agentsDir: dir,
            maxAttempts: 2,
            retryDelay: const Duration(milliseconds: 20),
          ),
        );
        try {
          await scheduler.updateConfig(
            const BackupScheduleConfig(enabled: true, frequency: BackupFrequency.hourly),
          );
          final res = await scheduler.triggerNow();
          expect(res.executed, isFalse);
          expect(res.skippedLocked, isTrue);
          expect(holder.isLocked, isTrue);
        } finally {
          await scheduler.dispose();
        }
      });
      addTearDown(() => tester.runAsync(() async {
            await holder.release();
            await sandbox.verifyHostUntouchedAndDispose();
          }));

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.backup,
        extraOverrides: <Override>[
          backupSchedulerProvider.overrideWith((Ref ref) {
            final dirHolder = ref.watch(activeAgentsDirHolderProvider);
            final s = BackupScheduler(
              env: ref.watch(envContextProvider),
              engine: ref.watch(agentSyncEngineProvider),
              gitHelper: ref.watch(gitBackupHelperProvider),
              activeAgentsDirProvider: () async => dirHolder.value,
              lockFactory: (String dir) => SyncLock(
                agentsDir: dir,
                maxAttempts: 2,
                retryDelay: const Duration(milliseconds: 20),
              ),
            );
            ref.onDispose(() => s.dispose());
            return s;
          }),
        ],
      );

      await tester.ensureVisible(find.text('立即执行一次'));
      await tester.tap(find.text('立即执行一次'));
      await pumpUntilSettled(tester);

      expect(find.text('定时备份跳过：同步锁被占用'), findsOneWidget);
      expect(holder.isLocked, isTrue);
    });

    test('E2E-T2-F14-04: stale .generated/sync.lock exceeding staleTimeout is evicted automatically by BackupScheduler', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f14_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
      await bindBareGitOrigin(sandbox, remoteName: 'f14_t2_04');

      final lockDir = Directory(p.join(sandbox.agentsDir, '.generated', 'sync.lock'));
      await lockDir.create(recursive: true);

      final futureNow = DateTime.now().add(const Duration(seconds: 305));
      final engine = CliEngineAdapter(env: sandbox.envContext);
      final scheduler = BackupScheduler(
        env: sandbox.envContext,
        engine: engine,
        gitHelper: GitBackupHelper(env: sandbox.envContext, engine: engine),
        activeAgentsDirProvider: () async => sandbox.agentsDir,
        lockFactory: (String dir) => SyncLock(
          agentsDir: dir,
          maxAttempts: 2,
          retryDelay: const Duration(milliseconds: 10),
          staleTimeout: const Duration(seconds: 300),
          now: () => futureNow,
        ),
      );
      addTearDown(scheduler.dispose);

      await scheduler.updateConfig(
        const BackupScheduleConfig(enabled: true, frequency: BackupFrequency.hourly),
      );
      final res = await scheduler.triggerNow();
      expect(res.executed, isTrue);
      expect(res.status, BackupStatus.pushed);
      expect(lockDir.existsSync(), isFalse);
    });

    testWidgets('E2E-T2-F14-05: diverged remote during BackupScheduler emits diverged event and updates TraySyncHost', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f14_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
        final bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f14_t2_05');
        final engine = CliEngineAdapter(env: sandbox.envContext);
        final helper = GitBackupHelper(env: sandbox.envContext, engine: engine);
        await helper.push(agentsDir: sandbox.agentsDir, message: 'seed');

        final peer = p.join(sandbox.rootDir, 'peer_sched');
        expect((await sandbox.runGit(sandbox.rootDir, <String>['clone', bareRemote, peer])).exitCode, 0);
        await File(p.join(peer, 'experience', 'ahead.md')).writeAsString('ahead\n');
        expect((await sandbox.runGit(peer, <String>['add', '-A'])).exitCode, 0);
        expect((await sandbox.runGit(peer, <String>['commit', '-m', 'ahead'])).exitCode, 0);
        expect((await sandbox.runGit(peer, <String>['push', 'origin', 'main'])).exitCode, 0);

        await File(p.join(sandbox.agentsDir, 'experience', 'INDEX.md')).writeAsString('local\n');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final scheduler = BackupScheduler(
        env: sandbox.envContext,
        engine: engine,
        gitHelper: GitBackupHelper(env: sandbox.envContext, engine: engine),
        activeAgentsDirProvider: () async => sandbox.agentsDir,
      );
      addTearDown(scheduler.dispose);

      final events = <BackupScheduleEvent>[];
      final sub = scheduler.events.listen(events.add);
      addTearDown(sub.cancel);

      late BackupScheduleRunResult runRes;
      await tester.runAsync(() async {
        await scheduler.updateConfig(
          const BackupScheduleConfig(enabled: true, frequency: BackupFrequency.hourly),
        );
        runRes = await scheduler.triggerNow();
      });
      expect(runRes.status, BackupStatus.behindOrDiverged);
      expect(
        events.any((e) => e.type == BackupScheduleEventType.diverged),
        isTrue,
      );

      final handle = await pumpAgentSyncApp(tester, sandbox: sandbox, initialTab: AppTab.backup);
      await tester.ensureVisible(find.text('立即执行一次'));
      await tester.tap(find.text('立即执行一次'));
      await pumpUntilSettled(tester);

      expect(find.text('Git 远端分支已分叉 — 已安全中止推送'), findsOneWidget);
      expect(find.textContaining('pull --rebase'), findsWidgets);
      expect(handle.trayBridge.lastIconPath, isNotNull);
    });
  });

  group('Tier 2 Group D — F15 Boundaries: Archive Validation & Zip-Slip', () {
    testWidgets('E2E-T2-F15-01: LocalArchiveExporter and BackupScreen reject relative zip-slip traversal entries (../)', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late File zipFile;
      late String targetDir;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f15_01_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
        final evilBytes = sandbox.buildZipBytes(<String, List<int>>{
          'global/instructions.md': utf8.encode('# Valid'),
          '../escape.txt': utf8.encode('pwned'),
          'sub/../../escape2.txt': utf8.encode('pwned2'),
        });
        zipFile = File(p.join(sandbox.exportsDir, 'evil_rel.zip'))
          ..writeAsBytesSync(evilBytes);

        final exporter = LocalArchiveExporter(env: sandbox.envContext);
        targetDir = p.join(sandbox.homeDir, 'profiles', 'safe_target');
        await expectLater(
          () => exporter.importProfile(zipPath: zipFile.path, targetDir: targetDir),
          throwsA(isA<ArchiveSecurityException>()),
        );
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(File(p.join(sandbox.homeDir, 'profiles', 'escape.txt')).existsSync(), isFalse);
      expect(File(p.join(sandbox.homeDir, 'escape2.txt')).existsSync(), isFalse);
      expect(Directory(targetDir).existsSync(), isFalse);

      final picker = E2EStubNativeFilePicker()..nextZipFile = zipFile.path;
      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.backup,
        filePicker: picker,
      );
      await tester.ensureVisible(find.text('从配置包导入为新配置套'));
      await tester.tap(find.text('从配置包导入为新配置套'));
      await pumpUntilSettled(tester);

      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(find.text('校验 .zip 配置包失败'), findsOneWidget);
      expect(File(p.join(sandbox.homeDir, 'escape2.txt')).existsSync(), isFalse);
    });

    test('E2E-T2-F15-02: LocalArchiveExporter rejects absolute POSIX and Windows zip-slip paths before writing', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f15_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final posixEvil = File(p.join(sandbox.exportsDir, 'evil_posix.zip'))
        ..writeAsBytesSync(
          sandbox.buildZipBytes(<String, List<int>>{
            'global/instructions.md': utf8.encode('# Valid'),
            '/etc/passwd': utf8.encode('evil'),
          }),
        );
      final winEvil = File(p.join(sandbox.exportsDir, 'evil_win.zip'))
        ..writeAsBytesSync(
          sandbox.buildZipBytes(<String, List<int>>{
            'global/instructions.md': utf8.encode('# Valid'),
            r'C:\Windows\win.ini': utf8.encode('evil'),
          }),
        );

      final exporter = LocalArchiveExporter(env: sandbox.envContext);
      final targetDir = p.join(sandbox.homeDir, 'profiles', 'abs_target');
      await expectLater(
        () => exporter.importProfile(zipPath: posixEvil.path, targetDir: targetDir),
        throwsA(isA<ArchiveSecurityException>()),
      );
      await expectLater(
        () => exporter.importProfile(zipPath: winEvil.path, targetDir: targetDir),
        throwsA(isA<ArchiveSecurityException>()),
      );
      expect(Directory(targetDir).existsSync(), isFalse);
    });

    testWidgets('E2E-T2-F15-03: archive missing global/instructions.md throws ArchiveValidationException and fails in BackupScreen UI', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late File missingSchema;
      late String targetDir;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f15_03_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
        missingSchema = File(p.join(sandbox.exportsDir, 'missing_schema.zip'))
          ..writeAsBytesSync(
            sandbox.buildZipBytes(<String, List<int>>{
              'rules/tool-guidance.md': utf8.encode('# Only rule'),
            }),
          );

        final exporter = LocalArchiveExporter(env: sandbox.envContext);
        targetDir = p.join(sandbox.homeDir, 'profiles', 'missing_schema');
        await expectLater(
          () => exporter.importProfile(zipPath: missingSchema.path, targetDir: targetDir),
          throwsA(isA<ArchiveValidationException>()),
        );
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(Directory(targetDir).existsSync(), isFalse);

      final picker = E2EStubNativeFilePicker()..nextZipFile = missingSchema.path;
      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.backup,
        filePicker: picker,
      );
      await tester.ensureVisible(find.text('从配置包导入为新配置套'));
      await tester.tap(find.text('从配置包导入为新配置套'));
      await tester.pumpAndSettle();

      expect(find.byType(ZipImportDialog), findsOneWidget);
      await tester.tap(find.text('导入配置套'));
      await pumpUntilSettled(tester);

      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(find.text('导入 .zip 配置包失败'), findsOneWidget);
      expect(Directory(p.join(sandbox.homeDir, 'missing_schema')).existsSync(), isFalse);
    });

    testWidgets('E2E-T2-F15-04: corrupt payload and oversized maxEntries/maxUncompressedBytes fail cleanly without partial extraction', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late File garbageFile;
      late File overEntriesZip;
      late File overBytesZip;
      late String targetDir;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f15_04_');
        await initAndSync(sandbox, template: TemplateKind.minimal);

        garbageFile = File(p.join(sandbox.exportsDir, 'corrupt.zip'))
          ..writeAsBytesSync(utf8.encode('not-a-valid-zip-archive-payload'));
        final exporter = LocalArchiveExporter(env: sandbox.envContext);
        targetDir = p.join(sandbox.homeDir, 'profiles', 'corrupt_target');

        await expectLater(
          () => exporter.importProfile(zipPath: garbageFile.path, targetDir: targetDir),
          throwsA(isA<ArchiveImportException>()),
        );

        overEntriesZip = File(p.join(sandbox.exportsDir, 'over_entries.zip'))
          ..writeAsBytesSync(
            sandbox.buildZipBytes(<String, List<int>>{
              'global/instructions.md': utf8.encode('# ok'),
              'rules/r1.md': utf8.encode('r1'),
              'rules/r2.md': utf8.encode('r2'),
            }),
          );
        final tightEntriesExporter = LocalArchiveExporter(
          env: sandbox.envContext,
          maxEntries: 2,
        );
        await expectLater(
          () => tightEntriesExporter.importProfile(
            zipPath: overEntriesZip.path,
            targetDir: p.join(sandbox.homeDir, 'profiles', 'over_entries_target'),
          ),
          throwsA(isA<ArchiveSecurityException>()),
        );

        overBytesZip = File(p.join(sandbox.exportsDir, 'over_bytes.zip'))
          ..writeAsBytesSync(
            sandbox.buildZipBytes(<String, List<int>>{
              'global/instructions.md': utf8.encode('x' * 128),
            }),
          );
        final tightBytesExporter = LocalArchiveExporter(
          env: sandbox.envContext,
          maxUncompressedBytes: 64,
        );
        await expectLater(
          () => tightBytesExporter.importProfile(
            zipPath: overBytesZip.path,
            targetDir: p.join(sandbox.homeDir, 'profiles', 'over_bytes_target'),
          ),
          throwsA(isA<ArchiveSecurityException>()),
        );
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(Directory(targetDir).existsSync(), isFalse);

      final picker = E2EStubNativeFilePicker()..nextZipFile = garbageFile.path;
      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.backup,
        filePicker: picker,
        extraOverrides: <Override>[
          localArchiveExporterProvider.overrideWithValue(
            LocalArchiveExporter(env: sandbox.envContext, maxUncompressedBytes: 64),
          ),
        ],
      );
      await tester.ensureVisible(find.text('从配置包导入为新配置套'));
      await tester.tap(find.text('从配置包导入为新配置套'));
      await pumpUntilSettled(tester);

      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(find.text('校验 .zip 配置包失败'), findsOneWidget);

      picker.nextZipFile = overBytesZip.path;
      await tester.tap(find.text('从配置包导入为新配置套'));
      await pumpUntilSettled(tester);
      expect(find.text('校验 .zip 配置包失败'), findsOneWidget);
    });

    test('E2E-T2-F15-05: LocalArchiveExporter strips .generated, nested sync.lock, and optional .git metadata', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f15_05_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);

      final genDir = Directory(p.join(sandbox.agentsDir, '.generated'));
      await genDir.create(recursive: true);
      await File(p.join(genDir.path, 'sync.log')).writeAsString('log\n' * 200);
      await Directory(p.join(genDir.path, 'sync.lock')).create(recursive: true);
      await File(p.join(genDir.path, 'AGENTS.consolidated.md')).writeAsString('x' * 4096);
      await File(p.join(sandbox.agentsDir, 'sync.lock')).writeAsString('locked');

      final exporter = LocalArchiveExporter(env: sandbox.envContext);
      final outZip = p.join(sandbox.exportsDir, 'clean.zip');
      await exporter.exportProfile(
        profile: AgentProfile(
          id: 'default',
          name: 'default',
          path: sandbox.agentsDir,
          createdAt: DateTime.now().toUtc(),
          isDefault: true,
        ),
        outputZipPath: outZip,
        options: const ArchiveExportOptions(includeGit: false),
      );

      final names = ZipDecoder()
          .decodeBytes(File(outZip).readAsBytesSync())
          .map((ArchiveFile f) => f.name)
          .toList();
      expect(names.any((String n) => n == '.generated' || n.startsWith('.generated/')), isFalse);
      expect(names.any((String n) => n == '.git' || n.startsWith('.git/')), isFalse);
      expect(
        names.any((String n) => n == 'sync.lock' || n.endsWith('/sync.lock')),
        isFalse,
      );
      expect(names, contains('global/instructions.md'));
    });
  });
}
