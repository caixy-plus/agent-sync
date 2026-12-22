import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core_providers.dart';
import 'workspace_providers.dart';

/// Single home for `DesktopSettings` persistence and OS-bridge coordination
/// (`launchAtStartup`, `minimizeToTrayOnClose`, theme, terminal, CLI overrides,
/// and watcher debounce).
class SettingsController extends Notifier<DesktopSettings> {
  @override
  DesktopSettings build() {
    final store = ref.watch(settingsStoreProvider);
    try {
      return store.loadSync();
    } on SettingsStoreException {
      return const DesktopSettings();
    }
  }

  Future<void> saveSettings(DesktopSettings next) async {
    final store = ref.read(settingsStoreProvider);
    await store.save(next);
    if (!ref.mounted) return;
    state = next;
  }

  Future<void> updateThemePreference(AppThemePreference preference) async {
    await saveSettings(state.copyWith(themePreference: preference));
  }

  /// Coordinates login auto-start via `WindowTrayCoordinator`.
  /// In isolated test mode (`EnvContext.isIsolatedTestMode == true`), returns
  /// `false` without mutating host `LaunchAgents` or Windows Registry.
  Future<bool> updateLaunchAtStartup(bool enabled) async {
    final env = ref.read(envContextProvider);
    final coordinator = ref.read(windowTrayCoordinatorProvider);
    if (env.isIsolatedTestMode) {
      return false;
    }
    final applied = await coordinator.setLaunchAtStartup(enabled);
    if (!ref.mounted) return applied;
    final persistedValue = enabled ? applied : !applied && state.launchAtStartup;
    if (applied || !enabled) {
      await saveSettings(
        state.copyWith(launchAtStartup: enabled ? applied : persistedValue),
      );
    }
    return applied;
  }

  Future<void> updateStartHiddenInTray(bool startHidden) async {
    await saveSettings(state.copyWith(startHiddenInTray: startHidden));
    if (!ref.mounted) return;
    final coordinator = ref.read(windowTrayCoordinatorProvider);
    if (coordinator.isInitialized) {
      await coordinator.setStartHiddenInTray(startHidden);
    }
  }

  Future<void> updateMinimizeToTrayOnClose(bool minimize) async {
    final coordinator = ref.read(windowTrayCoordinatorProvider);
    if (coordinator.isInitialized) {
      await coordinator.setMinimizeToTrayOnClose(minimize);
      if (!ref.mounted) return;
    }
    await saveSettings(state.copyWith(minimizeToTrayOnClose: minimize));
  }

  Future<void> updateDefaultTerminal(TerminalKind terminal) async {
    await saveSettings(state.copyWith(defaultTerminal: terminal));
  }

  Future<void> updateWatcherDebounceMs(int debounceMs) async {
    final clamped = debounceMs.clamp(100, 10000);
    await saveSettings(state.copyWith(watcherDebounceMs: clamped));
    if (!ref.mounted) return;
    ref
        .read(directoryWatcherServiceProvider)
        .updateDebounceDuration(Duration(milliseconds: clamped));
  }

  Future<void> updateCliOverride(AgentKind agent, String? customPath) async {
    final nextOverrides = Map<String, String>.from(state.cliOverrides);
    final trimmed = customPath?.trim() ?? '';
    if (trimmed.isEmpty) {
      nextOverrides.remove(agent.cliCommand);
    } else {
      nextOverrides[agent.cliCommand] = trimmed;
    }
    await saveSettings(
      state.copyWith(
        cliOverrides: Map<String, String>.unmodifiable(nextOverrides),
      ),
    );
    if (!ref.mounted) return;
    await ref.read(workspaceControllerProvider.notifier).refreshSnapshotOnly();
  }
}

final settingsControllerProvider =
    NotifierProvider<SettingsController, DesktopSettings>(
  SettingsController.new,
);

/// Kept as `Provider<ThemeMode>` for `.overrideWithValue(...)` compatibility in
/// `desktop/test/e2e/helpers/e2e_app_harness.dart` and widget tests.
final themeModeProvider = Provider<ThemeMode>((Ref ref) {
  final pref = ref.watch(settingsControllerProvider).themePreference;
  return switch (pref) {
    AppThemePreference.light => ThemeMode.light,
    AppThemePreference.dark => ThemeMode.dark,
    AppThemePreference.system => ThemeMode.system,
  };
});
