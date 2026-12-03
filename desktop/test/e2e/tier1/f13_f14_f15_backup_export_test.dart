import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/core_providers.dart';
import 'package:agent_sync_desktop/features/backup/backup_screen.dart';
import 'package:agent_sync_desktop/features/backup/widgets/zip_import_dialog.dart';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 1 Group D — F13: Optional Git Backup & Dry-Run Preview', () {
    test('E2E-T1-F13-01: GitBackupHelper.dryRun previews uncommitted changes without committing or pushing', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f13_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
      final bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f13_01');

      final helper = GitBackupHelper(
        env: sandbox.envContext,
        engine: CliEngineAdapter(env: sandbox.envContext),
      );
      final preview = await helper.dryRun(agentsDir: sandbox.agentsDir);

      expect(preview.status, BackupStatus.pendingChanges);
      expect(preview.isGitRepo, isTrue);
      expect(preview.hasOriginRemote, isTrue);
      expect(preview.detachedHead, isFalse);
      expect(preview.branch, 'main');
      expect(preview.originUrl, bareRemote);
      expect(preview.uncommittedFiles, isNotEmpty);
      expect(preview.canBackup, isTrue);

      final remoteCount = await sandbox.runGit(bareRemote, <String>[
        'rev-list',
        '--count',
        '--all',
      ]);
      expect(remoteCount.stdout.toString().trim(), '0');
    });

    test('E2E-T1-F13-02: GitBackupHelper.push commits and pushes safely to isolated bare origin', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f13_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
      final bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f13_02');

      final helper = GitBackupHelper(
        env: sandbox.envContext,
        engine: CliEngineAdapter(env: sandbox.envContext),
      );
      const commitMsg = 'chore(e2e): verify initial backup push';
      final result = await helper.push(
        agentsDir: sandbox.agentsDir,
        message: commitMsg,
      );

      expect(result.success, isTrue);
      expect(result.status, BackupStatus.pushed);
      expect(result.branch, 'main');
      expect(result.commitSha, isNotNull);
      expect(result.wasNoOp, isFalse);
      expect(result.isDiverged, isFalse);

      final remoteLog = await sandbox.runGit(bareRemote, <String>[
        'log',
        '-1',
        '--format=%s%n%ae',
        'main',
      ]);
      expect(remoteLog.exitCode, 0);
      expect(
        const LineSplitter().convert(remoteLog.stdout.toString()),
        [commitMsg, 'e2e@example.com'],
      );
    });

    test('E2E-T1-F13-03: GitBackupHelper.dryRun and push report clean no-op when synced and up to date', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f13_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
      final bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f13_03');

      final helper = GitBackupHelper(
        env: sandbox.envContext,
        engine: CliEngineAdapter(env: sandbox.envContext),
      );
      final firstPush = await helper.push(
        agentsDir: sandbox.agentsDir,
        message: 'initial clean baseline',
      );
      expect(firstPush.success, isTrue);

      final cleanPreview = await helper.dryRun(agentsDir: sandbox.agentsDir);
      expect(cleanPreview.status, BackupStatus.clean);
      expect(cleanPreview.isClean, isTrue);
      expect(cleanPreview.uncommittedFiles, isEmpty);
      expect(cleanPreview.unpushedCommits, isEmpty);

      final secondPush = await helper.push(
        agentsDir: sandbox.agentsDir,
        message: 'should not commit',
      );
      expect(secondPush.success, isTrue);
      expect(secondPush.status, BackupStatus.clean);
      expect(secondPush.wasNoOp, isTrue);

      final revCount = await sandbox.runGit(bareRemote, <String>[
        'rev-list',
        '--count',
        'main',
      ]);
      expect(revCount.stdout.toString().trim(), '1');
    });

    test('E2E-T1-F13-04: GitBackupHelper.push with blank message uses default timestamped commit message', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f13_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
      final bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f13_04');

      final helper = GitBackupHelper(
        env: sandbox.envContext,
        engine: CliEngineAdapter(env: sandbox.envContext),
      );
      final result = await helper.push(
        agentsDir: sandbox.agentsDir,
        message: '   ',
      );
      expect(result.success, isTrue);
      expect(result.status, BackupStatus.pushed);

      final remoteSubject = await sandbox.runGit(bareRemote, <String>[
        'log',
        '-1',
        '--format=%s',
        'main',
      ]);
      expect(
        remoteSubject.stdout.toString().trim(),
        matches(RegExp(r'^chore\(agent-config\): backup \d{4}-\d{2}-\d{2} \d{2}:\d{2}$')),
      );
    });

    testWidgets('E2E-T1-F13-05: BackupScreen previews uncommitted Git changes and executes safe backup push', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late String bareRemote;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f13_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
        bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f13_05');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.backup,
      );

      expect(find.byType(BackupScreen), findsOneWidget);
      expect(find.text('Git 备份、定时调度与本地导出'), findsOneWidget);
      expect(find.text('Git 云端备份（可选）'), findsOneWidget);
      expect(find.text('立即安全备份'), findsOneWidget);

      await tester.ensureVisible(find.text('立即安全备份'));
      await tester.tap(find.text('立即安全备份'));
      await pumpUntilSettled(tester);

      final upstream = await tester.runAsync(
        () => sandbox.runGit(sandbox.agentsDir, <String>[
          'rev-parse',
          '--abbrev-ref',
          '--symbolic-full-name',
          '@{u}',
        ]),
      );
      expect(upstream!.exitCode, 0);
      expect(upstream.stdout.toString().trim(), 'origin/main');

      final revCount = await tester.runAsync(
        () => sandbox.runGit(bareRemote, <String>[
          'rev-list',
          '--count',
          'main',
        ]),
      );
      expect(revCount!.stdout.toString().trim(), '1');
      expect(File(p.join(sandbox.homeDir, '.codex', 'AGENTS.md')).existsSync(), isTrue);
    });
  });

  group('Tier 1 Group D — F14: Scheduled Git Backup Invariants', () {
    test('E2E-T1-F14-01: BackupScheduler & CronExpression persist schedule config under isolated appDataDir', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f14_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
      await bindBareGitOrigin(sandbox, remoteName: 'f14_01');

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final scheduler = BackupScheduler(
        env: sandbox.envContext,
        engine: engine,
        gitHelper: GitBackupHelper(env: sandbox.envContext, engine: engine),
        activeAgentsDirProvider: () async => sandbox.agentsDir,
      );
      addTearDown(scheduler.dispose);

      final saved = await scheduler.updateConfig(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.daily,
          timeOfDay: '23:00',
        ),
      );
      expect(saved.isActive, isTrue);
      expect(saved.nextRunAt, isNotNull);
      expect(File(scheduler.scheduleFilePath).existsSync(), isTrue);
      expect(p.isWithin(sandbox.stateDir, scheduler.scheduleFilePath), isTrue);

      final reloaded = await scheduler.load();
      expect(reloaded.config.enabled, isTrue);
      expect(reloaded.config.frequency, BackupFrequency.daily);
      expect(reloaded.config.timeOfDay, '23:00');
      expect(CronExpression.parse('0 * * * *').matches(DateTime(2026, 12, 3, 10, 0)), isTrue);
      expect(CronExpression.parse('0 3 * * 0').matches(DateTime(2026, 12, 6, 3, 0)), isTrue);
    });

    test('E2E-T1-F14-02: BackupScheduler skipIfClean avoids redundant commits on clean origin', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f14_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
      final bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f14_02');

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final gitHelper = GitBackupHelper(env: sandbox.envContext, engine: engine);
      await gitHelper.push(agentsDir: sandbox.agentsDir, message: 'baseline');
      final beforeSha =
          (await sandbox.runGit(bareRemote, <String>['rev-parse', 'main'])).stdout.toString().trim();

      var fakeNow = DateTime.utc(2026, 12, 3, 22, 0);
      final scheduler = BackupScheduler(
        env: sandbox.envContext,
        engine: engine,
        gitHelper: gitHelper,
        activeAgentsDirProvider: () async => sandbox.agentsDir,
        now: () => fakeNow,
      );
      addTearDown(scheduler.dispose);

      await scheduler.updateConfig(
        const BackupScheduleConfig(
          enabled: true,
          frequency: BackupFrequency.hourly,
          skipIfClean: true,
        ),
      );
      fakeNow = DateTime.utc(2026, 12, 3, 23, 5);
      final runRes = await scheduler.runIfDue();
      expect(runRes.executed, isTrue);
      expect(runRes.skippedClean, isTrue);
      expect(runRes.wasNoOp, isTrue);

      final afterSha =
          (await sandbox.runGit(bareRemote, <String>['rev-parse', 'main'])).stdout.toString().trim();
      expect(afterSha, beforeSha);
    });

    test('E2E-T1-F14-03: BackupScheduler acquires empty .generated/sync.lock, passes checkAll, and pushes dirty changes', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f14_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
      final bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f14_03');

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final gitHelper = GitBackupHelper(env: sandbox.envContext, engine: engine);
      await gitHelper.push(agentsDir: sandbox.agentsDir, message: 'initial');

      final noteFile = File(p.join(sandbox.agentsDir, 'experience', 'INDEX.md'));
      await noteFile.writeAsString('# Experience Index\n- Scheduled backup entry\n');

      final scheduler = BackupScheduler(
        env: sandbox.envContext,
        engine: engine,
        gitHelper: gitHelper,
        activeAgentsDirProvider: () async => sandbox.agentsDir,
      );
      addTearDown(scheduler.dispose);

      await scheduler.updateConfig(
        const BackupScheduleConfig(enabled: true, frequency: BackupFrequency.hourly),
      );
      final runRes = await scheduler.triggerNow();
      expect(runRes.executed, isTrue);
      expect(runRes.status, BackupStatus.pushed);
      expect(SyncLock(agentsDir: sandbox.agentsDir).isLocked, isFalse);

      final remoteCount = await sandbox.runGit(bareRemote, <String>['rev-list', '--count', 'main']);
      expect(remoteCount.stdout.toString().trim(), '2');
    });

    test('E2E-T1-F14-04: BackupScheduler waits through brief SyncLock contention and succeeds cleanly', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f14_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
      await bindBareGitOrigin(sandbox, remoteName: 'f14_04');

      final lock = SyncLock(
        agentsDir: sandbox.agentsDir,
        maxAttempts: 4,
        retryDelay: const Duration(milliseconds: 100),
      );
      expect(await lock.acquire(), isTrue);
      expect(Directory(lock.lockPath).listSync(), isEmpty);

      final releaseFuture = Future<void>.delayed(
        const Duration(milliseconds: 200),
        lock.release,
      );

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final scheduler = BackupScheduler(
        env: sandbox.envContext,
        engine: engine,
        gitHelper: GitBackupHelper(env: sandbox.envContext, engine: engine),
        activeAgentsDirProvider: () async => sandbox.agentsDir,
        lockFactory: (String dir) => SyncLock(
          agentsDir: dir,
          maxAttempts: 5,
          retryDelay: const Duration(milliseconds: 100),
        ),
      );
      addTearDown(scheduler.dispose);

      await scheduler.updateConfig(
        const BackupScheduleConfig(enabled: true, frequency: BackupFrequency.hourly),
      );
      final result = await scheduler.triggerNow();
      await releaseFuture;

      expect(result.executed, isTrue);
      expect(result.status, BackupStatus.pushed);
      expect(lock.isLocked, isFalse);
    });

    testWidgets('E2E-T1-F14-05: BackupScreen schedule apply persists schedule.json and immediate run pushes to bareRemote', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late String bareRemote;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f14_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
        bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f14_05');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.backup,
      );

      expect(find.text('定时备份: 未启用'), findsOneWidget);
      await tester.ensureVisible(find.bySemanticsLabel('启用定时 Git 备份'));
      await tester.tap(find.bySemanticsLabel('启用定时 Git 备份'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('应用调度'));
      await tester.tap(find.text('应用调度'));
      await pumpUntilSettled(tester);

      expect(find.textContaining('下次定时备份:'), findsOneWidget);

      final scheduler = handle.container.read(backupSchedulerProvider);
      expect(File(scheduler.scheduleFilePath).existsSync(), isTrue);
      expect(scheduler.currentState?.isActive, isTrue);
      expect(scheduler.currentState?.config.enabled, isTrue);

      await tester.ensureVisible(find.text('立即执行一次'));
      await tester.tap(find.text('立即执行一次'));
      await pumpUntilSettled(tester);

      final revCount = await tester.runAsync(
        () => sandbox.runGit(bareRemote, <String>[
          'rev-list',
          '--count',
          'main',
        ]),
      );
      expect(revCount!.stdout.toString().trim(), '1');
      expect(handle.trayBridge.lastTooltip, contains('Agent Sync'));
    });
  });

  group('Tier 1 Group D — F15: Local .zip Export & Import', () {
    test('E2E-T1-F15-01: LocalArchiveExporter.exportProfile excludes .generated/ and .lock files', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f15_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal);

      final generatedDir = Directory(p.join(sandbox.agentsDir, '.generated'));
      await generatedDir.create(recursive: true);
      await File(p.join(generatedDir.path, 'sync.log')).writeAsString('sample log\n');
      await Directory(p.join(generatedDir.path, 'sync.lock')).create(recursive: true);
      await File(p.join(generatedDir.path, 'AGENTS.consolidated.md')).writeAsString('generated\n');
      await File(p.join(sandbox.agentsDir, 'sync.lock')).writeAsString('lockfile');

      final exporter = LocalArchiveExporter(env: sandbox.envContext);
      final zipPath = p.join(sandbox.exportsDir, 'profile-export.zip');
      final exportRes = await exporter.exportProfile(
        profile: AgentProfile(
          id: 'default',
          name: 'default',
          path: sandbox.agentsDir,
          createdAt: DateTime.now().toUtc(),
          isDefault: true,
        ),
        outputZipPath: zipPath,
      );
      expect(exportRes.fileCount, greaterThanOrEqualTo(3));

      final decoded = ZipDecoder().decodeBytes(await File(zipPath).readAsBytes());
      final names = decoded.map((ArchiveFile f) => f.name).toList();
      expect(names, contains('global/instructions.md'));
      expect(names, contains('rules/tool-guidance.md'));
      expect(names, contains('skills/skills-exclude.md'));
      expect(names.any((String n) => n.contains('.generated')), isFalse);
      expect(
        names.any((String n) => n == 'sync.lock' || n.endsWith('/sync.lock')),
        isFalse,
      );
    });

    test('E2E-T1-F15-02: LocalArchiveExporter.importProfile creates working synced profile', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f15_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal);
      final instructionsFile = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
      final originalContent = '${await instructionsFile.readAsString()}\n# Exported Marker\n';
      await instructionsFile.writeAsString(originalContent);

      final exporter = LocalArchiveExporter(env: sandbox.envContext);
      final zipPath = p.join(sandbox.exportsDir, 'single.zip');
      await exporter.exportProfile(
        profile: AgentProfile(
          id: 'default',
          name: 'default',
          path: sandbox.agentsDir,
          createdAt: DateTime.now().toUtc(),
          isDefault: true,
        ),
        outputZipPath: zipPath,
      );

      final importedDir = p.join(sandbox.homeDir, 'profiles', 'imported-team');
      final importRes = await exporter.importProfile(
        zipPath: zipPath,
        targetDir: importedDir,
      );
      expect(importRes.extractedFiles, greaterThanOrEqualTo(3));

      final importedInstructions = File(p.join(importedDir, 'global', 'instructions.md'));
      expect(importedInstructions.existsSync(), isTrue);
      expect(await importedInstructions.readAsString(), originalContent);

      final engine = CliEngineAdapter(env: sandbox.envContext);
      expect((await engine.sync(agentsDir: importedDir)).isSuccess, isTrue);
      expect((await engine.doctor(agentsDir: importedDir)).isHealthy, isTrue);
    });

    test('E2E-T1-F15-03: LocalArchiveExporter.exportAllProfiles packages multi-profile bundle cleanly', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f15_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final p1 = p.join(sandbox.homeDir, 'profiles', 'work');
      final p2 = p.join(sandbox.homeDir, 'profiles', 'personal');
      await initAndSync(sandbox, template: TemplateKind.minimal, targetDir: p1);
      await initAndSync(sandbox, template: TemplateKind.minimal, targetDir: p2);
      await File(p.join(p1, '.generated', 'sync.log')).create(recursive: true);

      final exporter = LocalArchiveExporter(env: sandbox.envContext);
      final bundlePath = p.join(sandbox.exportsDir, 'all-profiles.zip');
      final res = await exporter.exportAllProfiles(
        profiles: <AgentProfile>[
          AgentProfile(
            id: 'work',
            name: 'work',
            path: p1,
            createdAt: DateTime.now().toUtc(),
            isDefault: true,
          ),
          AgentProfile(
            id: 'personal',
            name: 'personal',
            path: p2,
            createdAt: DateTime.now().toUtc(),
            isDefault: false,
          ),
        ],
        outputZipPath: bundlePath,
        activeProfileId: 'work',
      );
      expect(res.profileCount, 2);

      final inspection = await exporter.inspectArchive(bundlePath);
      expect(inspection.isMultiProfile, isTrue);
      expect(inspection.profiles.map((e) => e.slug), containsAll(<String>['work', 'personal']));

      final names = ZipDecoder()
          .decodeBytes(await File(bundlePath).readAsBytes())
          .map((ArchiveFile f) => f.name)
          .toList();
      expect(names, contains('agent-sync-bundle.json'));
      expect(names, contains('profiles/work/global/instructions.md'));
      expect(names, contains('profiles/personal/global/instructions.md'));
      expect(names.any((String n) => n.contains('.generated')), isFalse);
    });

    test('E2E-T1-F15-04: profile without .git or origin supports full zip export and re-import', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f15_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal, initGit: false);
      expect(Directory(p.join(sandbox.agentsDir, '.git')).existsSync(), isFalse);

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final preview = await engine.backupDryRun(agentsDir: sandbox.agentsDir);
      expect(preview.status, BackupStatus.notGitRepo);

      final exporter = LocalArchiveExporter(env: sandbox.envContext);
      final zipPath = p.join(sandbox.exportsDir, 'no-git.zip');
      await exporter.exportProfile(
        profile: AgentProfile(
          id: 'default',
          name: 'default',
          path: sandbox.agentsDir,
          createdAt: DateTime.now().toUtc(),
          isDefault: true,
        ),
        outputZipPath: zipPath,
      );

      final restoredDir = p.join(sandbox.homeDir, 'profiles', 'no-git-restored');
      await exporter.importProfile(zipPath: zipPath, targetDir: restoredDir);
      expect((await engine.sync(agentsDir: restoredDir)).isSuccess, isTrue);
    });

    testWidgets('E2E-T1-F15-05: BackupScreen exports active profile and imports .zip via ZipImportDialog preserving nested skills', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f15_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: false);
        await writeSkillDir(p.join(sandbox.agentsDir, 'skills'), 'team-helper');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final picker = E2EStubNativeFilePicker();
      final exportPath = p.join(sandbox.exportsDir, 'ui-export.zip');
      picker.nextSaveFile = exportPath;

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.backup,
        filePicker: picker,
      );

      await tester.ensureVisible(find.text('导出当前配置套 (.zip)'));
      await tester.tap(find.text('导出当前配置套 (.zip)'));
      await pumpUntilSettled(tester);
      expect(File(exportPath).existsSync(), isTrue);

      final importTarget = p.join(sandbox.homeDir, 'profiles', 'nested-check');
      picker.nextZipFile = exportPath;

      await tester.ensureVisible(find.text('从配置包导入为新配置套'));
      await tester.tap(find.text('从配置包导入为新配置套'));
      await tester.pumpAndSettle();

      expect(find.byType(ZipImportDialog), findsOneWidget);
      final fields = find.descendant(
        of: find.byType(ZipImportDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), 'nested-check');
      await tester.enterText(fields.at(1), importTarget);
      await tester.tap(find.text('导入配置套'));
      await pumpUntilSettled(tester);

      expect(
        File(p.join(importTarget, 'skills', 'team-helper', 'SKILL.md')).existsSync(),
        isTrue,
      );
      expect(
        File(p.join(importTarget, 'rules', 'tool-guidance.md')).existsSync(),
        isTrue,
      );
    });
  });
}
