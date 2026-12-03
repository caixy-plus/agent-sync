import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/tray_sync_bridge.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/core/watcher/directory_watcher_service.dart';
import 'package:agent_sync_desktop/features/backup/backup_controller.dart';
import 'package:agent_sync_desktop/features/diff/diff_controller.dart';
import 'package:agent_sync_desktop/features/profiles/profiles_controller.dart';
import 'package:agent_sync_desktop/features/settings/settings_view_controller.dart';
import 'package:agent_sync_desktop/features/skills/skills_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'e2e_test_doubles.dart';
import 'isolated_sandbox.dart';

/// Test double for [WindowBridge] recording all window lifecycle calls without
/// invoking native desktop window channels.
class FakeWindowBridge implements WindowBridge {
  final List<String> calls = <String>[];
  Size? lastSize;
  Size? lastMinimumSize;
  String? lastTitle;
  bool? lastPreventClose;
  bool? lastSkipTaskbar;
  bool isVisible = false;
  bool isFocused = false;
  bool isDestroyed = false;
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
    calls.add('setSize:${size.width.toInt()}x${size.height.toInt()}');
  }

  @override
  Future<void> setMinimumSize(Size size) async {
    lastMinimumSize = size;
    calls.add('setMinimumSize:${size.width.toInt()}x${size.height.toInt()}');
  }

  @override
  Future<void> center() async => calls.add('center');

  @override
  Future<void> setTitle(String title) async {
    lastTitle = title;
    calls.add('setTitle:$title');
  }

  @override
  Future<void> setPreventClose(bool isPreventClose) async {
    lastPreventClose = isPreventClose;
    calls.add('setPreventClose:$isPreventClose');
  }

  @override
  Future<void> show({bool inactive = false}) async {
    isVisible = true;
    calls.add('show');
  }

  @override
  Future<void> hide() async {
    isVisible = false;
    isFocused = false;
    calls.add('hide');
  }

  @override
  Future<void> focus() async {
    isFocused = true;
    calls.add('focus');
  }

  @override
  Future<void> destroy() async {
    isVisible = false;
    isFocused = false;
    isDestroyed = true;
    calls.add('destroy');
  }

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
    if (this.listener == listener) {
      this.listener = null;
    }
  }
}

/// Test double for [TrayBridge] recording tray icon, tooltip, and dynamic menu
/// updates without invoking native OS tray channels.
class FakeTrayBridge implements TrayBridge {
  final List<String> calls = <String>[];
  String? lastIconPath;
  bool? lastIsTemplate;
  int? lastIconSize;
  String? lastTooltip;
  Menu? lastMenu;
  bool isDestroyed = false;
  TrayListener? listener;

  MenuItem? findMenuItem(String key) {
    final items = lastMenu?.items;
    if (items == null) {
      return null;
    }
    for (final item in items) {
      if (item.key == key) {
        return item;
      }
      final subItems = item.submenu?.items;
      if (subItems != null) {
        for (final subItem in subItems) {
          if (subItem.key == key) {
            return subItem;
          }
        }
      }
    }
    return null;
  }

  @override
  Future<void> setIcon(
    String iconPath, {
    bool isTemplate = false,
    int iconSize = 18,
  }) async {
    lastIconPath = iconPath;
    lastIsTemplate = isTemplate;
    lastIconSize = iconSize;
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
  Future<void> destroy() async {
    isDestroyed = true;
    calls.add('destroy');
  }

  @override
  void addListener(TrayListener listener) {
    this.listener = listener;
  }

  @override
  void removeListener(TrayListener listener) {
    if (this.listener == listener) {
      this.listener = null;
    }
  }
}

/// Test double for [AutoLaunchBridge] ensuring zero writes to host login items.
class FakeAutoLaunchBridge implements AutoLaunchBridge {
  final List<String> calls = <String>[];
  bool enabledState = false;
  String? lastAppName;
  String? lastAppPath;
  List<String> lastArgs = const <String>[];

  @override
  void setup({
    required String appName,
    required String appPath,
    List<String> args = const <String>[],
  }) {
    lastAppName = appName;
    lastAppPath = appPath;
    lastArgs = List<String>.unmodifiable(args);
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

/// Handle returned by [pumpAgentSyncApp] exposing injected sandbox, coordinator,
/// Riverpod [container], and OS/test doubles for interactive E2E assertions.
class E2EAppHandle {
  const E2EAppHandle({
    required this.sandbox,
    required this.coordinator,
    required this.windowBridge,
    required this.trayBridge,
    required this.autoLaunchBridge,
    required this.container,
    required this.filePicker,
    required this.desktopOpener,
    required this.processRunner,
    required this.cliLauncher,
  });

  final IsolatedSandbox sandbox;
  final WindowTrayCoordinator coordinator;
  final FakeWindowBridge windowBridge;
  final FakeTrayBridge trayBridge;
  final FakeAutoLaunchBridge autoLaunchBridge;
  final ProviderContainer container;
  final E2EStubNativeFilePicker filePicker;
  final E2EStubDesktopOpener desktopOpener;
  final ProcessRunner processRunner;
  final AgentCliLauncher cliLauncher;

  EnvContext get env => sandbox.envContext;
}

class _InitialTabNotifier extends NavigationNotifier {
  _InitialTabNotifier(this.initial);

  final AppTab initial;

  @override
  AppTab build() => initial;
}

class _InitialSkillsSubTabNotifier extends SkillsSubTabNotifier {
  _InitialSkillsSubTabNotifier(this.initial);

  final int initial;

  @override
  int build() => initial;
}

/// Pumps frames and advances real-async microtasks/I/O until `WorkspaceController`
/// finishes loading and animations settle.
Future<void> pumpUntilSettled(
  WidgetTester tester, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  await tester.pump();

  while (DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 20));

    final appFinder = find.byType(AgentSyncApp);
    if (appFinder.evaluate().isEmpty) {
      break;
    }
    final container = ProviderScope.containerOf(tester.element(appFinder));
    final snap = container.read(workspaceControllerProvider);
    final loadingIndicatorPresent =
        find.text('正在加载 agent-sync 配置...').evaluate().isNotEmpty;
    final hasSpinner =
        find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
    final settingsBusy = container.exists(settingsViewControllerProvider) &&
        (container.read(settingsViewControllerProvider).isProbingClis ||
            container.read(settingsViewControllerProvider).isWatchMutating);
    final diffBusy = container.exists(diffControllerProvider) &&
        container.read(diffControllerProvider).isRescanning;
    final backupState = container.exists(backupControllerProvider)
        ? container.read(backupControllerProvider)
        : null;
    final backupBusy = backupState != null &&
        (backupState.isLoadingPreview ||
            backupState.isPushing ||
            backupState.isRunningSchedule ||
            backupState.isExporting ||
            backupState.isImporting);
    final profilesBusy = container.exists(profilesControllerProvider) &&
        container.read(profilesControllerProvider).isBusy;
    final skillsBusy = container.exists(skillsControllerProvider) &&
        container.read(skillsControllerProvider).isSaving;

    if (!snap.isInitialLoading &&
        !snap.isRefreshing &&
        !snap.isSyncing &&
        !snap.isMutatingProfile &&
        !snap.isDoctorRunning &&
        !profilesBusy &&
        !skillsBusy &&
        !loadingIndicatorPresent &&
        !settingsBusy &&
        !diffBusy &&
        !backupBusy &&
        !hasSpinner) {
      break;
    }
  }
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 3),
  );
}

/// Pumps [AgentSyncApp] inside an isolated [ProviderScope] bound to [sandbox].
///
/// Pass `themeMode: null` to allow [SettingsController] to drive [MaterialApp.themeMode]
/// dynamically in theme-switching tests.
Future<E2EAppHandle> pumpAgentSyncApp(
  WidgetTester tester, {
  required IsolatedSandbox sandbox,
  EnvContext? envContext,
  ThemeMode? themeMode = ThemeMode.light,
  Size windowSize = AppMetrics.defaultWindowSize,
  AppTab? initialTab,
  int? initialSkillsSubTab,
  WindowTrayCoordinator? coordinator,
  FakeWindowBridge? windowBridge,
  FakeTrayBridge? trayBridge,
  FakeAutoLaunchBridge? autoLaunchBridge,
  AgentCliLauncher? cliLauncher,
  ProcessRunner? processRunner,
  E2EStubNativeFilePicker? filePicker,
  E2EStubDesktopOpener? desktopOpener,
  bool? logTailerEnabled,
  WatcherEventStreamFactory? watcherFactory,
  bool? directoryWatcherEnabled,
  TrayActionBridge? trayActionBridge,
  List<Override> extraOverrides = const <Override>[],
  bool settle = true,
}) async {
  tester.view.physicalSize = windowSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  final win = windowBridge ?? FakeWindowBridge();
  final tray = trayBridge ?? FakeTrayBridge();
  final auto = autoLaunchBridge ?? FakeAutoLaunchBridge();
  final picker = filePicker ?? E2EStubNativeFilePicker();
  final opener = desktopOpener ?? E2EStubDesktopOpener();
  final runner = processRunner ?? E2ESyncProcessRunner();
  final launcher = cliLauncher ??
      createSandboxCliLauncher(sandbox, processRunner: runner);

  final effectiveEnv = envContext ?? sandbox.envContext;
  final effectiveCoordinator = coordinator ??
      WindowTrayCoordinator(
        env: effectiveEnv,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: auto,
      );

  if (coordinator == null && !effectiveCoordinator.isInitialized) {
    await effectiveCoordinator.initialize(startHidden: false);
  }

  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        envContextProvider.overrideWithValue(effectiveEnv),
        if (themeMode != null) themeModeProvider.overrideWithValue(themeMode),
        windowTrayCoordinatorProvider.overrideWithValue(effectiveCoordinator),
        processRunnerProvider.overrideWithValue(runner),
        agentCliLauncherProvider.overrideWithValue(launcher),
        nativeFilePickerProvider.overrideWithValue(picker),
        desktopOpenerProvider.overrideWithValue(opener),
        if (initialTab != null)
          navigationProvider.overrideWith(() => _InitialTabNotifier(initialTab)),
        if (initialSkillsSubTab != null)
          skillsSubTabProvider.overrideWith(
            () => _InitialSkillsSubTabNotifier(initialSkillsSubTab),
          ),
        if (logTailerEnabled != null)
          logTailerEnabledProvider.overrideWithValue(logTailerEnabled),
        if (watcherFactory != null)
          directoryWatcherFactoryProvider.overrideWithValue(watcherFactory),
        if (directoryWatcherEnabled != null)
          directoryWatcherEnabledProvider.overrideWithValue(
            directoryWatcherEnabled,
          ),
        ...extraOverrides,
      ],
      child: AgentSyncApp(trayActionBridge: trayActionBridge),
    ),
  );

  if (settle) {
    await pumpUntilSettled(tester);
  } else {
    await tester.pump();
  }

  final container = ProviderScope.containerOf(
    tester.element(find.byType(AgentSyncApp)),
  );

  return E2EAppHandle(
    sandbox: sandbox,
    coordinator: effectiveCoordinator,
    windowBridge: win,
    trayBridge: tray,
    autoLaunchBridge: auto,
    container: container,
    filePicker: picker,
    desktopOpener: opener,
    processRunner: runner,
    cliLauncher: launcher,
  );
}
