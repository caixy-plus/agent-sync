import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:windows_single_instance/windows_single_instance.dart';

import 'app/app.dart';
import 'app/theme/window_theme.dart';
import 'app/providers/tray_sync_bridge.dart';
import 'core/system/window_tray_coordinator.dart';

DesktopSettings _loadSettingsSafe(EnvContext env) {
  try {
    return SettingsStore(env: env).loadSync();
  } on SettingsStoreException {
    return const DesktopSettings();
  }
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final env = EnvContext.fromEnvironment();
  final bridge = TrayActionBridge();
  final coordinator = WindowTrayCoordinator(
    env: env,
    onSyncRequested: () => bridge.onSyncRequested?.call(),
    onDoctorRequested: () => bridge.onDoctorRequested?.call(),
    onBeforeQuit: () => bridge.onBeforeQuit?.call(),
  );
  var pendingSecondWindowShow = false;
  if (Platform.isWindows && !env.isIsolatedTestMode) {
    await WindowsSingleInstance.ensureSingleInstance(
      args,
      'com_agentsync_desktop_single_instance',
      bringWindowToFront: false,
      onSecondWindow: (List<String> newArgs) {
        if (!newArgs.contains('--hidden')) {
          if (coordinator.isInitialized) {
            coordinator.showMainWindow();
          } else {
            pendingSecondWindowShow = true;
          }
        }
      },
    );
  }

  final settings = _loadSettingsSafe(env);
  await applyWindowTheme(
    ThemeMode.values.byName(settings.themePreference.name),
    WidgetsBinding.instance.platformDispatcher.platformBrightness,
  );
  await coordinator.initialize(
    startHidden: args.contains('--hidden'),
    minimizeToTrayOnClose: settings.minimizeToTrayOnClose,
    startHiddenInTray: settings.startHiddenInTray,
  );
  if (pendingSecondWindowShow) {
    await coordinator.showMainWindow();
  }

  runApp(
    ProviderScope(
      overrides: [
        envContextProvider.overrideWithValue(env),
        windowTrayCoordinatorProvider.overrideWithValue(coordinator),
      ],
      child: AgentSyncApp(trayActionBridge: bridge),
    ),
  );
}
