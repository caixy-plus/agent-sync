import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/tray_sync_bridge.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/core/logs/app_log_service.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/overview/widgets/doctor_report_drawer.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/shared/widgets/app_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 1 Group D — F16: System Residency & Theme Preferences', () {
    test('E2E-T1-F16-01: SettingsStore persists DesktopSettings strictly under isolated appDataDir', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f16_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final env = sandbox.envContext;
      expect(env.appDataDir, sandbox.stateDir);
      expect(env.isIsolatedTestMode, isTrue);

      final store = SettingsStore(env: env);
      await store.save(
        const DesktopSettings(
          launchAtStartup: true,
          startHiddenInTray: true,
          minimizeToTrayOnClose: true,
          themePreference: AppThemePreference.dark,
          watcherDebounceMs: 500,
        ),
      );

      expect(File(store.settingsPath).existsSync(), isTrue);
      expect(p.isWithin(sandbox.stateDir, store.settingsPath), isTrue);

      final loaded = await store.load();
      expect(loaded.themePreference, AppThemePreference.dark);
      expect(loaded.startHiddenInTray, isTrue);
      expect(loaded.minimizeToTrayOnClose, isTrue);
      expect(loaded.watcherDebounceMs, 500);
    });

    test('E2E-T1-F16-02: watch install/status/uninstall --no-load stay strictly inside isolated HOME', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f16_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal);
      final engine = CliEngineAdapter(env: sandbox.envContext);

      final installRes = await engine.watchInstall(agentsDir: sandbox.agentsDir, noLoad: true);
      expect(installRes.isSuccess, isTrue, reason: installRes.combinedOutput);

      final statusAfterInstall = await engine.watchStatus(agentsDir: sandbox.agentsDir);
      expect(statusAfterInstall.installed, isTrue);
      expect(statusAfterInstall.loaded, isFalse);
      expect(statusAfterInstall.configPath, isNotNull);
      final canonicalHome = resolvedDirPath(sandbox.homeDir);
      expect(p.isWithin(canonicalHome, statusAfterInstall.configPath!), isTrue);

      final uninstallRes = await engine.watchUninstall(agentsDir: sandbox.agentsDir, noLoad: true);
      expect(uninstallRes.isSuccess, isTrue, reason: uninstallRes.combinedOutput);

      final statusAfterUninstall = await engine.watchStatus(agentsDir: sandbox.agentsDir);
      expect(statusAfterUninstall.installed, isFalse);
    });

    testWidgets('E2E-T1-F16-03: SettingsScreen theme chips toggle Light/Dark semantic tokens live', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f16_03_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        themeMode: null,
        initialTab: AppTab.settings,
      );
      expect(find.byType(SettingsScreen), findsOneWidget);

      await tester.ensureVisible(find.text('浅色'));
      await tester.tap(find.text('浅色'));
      await tester.pumpAndSettle();

      final lightContext = tester.element(find.byType(AppShell));
      final lightTokens = lightContext.tokens;
      expect(lightTokens.bgCanvas, const Color(0xFFF7F8FA));
      expect(lightTokens.bgSurface, const Color(0xFFFFFFFF));
      expect(lightTokens.accentPrimary, const Color(0xFF2563EB));
      expect(AppMetrics.sidebarWidth, 216.0);
      expect(AppMetrics.outerPadding, 24.0);

      await tester.ensureVisible(find.text('深色'));
      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();

      final darkContext = tester.element(find.byType(AppShell));
      final darkTokens = darkContext.tokens;
      expect(darkTokens.bgCanvas, const Color(0xFF14161A));
      expect(darkTokens.bgSurface, const Color(0xFF1C1F26));
      expect(darkTokens.accentPrimary, const Color(0xFF3B82F6));
      expect(handle.container.read(themeModeProvider), ThemeMode.dark);
    });

    test('E2E-T1-F16-04: --hidden boot hides main window in tray and showMainWindow restores it', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f16_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final coordinator = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: FakeAutoLaunchBridge(),
        isMacOSOverride: true,
      );

      await coordinator.initialize(startHidden: true);
      expect(win.isVisible, isFalse);
      expect(win.lastSkipTaskbar, isTrue);
      expect(win.calls, contains('hide'));
      expect(win.calls, isNot(contains('show')));

      await coordinator.showMainWindow();
      expect(win.isVisible, isTrue);
      expect(win.isFocused, isTrue);
      expect(win.lastSkipTaskbar, isFalse);
    });

    testWidgets('E2E-T1-F16-05: minimizeToTrayOnClose updates preventClose and AppShell renders at 980x660 and 840x560', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f16_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        windowSize: AppMetrics.defaultWindowSize,
        initialTab: AppTab.settings,
      );
      expect(handle.windowBridge.lastPreventClose, isTrue);
      expect(tester.takeException(), isNull);
      expect(find.text('agent-sync'), findsOneWidget);
      expect(find.text('后台常驻、CLI 探测与实时日志'), findsOneWidget);

      final minToTrayToggle = find.bySemanticsLabel('关闭窗口最小化到托盘');
      await tester.ensureVisible(minToTrayToggle);
      await tester.tap(minToTrayToggle);
      await pumpUntilSettled(tester);
      expect(handle.windowBridge.lastPreventClose, isFalse);

      tester.view.physicalSize = AppMetrics.minWindowSize;
      await pumpUntilSettled(tester);
      expect(find.byType(AppShell), findsOneWidget);
      expect(find.text('agent-sync'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Tier 1 Group D — F18: Live Event & Sync Log Stream', () {
    test('E2E-T1-F18-01: sync --triggered writes .generated/sync.log on validation/sync error', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f18_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);
      await Directory(sandbox.agentsDir).create(recursive: true);

      final res = await sandbox.runCli(<String>['sync', '--triggered']);
      expect(res.exitCode, isNot(0));

      final syncLog = File(p.join(sandbox.agentsDir, '.generated', 'sync.log'));
      expect(syncLog.existsSync(), isTrue);
      final content = await syncLog.readAsString();
      expect(content, contains('triggered sync (rc='));
      expect(content, contains('ERROR:'));
    });

    test('E2E-T1-F18-02: LogParser & AppLogService parse triggered sync.log blocks and structured app events', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f18_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);
      await Directory(sandbox.agentsDir).create(recursive: true);
      await sandbox.runCli(<String>['sync', '--triggered']);

      final syncLog = File(p.join(sandbox.agentsDir, '.generated', 'sync.log'));
      final raw = await syncLog.readAsString();
      const parser = LogParser();
      final entries = parser.parseSyncLog(
        '$raw\n[2026-12-03 11:00:00] [INFO] [WATCH] Debounced change detected\n'
        '[2026-12-03 11:00:02] [WARN] [SCHED] Remote ahead check warning\n',
      );

      expect(entries.length, greaterThanOrEqualTo(4));
      expect(entries.any((LogEntry e) => e.category == LogCategory.sync && e.level == LogLevel.error), isTrue);
      expect(entries.any((LogEntry e) => e.category == LogCategory.watch && e.level == LogLevel.info), isTrue);
      expect(entries.any((LogEntry e) => e.category == LogCategory.schedule && e.level == LogLevel.warn), isTrue);
    });

    test('E2E-T1-F18-03: AppLogService.attachAgentsDir tails appended sync.log lines without duplicates', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f18_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);
      final logFile = File(p.join(sandbox.agentsDir, '.generated', 'sync.log'));
      await logFile.parent.create(recursive: true);
      await logFile.writeAsString('[2026-12-03 10:00:00] [INFO] [SYNC] Initial sync ok\n');

      final logService = AppLogService();
      addTearDown(logService.dispose);

      await logService.attachAgentsDir(
        sandbox.agentsDir,
        pollInterval: const Duration(milliseconds: 50),
      );
      expect(logService.entries, hasLength(1));

      await logFile.writeAsString(
        '[2026-12-03 10:00:05] [INFO] [SCHED] Scheduled backup skipped (clean)\n',
        mode: FileMode.append,
      );
      logService.pollFileNow();
      await Future<void>.delayed(Duration.zero);

      expect(logService.entries, hasLength(2));
      expect(logService.entries.last.category, LogCategory.schedule);
      expect(logService.entries.last.message, contains('skipped'));
    });

    testWidgets('E2E-T1-F18-04: SettingsScreen LiveLogsCard filters entries by category, severity, and search query', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f18_04_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.settings,
      );

      final logs = handle.container.read(appLogServiceProvider);
      logs.log(LogLevel.info, LogCategory.sync, 'Synced 5 agents');
      logs.log(LogLevel.warn, LogCategory.check, 'Budget at 85%');
      logs.log(LogLevel.error, LogCategory.schedule, 'Remote diverged on main');
      await tester.pumpAndSettle();

      expect(find.text('Synced 5 agents'), findsOneWidget);
      expect(find.text('Remote diverged on main'), findsOneWidget);

      await tester.ensureVisible(find.text('ERR'));
      await tester.tap(find.text('ERR'));
      await tester.pumpAndSettle();
      expect(find.text('Remote diverged on main'), findsOneWidget);
      expect(find.text('Synced 5 agents'), findsNothing);

      await tester.ensureVisible(find.text('定时'));
      await tester.tap(find.text('定时'));
      await tester.pumpAndSettle();
      expect(find.text('Remote diverged on main'), findsOneWidget);

      final searchField = find.widgetWithText(TextFormField, '搜索日志...');
      await tester.ensureVisible(searchField);
      await tester.enterText(searchField, 'diverged');
      await tester.pumpAndSettle();
      expect(find.text('Remote diverged on main'), findsOneWidget);

      await tester.enterText(searchField, 'nonexistent-query-token');
      await tester.pumpAndSettle();
      expect(find.text('Remote diverged on main'), findsNothing);
      expect(find.text('当前筛选条件下暂无日志记录'), findsOneWidget);

      await tester.enterText(searchField, '');
      await tester.pumpAndSettle();
      expect(find.text('Remote diverged on main'), findsOneWidget);
    });

    testWidgets('E2E-T1-F18-05: SettingsScreen exports filtered logs and clears AppLogService cleanly', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f18_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final picker = E2EStubNativeFilePicker();
      final exportPath = p.join(sandbox.exportsDir, 'exported-sync.log');
      picker.nextSaveFile = exportPath;

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.settings,
        filePicker: picker,
      );

      final logs = handle.container.read(appLogServiceProvider);
      logs.log(LogLevel.info, LogCategory.backup, 'Backed up abc1234');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('导出日志'));
      await tester.tap(find.text('导出日志'));
      await tester.pumpAndSettle();

      expect(File(exportPath).existsSync(), isTrue);
      expect(File(exportPath).readAsStringSync(), contains('Backed up abc1234'));

      await tester.ensureVisible(find.text('清空'));
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(logs.entries, isEmpty);
    });
  });

  group('Tier 1 Group D — F19: Cross-Platform Tray Icon & Native Menu', () {
    test('E2E-T1-F19-01: all 4 tray state icons (.pdf and .ico) exist and switch accurately', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f19_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);
      final desktopRoot = p.join(sandbox.toolDir, 'desktop');

      for (final isMac in <bool>[true, false]) {
        final tray = FakeTrayBridge();
        final coordinator = WindowTrayCoordinator(
          env: sandbox.envContext,
          windowBridge: FakeWindowBridge(),
          trayBridge: tray,
          autoLaunchBridge: FakeAutoLaunchBridge(),
          isMacOSOverride: isMac,
        );
        await coordinator.initialize(startHidden: true);

        for (final status in TrayHealthStatus.values) {
          await coordinator.updateTrayState(status: status, summary: 'state:${status.name}');
          final expectedRel = WindowTrayCoordinator.trayAssetPath(status, isMacOS: isMac);
          expect(tray.lastIconPath, expectedRel);
          expect(tray.lastIsTemplate, isMac);
          final assetFile = File(p.join(desktopRoot, expectedRel));
          expect(assetFile.existsSync(), isTrue, reason: 'Missing tray asset ${assetFile.path}');
          expect(assetFile.lengthSync(), greaterThan(0));
        }
      }
    });

    testWidgets('E2E-T1-F19-02: TraySyncHost builds dynamic tray menu reflecting profile, diffs, CLIs, and Git backup', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f19_02_');
        await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
        await bindBareGitOrigin(sandbox, remoteName: 'f19_02');
        await writeSkillDir(p.join(sandbox.agentsDir, 'skills'), 'tray-diff-skill');
        await writeSkillDir(p.join(sandbox.homeDir, '.claude', 'skills'), 'tray-diff-skill');
        sandbox.createFakeCliBinary('claude');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final handle = await pumpAgentSyncApp(tester, sandbox: sandbox);

      expect(handle.trayBridge.findMenuItem('status_summary')?.disabled, isTrue);
      expect(handle.trayBridge.findMenuItem('sync_now'), isNotNull);
      expect(handle.trayBridge.findMenuItem('doctor'), isNotNull);
      expect(handle.trayBridge.findMenuItem('open_diff'), isNotNull);
      expect(handle.trayBridge.findMenuItem('backup_now'), isNotNull);
      expect(handle.trayBridge.findMenuItem('export_zip'), isNotNull);
      expect(handle.trayBridge.findMenuItem('launch_cli:claude'), isNotNull);
      expect(handle.trayBridge.findMenuItem('show_window'), isNotNull);
      expect(handle.trayBridge.findMenuItem('quit'), isNotNull);
      expect(handle.trayBridge.lastIconPath, contains('tray_warning'));
    });

    testWidgets('E2E-T1-F19-03: TraySyncHost sync_now and doctor execute real controllers while window is hidden', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f19_03_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final bridge = TrayActionBridge();
      final coordinator = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: FakeAutoLaunchBridge(),
        isMacOSOverride: true,
      );
      await coordinator.initialize(startHidden: true);
      expect(win.isVisible, isFalse);

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        coordinator: coordinator,
        windowBridge: win,
        trayBridge: tray,
        trayActionBridge: bridge,
      );

      coordinator.onTrayMenuItemClick(tray.findMenuItem('sync_now')!);
      await pumpUntilSettled(tester);
      expect(
        handle.container.read(workspaceControllerProvider).lastSyncedAt,
        isNotNull,
      );

      coordinator.onTrayMenuItemClick(tray.findMenuItem('doctor')!);
      await pumpUntilSettled(tester);
      expect(win.isVisible, isTrue);
      expect(find.byType(DoctorReportDrawer), findsOneWidget);
    });

    test('E2E-T1-F19-04: tray show_window restores hidden window and OS click behavior matches macOS vs Windows', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f19_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final macCoord = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: FakeAutoLaunchBridge(),
        isMacOSOverride: true,
      );
      await macCoord.initialize(startHidden: true);

      macCoord.onTrayIconMouseDown();
      await Future<void>.delayed(Duration.zero);
      expect(tray.calls, contains('popUpContextMenu'));

      macCoord.onTrayMenuItemClick(tray.findMenuItem('show_window')!);
      await Future<void>.delayed(Duration.zero);
      expect(win.isVisible, isTrue);
      expect(win.isFocused, isTrue);

      final winBridge2 = FakeWindowBridge();
      final tray2 = FakeTrayBridge();
      final winCoord = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: winBridge2,
        trayBridge: tray2,
        autoLaunchBridge: FakeAutoLaunchBridge(),
        isMacOSOverride: false,
      );
      await winCoord.initialize(startHidden: true);
      winCoord.onTrayIconMouseDown();
      await Future<void>.delayed(Duration.zero);
      expect(winBridge2.isVisible, isTrue);
      expect(winBridge2.isFocused, isTrue);
    });

    testWidgets('E2E-T1-F19-05: TraySyncHost quit item invokes sidecar cleanup and destroys tray & window', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f19_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final bridge = TrayActionBridge();
      final coordinator = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: FakeAutoLaunchBridge(),
        isMacOSOverride: true,
        onBeforeQuit: () => bridge.onBeforeQuit?.call(),
      );
      await coordinator.initialize(startHidden: false);

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        coordinator: coordinator,
        windowBridge: win,
        trayBridge: tray,
        trayActionBridge: bridge,
      );
      final logs = handle.container.read(appLogServiceProvider);
      final countBeforeQuit = logs.entries.length;

      coordinator.onTrayMenuItemClick(tray.findMenuItem('quit')!);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));

      expect(tray.isDestroyed, isTrue);
      expect(win.isDestroyed, isTrue);
      expect(win.listener, isNull);
      expect(tray.listener, isNull);

      logs.log(LogLevel.info, LogCategory.system, 'after-quit-ignored');
      expect(logs.entries.length, countBeforeQuit);
      expect(
        logs.entries.any((LogEntry e) => e.message == 'after-quit-ignored'),
        isFalse,
      );
    });
  });
}
