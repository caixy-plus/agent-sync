import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'test_harness.dart';

class FakeWindowBridge implements WindowBridge {
  final List<String> calls = <String>[];
  Size? lastSize;
  Size? lastMinimumSize;
  String? lastTitle;
  bool? lastPreventClose;
  bool? lastSkipTaskbar;
  WindowListener? listener;

  @override
  Future<void> ensureInitialized() async => calls.add('ensureInitialized');

  @override
  Future<void> waitUntilReadyToShow(
    WindowOptions options,
    VoidCallback callback,
  ) async {
    calls.add('waitUntilReadyToShow');
    callback();
  }

  @override
  Future<void> setSize(Size size) async {
    lastSize = size;
    calls.add('setSize');
  }

  @override
  Future<void> setMinimumSize(Size size) async {
    lastMinimumSize = size;
    calls.add('setMinimumSize');
  }

  @override
  Future<void> center() async => calls.add('center');

  @override
  Future<void> setTitle(String title) async {
    lastTitle = title;
    calls.add('setTitle');
  }

  @override
  Future<void> setPreventClose(bool isPreventClose) async {
    lastPreventClose = isPreventClose;
    calls.add('setPreventClose:$isPreventClose');
  }

  @override
  Future<void> show({bool inactive = false}) async => calls.add('show');

  @override
  Future<void> hide() async => calls.add('hide');

  @override
  Future<void> focus() async => calls.add('focus');

  @override
  Future<void> destroy() async => calls.add('destroy');

  @override
  Future<void> setSkipTaskbar(bool isSkipTaskbar) async {
    lastSkipTaskbar = isSkipTaskbar;
    calls.add('setSkipTaskbar:$isSkipTaskbar');
  }

  @override
  void addListener(WindowListener listener) {
    this.listener = listener;
  }

  @override
  void removeListener(WindowListener listener) {
    if (this.listener == listener) this.listener = null;
  }
}

class FakeTrayBridge implements TrayBridge {
  final List<String> calls = <String>[];
  String? lastIconPath;
  bool? lastIsTemplate;
  String? lastTooltip;
  Menu? lastMenu;
  TrayListener? listener;

  @override
  Future<void> setIcon(
    String iconPath, {
    bool isTemplate = false,
    int iconSize = 18,
  }) async {
    lastIconPath = iconPath;
    lastIsTemplate = isTemplate;
    calls.add('setIcon:$iconPath:$isTemplate');
  }

  @override
  Future<void> setToolTip(String toolTip) async {
    lastTooltip = toolTip;
    calls.add('setToolTip');
  }

  @override
  Future<void> setContextMenu(Menu menu) async {
    lastMenu = menu;
    calls.add('setContextMenu');
  }

  @override
  Future<void> popUpContextMenu() async => calls.add('popUpContextMenu');

  @override
  Future<void> destroy() async => calls.add('destroy');

  @override
  void addListener(TrayListener listener) {
    this.listener = listener;
  }

  @override
  void removeListener(TrayListener listener) {
    if (this.listener == listener) this.listener = null;
  }
}

class FakeAutoLaunchBridge implements AutoLaunchBridge {
  final List<String> calls = <String>[];
  bool enabledState = false;

  @override
  void setup({
    required String appName,
    required String appPath,
    List<String> args = const <String>[],
  }) {
    calls.add('setup:$appName:${args.join(',')}');
  }

  @override
  Future<bool> isEnabled() async {
    calls.add('isEnabled');
    return enabledState;
  }

  @override
  Future<bool> enable() async {
    enabledState = true;
    calls.add('enable');
    return true;
  }

  @override
  Future<bool> disable() async {
    enabledState = false;
    calls.add('disable');
    return true;
  }
}

/// Models `AppAutoLauncherImplWindows`, where `isEnabled()` compares the
/// Registry value against the args passed to the most recent `setup()` call.
class _WindowsStyleAutoLaunchBridge implements AutoLaunchBridge {
  List<String> _setupArgs = const <String>[];
  List<String>? registeredArgs;

  @override
  void setup({
    required String appName,
    required String appPath,
    List<String> args = const <String>[],
  }) {
    _setupArgs = List<String>.unmodifiable(args);
  }

  @override
  Future<bool> isEnabled() async {
    if (registeredArgs == null) return false;
    if (registeredArgs!.length != _setupArgs.length) return false;
    for (var i = 0; i < _setupArgs.length; i++) {
      if (registeredArgs![i] != _setupArgs[i]) return false;
    }
    return true;
  }

  @override
  Future<bool> enable() async {
    registeredArgs = List<String>.unmodifiable(_setupArgs);
    return true;
  }

  @override
  Future<bool> disable() async {
    registeredArgs = null;
    return true;
  }
}

EnvContext _testEnv({required bool isolated}) => EnvContext.fromEnvironment(
      environment: <String, String>{
        'HOME': '/sandbox/test-home',
        'AGENTS_DIR': '/sandbox/test-home/.agent-config',
        'AGENT_SYNC_DESKTOP_STATE_DIR': '/sandbox/test-state',
        'AGENT_SYNC_TOOL_DIR': '/sandbox/test-tool',
      },
      isIsolatedTestModeOverride: isolated,
      isWindowsOverride: false,
    );

void main() {
  group('WindowTrayCoordinator', () {
    test('normal boot sizes window 980x660, shows & focuses, and sets macOS tiff tray icon', () async {
      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final auto = FakeAutoLaunchBridge();

      final coordinator = WindowTrayCoordinator(
        env: _testEnv(isolated: true),
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: auto,
        isMacOSOverride: true,
      );

      await coordinator.initialize(startHidden: false);

      expect(win.lastSize, AppMetrics.defaultWindowSize);
      expect(win.lastMinimumSize, AppMetrics.minWindowSize);
      expect(win.lastTitle, 'Agent Sync');
      expect(win.lastPreventClose, isTrue);
      expect(win.lastSkipTaskbar, isFalse);
      expect(win.calls, containsAllInOrder(<String>['show', 'focus']));
      expect(win.calls, isNot(contains('hide')));

      expect(tray.lastIconPath, 'assets/icons/tray_healthy.pdf');
      expect(tray.lastIsTemplate, isTrue);
      expect(tray.lastMenu?.items?.length, greaterThanOrEqualTo(5));
      expect(auto.calls, isEmpty);
    });

    test('--hidden boot hides window and sets skipTaskbar without calling show', () async {
      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final auto = FakeAutoLaunchBridge();

      final coordinator = WindowTrayCoordinator(
        env: _testEnv(isolated: true),
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: auto,
        isMacOSOverride: true,
      );

      await coordinator.initialize(startHidden: true);

      expect(win.lastSkipTaskbar, isTrue);
      expect(win.calls, contains('hide'));
      expect(win.calls, isNot(contains('show')));
    });

    test('onWindowClose hides to tray when minimizeToTrayOnClose=true and restores via showMainWindow', () async {
      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final auto = FakeAutoLaunchBridge();

      final coordinator = WindowTrayCoordinator(
        env: _testEnv(isolated: true),
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: auto,
        isMacOSOverride: true,
      );

      await coordinator.initialize(startHidden: false, minimizeToTrayOnClose: true);
      win.calls.clear();

      coordinator.onWindowClose();
      await Future<void>.delayed(Duration.zero);

      expect(win.calls, containsAllInOrder(<String>['hide', 'setSkipTaskbar:true']));
      expect(win.calls, isNot(contains('destroy')));

      win.calls.clear();
      await coordinator.showMainWindow();
      expect(win.calls, containsAllInOrder(<String>['setSkipTaskbar:false', 'show', 'focus']));
    });

    test('Windows platform uses .ico tray icons and left-click restores window', () async {
      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final auto = FakeAutoLaunchBridge();

      final coordinator = WindowTrayCoordinator(
        env: _testEnv(isolated: true),
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: auto,
        isMacOSOverride: false,
      );

      await coordinator.initialize(startHidden: true);
      expect(tray.lastIconPath, 'assets/icons/tray_healthy.ico');
      expect(tray.lastIsTemplate, isFalse);

      await coordinator.updateTrayState(
        status: TrayHealthStatus.warning,
        summary: '2 新技能 · 1 Diff',
      );
      expect(tray.lastIconPath, 'assets/icons/tray_warning.ico');
      expect(tray.lastTooltip, contains('2 新技能 · 1 Diff'));

      win.calls.clear();
      coordinator.onTrayIconMouseDown();
      await Future<void>.delayed(Duration.zero);
      expect(win.calls, containsAllInOrder(<String>['show', 'focus']));
    });

    test('gates LaunchAtStartup strictly in isolated test mode vs non-isolated mode', () async {
      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final autoIsolated = FakeAutoLaunchBridge();

      final isolatedCoord = WindowTrayCoordinator(
        env: _testEnv(isolated: true),
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: autoIsolated,
        isMacOSOverride: true,
      );
      await isolatedCoord.initialize(startHidden: false);
      expect(await isolatedCoord.setLaunchAtStartup(true), isFalse);
      expect(await isolatedCoord.isLaunchAtStartupEnabled(), isFalse);
      expect(autoIsolated.calls, isEmpty);

      final autoLive = FakeAutoLaunchBridge();
      final liveCoord = WindowTrayCoordinator(
        env: _testEnv(isolated: false),
        windowBridge: FakeWindowBridge(),
        trayBridge: FakeTrayBridge(),
        autoLaunchBridge: autoLive,
        isMacOSOverride: true,
      );
      await liveCoord.initialize(startHidden: false);
      expect(autoLive.calls, contains('setup:Agent Sync:--hidden'));
      expect(await liveCoord.setLaunchAtStartup(true), isTrue);
      expect(autoLive.calls, contains('enable'));
      expect(await liveCoord.isLaunchAtStartupEnabled(), isTrue);
    });

    test('setStartHiddenInTray checks isEnabled before setup so Windows-style Registry comparison re-enables with updated args', () async {
      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final winAuto = _WindowsStyleAutoLaunchBridge();

      final coord = WindowTrayCoordinator(
        env: _testEnv(isolated: false),
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: winAuto,
        isMacOSOverride: false,
      );
      await coord.initialize(startHidden: false, startHiddenInTray: true);
      expect(await coord.setLaunchAtStartup(true), isTrue);
      expect(winAuto.registeredArgs, <String>['--hidden']);

      await coord.setStartHiddenInTray(false);
      expect(winAuto.registeredArgs, isEmpty);
      expect(await coord.isLaunchAtStartupEnabled(), isTrue);

      await coord.setStartHiddenInTray(true);
      expect(winAuto.registeredArgs, <String>['--hidden']);
      expect(await coord.isLaunchAtStartupEnabled(), isTrue);
    });

    testWidgets('AgentSyncApp pumps cleanly in Light & Dark modes without native plugins', (
      WidgetTester tester,
    ) async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: false);
      addTearDown(sandbox.dispose);

      await tester.pumpWidget(sandbox.buildApp(themeMode: ThemeMode.light));
      await tester.pump();
      expect(find.text('欢迎使用 agent-sync'), findsOneWidget);
      expect(find.widgetWithText(TextField, sandbox.defaultAgentsDir), findsOneWidget);

      await tester.pumpWidget(sandbox.buildApp(themeMode: ThemeMode.dark));
      await tester.pump();
      expect(find.text('agent-sync'), findsOneWidget);
      expect(find.text('欢迎使用 agent-sync'), findsOneWidget);
    });

    test('M5 dynamic TrayMenuSnapshot builds submenus, checkboxes, conditional diff/backup items, and dispatches TrayActionDelegate', () async {
      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final auto = FakeAutoLaunchBridge();

      final coordinator = WindowTrayCoordinator(
        env: _testEnv(isolated: false),
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: auto,
        isMacOSOverride: true,
      );
      await coordinator.initialize(startHidden: true);

      String? switchedId;
      AgentKind? launchedCli;
      var openDiffCalls = 0;
      var backupCalls = 0;
      var exportCalls = 0;
      bool? watcherToggled;
      bool? autoLaunchToggled;
      var openDirCalls = 0;

      coordinator.bindDelegate(
        TrayActionDelegate(
          onOpenDiffRequested: () => openDiffCalls++,
          onSwitchProfileRequested: (String id) => switchedId = id,
          onLaunchCliRequested: (AgentKind agent) => launchedCli = agent,
          onBackupNowRequested: () => backupCalls++,
          onExportZipRequested: () => exportCalls++,
          onToggleWatcherRequested: (bool v) => watcherToggled = v,
          onToggleAutoLaunchRequested: (bool v) => autoLaunchToggled = v,
          onOpenActiveDirRequested: () => openDirCalls++,
        ),
      );

      await coordinator.updateTraySnapshot(
        const TrayMenuSnapshot(
          status: TrayHealthStatus.warning,
          summary: 'work (feat/m5) · 待处理',
          profiles: <TrayProfileItem>[
            TrayProfileItem(
              id: 'p1',
              name: 'default',
              isActive: false,
              branch: 'main',
            ),
            TrayProfileItem(
              id: 'p2',
              name: 'work',
              isActive: true,
              branch: 'feat/m5',
            ),
          ],
          diffCount: 3,
          hasGitRemote: true,
          isWatcherRunning: true,
          isLaunchAtStartup: false,
          availableAgents: <AgentKind>{AgentKind.agy, AgentKind.claude},
        ),
      );

      MenuItem? findByKey(String key) {
        for (final item in tray.lastMenu?.items ?? const <MenuItem>[]) {
          if (item.key == key) return item;
          for (final sub in item.submenu?.items ?? const <MenuItem>[]) {
            if (sub.key == key) return sub;
          }
        }
        return null;
      }

      expect(findByKey('open_diff')?.label, contains('3'));
      expect(findByKey('switch_profile:p1')?.label, contains('default (main)'));
      expect(findByKey('switch_profile:p2')?.label, contains('✓ work'));
      expect(findByKey('backup_now'), isNotNull);
      expect(findByKey('export_zip'), isNotNull);
      expect(findByKey('toggle_watcher')?.checked, isTrue);
      expect(findByKey('toggle_auto_launch')?.checked, isFalse);

      coordinator.onTrayMenuItemClick(findByKey('open_diff')!);
      coordinator.onTrayMenuItemClick(findByKey('switch_profile:p1')!);
      coordinator.onTrayMenuItemClick(findByKey('launch_cli:claude')!);
      coordinator.onTrayMenuItemClick(findByKey('backup_now')!);
      coordinator.onTrayMenuItemClick(findByKey('export_zip')!);
      coordinator.onTrayMenuItemClick(findByKey('toggle_watcher')!);
      coordinator.onTrayMenuItemClick(findByKey('toggle_auto_launch')!);
      coordinator.onTrayMenuItemClick(findByKey('open_active_dir')!);
      await Future<void>.delayed(Duration.zero);

      expect(openDiffCalls, 1);
      expect(switchedId, 'p1');
      expect(launchedCli, AgentKind.claude);
      expect(backupCalls, 1);
      expect(exportCalls, 1);
      expect(watcherToggled, isFalse);
      expect(autoLaunchToggled, isTrue);
      expect(openDirCalls, 1);
    });

    testWidgets(
      'regression (Bug 3): rapid repeated switch_profile tray clicks while Skills Matrix is dirty show only one UnsavedChangesDialog',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        final secondProfileDir = p.join(sandbox.tempRoot.path, 'second-profile');
        seedCanonicalDir(secondProfileDir);

        final win = FakeWindowBridge();
        final tray = FakeTrayBridge();
        final auto = FakeAutoLaunchBridge();
        final coordinator = WindowTrayCoordinator(
          env: sandbox.env,
          windowBridge: win,
          trayBridge: tray,
          autoLaunchBridge: auto,
          isMacOSOverride: true,
        );
        await coordinator.initialize(startHidden: false);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(trayCoordinatorOverride: coordinator),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(AgentSyncApp)),
        );
        final second = await container
            .read(profileManagerProvider)
            .registerExistingProfile(
              name: 'second',
              path: secondProfileDir,
              setActive: false,
            );
        await container
            .read(workspaceControllerProvider.notifier)
            .refreshSnapshotOnly();
        await tester.pumpAndSettle();

        container.read(unsavedChangesGuardProvider.notifier).update(
              dirtyCount: 1,
              onSaveAndSync: () async => true,
              onDiscard: () {},
            );

        // Fire two consecutive tray switch clicks before the dialog resolves
        coordinator.onTrayMenuItemClick(
          MenuItem(key: 'switch_profile:${second.id}'),
        );
        coordinator.onTrayMenuItemClick(
          MenuItem(key: 'switch_profile:${second.id}'),
        );
        await tester.pumpAndSettle();

        expect(find.text('有未同步的 Skills 排除修改'), findsOneWidget);

        // Dismiss dialog, then verify a subsequent click works again
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(find.text('有未同步的 Skills 排除修改'), findsNothing);

        coordinator.onTrayMenuItemClick(
          MenuItem(key: 'switch_profile:${second.id}'),
        );
        await tester.pumpAndSettle();
        expect(find.text('有未同步的 Skills 排除修改'), findsOneWidget);

        await tester.tap(find.text('放弃修改'));
        await tester.pumpAndSettle();
        expect(
          container.read(workspaceControllerProvider).activeProfile?.id,
          second.id,
        );
      },
    );
  });
}
