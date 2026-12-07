import 'engine_models.dart';
import 'enums.dart';

/// Probe result for a single AI CLI binary (`agy`, `claude`, `opencode`, `codex`, `cursor`).
class CliProbeStatus {
  const CliProbeStatus({
    required this.agent,
    required this.command,
    required this.isAvailable,
    this.resolvedPath,
    this.isCustomOverride = false,
    this.overridePath,
    this.overrideError,
    this.version,
  });

  final AgentKind agent;
  final String command;
  final bool isAvailable;
  final String? resolvedPath;
  final bool isCustomOverride;
  final String? overridePath;
  final String? overrideError;
  final String? version;
}

/// Desktop preferences persisted strictly under `<appDataDir>/settings.json`.
class DesktopSettings {
  const DesktopSettings({
    this.launchAtStartup = false,
    this.startHiddenInTray = true,
    this.minimizeToTrayOnClose = true,
    this.themePreference = AppThemePreference.system,
    this.defaultTerminal = TerminalKind.system,
    this.cliOverrides = const <String, String>{},
    this.watcherDebounceMs = 500,
  });

  final bool launchAtStartup;
  final bool startHiddenInTray;
  final bool minimizeToTrayOnClose;
  final AppThemePreference themePreference;
  final TerminalKind defaultTerminal;
  final Map<String, String> cliOverrides;
  final int watcherDebounceMs;

  DesktopSettings copyWith({
    bool? launchAtStartup,
    bool? startHiddenInTray,
    bool? minimizeToTrayOnClose,
    AppThemePreference? themePreference,
    TerminalKind? defaultTerminal,
    Map<String, String>? cliOverrides,
    int? watcherDebounceMs,
  }) {
    return DesktopSettings(
      launchAtStartup: launchAtStartup ?? this.launchAtStartup,
      startHiddenInTray: startHiddenInTray ?? this.startHiddenInTray,
      minimizeToTrayOnClose:
          minimizeToTrayOnClose ?? this.minimizeToTrayOnClose,
      themePreference: themePreference ?? this.themePreference,
      defaultTerminal: defaultTerminal ?? this.defaultTerminal,
      cliOverrides: cliOverrides ?? this.cliOverrides,
      watcherDebounceMs: watcherDebounceMs ?? this.watcherDebounceMs,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': 1,
        'launchAtStartup': launchAtStartup,
        'startHiddenInTray': startHiddenInTray,
        'minimizeToTrayOnClose': minimizeToTrayOnClose,
        'themeMode': themePreference.name,
        'defaultTerminal': defaultTerminal.id,
        'cliOverrides': cliOverrides,
        'watcherDebounceMs': watcherDebounceMs,
      };

  static DesktopSettings fromJson(Map<String, dynamic> json) {
    final rawOverrides = json['cliOverrides'];
    final overrides = <String, String>{};
    if (rawOverrides is Map<dynamic, dynamic>) {
      for (final entry in rawOverrides.entries) {
        final keyRaw = entry.key;
        final valueRaw = entry.value;
        if (keyRaw is String && valueRaw is String) {
          final k = keyRaw.trim();
          final v = valueRaw.trim();
          if (k.isNotEmpty && v.isNotEmpty) {
            overrides[k] = v;
          }
        }
      }
    }

    final debounceRaw = json['watcherDebounceMs'];
    final debounceMs =
        debounceRaw is int && debounceRaw >= 100 && debounceRaw <= 10000
            ? debounceRaw
            : 500;
    final themeModeRaw = json['themeMode'];
    final defaultTerminalRaw = json['defaultTerminal'];

    return DesktopSettings(
      launchAtStartup: json['launchAtStartup'] is bool
          ? json['launchAtStartup'] as bool
          : false,
      startHiddenInTray: json['startHiddenInTray'] is bool
          ? json['startHiddenInTray'] as bool
          : true,
      minimizeToTrayOnClose: json['minimizeToTrayOnClose'] is bool
          ? json['minimizeToTrayOnClose'] as bool
          : true,
      themePreference: AppThemePreference.fromName(
        themeModeRaw is String ? themeModeRaw : null,
      ),
      defaultTerminal: TerminalKind.fromId(
        defaultTerminalRaw is String ? defaultTerminalRaw : null,
      ),
      cliOverrides: Map<String, String>.unmodifiable(overrides),
      watcherDebounceMs: debounceMs,
    );
  }
}

/// How `AgentCliLauncher.launch` passes an optional prompt to the CLI binary.
enum PromptArgMode {
  positional,
  printFlag,
}

/// Request describing an AI CLI launch inside an active profile directory.
class CliLaunchRequest {
  const CliLaunchRequest({
    required this.agent,
    required this.activeProfilePath,
    this.prompt,
    this.promptArgMode = PromptArgMode.positional,
    this.inTerminal = false,
    this.separateConsole = false,
    this.terminalOverride,
    this.extraArgs = const <String>[],
  });

  final AgentKind agent;
  final String activeProfilePath;
  final String? prompt;
  final PromptArgMode promptArgMode;
  final bool inTerminal;

  /// Open a console that can keep accepting user input after launch returns.
  final bool separateConsole;
  final TerminalKind? terminalOverride;
  final List<String> extraArgs;
}

/// Result of launching (or failing to launch) an AI CLI via `AgentCliLauncher`.
class CliLaunchResult {
  const CliLaunchResult({
    required this.agent,
    required this.launched,
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
    required this.environment,
    this.engineResult,
    this.errorMessage,
  });

  final AgentKind agent;
  final bool launched;
  final String executable;
  final List<String> arguments;
  final String workingDirectory;
  final Map<String, String> environment;
  final EngineResult? engineResult;
  final String? errorMessage;
}

/// Structured handoff prompt generated by `AgentHandoffPromptBuilder`.
class HandoffPromptResult {
  const HandoffPromptResult({
    required this.prompt,
    required this.focus,
    required this.isZeroDiff,
    required this.unmanagedSkillCount,
    required this.driftFileCount,
    required this.budgetViolationCount,
  });

  final String prompt;
  final HandoffTaskFocus focus;
  final bool isZeroDiff;
  final int unmanagedSkillCount;
  final int driftFileCount;
  final int budgetViolationCount;
}

class SettingsStoreException implements Exception {
  const SettingsStoreException(this.message);

  final String message;

  @override
  String toString() => 'SettingsStoreException: $message';
}
