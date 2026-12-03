import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/core_providers.dart';
import 'package:agent_sync_desktop/app/providers/settings_providers.dart';
import 'package:agent_sync_desktop/app/providers/tray_sync_bridge.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/agent_status_grid.dart';
import 'package:agent_sync_desktop/features/overview/widgets/cli_quick_launcher_bar.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/features/settings/widgets/cli_and_watcher_card.dart';
import 'package:agent_sync_desktop/features/settings/widgets/live_logs_card.dart';
import 'package:agent_sync_desktop/features/settings/widgets/residency_settings_card.dart';
import 'package:agent_sync_desktop/shared/widgets/app_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 4 Part 4: Real-World Tray Residency, Watcher, Themes & Diagnostics', () {
    testWidgets(
      'E2E-T4-APP-09 [F16,F18,F19,F20]: Background --hidden tray residency, DirectoryWatcherService auto-sync, Settings toggles, tray actions, and quit lock release',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app09_');
          await initAndSync(sandbox, template: TemplateKind.minimal);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final watchControllers = <String, StreamController<WatchEvent>>{};
        addTearDown(() async {
          for (final c in watchControllers.values) {
            await c.close();
          }
        });

        final win = FakeWindowBridge();
        final tray = FakeTrayBridge();
        final auto = FakeAutoLaunchBridge();
        final bridge = TrayActionBridge();
        final lock = SyncLock(agentsDir: sandbox.agentsDir);

        final coordinator = WindowTrayCoordinator(
          env: sandbox.envContext,
          windowBridge: win,
          trayBridge: tray,
          autoLaunchBridge: auto,
          isMacOSOverride: true,
          onBeforeQuit: () async {
            await lock.release();
            await bridge.onBeforeQuit?.call();
          },
        );
        await coordinator.initialize(startHidden: true);
        expect(win.isVisible, isFalse);
        expect(await coordinator.setLaunchAtStartup(true), isFalse);

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.settings,
          coordinator: coordinator,
          windowBridge: win,
          trayBridge: tray,
          autoLaunchBridge: auto,
          trayActionBridge: bridge,
          directoryWatcherEnabled: true,
          watcherFactory: (String dir) => watchControllers
              .putIfAbsent(dir, () => StreamController<WatchEvent>.broadcast())
              .stream,
        );

        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(find.byType(ResidencySettingsCard), findsOneWidget);
        expect(tray.findMenuItem('toggle_auto_launch')?.disabled, isTrue);

        // 1. File change triggers real DirectoryWatcherService debounced sync & watch logs (F18).
        final watchStream = watchControllers[p.normalize(sandbox.agentsDir)];
        expect(watchStream, isNotNull);
        watchStream!.add(
          WatchEvent(
            ChangeType.MODIFY,
            p.join(sandbox.agentsDir, 'global', 'instructions.md'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await pumpUntilSettled(tester);

        expect(find.byType(LiveLogsCard), findsOneWidget);
        expect(find.textContaining('Auto-sync completed'), findsWidgets);

        // 2. Toggle SettingsScreen ResidencySettingsCard switches (F16, F20).
        expect(
          find.text('隔离测试模式已禁用真实系统自启写入'),
          findsOneWidget,
        );
        await tester.tap(find.bySemanticsLabel('开机静默驻留状态栏'));
        await pumpUntilSettled(tester);
        await tester.tap(find.bySemanticsLabel('关闭窗口最小化到托盘'));
        await pumpUntilSettled(tester);
        expect(
          handle.container.read(settingsControllerProvider).startHiddenInTray,
          isFalse,
        );
        expect(
          handle.container.read(settingsControllerProvider).minimizeToTrayOnClose,
          isFalse,
        );

        // Restore minimizeToTrayOnClose = true and verify close-to-tray + tray wakeup (F16, F19).
        await tester.tap(find.bySemanticsLabel('关闭窗口最小化到托盘'));
        await pumpUntilSettled(tester);
        coordinator.onWindowClose();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        expect(win.isVisible, isFalse);
        expect(win.isDestroyed, isFalse);

        coordinator.onTrayIconMouseDown();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        final showItem = handle.trayBridge.findMenuItem('show_window');
        expect(showItem, isNotNull);
        coordinator.onTrayMenuItemClick(showItem!);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        expect(win.isVisible, isTrue);

        // 3. Trigger tray 'sync_now' menu action -> logs [SYNC] in LiveLogsCard (F18, F19).
        final syncItem = handle.trayBridge.findMenuItem('sync_now');
        expect(syncItem, isNotNull);
        coordinator.onTrayMenuItemClick(syncItem!);
        await pumpUntilSettled(tester);
        expect(find.textContaining('Manual sync succeeded'), findsWidgets);

        // 4. Invoke tray 'quit' -> verifies TraySyncHost sidecar disposal and tray/window destroy (F19).
        expect(
          handle.container.read(directoryWatcherServiceProvider).isRunning,
          isTrue,
        );
        final quitItem = handle.trayBridge.findMenuItem('quit');
        expect(quitItem, isNotNull);
        await tester.runAsync(() async {
          coordinator.onTrayMenuItemClick(quitItem!);
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });

        expect(
          handle.container.read(directoryWatcherServiceProvider).isRunning,
          isFalse,
        );
        expect(tray.isDestroyed, isTrue);
        expect(win.isDestroyed, isTrue);

        // 5. Verify WindowTrayCoordinator.onBeforeQuit releases held SyncLock on quit (F20).
        await tester.runAsync(() async {
          expect(await lock.acquire(), isTrue);
        });
        expect(Directory(lock.lockPath).existsSync(), isTrue);

        final win2 = FakeWindowBridge();
        final tray2 = FakeTrayBridge();
        final lockCoordinator = WindowTrayCoordinator(
          env: sandbox.envContext,
          windowBridge: win2,
          trayBridge: tray2,
          autoLaunchBridge: FakeAutoLaunchBridge(),
          isMacOSOverride: true,
          onBeforeQuit: lock.release,
        );
        await lockCoordinator.initialize(startHidden: true);
        await tester.runAsync(() async {
          lockCoordinator.onTrayMenuItemClick(tray2.findMenuItem('quit')!);
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });

        expect(Directory(lock.lockPath).existsSync(), isFalse);
        expect(tray2.isDestroyed, isTrue);
        expect(win2.isDestroyed, isTrue);
      },
    );

    testWidgets(
      'E2E-T4-APP-10 [F2,F4,F16,F17,F18,F20]: Light/Dark chip toggle at 980x660 and 840x560, CLI override & probe, LiveLogsCard filtering/export, redacted clipboard diagnostics, and Overview launch',
      (WidgetTester tester) async {
        installMockClipboard();

        late IsolatedSandbox sandbox;
        late String fakeAgyPath;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app10_');
          await initAndSync(sandbox, template: TemplateKind.standard);
          fakeAgyPath = sandbox.createFakeCliBinary('agy');
          sandbox.createFakeCliBinary('codex');

          await SettingsStore(env: sandbox.envContext).save(
            const DesktopSettings(themePreference: AppThemePreference.light),
          );
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final runner = E2ESyncProcessRunner(interceptTerminalCommands: true);
        final launcher = createSandboxCliLauncher(sandbox, processRunner: runner);
        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          themeMode: null,
          windowSize: AppMetrics.defaultWindowSize,
          initialTab: AppTab.settings,
          processRunner: runner,
          cliLauncher: launcher,
        );

        expect(find.byType(AppShell), findsOneWidget);
        expect(find.byType(SettingsScreen), findsOneWidget);

        final lightContext = tester.element(find.byType(AppShell));
        expect(lightContext.tokens.bgCanvas, const Color(0xFFF7F8FA));
        expect(lightContext.tokens.bgSurface, const Color(0xFFFFFFFF));

        // 1. Resize to min 840x560 and tap '深色' chip in ResidencySettingsCard (F16).
        tester.view.physicalSize = AppMetrics.minWindowSize;
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(ResidencySettingsCard),
            matching: find.text('深色'),
          ),
        );
        await pumpUntilSettled(tester);

        expect(tester.takeException(), isNull);
        final darkContext = tester.element(find.byType(AppShell));
        expect(darkContext.tokens.bgCanvas, const Color(0xFF14161A));
        expect(darkContext.tokens.bgSurface, const Color(0xFF1C1F26));
        expect(darkContext.tokens.textPrimary, const Color(0xFFF3F4F6));

        // 2. Configure custom AGY path via CliAndWatcherCard dialog & reprobe (F17).
        final editAgy = find.byTooltip('自定义 agy 路径');
        await tester.ensureVisible(editAgy);
        await tester.tap(editAgy);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(TextField),
          ),
          fakeAgyPath,
        );
        await tester.tap(find.text('保存路径'));
        await pumpUntilSettled(tester);

        final reprobeBtn = find.descendant(
          of: find.byType(CliAndWatcherCard),
          matching: find.text('重新探测'),
        );
        await tester.ensureVisible(reprobeBtn);
        await tester.tap(reprobeBtn);
        await pumpUntilSettled(tester);
        expect(find.textContaining(fakeAgyPath), findsWidgets);

        // 3. Log dynamic dummy secrets, filter/export in LiveLogsCard (F18), and copy redacted diagnostics (F17, F20).
        final ghDummy = '${'gh'}${'p_'}${'a1b2c3d4e5f6' * 3}';
        final skDummy = '${'sk'}-${'z9y8x7w6v5u4' * 2}';
        final gcpDummy = '${'AI'}${'za'}${'SyB9K8L7M6N5O4P3Q2R1' * 2}';
        handle.container.read(appLogServiceProvider).log(
              LogLevel.error,
              LogCategory.sync,
              'Auth leaked $ghDummy and $skDummy plus $gcpDummy',
            );
        await tester.pumpAndSettle();

        final errChip = find.descendant(
          of: find.byType(LiveLogsCard),
          matching: find.text('ERR'),
        );
        await tester.ensureVisible(errChip);
        await tester.tap(errChip);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(LiveLogsCard),
            matching: find.text('同步'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, '搜索日志...'),
          'Auth leaked',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Auth leaked'), findsWidgets);

        final exportedLog = p.join(sandbox.exportsDir, 'settings-logs.log');
        handle.filePicker.nextSaveFile = exportedLog;
        await tester.tap(find.text('导出日志'));
        await pumpUntilSettled(tester);
        expect(File(exportedLog).existsSync(), isTrue);

        final copyDiagBtn = find.text('复制诊断信息');
        await tester.ensureVisible(copyDiagBtn);
        await tester.tap(copyDiagBtn);
        await tester.pumpAndSettle();

        final clipData = await tester.runAsync(
          () => Clipboard.getData('text/plain'),
        );
        final bundle = clipData?.text ?? '';
        expect(bundle, contains('- AGY: healthy'));
        expect(bundle, contains('<REDACTED_GH_TOKEN>'));
        expect(bundle, contains('<REDACTED_API_KEY>'));
        expect(bundle, contains('<REDACTED_GOOGLE_KEY>'));
        expect(bundle, isNot(contains(ghDummy)));
        expect(bundle, isNot(contains(skDummy)));
        expect(bundle, isNot(contains(gcpDummy)));

        // 4. Navigate to OverviewScreen in Dark mode (F2) and launch AGY via CliQuickLauncherBar (F4).
        await tester.tap(find.text(AppTab.overview.label));
        await pumpUntilSettled(tester);
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(find.byType(AgentStatusGrid), findsOneWidget);

        final agyPill = find.descendant(
          of: find.byType(CliQuickLauncherBar),
          matching: find.text('AGY'),
        );
        await tester.tap(agyPill);
        await pumpUntilSettled(tester);

        expect(
          runner.calls.any(
            (call) =>
                call.cwd == p.normalize(sandbox.agentsDir) &&
                call.args.any((String a) => a.contains(fakeAgyPath)),
          ),
          isTrue,
        );
      },
    );
  });
}
