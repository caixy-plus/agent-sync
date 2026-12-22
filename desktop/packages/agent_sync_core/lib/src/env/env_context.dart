import 'dart:io';

import 'package:path/path.dart' as p;

/// Isolated environment & path resolution contract shared between
/// `agent_sync_core` services, CLI adapter invocations, and the desktop shell.
///
/// Strictly avoids OS preference stores (`NSUserDefaults` / `shared_preferences`)
/// so `HOME`, `AGENTS_DIR`, `AGENT_SYNC_TOOL_DIR`, and
/// `AGENT_SYNC_DESKTOP_STATE_DIR` overrides stay completely isolated.
class EnvContext {
  const EnvContext({
    required this.homeDir,
    required this.defaultAgentsDir,
    required this.toolDir,
    required this.appDataDir,
    required this.isIsolatedTestMode,
    required this.mcodeDataDir,
    this.mcodeDataDirOverride,
  });

  final String homeDir;
  final String defaultAgentsDir;
  final String toolDir;
  final String appDataDir;
  final bool isIsolatedTestMode;

  /// MiniMax Code (MCode) data directory holding shared user skills
  /// (`<mcodeDataDir>/skills/<name>/SKILL.md`) and custom agents
  /// (`<mcodeDataDir>/agents/<name>/agent.md`).
  ///
  /// Defaults to `<homeDir>/.minimax`. `MINIMAX_DATA_DIR` overrides it and
  /// `MAVIS_DATA_DIR` is the compatibility fallback (`MINIMAX_DATA_DIR` wins).
  final String mcodeDataDir;

  /// Explicit `MINIMAX_DATA_DIR` / `MAVIS_DATA_DIR` override, or `null` when
  /// the default `<homeDir>/.minimax` location applies.
  final String? mcodeDataDirOverride;

  factory EnvContext.fromEnvironment({
    Map<String, String>? environment,
    String? homeDirOverride,
    String? defaultAgentsDirOverride,
    String? toolDirOverride,
    String? appDataDirOverride,
    String? mcodeDataDirOverride,
    bool? isIsolatedTestModeOverride,
    String? currentWorkingDir,
    String? executablePath,
    bool? isWindowsOverride,
  }) {
    final env = environment ?? Platform.environment;
    final isWindows = isWindowsOverride ?? Platform.isWindows;
    final pathCtx = isWindows ? p.windows : p.posix;

    final rawHome = homeDirOverride ??
        _nonEmpty(env['HOME']) ??
        (isWindows ? _nonEmpty(env['USERPROFILE']) : null) ??
        (isWindows ? _windowsFallbackHome(env) : null) ??
        Directory.current.path;
    final home = pathCtx.normalize(rawHome);

    final rawAgentsDir = defaultAgentsDirOverride ??
        _nonEmpty(env['AGENTS_DIR']) ??
        pathCtx.join(home, '.agent-config');
    final agentsDir = pathCtx.normalize(rawAgentsDir);

    final rawStateDir = appDataDirOverride ??
        _nonEmpty(env['AGENT_SYNC_DESKTOP_STATE_DIR']) ??
        pathCtx.join(home, '.config', 'agent-sync');
    final stateDir = pathCtx.normalize(rawStateDir);

    // Never inherit host MINIMAX_DATA_DIR / MAVIS_DATA_DIR when a caller creates
    // an isolated homeDirOverride sandbox without passing an explicit env map.
    final readHostMcodeEnv = mcodeDataDirOverride == null &&
        !(homeDirOverride != null && environment == null);
    final rawMcodeDataDir = mcodeDataDirOverride ??
        (readHostMcodeEnv
            ? (_nonEmpty(env['MINIMAX_DATA_DIR']) ??
                _nonEmpty(env['MAVIS_DATA_DIR']))
            : null);
    final mcodeDataDir = pathCtx.normalize(
      rawMcodeDataDir ?? pathCtx.join(home, '.minimax'),
    );

    final rawToolDir = toolDirOverride ??
        _nonEmpty(env['AGENT_SYNC_TOOL_DIR']) ??
        _discoverToolDir(
          cwd: currentWorkingDir ?? Directory.current.path,
          executablePath: executablePath ?? Platform.resolvedExecutable,
          pathCtx: pathCtx,
        );
    final tool = pathCtx.normalize(rawToolDir);

    final isolated = isIsolatedTestModeOverride ??
        (_nonEmpty(env['FLUTTER_TEST']) == 'true' ||
            _nonEmpty(env['AGENTS_NO_SCHEDULE_LOAD']) == '1' ||
            _nonEmpty(env['AGENT_SYNC_DESKTOP_STATE_DIR']) != null ||
            homeDirOverride != null);

    return EnvContext(
      homeDir: home,
      defaultAgentsDir: agentsDir,
      toolDir: tool,
      appDataDir: stateDir,
      isIsolatedTestMode: isolated,
      mcodeDataDir: mcodeDataDir,
      mcodeDataDirOverride: rawMcodeDataDir == null
          ? null
          : pathCtx.normalize(rawMcodeDataDir),
    );
  }

  /// Environment map passed to child CLI invocations (`agent-sync` / git).
  Map<String, String> childEnv({
    required String agentsDir,
    bool? isWindowsOverride,
  }) {
    final isWindows = isWindowsOverride ?? Platform.isWindows;
    final pathCtx = isWindows ? p.windows : p.posix;
    return <String, String>{
      'HOME': homeDir,
      if (isWindows) 'USERPROFILE': homeDir,
      'AGENTS_DIR': pathCtx.normalize(agentsDir),
      'AGENT_SYNC_TOOL_DIR': toolDir,
      'AGENTS_NO_NOTIFY': '1',
      if (isIsolatedTestMode) 'AGENTS_NO_SCHEDULE_LOAD': '1',
      if (mcodeDataDirOverride != null) 'MINIMAX_DATA_DIR': mcodeDataDir,
    };
  }

  static String? _nonEmpty(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _windowsFallbackHome(Map<String, String> env) {
    final drive = _nonEmpty(env['HOMEDRIVE']);
    final homePath = _nonEmpty(env['HOMEPATH']);
    if (drive == null || homePath == null) return null;
    return '$drive$homePath';
  }

  static String _discoverToolDir({
    required String cwd,
    required String executablePath,
    required p.Context pathCtx,
  }) {
    final execDir = pathCtx.dirname(executablePath);
    final candidates = <String>[
      pathCtx.join(execDir, '..', 'Resources', 'agent-sync'),
      pathCtx.join(execDir, 'data', 'agent-sync'),
      ..._walkParents(cwd, pathCtx),
      ..._walkParents(execDir, pathCtx),
    ];
    for (final dir in candidates) {
      final normalized = pathCtx.normalize(dir);
      if (File(pathCtx.join(normalized, 'bin', 'agent-sync')).existsSync()) {
        return normalized;
      }
    }
    return pathCtx.normalize(cwd);
  }

  static const int _maxParentWalkDepth = 16;

  static Iterable<String> _walkParents(String start, p.Context pathCtx) sync* {
    var current = pathCtx.normalize(start);
    for (var i = 0; i < _maxParentWalkDepth; i++) {
      yield current;
      final parent = pathCtx.dirname(current);
      if (parent == current) break;
      current = parent;
    }
  }
}
