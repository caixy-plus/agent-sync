import 'dart:async';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logs/app_log_service.dart';
import '../../core/system/macos_backup_wake_service.dart';
import '../../core/system/window_tray_coordinator.dart';
import '../../core/watcher/directory_watcher_service.dart';
import '../../core/watcher/launchd_watcher_helper.dart';
import '../../shared/services/desktop_opener.dart';
import '../../shared/services/native_file_picker.dart';

/// Environment resolution contract (must remain `Provider<EnvContext>` for
/// `.overrideWithValue(...)` compatibility in `e2e_app_harness.dart`).
final envContextProvider = Provider<EnvContext>(
  (Ref ref) => EnvContext.fromEnvironment(),
);

/// Coordinator for native window residency and system tray (must remain
/// `Provider<WindowTrayCoordinator>` for `.overrideWithValue(...)`).
final windowTrayCoordinatorProvider = Provider<WindowTrayCoordinator>((Ref ref) {
  final env = ref.watch(envContextProvider);
  return WindowTrayCoordinator(env: env);
});

final processRunnerProvider = Provider<ProcessRunner>(
  (Ref ref) => const DartIoProcessRunner(),
);

final cliEngineAdapterProvider = Provider<CliEngineAdapter>((Ref ref) {
  return CliEngineAdapter(
    env: ref.watch(envContextProvider),
    processRunner: ref.watch(processRunnerProvider),
  );
});

final agentSyncEngineProvider = Provider<AgentSyncEngine>(
  (Ref ref) => ref.watch(cliEngineAdapterProvider),
);

final settingsStoreProvider = Provider<SettingsStore>((Ref ref) {
  return SettingsStore(env: ref.watch(envContextProvider));
});

final appLogServiceProvider = Provider<AppLogService>((Ref ref) {
  final service = AppLogService();
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

final directoryWatcherFactoryProvider = Provider<WatcherEventStreamFactory?>(
  (Ref ref) => null,
);

/// Disabled by default in isolated widget/unit test mode to prevent stray
/// OS FSEvents streams or pending timers during `pumpWidget`.
final directoryWatcherEnabledProvider = Provider<bool>(
  (Ref ref) => !ref.watch(envContextProvider).isIsolatedTestMode,
);

/// Disabled by default in isolated widget/unit test mode so `LogTailer`'s
/// `Timer.periodic` never triggers pending-timer assertions on widget disposal.
final logTailerEnabledProvider = Provider<bool>(
  (Ref ref) => !ref.watch(envContextProvider).isIsolatedTestMode,
);

/// Controls whether `WorkspaceController.build()` schedules `bootstrap()`
/// automatically (always `true` in production; tests may override if needed).
final workspaceAutoBootstrapProvider = Provider<bool>((Ref ref) => true);

final directoryWatcherServiceProvider =
    Provider<DirectoryWatcherService>((Ref ref) {
  var debounceMs = 500;
  try {
    debounceMs = ref.read(settingsStoreProvider).loadSync().watcherDebounceMs;
  } on SettingsStoreException {
    debounceMs = 500;
  }
  final service = DirectoryWatcherService(
    env: ref.watch(envContextProvider),
    engine: ref.watch(agentSyncEngineProvider),
    logService: ref.watch(appLogServiceProvider),
    watcherFactory: ref.watch(directoryWatcherFactoryProvider),
    legacyWatcherLoaded: ref.watch(launchdWatcherHelperProvider).legacyWatcherLoaded,
    debounceDuration: Duration(milliseconds: debounceMs.clamp(100, 10000)),
  );
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

final profileManagerProvider = Provider<ProfileManager>((Ref ref) {
  final manager = ProfileManager(
    env: ref.watch(envContextProvider),
    engine: ref.watch(agentSyncEngineProvider),
    processRunner: ref.watch(processRunnerProvider),
  );
  ref.onDispose(() {
    unawaited(manager.dispose());
  });
  return manager;
});

final diffInspectionServiceProvider = Provider<DiffInspectionService>(
  (Ref ref) => const DiffInspectionService(),
);

final profileGitServiceProvider = Provider<ProfileGitService>((Ref ref) {
  return ProfileGitService(
    env: ref.watch(envContextProvider),
    processRunner: ref.watch(processRunnerProvider),
  );
});

final diffResolutionStoreProvider = Provider<DiffResolutionStore>((Ref ref) {
  return DiffResolutionStore(env: ref.watch(envContextProvider));
});

final gitBackupHelperProvider = Provider<GitBackupHelper>((Ref ref) {
  return GitBackupHelper(
    env: ref.watch(envContextProvider),
    engine: ref.watch(agentSyncEngineProvider),
    processRunner: ref.watch(processRunnerProvider),
  );
});

/// Mutable active profile path holder read by `BackupScheduler` so the
/// scheduler instance avoids cyclic dependencies with `WorkspaceController`.
final activeAgentsDirHolderProvider = Provider<ValueNotifier<String?>>((Ref ref) {
  final holder = ValueNotifier<String?>(null);
  ref.onDispose(holder.dispose);
  return holder;
});

final backupSchedulerProvider = Provider<BackupScheduler>((Ref ref) {
  final holder = ref.watch(activeAgentsDirHolderProvider);
  final env = ref.watch(envContextProvider);
  final scheduler = BackupScheduler(
    env: env,
    configureWakeService: MacosBackupWakeService(env).configure,
    engine: ref.watch(agentSyncEngineProvider),
    gitHelper: ref.watch(gitBackupHelperProvider),
    activeAgentsDirProvider: () async => holder.value,
  );
  ref.onDispose(() {
    unawaited(scheduler.dispose());
  });
  return scheduler;
});

final localArchiveExporterProvider = Provider<LocalArchiveExporter>((Ref ref) {
  return LocalArchiveExporter(env: ref.watch(envContextProvider));
});

final agentCliLauncherProvider = Provider<AgentCliLauncher>((Ref ref) {
  return AgentCliLauncher(
    env: ref.watch(envContextProvider),
    processRunner: ref.watch(processRunnerProvider),
    settingsStore: ref.watch(settingsStoreProvider),
  );
});

final skillsExcludeParserProvider = Provider<SkillsExcludeParser>(
  (Ref ref) => const SkillsExcludeParser(),
);

final frontmatterParserProvider = Provider<FrontmatterParser>(
  (Ref ref) => const FrontmatterParser(),
);

final budgetCalculatorProvider = Provider<BudgetCalculator>(
  (Ref ref) => const BudgetCalculator(),
);

final agentTargetParserProvider = Provider<AgentTargetParser>(
  (Ref ref) => const AgentTargetParser(),
);

final nativeFilePickerProvider = Provider<NativeFilePicker>((Ref ref) {
  return ProcessNativeFilePicker(runner: ref.watch(processRunnerProvider));
});

final desktopOpenerProvider = Provider<DesktopOpener>((Ref ref) {
  return ProcessDesktopOpener(
    launcher: ref.watch(agentCliLauncherProvider),
    runner: ref.watch(processRunnerProvider),
    env: ref.watch(envContextProvider),
  );
});

final agentHandoffPromptBuilderProvider = Provider<AgentHandoffPromptBuilder>(
  (Ref ref) => const AgentHandoffPromptBuilder(),
);

final launchdWatcherHelperProvider = Provider<LaunchdWatcherHelper>((Ref ref) {
  return LaunchdWatcherHelper(
    env: ref.watch(envContextProvider),
    processRunner: ref.watch(processRunnerProvider),
  );
});
