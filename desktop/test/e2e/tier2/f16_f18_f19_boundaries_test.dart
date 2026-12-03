import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/core/logs/app_log_service.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/backup/backup_screen.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/shared/widgets/app_shell.dart';
import 'package:agent_sync_desktop/shared/widgets/app_toggle.dart';
import 'package:agent_sync_desktop/shared/widgets/confirm_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

class _ThrowingIconTrayBridge extends FakeTrayBridge {
  bool shouldThrowOnSetIcon = false;

  @override
  Future<void> setIcon(
    String iconPath, {
    bool isTemplate = false,
    int iconSize = 18,
  }) async {
    if (shouldThrowOnSetIcon) {
      throw FileSystemException('Simulated missing tray asset', iconPath);
    }
    await super.setIcon(iconPath, isTemplate: isTemplate, iconSize: iconSize);
  }
}

void main() {
  group('Tier 2 Group D — F16 Boundaries: Isolation, Settings & Viewport', () {
    testWidgets('E2E-T2-F16-01: isIsolatedTestMode strictly blocks AutoLaunchBridge via SettingsController and WindowTrayCoordinator', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f16_01_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final autoBridge = FakeAutoLaunchBridge();
      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        autoLaunchBridge: autoBridge,
        initialTab: AppTab.settings,
      );

      final ctrl = handle.container.read(settingsControllerProvider.notifier);
      expect(await ctrl.updateLaunchAtStartup(true), isFalse);
      expect(await handle.coordinator.setLaunchAtStartup(true), isFalse);
      expect(await handle.coordinator.setLaunchAtStartup(false), isFalse);
      expect(await handle.coordinator.isLaunchAtStartupEnabled(), isFalse);
      expect(autoBridge.calls, isEmpty);
      expect(find.text('隔离测试模式已禁用真实系统自启写入'), findsOneWidget);

      final toggleFinder = find.ancestor(
        of: find.bySemanticsLabel('开机自动启动'),
        matching: find.byType(AppToggle),
      );
      expect(toggleFinder, findsOneWidget);
      final toggleWidget = tester.widget<AppToggle>(toggleFinder);
      expect(toggleWidget.onChanged, isNull);
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(handle.container.read(settingsControllerProvider).launchAtStartup, isFalse);
      expect(autoBridge.calls, isEmpty);
    });

    test('E2E-T2-F16-02: watch install uses the platform backend without activating a live scheduler', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f16_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal);

      final installRes = await sandbox.runCli(<String>['watch', 'install']);
      expect(installRes.exitCode, 0, reason: '${installRes.stdout}\n${installRes.stderr}');
      final output = installRes.stdout.toString();
      if (Platform.isMacOS) {
        expect(output, contains('not loaded'));
        final plist = File(
          p.join(sandbox.homeDir, 'Library', 'LaunchAgents', 'com.agent-sync.auto-sync.plist'),
        );
        expect(plist.existsSync(), isTrue);
      } else if (Platform.isLinux) {
        expect(output, contains('unit files written (--no-load or isolated HOME)'));
        final units = p.join(sandbox.homeDir, '.config', 'systemd', 'user');
        expect(File(p.join(units, 'agent-sync.path')).readAsStringSync(), contains('PathChanged='));
        expect(File(p.join(units, 'agent-sync.service')).readAsStringSync(), contains(sandbox.agentsDir));
        expect(Directory(p.join(units, 'default.target.wants')).existsSync(), isFalse);
      } else if (Platform.isWindows) {
        expect(output, contains('no separate OS file watcher needed'));
      }
    });

    testWidgets('E2E-T2-F16-03: corrupted settings.json/backup_schedule.json recover safely and watcherDebounceMs bounds are enforced', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late File settingsFile;
      late File scheduleFile;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f16_03_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
        settingsFile = File(p.join(sandbox.stateDir, 'settings.json'));
        await settingsFile.writeAsString('{broken-json-truncated');
        scheduleFile = File(p.join(sandbox.stateDir, 'backup_schedule.json'));
        await scheduleFile.writeAsString('{broken-schedule-json');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final store = SettingsStore(env: sandbox.envContext);
      expect(store.loadSync, throwsA(isA<SettingsStoreException>()));

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        themeMode: null,
        initialTab: AppTab.settings,
      );
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(
        handle.container.read(workspaceControllerProvider).isInitialLoading,
        isFalse,
      );
      expect(scheduleFile.readAsStringSync(), '{broken-schedule-json');

      final recovered = handle.container.read(settingsControllerProvider);
      expect(recovered.launchAtStartup, isFalse);
      expect(recovered.startHiddenInTray, isTrue);
      expect(recovered.minimizeToTrayOnClose, isTrue);
      expect(recovered.themePreference, AppThemePreference.system);
      expect(recovered.watcherDebounceMs, 500);

      settingsFile.writeAsStringSync('[]');
      expect(store.loadSync, throwsA(isA<SettingsStoreException>()));
      handle.container.invalidate(settingsControllerProvider);
      final recoveredList = handle.container.read(settingsControllerProvider);
      expect(recoveredList.themePreference, AppThemePreference.system);

      // Verify DesktopSettings.fromJson clamps/rejects out-of-range watcherDebounceMs (<100 or >10000).
      settingsFile.writeAsStringSync('{"watcherDebounceMs": 50}');
      expect(store.loadSync().watcherDebounceMs, 500);
      settingsFile.writeAsStringSync('{"watcherDebounceMs": 50000}');
      expect(store.loadSync().watcherDebounceMs, 500);

      // Verify SettingsController clamps programmatic bounds & UI chips persist 300ms / 2000ms.
      final ctrl = handle.container.read(settingsControllerProvider.notifier);
      await ctrl.updateWatcherDebounceMs(50);
      expect(handle.container.read(settingsControllerProvider).watcherDebounceMs, 100);
      await ctrl.updateWatcherDebounceMs(50000);
      expect(handle.container.read(settingsControllerProvider).watcherDebounceMs, 10000);

      await tester.ensureVisible(find.text('300ms'));
      await tester.tap(find.text('300ms'));
      await tester.pumpAndSettle();
      expect(store.loadSync().watcherDebounceMs, 300);

      await tester.tap(find.text('2000ms'));
      await tester.pumpAndSettle();
      expect(store.loadSync().watcherDebounceMs, 2000);

      // Verify type-mismatched JSON fields in settings.json and backup_schedule.json do not crash bootstrap.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        await settingsFile.writeAsString(
          '{"themeMode": 123, "defaultTerminal": 123, "watcherDebounceMs": 99999}',
        );
        await scheduleFile.writeAsString(
          '{"frequency": 123, "lastCommitSha": 123}',
        );
      });

      final typedHandle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        themeMode: null,
        initialTab: AppTab.settings,
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(
        typedHandle.container.read(workspaceControllerProvider).isInitialLoading,
        isFalse,
      );
      final recoveredTyped =
          typedHandle.container.read(settingsControllerProvider);
      expect(recoveredTyped.themePreference, AppThemePreference.system);
      expect(recoveredTyped.defaultTerminal, TerminalKind.system);
      expect(recoveredTyped.watcherDebounceMs, 500);
    });

    test('E2E-T2-F16-04: CliEngineAdapter watchInstall/Uninstall auto-inject --no-load and clean up plist', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f16_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal);
      final engine = CliEngineAdapter(env: sandbox.envContext);

      final resInstall = await engine.watchInstall(agentsDir: sandbox.agentsDir, noLoad: false);
      expect(resInstall.isSuccess, isTrue);
      expect(resInstall.arguments, contains('--no-load'));

      final installedStatus = await engine.watchStatus(agentsDir: sandbox.agentsDir);
      expect(installedStatus.installed, isTrue);
      expect(installedStatus.loaded, isFalse);

      final resUninstall = await engine.watchUninstall(agentsDir: sandbox.agentsDir, noLoad: false);
      expect(resUninstall.isSuccess, isTrue);
      expect(resUninstall.arguments, contains('--no-load'));

      final removedStatus = await engine.watchStatus(agentsDir: sandbox.agentsDir);
      expect(removedStatus.installed, isFalse);
    });

    testWidgets('E2E-T2-F16-05: min-viewport 840x560 SettingsScreen Light/Dark/Light toggles render cleanly', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f16_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        themeMode: null,
        windowSize: AppMetrics.minWindowSize,
        initialTab: AppTab.settings,
      );
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('浅色'));
      await tester.tap(find.text('浅色'));
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(AppShell)).tokens.bgCanvas, const Color(0xFFF7F8FA));

      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.element(find.byType(AppShell)).tokens.bgCanvas, const Color(0xFF14161A));

      await tester.tap(find.text('浅色'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.element(find.byType(AppShell)).tokens.bgCanvas, const Color(0xFFF7F8FA));
    });
  });

  group('Tier 2 Group D — F18 Boundaries: Sync Log Resilience', () {
    testWidgets('E2E-T2-F18-01: missing .generated/sync.log returns empty entries and renders empty state on SettingsScreen', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f18_01_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
        final logFile = File(p.join(sandbox.agentsDir, '.generated', 'sync.log'));
        if (logFile.existsSync()) {
          await logFile.delete();
        }
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final logService = AppLogService();
      addTearDown(logService.dispose);
      await tester.runAsync(
        () => logService.attachAgentsDir(
          sandbox.agentsDir,
          pollInterval: const Duration(milliseconds: 50),
        ),
      );
      expect(logService.entries, isEmpty);
      logService.pollFileNow();
      expect(logService.entries, isEmpty);

      final outFile = p.join(sandbox.exportsDir, 'empty-export.log');
      final picker = E2EStubNativeFilePicker()..nextSaveFile = outFile;
      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.settings,
        filePicker: picker,
      );
      expect(find.text('当前筛选条件下暂无日志记录'), findsOneWidget);

      await tester.ensureVisible(find.text('导出日志'));
      await tester.tap(find.text('导出日志'));
      await tester.pumpAndSettle();
      expect(File(outFile).readAsStringSync(), isEmpty);
    });

    testWidgets('E2E-T2-F18-02: oversized sync.log (>300 lines) trims via triggered sync, resets LogTailer, and filters in LiveLogsCard', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late File logFile;
      late int beforeSize;
      late List<LogEntry> beforeEntries;
      final streamed = <LogEntry>[];
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f18_02_');
        logFile = File(p.join(sandbox.agentsDir, '.generated', 'sync.log'));
        await logFile.parent.create(recursive: true);

        final initialLines = List<String>.generate(
          350,
          (int i) => '[2026-12-03 09:00:${(i % 60).toString().padLeft(2, '0')}] [INFO] [SYNC] seed line $i',
        ).join('\n');
        await logFile.writeAsString('$initialLines\n');

        final tailer = LogTailer(logFilePath: logFile.path);
        final sub = tailer.stream.listen(streamed.add);
        try {
          beforeEntries = tailer.readExisting();
          beforeSize = logFile.lengthSync();
          tailer.start(emitExisting: false);

          final res = await sandbox.runCli(<String>['sync', '--triggered']);
          expect(res.exitCode, isNot(0));

          tailer.pollNow();
          await Future<void>.delayed(Duration.zero);
        } finally {
          await sub.cancel();
          await tailer.dispose();
        }
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(beforeEntries, hasLength(350));
      final trimmedLines = LineSplitter.split(logFile.readAsStringSync()).toList();
      expect(trimmedLines.length, lessThanOrEqualTo(300));
      expect(logFile.lengthSync(), lessThan(beforeSize));
      expect(streamed, isNotEmpty);
      expect(streamed.any((LogEntry e) => e.message.contains('triggered sync')), isTrue);

      await tester.runAsync(() => initAndSync(sandbox, template: TemplateKind.minimal));
      // Restore trimmed 300-line log and mount SettingsScreen with LiveLogsCard.
      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.settings,
      );
      final appLog = handle.container.read(appLogServiceProvider);
      for (final entry in LogParser().parseSyncLog(logFile.readAsStringSync())) {
        appLog.log(entry.level, entry.category, entry.message, source: entry.source);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.enterText(find.byType(TextFormField).first, 'triggered sync');
      await tester.pumpAndSettle();
      expect(find.textContaining('triggered sync'), findsWidgets);
    });

    test('E2E-T2-F18-03: non-UTF-8 byte sequences and CRLF in sync.log decode safely without throwing', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f18_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final logFile = File(p.join(sandbox.agentsDir, '.generated', 'sync.log'));
      await logFile.parent.create(recursive: true);

      final bytes = <int>[
        ...utf8.encode('[2026-12-03 10:00:00] [WARN] [WATCH] before bad bytes'),
        13,
        10,
        0xFF,
        0xFE,
        0x80,
        13,
        10,
        ...utf8.encode('ERROR: trailing failure line'),
        13,
        10,
      ];
      await logFile.writeAsBytes(bytes);

      final tailer = LogTailer(logFilePath: logFile.path);
      addTearDown(tailer.dispose);
      final entries = tailer.readExisting();
      expect(entries.length, greaterThanOrEqualTo(2));
      expect(entries.any((LogEntry e) => e.level == LogLevel.error), isTrue);
    });

    test('E2E-T2-F18-04: malformed arbitrary lines mixed with ERROR/WARN headers infer levels safely', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f18_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);
      const parser = LogParser();
      final entries = parser.parseSyncLog(
        '\n   \n'
        'unformatted informational note\n'
        'WARN: skill link conflict ignored\n'
        'ERROR: check failed on global/instructions.md\n'
        '[bad-ts] [UNKNOWN] [CAT] literal fallback\n',
      );

      expect(entries, hasLength(4));
      expect(entries[0].level, LogLevel.info);
      expect(entries[1].level, LogLevel.warn);
      expect(entries[2].level, LogLevel.error);
      expect(entries[3].level, LogLevel.info);
      expect(sandbox.envContext.isIsolatedTestMode, isTrue);
    });

    test('E2E-T2-F18-05: AppLogService.attachAgentsDir rebinds across profile switch isolating sync.log', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f18_05_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final profileA = p.join(sandbox.homeDir, 'profiles', 'alpha');
      final profileB = p.join(sandbox.homeDir, 'profiles', 'beta');
      final logA = File(p.join(profileA, '.generated', 'sync.log'));
      final logB = File(p.join(profileB, '.generated', 'sync.log'));
      await logA.parent.create(recursive: true);
      await logB.parent.create(recursive: true);
      await logA.writeAsString('[2026-12-03 10:00:00] [INFO] [SYNC] Alpha profile event\n');
      await logB.writeAsString('[2026-12-03 10:01:00] [WARN] [CHECK] Beta profile event\n');

      final logService = AppLogService();
      addTearDown(logService.dispose);

      await logService.attachAgentsDir(
        profileA,
        pollInterval: const Duration(milliseconds: 50),
      );
      expect(logService.entries.map((e) => e.message), contains('Alpha profile event'));

      logService.clear();
      await logService.attachAgentsDir(
        profileB,
        pollInterval: const Duration(milliseconds: 50),
      );
      expect(logService.entries.map((e) => e.message), contains('Beta profile event'));
      expect(logService.entries.any((e) => e.message.contains('Alpha')), isFalse);
    });
  });

  group('Tier 2 Group D — F19 Boundaries: Tray Close, Quit & Error States', () {
    test('E2E-T2-F19-01: onWindowClose hides to tray when minimizeToTrayOnClose=true and quits when false', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f19_01_');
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

      await coordinator.initialize(startHidden: false, minimizeToTrayOnClose: true);
      expect(win.lastPreventClose, isTrue);
      win.calls.clear();

      coordinator.onWindowClose();
      await Future<void>.delayed(Duration.zero);

      expect(win.calls, containsAllInOrder(<String>['hide', 'setSkipTaskbar:true']));
      expect(win.isVisible, isFalse);
      expect(win.isDestroyed, isFalse);
      expect(tray.isDestroyed, isFalse);

      await coordinator.setMinimizeToTrayOnClose(false);
      coordinator.onWindowClose();
      await Future<void>.delayed(Duration.zero);
      expect(win.isDestroyed, isTrue);
      expect(tray.isDestroyed, isTrue);
    });

    testWidgets('E2E-T2-F19-02: TraySyncHost guards dirty Skills matrix with UnsavedChangesDialog before switching profile from tray', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late AgentProfile profB;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f19_02_');
        final manager = ProfileManager(
          env: sandbox.envContext,
          engine: CliEngineAdapter(env: sandbox.envContext),
        );
        await manager.createFromBuiltInTemplate(
          name: 'alpha',
          template: TemplateKind.minimal,
          targetPath: sandbox.agentsDir,
          setActive: true,
        );
        profB = await manager.createFromBuiltInTemplate(
          name: 'beta',
          template: TemplateKind.minimal,
          targetPath: p.join(sandbox.rootDir, 'profiles', 'beta'),
        );
        await manager.dispose();
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        windowBridge: win,
        trayBridge: tray,
      );

      handle.container
          .read(unsavedChangesGuardProvider.notifier)
          .update(dirtyCount: 2);

      final switchItem = tray.findMenuItem('switch_profile:${profB.id}');
      expect(switchItem, isNotNull);
      handle.coordinator.onTrayMenuItemClick(switchItem!);
      await tester.pumpAndSettle();

      expect(find.byType(UnsavedChangesDialog), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(
        handle.container.read(workspaceControllerProvider).activeProfile?.id,
        isNot(profB.id),
      );
    });

    test('E2E-T2-F19-03: quit while hidden releases held SyncLock and destroys tray cleanly', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f19_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal);
      final lock = SyncLock(agentsDir: sandbox.agentsDir);
      expect(await lock.acquire(), isTrue);

      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final coordinator = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: FakeAutoLaunchBridge(),
        isMacOSOverride: true,
        onBeforeQuit: lock.release,
      );

      await coordinator.initialize(startHidden: true);
      expect(lock.isLocked, isTrue);

      coordinator.onTrayMenuItemClick(tray.findMenuItem('quit')!);
      await Future<void>.delayed(Duration.zero);

      expect(lock.isLocked, isFalse);
      expect(tray.isDestroyed, isTrue);
      expect(win.isDestroyed, isTrue);
    });

    test('E2E-T2-F19-04: repeated initialize is idempotent and unknown tray menu keys are ignored safely', () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f19_04_');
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
      final callCountAfterFirst = win.calls.length;
      await coordinator.initialize(startHidden: false);
      expect(win.calls.length, callCountAfterFirst);
      expect(win.isVisible, isFalse);

      final separatorItem = tray.lastMenu!.items![1];
      coordinator.onTrayMenuItemClick(separatorItem);
      coordinator.onTrayIconRightMouseDown();
      await Future<void>.delayed(Duration.zero);
      expect(tray.calls, contains('popUpContextMenu'));
    });

    testWidgets('E2E-T2-F19-05: Tray summary retention, icon errors, uninitialized coordinator guard, and dynamic conflict/no-remote menu actions', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late String bareRemote;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f19_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal);

        final tray = _ThrowingIconTrayBridge();
        final coordinator = WindowTrayCoordinator(
          env: sandbox.envContext,
          windowBridge: FakeWindowBridge(),
          trayBridge: tray,
          autoLaunchBridge: FakeAutoLaunchBridge(),
          isMacOSOverride: true,
        );

        await coordinator.initialize(startHidden: true);
        await coordinator.updateTrayState(
          status: TrayHealthStatus.error,
          summary: 'custom summary preserved',
        );
        await coordinator.updateTrayState(status: TrayHealthStatus.healthy);
        expect(tray.lastTooltip, 'Agent Sync — custom summary preserved');
        expect(tray.lastIconPath, 'assets/icons/tray_healthy.pdf');

        tray.shouldThrowOnSetIcon = true;
        await expectLater(
          coordinator.updateTrayState(status: TrayHealthStatus.warning),
          throwsA(isA<FileSystemException>()),
        );
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      // Uninitialized coordinator must be safely ignored by TraySyncHost without MissingPluginException.
      final uninitWin = FakeWindowBridge();
      final uninitTray = FakeTrayBridge();
      final uninitCoordinator = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: uninitWin,
        trayBridge: uninitTray,
        autoLaunchBridge: FakeAutoLaunchBridge(),
        isMacOSOverride: true,
      );
      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        coordinator: uninitCoordinator,
        windowBridge: uninitWin,
        trayBridge: uninitTray,
      );
      expect(uninitTray.calls, isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      // Clean no-Git workspace: 'open_diff' and 'backup_now' must be absent.
      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        windowBridge: win,
        trayBridge: tray,
      );
      expect(tray.findMenuItem('open_diff'), isNull);
      expect(tray.findMenuItem('backup_now'), isNull);

      // Add Git remote (with diverged remote advance) + config drift -> both menu items appear.
      await tester.runAsync(() async {
        await sandbox.runGit(sandbox.agentsDir, <String>['init', '-b', 'main']);
        bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'f19_t2_05');
        final helper = GitBackupHelper(
          env: sandbox.envContext,
          engine: CliEngineAdapter(env: sandbox.envContext),
        );
        await helper.push(agentsDir: sandbox.agentsDir, message: 'seed');

        final peer = p.join(sandbox.rootDir, 'peer_f19');
        expect((await sandbox.runGit(sandbox.rootDir, <String>['clone', bareRemote, peer])).exitCode, 0);
        await File(p.join(peer, 'experience', 'remote.md')).writeAsString('remote\n');
        expect((await sandbox.runGit(peer, <String>['add', '-A'])).exitCode, 0);
        expect((await sandbox.runGit(peer, <String>['commit', '-m', 'remote'])).exitCode, 0);
        expect((await sandbox.runGit(peer, <String>['push', 'origin', 'main'])).exitCode, 0);

        await File(p.join(sandbox.homeDir, '.cursor', 'rules', 'tool-guidance.mdc')).delete();
        await File(p.join(sandbox.agentsDir, 'experience', 'INDEX.md')).writeAsString('local\n');
      });

      await handle.container
          .read(workspaceControllerProvider.notifier)
          .refreshSnapshotOnly();
      await pumpUntilSettled(tester);

      final openDiffItem = tray.findMenuItem('open_diff');
      final backupNowItem = tray.findMenuItem('backup_now');
      expect(openDiffItem, isNotNull);
      expect(backupNowItem, isNotNull);

      handle.coordinator.onTrayMenuItemClick(openDiffItem!);
      await pumpUntilSettled(tester);
      expect(find.byType(DiffScreen), findsOneWidget);

      await handle.coordinator.hideToTray();
      expect(win.isVisible, isFalse);

      handle.coordinator.onTrayMenuItemClick(backupNowItem!);
      await pumpUntilSettled(tester);
      expect(win.isVisible, isTrue);
      expect(find.byType(BackupScreen), findsOneWidget);
    });
  });
}
