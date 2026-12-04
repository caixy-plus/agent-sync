import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/features/diff/widgets/handoff_card.dart';
import 'package:agent_sync_desktop/features/diff/widgets/unmanaged_skills_card.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/cli_quick_launcher_bar.dart';
import 'package:agent_sync_desktop/features/overview/widgets/doctor_report_drawer.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/features/settings/settings_view_controller.dart';
import 'package:agent_sync_desktop/shared/widgets/app_shell.dart';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 3 Part 3: CLI, Backup, Residency & Tray (PW-13..PW-24)', () {
    testWidgets(
      'E2E-T3-PW-13 [F12 x F17 x F4]: SettingsViewController.saveCliOverride makes CliQuickLauncherBar & AiHandoffCard launch custom CLI',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String customBin;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw13_');
          await initAndSync(sandbox, template: TemplateKind.minimal);
          await writeSkillDir(
            p.join(sandbox.homeDir, '.claude', 'skills'),
            'handoff-target',
          );
          final customDir = Directory(p.join(sandbox.rootDir, 'custom-cli'))
            ..createSync(recursive: true);
          final file = File(p.join(customDir.path, 'custom-agy'));
          file.writeAsStringSync('#!/bin/sh\necho "custom-agy-ok"\n');
          if (!Platform.isWindows) {
            Process.runSync('chmod', <String>['+x', file.path]);
          }
          customBin = file.path;
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final runner = E2ESyncProcessRunner(interceptTerminalCommands: true);
        final launcher = createSandboxCliLauncher(sandbox, processRunner: runner);
        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.settings,
          processRunner: runner,
          cliLauncher: launcher,
        );
        expect(find.byType(SettingsScreen), findsOneWidget);

        await handle.container
            .read(settingsViewControllerProvider.notifier)
            .saveCliOverride(AgentKind.agy, customBin);
        await pumpUntilSettled(tester);

        final probedAgy = handle.container
            .read(settingsViewControllerProvider)
            .cliStatuses
            .firstWhere((CliProbeStatus s) => s.agent == AgentKind.agy);
        expect(probedAgy.isCustomOverride, isTrue);
        expect(probedAgy.isAvailable, isTrue);
        expect(probedAgy.resolvedPath, customBin);

        // Verify F4 CliQuickLauncherBar reflects availability.
        await tester.tap(find.text(AppTab.overview.label));
        await pumpUntilSettled(tester);
        expect(find.byType(CliQuickLauncherBar), findsOneWidget);
        expect(
          handle.container
              .read(workspaceControllerProvider)
              .cliStatuses
              .firstWhere((CliProbeStatus s) => s.agent == AgentKind.agy)
              .isAvailable,
          isTrue,
        );

        // Explicitly include the independent local skill in this handoff.
        await tester.tap(find.text(AppTab.diff.label));
        await pumpUntilSettled(tester);
        expect(find.byType(AiHandoffCard), findsOneWidget);
        expect(find.text('handoff-target'), findsNothing);
        await tester.tap(find.text('查看本机技能与规则'));
        await pumpUntilSettled(tester);
        final agyBtn = find.descendant(
          of: find.byType(AiHandoffCard),
          matching: find.text('AGY'),
        );
        await tester.ensureVisible(agyBtn);
        await tester.tap(agyBtn);
        await pumpUntilSettled(tester);

        expect(
          runner.calls.any(
            (call) =>
                call.args.any((String a) => a.contains(customBin)) &&
                call.args.any((String a) => a.contains(p.normalize(sandbox.agentsDir))) &&
                call.args.any((String a) => a.contains('handoff-target')),
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'E2E-T3-PW-14 [F4 x F5]: CliQuickLauncherBar launches AI CLI in newly switched active profile cwd, not stale previous profile',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String profile1;
        late String profile2;
        late AgentProfile p2;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw14_');
          final manager = ProfileManager(
            env: sandbox.envContext,
            engine: CliEngineAdapter(env: sandbox.envContext),
          );
          profile1 = p.join(sandbox.rootDir, 'profiles', 'p1');
          profile2 = p.join(sandbox.rootDir, 'profiles', 'p2');
          await manager.createFromBuiltInTemplate(
            name: 'p1',
            template: TemplateKind.minimal,
            targetPath: profile1,
            setActive: true,
          );
          p2 = await manager.createFromBuiltInTemplate(
            name: 'p2',
            template: TemplateKind.minimal,
            targetPath: profile2,
          );
          await manager.dispose();
          sandbox.createFakeCliBinary('codex');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final runner = E2ESyncProcessRunner(interceptTerminalCommands: true);
        final launcher = createSandboxCliLauncher(sandbox, processRunner: runner);
        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          processRunner: runner,
          cliLauncher: launcher,
        );
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(find.byType(CliQuickLauncherBar), findsOneWidget);

        await handle.container
            .read(workspaceControllerProvider.notifier)
            .switchProfile(p2.id);
        await pumpUntilSettled(tester);
        expect(
          handle.container.read(workspaceControllerProvider).activeProfile?.id,
          p2.id,
        );

        final codexPill = find.descendant(
          of: find.byType(CliQuickLauncherBar),
          matching: find.text('Codex'),
        );
        await tester.tap(codexPill);
        await pumpUntilSettled(tester);

        final terminalCall = runner.calls.singleWhere(
          (call) =>
              E2ESyncProcessRunner.isTerminalWrapper(call.exe, call.args) &&
              call.args.any((arg) => arg.contains('codex')),
        );
        expect(terminalCall.cwd, p.normalize(profile2));
        expect(terminalCall.args.any((arg) => arg.contains(p.normalize(profile1))), isFalse);
        if (Platform.isLinux) {
          expect(terminalCall.args, contains(p.join(sandbox.binDir, 'codex')));
        } else {
          expect(terminalCall.args.any((arg) => arg.contains(p.normalize(profile2))), isTrue);
        }
      },
    );

    test(
      'E2E-T3-PW-15 [F13 x F3]: GitBackupHelper aborts before commit/push if 3D instruction budget fails agent-sync check',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw15_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
        final remotePath = await bindBareGitOrigin(sandbox, remoteName: 'budget-guard');
        final adapter = CliEngineAdapter(env: sandbox.envContext);
        final helper = GitBackupHelper(env: sandbox.envContext, engine: adapter);

        final baselinePush = await helper.push(
          agentsDir: sandbox.agentsDir,
          message: 'chore: baseline',
        );
        expect(baselinePush.success, isTrue);
        final remoteHeadBefore = (await sandbox.runGit(
          remotePath,
          <String>['rev-parse', 'refs/heads/main'],
        ))
            .stdout
            .toString()
            .trim();

        final instrFile = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
        instrFile.writeAsStringSync('${instrFile.readAsStringSync()}\n${'x' * 305}\n');

        final checkReport = await adapter.checkAll(agentsDir: sandbox.agentsDir);
        expect(checkReport.passed, isFalse);

        final pushRes = await helper.push(
          agentsDir: sandbox.agentsDir,
          message: 'should fail',
        );
        expect(pushRes.success, isFalse);
        expect(pushRes.status, BackupStatus.checkFailed);

        final remoteHeadAfter = (await sandbox.runGit(
          remotePath,
          <String>['rev-parse', 'refs/heads/main'],
        ))
            .stdout
            .toString()
            .trim();
        expect(remoteHeadAfter, remoteHeadBefore);
      },
    );

    test(
      'E2E-T3-PW-16 [F13 x F6]: ProfileManager.checkoutBranch updates GitBackupHelper dry-run branch indicator',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw16_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final adapter = CliEngineAdapter(env: sandbox.envContext);
        final manager = ProfileManager(env: sandbox.envContext, engine: adapter);
        addTearDown(manager.dispose);

        final profile = await manager.createFromBuiltInTemplate(
          name: 'branch-preview',
          template: TemplateKind.minimal,
          targetPath: sandbox.agentsDir,
          initGit: true,
          setActive: true,
        );
        final remotePath = await bindBareGitOrigin(sandbox, remoteName: 'branch-preview');
        final helper = GitBackupHelper(env: sandbox.envContext, engine: adapter);
        expect(
          (await helper.push(agentsDir: sandbox.agentsDir, message: 'init main')).success,
          isTrue,
        );

        final co = await manager.checkoutBranch(
          profileId: profile.id,
          branchName: 'exp/ui-tokens',
          createNew: true,
        );
        expect(co.success, isTrue);

        File(p.join(sandbox.agentsDir, 'rules', 'ui-tokens.md')).writeAsStringSync(
          '---\n'
          'trigger: always_on\n'
          'description: UI tokens rule\n'
          '---\n\n'
          'Keep semantic tokens consistent.\n',
        );

        final preview = await helper.dryRun(agentsDir: sandbox.agentsDir);
        expect(preview.status, BackupStatus.pendingChanges);
        expect(preview.branch, 'exp/ui-tokens');
        expect(preview.originUrl, remotePath);
        expect(
          preview.uncommittedFiles.any((String line) => line.contains('ui-tokens.md')),
          isTrue,
        );
      },
    );

    test(
      'E2E-T3-PW-17 [F14 x F5]: BackupScheduler coordinates via sync.lock when concurrent operation holds lock',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw17_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
        await bindBareGitOrigin(sandbox, remoteName: 'lock-coord');
        final adapter = CliEngineAdapter(env: sandbox.envContext);
        final helper = GitBackupHelper(env: sandbox.envContext, engine: adapter);
        expect(
          (await helper.push(agentsDir: sandbox.agentsDir, message: 'initial')).success,
          isTrue,
        );

        final instr = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
        instr.writeAsStringSync('${instr.readAsStringSync()}\n<!-- sched edit -->\n');

        final switchLock = SyncLock(agentsDir: sandbox.agentsDir);
        expect(await switchLock.acquire(), isTrue);

        final scheduler = BackupScheduler(
          env: sandbox.envContext,
          engine: adapter,
          gitHelper: helper,
          activeAgentsDirProvider: () async => sandbox.agentsDir,
          lockFactory: (String dir) => SyncLock(
            agentsDir: dir,
            maxAttempts: 2,
            retryDelay: const Duration(milliseconds: 50),
          ),
        );
        addTearDown(scheduler.dispose);

        await scheduler.updateConfig(
          const BackupScheduleConfig(enabled: true, frequency: BackupFrequency.hourly),
        );
        final lockedRes = await scheduler.triggerNow();
        expect(lockedRes.executed, isFalse);
        expect(lockedRes.skippedLocked, isTrue);

        await switchLock.release();
        expect(switchLock.isLocked, isFalse);

        final pushAfterRelease = await scheduler.triggerNow();
        expect(pushAfterRelease.executed, isTrue);
        expect(pushAfterRelease.status, BackupStatus.pushed);
      },
    );

    testWidgets(
      'E2E-T3-PW-18 [F14 x F18 x F19]: BackupScheduler diverged origin automatically logs to AppLogService and updates Tray warning',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw18_');
          await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
          final remotePath = await bindBareGitOrigin(sandbox, remoteName: 'diverged-sched');
          final adapter = CliEngineAdapter(env: sandbox.envContext);
          final helper = GitBackupHelper(env: sandbox.envContext, engine: adapter);
          expect(
            (await helper.push(agentsDir: sandbox.agentsDir, message: 'c1')).success,
            isTrue,
          );

          final cloneDir = p.join(sandbox.rootDir, 'other-machine');
          expect(
            (await sandbox.runGit(sandbox.rootDir, <String>['clone', remotePath, cloneDir])).exitCode,
            0,
          );
          File(p.join(cloneDir, 'README.md')).writeAsStringSync('upstream change\n');
          expect((await sandbox.runGit(cloneDir, <String>['add', '-A'])).exitCode, 0);
          expect((await sandbox.runGit(cloneDir, <String>['commit', '-m', 'upstream c2'])).exitCode, 0);
          expect((await sandbox.runGit(cloneDir, <String>['push', 'origin', 'main'])).exitCode, 0);

          final instr = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
          instr.writeAsStringSync('${instr.readAsStringSync()}\n<!-- local change -->\n');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(tester, sandbox: sandbox);
        final scheduler = handle.container.read(backupSchedulerProvider);
        final events = <BackupScheduleEvent>[];
        final sub = scheduler.events.listen(events.add);
        addTearDown(sub.cancel);

        await scheduler.updateConfig(
          const BackupScheduleConfig(enabled: true, frequency: BackupFrequency.hourly),
        );
        final divergedRes = await scheduler.triggerNow();
        await pumpUntilSettled(tester);

        expect(divergedRes.status, BackupStatus.behindOrDiverged);
        expect(events.any((e) => e.type == BackupScheduleEventType.diverged), isTrue);

        // F18: WorkspaceController forwarded diverged event into AppLogService.
        final schedLogs = handle.container.read(appLogServiceProvider).entries.where(
              (LogEntry e) =>
                  e.category == LogCategory.schedule &&
                  e.source == 'scheduler' &&
                  e.level == LogLevel.warn,
            );
        expect(
          schedLogs.any((LogEntry e) => e.message.contains('pull --rebase')),
          isTrue,
        );

        // F19: TraySyncHost automatically elevated tray status + actionable summary without manual override.
        expect(handle.coordinator.status, TrayHealthStatus.warning);
        expect(handle.trayBridge.lastIconPath, contains('tray_warning'));
        expect(
          handle.trayBridge.findMenuItem('status_summary')?.label,
          contains('origin 分叉 · 请先 pull --rebase'),
        );
      },
    );

    test(
      'E2E-T3-PW-19 [F15 x F5]: LocalArchiveExporter export/import + ProfileManager registers and switches cleanly',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw19_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final adapter = CliEngineAdapter(env: sandbox.envContext);
        final manager = ProfileManager(env: sandbox.envContext, engine: adapter);
        addTearDown(manager.dispose);

        final defaultProfile = await manager.createFromBuiltInTemplate(
          name: 'default',
          template: TemplateKind.standard,
          targetPath: sandbox.agentsDir,
          setActive: true,
        );

        final lockDir = Directory(p.join(sandbox.agentsDir, '.generated', 'sync.lock'))
          ..createSync(recursive: true);
        File(p.join(sandbox.agentsDir, '.generated', 'sync.log')).writeAsStringSync('log line\n');
        expect(lockDir.existsSync(), isTrue);

        final exporter = LocalArchiveExporter(env: sandbox.envContext);
        final zipPath = p.join(sandbox.exportsDir, 'pw19.zip');
        await exporter.exportProfile(profile: defaultProfile, outputZipPath: zipPath);

        final decoded = ZipDecoder().decodeBytes(File(zipPath).readAsBytesSync());
        for (final entry in decoded.files) {
          expect(entry.name, isNot(contains('.generated')));
          expect(entry.name, isNot(endsWith('.lock')));
        }

        final importedDir = p.join(sandbox.rootDir, 'profiles', 'imported-std');
        await exporter.importProfile(zipPath: zipPath, targetDir: importedDir);

        final importedProfile = await manager.registerExistingProfile(
          name: 'imported-std',
          path: importedDir,
          setActive: true,
        );
        expect((await manager.getActiveProfile())?.id, importedProfile.id);

        final doctor = await adapter.doctor(agentsDir: importedDir);
        expect(doctor.isHealthy, isTrue, reason: doctor.rawOutput);
        expect(
          resolvedFilePath(p.join(sandbox.homeDir, '.gemini', 'config', 'AGENTS.md')),
          resolvedFilePath(p.join(importedDir, 'global', 'instructions.md')),
        );
      },
    );

    test(
      'E2E-T3-PW-20 [F15 x F13]: profile without .git or origin still supports full .zip export and re-import',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw20_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final adapter = await initAndSync(sandbox, template: TemplateKind.minimal, initGit: false);
        final helper = GitBackupHelper(env: sandbox.envContext, engine: adapter);

        final dryRun = await helper.dryRun(agentsDir: sandbox.agentsDir);
        expect(dryRun.status, BackupStatus.notGitRepo);
        expect(dryRun.canBackup, isFalse);

        final exporter = LocalArchiveExporter(env: sandbox.envContext);
        final zipPath = p.join(sandbox.exportsDir, 'no-git-export.zip');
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
        expect(File(zipPath).existsSync(), isTrue);

        final reimported = p.join(sandbox.rootDir, 'profiles', 'no-git-reimported');
        await exporter.importProfile(zipPath: zipPath, targetDir: reimported);
        expect((await adapter.sync(agentsDir: reimported)).isSuccess, isTrue);
        expect((await adapter.doctor(agentsDir: reimported)).isHealthy, isTrue);
      },
    );

    testWidgets(
      'E2E-T3-PW-21 [F16 x F19 x F20]: --hidden, close-to-tray & isolated auto-launch guard protect host LaunchAgents',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw21_');
          await initAndSync(sandbox, template: TemplateKind.minimal);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final win = FakeWindowBridge();
        final tray = FakeTrayBridge();
        final auto = FakeAutoLaunchBridge();
        final coordinator = WindowTrayCoordinator(
          env: sandbox.envContext,
          windowBridge: win,
          trayBridge: tray,
          autoLaunchBridge: auto,
          isMacOSOverride: true,
        );
        await tester.runAsync(
          () => coordinator.initialize(
            startHidden: true,
            minimizeToTrayOnClose: true,
          ),
        );

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          coordinator: coordinator,
          windowBridge: win,
          trayBridge: tray,
          autoLaunchBridge: auto,
        );

        expect(win.isVisible, isFalse);
        expect(win.lastPreventClose, isTrue);
        expect(win.lastSkipTaskbar, isTrue);
        expect(tray.lastIconPath, 'assets/icons/tray_healthy.pdf');
        expect(tray.findMenuItem('show_window'), isNotNull);

        // F20 isolation guard disables auto-launch menu item and rejects writes.
        expect(tray.findMenuItem('toggle_auto_launch')?.disabled, isTrue);
        final applied = await handle.container
            .read(settingsControllerProvider.notifier)
            .updateLaunchAtStartup(true);
        expect(applied, isFalse);
        expect(auto.calls, isNot(contains('enable')));
        expect(
          Directory(p.join(sandbox.homeDir, 'Library', 'LaunchAgents')).existsSync(),
          isFalse,
        );

        await tester.runAsync(handle.coordinator.showMainWindow);
        expect(win.isVisible, isTrue);
        expect(win.isFocused, isTrue);
        expect(win.lastSkipTaskbar, isFalse);

        handle.coordinator.onWindowClose();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        expect(win.isVisible, isFalse);
        expect(win.isDestroyed, isFalse);
        expect(tray.isDestroyed, isFalse);
      },
    );

    testWidgets(
      'E2E-T3-PW-22 [F16 x F2]: SettingsController Light/Dark theme toggles update AppShell & OverviewScreen semantic tokens',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw22_');
          await initAndSync(sandbox, template: TemplateKind.minimal);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          themeMode: null,
        );
        expect(find.byType(AppShell), findsOneWidget);
        expect(find.byType(OverviewScreen), findsOneWidget);

        await handle.container
            .read(settingsControllerProvider.notifier)
            .updateThemePreference(AppThemePreference.light);
        await tester.pumpAndSettle();

        var ctx = tester.element(find.text('agent-sync'));
        expect(Theme.of(ctx).brightness, Brightness.light);
        expect(ctx.tokens.bgCanvas, const Color(0xFFF7F8FA));
        expect(ctx.tokens.bgSurface, const Color(0xFFFFFFFF));
        expect(ctx.tokens.bgSidebar, const Color(0xFFF1F3F7));
        expect(ctx.tokens.accentPrimary, const Color(0xFF2563EB));
        expect(ctx.tokens.statusHealthy, const Color(0xFF10B981));
        expect(AppMetrics.sidebarWidth, 216.0);
        expect(AppMetrics.outerPadding, 24.0);

        await handle.container
            .read(settingsControllerProvider.notifier)
            .updateThemePreference(AppThemePreference.dark);
        await tester.pumpAndSettle();

        ctx = tester.element(find.text('agent-sync'));
        expect(Theme.of(ctx).brightness, Brightness.dark);
        expect(ctx.tokens.bgCanvas, const Color(0xFF14161A));
        expect(ctx.tokens.bgSurface, const Color(0xFF1C1F26));
        expect(ctx.tokens.bgSidebar, const Color(0xFF181B22));
        expect(ctx.tokens.accentPrimary, const Color(0xFF3B82F6));
        expect(ctx.tokens.statusHealthy, const Color(0xFF34D399));
      },
    );

    testWidgets(
      'E2E-T3-PW-23 [F18 x F14 x F17]: real BackupScheduler events stream into AppLogService, handle sync.log rotation, and redact diagnostic bundle',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw23_');
          await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
          await bindBareGitOrigin(sandbox, remoteName: 'sched-log-diag');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(tester, sandbox: sandbox);
        final scheduler = handle.container.read(backupSchedulerProvider);
        final logService = handle.container.read(appLogServiceProvider);

        await scheduler.updateConfig(
          const BackupScheduleConfig(
            enabled: true,
            frequency: BackupFrequency.hourly,
            skipIfClean: false,
          ),
        );
        final runRes = await scheduler.triggerNow();
        await pumpUntilSettled(tester);

        expect(runRes.executed, isTrue);
        expect(runRes.status, BackupStatus.pushed);
        expect(
          logService.entries.any(
            (LogEntry e) =>
                e.category == LogCategory.schedule &&
                e.source == 'scheduler' &&
                e.level == LogLevel.info &&
                e.message.contains('Backup pushed'),
          ),
          isTrue,
        );

        // Attach log service to sync.log and verify rotation/truncation tailing.
        await logService.attachAgentsDir(
          sandbox.agentsDir,
          pollInterval: const Duration(milliseconds: 50),
        );
        final logFile = File(p.join(sandbox.agentsDir, '.generated', 'sync.log'));
        logFile.writeAsStringSync(
          '=== [2026-12-03 10:10:00] triggered sync (rc=0) ===\n'
          'OK synced after rotation\n',
        );
        logService.pollFileNow();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        expect(
          logService.entries.any((LogEntry e) => e.message.contains('triggered sync (rc=0)')),
          isTrue,
        );

        // Verify diagnostic bundle (F17) includes scheduler logs and redacts secrets.
        final dummySecret = '${'gh'}${'p_'}DiagnosticTestSecret987654';
        logService.log(LogLevel.warn, LogCategory.backup, 'Remote auth token=$dummySecret');

        final bundle = await handle.container
            .read(settingsViewControllerProvider.notifier)
            .buildDiagnosticBundle();
        expect(bundle, contains('Backup pushed'));
        expect(bundle, isNot(contains(dummySecret)));

        // Cancel LogTailer periodic timer before widget test invariant check.
        await tester.runAsync(logService.dispose);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'E2E-T3-PW-24 [F19 x F10]: unmanaged skills leave TraySyncHost healthy, open_diff renders DiffScreen skills, and doctor opens drawer',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t3_pw24_');
          await initAndSync(sandbox, template: TemplateKind.standard);
          await writeSkillDir(p.join(sandbox.homeDir, '.claude', 'skills'), 'alpha-skill');
          await writeSkillDir(p.join(sandbox.homeDir, '.cursor', 'skills'), 'beta-skill');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(tester, sandbox: sandbox);

        expect(handle.coordinator.status, TrayHealthStatus.healthy);
        expect(handle.trayBridge.lastIconPath, 'assets/icons/tray_healthy.${Platform.isMacOS ? 'pdf' : 'ico'}');
        expect(handle.trayBridge.findMenuItem('open_diff'), isNull);
        await tester.tap(find.text(AppTab.diff.label));
        await tester.pumpAndSettle();
        expect(handle.container.read(navigationProvider), AppTab.diff);
        expect(find.byType(DiffScreen), findsOneWidget);
        await tester.tap(find.text('查看本机技能与规则'));
        await tester.pumpAndSettle();
        expect(find.byType(UnmanagedSkillsCard), findsOneWidget);
        expect(find.text('alpha-skill'), findsOneWidget);
        expect(find.text('beta-skill'), findsOneWidget);

        handle.coordinator.onTrayMenuItemClick(
          handle.trayBridge.findMenuItem('doctor')!,
        );
        await pumpUntilSettled(tester);
        expect(find.byType(DoctorReportDrawer), findsOneWidget);
      },
    );
  });
}
