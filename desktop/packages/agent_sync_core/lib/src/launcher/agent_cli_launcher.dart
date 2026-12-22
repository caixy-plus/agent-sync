import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../engine/process_runner.dart';
import '../env/env_context.dart';
import '../models/agent_target_models.dart';
import '../models/budget_models.dart';
import '../models/engine_models.dart';
import '../models/enums.dart';
import '../models/launcher_models.dart';
import '../models/log_models.dart';
import 'secret_redactor.dart';
import 'settings_store.dart';

/// Probes AI CLI binaries (`agy`, `claude`, `opencode`, `codex`, `cursor`,
/// `mcode`),
/// manages `<appDataDir>/settings.json`, launches CLIs in `cwd = activeProfile`,
/// and builds redacted diagnostic bundles.
class AgentCliLauncher {
  AgentCliLauncher({
    required this.env,
    ProcessRunner? processRunner,
    SettingsStore? settingsStore,
    bool? isWindowsOverride,
    bool? isMacOSOverride,
    Map<String, String>? hostEnvOverride,
    this.probeStandardLocations = true,
    this.standardSearchDirsOverride,
    bool Function(String path)? isExecutableOverride,
  })  : _runner = processRunner ?? const DartIoProcessRunner(),
        _isWindows = isWindowsOverride ?? Platform.isWindows,
        _isMacOS = isMacOSOverride ?? Platform.isMacOS,
        _hostEnv = hostEnvOverride ?? Platform.environment,
        _isExecutableOverride = isExecutableOverride,
        _settingsStore = settingsStore ??
            SettingsStore(env: env, isWindowsOverride: isWindowsOverride);

  final EnvContext env;
  final ProcessRunner _runner;
  final SettingsStore _settingsStore;
  final bool _isWindows;
  final bool _isMacOS;
  final Map<String, String> _hostEnv;

  static int _launchSeq = 0;

  static const Set<String> _explicitPromptFlags = <String>{
    '--prompt-interactive',
    '-i',
    '--prompt',
    '-p',
    '--print',
  };

  static List<String> _buildPromptArgs({
    required AgentKind agent,
    required String prompt,
    required PromptArgMode mode,
    required List<String> extraArgs,
  }) {
    if (extraArgs.isNotEmpty &&
        _explicitPromptFlags.contains(extraArgs.last)) {
      return <String>[prompt];
    }
    if (mode == PromptArgMode.printFlag) {
      return <String>['--print', prompt];
    }
    return switch (agent) {
      AgentKind.agy => <String>['--prompt-interactive', prompt],
      AgentKind.opencode => <String>['--prompt', prompt],
      AgentKind.claude ||
      AgentKind.codex ||
      AgentKind.mcode ||
      AgentKind.cursor =>
        <String>[prompt],
    };
  }
  final bool probeStandardLocations;
  final List<String>? standardSearchDirsOverride;
  final bool Function(String path)? _isExecutableOverride;

  p.Context _contextForPath(String path) {
    if (_isWindows && (path.contains('\\') || RegExp(r'^[A-Za-z]:').hasMatch(path))) {
      return p.windows;
    }
    return p.context;
  }

  Future<DesktopSettings> loadSettings() => _settingsStore.load();

  Future<void> saveSettings(DesktopSettings settings) =>
      _settingsStore.save(settings);

  /// Probes all 6 supported coding agent CLIs in canonical order.
  Future<List<CliProbeStatus>> probeAll({
    DesktopSettings? settings,
    bool probeVersions = false,
  }) async {
    final resolvedSettings = settings ?? await loadSettings();
    final results = <CliProbeStatus>[];
    for (final agent in AgentKind.values) {
      results.add(
        await probeAgent(
          agent,
          settings: resolvedSettings,
          probeVersion: probeVersions,
        ),
      );
    }
    return List<CliProbeStatus>.unmodifiable(results);
  }

  /// Probes a single [agent] binary across `cliOverrides`, `PATH`, and optional
  /// platform standard install locations.
  Future<CliProbeStatus> probeAgent(
    AgentKind agent, {
    DesktopSettings? settings,
    bool probeVersion = false,
  }) async {
    final resolvedSettings = settings ?? await loadSettings();
    final command = agent.cliCommand;
    final override = resolvedSettings.cliOverrides[command]?.trim();

    if (override != null && override.isNotEmpty) {
      final normalizedOverride = _contextForPath(override).normalize(override);
      if (_isExecutableFile(normalizedOverride)) {
        final version = probeVersion
            ? await _probeVersion(agent, normalizedOverride)
            : null;
        return CliProbeStatus(
          agent: agent,
          command: command,
          isAvailable: true,
          resolvedPath: normalizedOverride,
          isCustomOverride: true,
          overridePath: normalizedOverride,
          version: version,
        );
      }
      return CliProbeStatus(
        agent: agent,
        command: command,
        isAvailable: false,
        isCustomOverride: true,
        overridePath: normalizedOverride,
        overrideError:
            'Custom path does not exist or is not executable: $normalizedOverride',
      );
    }

    final resolved = _findInPathOrStandardLocations(agent);
    if (resolved == null) {
      return CliProbeStatus(
        agent: agent,
        command: command,
        isAvailable: false,
      );
    }

    final version = probeVersion ? await _probeVersion(agent, resolved) : null;
    return CliProbeStatus(
      agent: agent,
      command: command,
      isAvailable: true,
      resolvedPath: resolved,
      version: version,
    );
  }

  /// Launches an AI CLI inside `cwd = request.activeProfilePath` with
  /// `env.childEnv(agentsDir: request.activeProfilePath)`.
  Future<CliLaunchResult> launch(
    CliLaunchRequest request, {
    DesktopSettings? settings,
  }) async {
    final resolvedSettings = settings ?? await loadSettings();
    final childEnv = env.childEnv(
      agentsDir: request.activeProfilePath,
      isWindowsOverride: _isWindows,
    );

    if (!Directory(request.activeProfilePath).existsSync()) {
      return CliLaunchResult(
        agent: request.agent,
        launched: false,
        executable: request.agent.cliCommand,
        arguments: const <String>[],
        workingDirectory: request.activeProfilePath,
        environment: childEnv,
        errorMessage:
            'Active profile directory does not exist: ${request.activeProfilePath}',
      );
    }

    final probe = await probeAgent(
      request.agent,
      settings: resolvedSettings,
      probeVersion: false,
    );
    if (!probe.isAvailable || probe.resolvedPath == null) {
      return CliLaunchResult(
        agent: request.agent,
        launched: false,
        executable: request.agent.cliCommand,
        arguments: const <String>[],
        workingDirectory: request.activeProfilePath,
        environment: childEnv,
        errorMessage: probe.overrideError ??
            'CLI "${request.agent.cliCommand}" not found on PATH.',
      );
    }

    final cliExe = probe.resolvedPath!;
    final nodeBin = _codexNodeBin(request.agent, cliExe);
    if (nodeBin != null) {
      childEnv['PATH'] = _pathWithNode(nodeBin);
    }
    final isCursorWrapper = request.agent == AgentKind.cursor &&
        _contextForPath(cliExe).basenameWithoutExtension(cliExe).toLowerCase() ==
            'cursor';
    final hasPrompt = request.prompt != null && request.prompt!.trim().isNotEmpty;
    final cliArgs = <String>[
      if (isCursorWrapper &&
          !request.extraArgs.contains('agent') &&
          (hasPrompt ||
              request.inTerminal ||
              request.promptArgMode == PromptArgMode.printFlag))
        'agent',
      ...request.extraArgs,
      if (hasPrompt)
        ..._buildPromptArgs(
          agent: request.agent,
          prompt: request.prompt!,
          mode: request.promptArgMode,
          extraArgs: request.extraArgs,
        ),
    ];

    final configuredTerminal =
        request.terminalOverride ?? resolvedSettings.defaultTerminal;
    final terminal =
        request.separateConsole && configuredTerminal == TerminalKind.warp
            ? TerminalKind.terminalApp
            : configuredTerminal;
    final (launchExe, launchArgs) = request.inTerminal
        ? _wrapInTerminal(
            terminal: terminal,
            cliExe: cliExe,
            cliArgs: cliArgs,
            cwd: request.activeProfilePath,
            nodeBin: nodeBin,
            separateConsole: request.separateConsole,
          )
        : (cliExe, cliArgs);

    final result = await _runner.run(
      executable: launchExe,
      arguments: launchArgs,
      workingDirectory: request.activeProfilePath,
      environment: childEnv,
      timeout: const Duration(seconds: 30),
    );

    return CliLaunchResult(
      agent: request.agent,
      launched: result.isSuccess,
      executable: launchExe,
      arguments: List<String>.unmodifiable(launchArgs),
      workingDirectory: request.activeProfilePath,
      environment: Map<String, String>.unmodifiable(childEnv),
      engineResult: result,
      errorMessage: result.isSuccess ? null : result.combinedOutput,
    );
  }

  /// Opens [path] in the native file manager.
  Future<EngineResult> openDirectory(String path) async {
    final normalized = p.normalize(path);
    final executable = _isWindows
        ? 'explorer.exe'
        : (_isMacOS ? 'open' : 'xdg-open');
    final result = await _runner.run(
      executable: executable,
      arguments: <String>[normalized],
      environment: env.childEnv(
        agentsDir: env.defaultAgentsDir,
        isWindowsOverride: _isWindows,
      ),
      timeout: const Duration(seconds: 10),
    );
    if (_isWindows &&
        result.exitCode == 1 &&
        Directory(normalized).existsSync() &&
        !result.timedOut &&
        !result.cancelled) {
      return EngineResult(
        exitCode: 0,
        stdout: result.stdout,
        stderr: result.stderr,
        duration: result.duration,
        executable: result.executable,
        arguments: result.arguments,
      );
    }
    return result;
  }

  /// Builds a copyable diagnostic summary redacted through [SecretRedactor].
  Future<String> buildDiagnosticBundle({
    required String activeAgentsDir,
    String? activeProfileName,
    String? gitBranch,
    DoctorReport? doctorReport,
    BudgetMetrics? budgetMetrics,
    List<AgentTargetStatus>? agentStatuses,
    List<CliProbeStatus>? cliStatuses,
    List<LogEntry> recentLogs = const <LogEntry>[],
    String? appVersion,
  }) async {
    final probed = cliStatuses ?? await probeAll();
    final buf = StringBuffer()
      ..writeln('=== agent-sync Diagnostic Bundle ===')
      ..writeln('App Version: ${appVersion ?? 'unknown'}')
      ..writeln(
        'Platform: ${_isWindows ? 'windows' : (_isMacOS ? 'macos' : Platform.operatingSystem)}',
      )
      ..writeln('Active Profile: ${activeProfileName ?? '(none)'}')
      ..writeln('Active AGENTS_DIR: $activeAgentsDir')
      ..writeln('Git Branch: ${gitBranch ?? '(none)'}')
      ..writeln('App Data Dir: ${env.appDataDir}')
      ..writeln('Tool Dir: ${env.toolDir}')
      ..writeln();

    buf.writeln('--- AI CLI Probes ---');
    for (final cli in probed) {
      final status = cli.isAvailable ? 'available' : 'missing';
      final pathInfo = cli.resolvedPath ?? cli.overrideError ?? '-';
      final ver = cli.version != null ? ' (${cli.version})' : '';
      buf.writeln('- ${cli.command}: $status [$pathInfo]$ver');
    }
    buf.writeln();

    if (budgetMetrics != null) {
      buf.writeln('--- 3D Instruction Budget ---');
      buf.writeln('Overall Status: ${budgetMetrics.overallStatus.name}');
      if (budgetMetrics.primaryFile != null) {
        final pf = budgetMetrics.primaryFile!;
        buf.writeln(
          '- Primary: ${pf.lines}/${pf.maxLines} lines, ${pf.bytes}/${pf.maxBytes} bytes, max line ${pf.maxLineChars}/${pf.maxAllowedLineChars} chars',
        );
      }
      buf.writeln(
        '- Rules Total: ${budgetMetrics.rulesTotalBytes}/${budgetMetrics.rulesTotalCapBytes} bytes (${budgetMetrics.ruleFiles.length} files)',
      );
      if (budgetMetrics.violations.isNotEmpty) {
        for (final v in budgetMetrics.violations) {
          buf.writeln('  ! $v');
        }
      }
      buf.writeln();
    }

    if (agentStatuses != null && agentStatuses.isNotEmpty) {
      buf.writeln('--- Agent Sync Targets ---');
      for (final st in agentStatuses) {
        buf.writeln(
          '- ${st.displayName}: ${st.health.name} '
              '(${st.instructionState?.name ?? 'no global instruction file'}) '
              '| ${st.summaryLine}',
        );
        for (final issue in st.issues) {
          buf.writeln('  ! $issue');
        }
      }
      buf.writeln();
    }

    if (doctorReport != null) {
      buf.writeln('--- Doctor Summary ---');
      buf.writeln(
        'OK: ${doctorReport.okCount}, WARN: ${doctorReport.warningCount}, FAIL: ${doctorReport.failureCount}',
      );
      for (final item in doctorReport.items) {
        if (item.status != DoctorItemStatus.ok) {
          buf.writeln('- [${item.status.name.toUpperCase()}] ${item.section}: ${item.message}');
        }
      }
      buf.writeln();
    }

    if (recentLogs.isNotEmpty) {
      buf.writeln('--- Recent Logs (${recentLogs.length}) ---');
      for (final entry in recentLogs) {
        buf.writeln(
          '[${entry.timestamp.toUtc().toIso8601String()}] [${entry.level.name.toUpperCase()}] [${entry.category.name}] ${entry.message}',
        );
      }
    }

    return SecretRedactor.redact(buf.toString().trimRight());
  }

  String? _findInPathOrStandardLocations(AgentKind agent) {
    final cmd = agent.cliCommand;
    final candidates = <String>[];

    final pathEnv = _hostEnv['PATH'] ?? _hostEnv['Path'] ?? '';
    final sep = _isWindows ? ';' : ':';
    for (final dir in pathEnv.split(sep)) {
      final trimmed = dir.trim();
      if (trimmed.isNotEmpty) {
        candidates.add(trimmed);
      }
    }

    if (probeStandardLocations) {
      if (standardSearchDirsOverride != null) {
        candidates.addAll(standardSearchDirsOverride!);
      } else {
        candidates.addAll(_defaultStandardDirs(agent));
      }
    }

    final executableNames = <String>[
      if (agent == AgentKind.cursor) ..._executableExtensions('cursor-agent'),
      ..._executableExtensions(cmd),
    ];
    for (final fileName in executableNames) {
      for (final dir in candidates) {
        final dirCtx = _contextForPath(dir);
        final candidate = dirCtx.join(dir, fileName);
        if (_isExecutableFile(candidate)) {
          return dirCtx.normalize(candidate);
        }
      }
    }

    if (probeStandardLocations && standardSearchDirsOverride == null) {
      if (!_isWindows && agent == AgentKind.codex) {
        final nvmCodex = _findNvmCodex();
        if (nvmCodex != null) return nvmCodex;
      }
      for (final bundlePath in _defaultMacAppBundleBinaries(agent)) {
        if (_isExecutableFile(bundlePath)) {
          return _contextForPath(bundlePath).normalize(bundlePath);
        }
      }
    }

    return null;
  }

  List<String> _executableExtensions(String cmd) {
    if (!_isWindows) return <String>[cmd];
    if (cmd.contains('.')) return <String>[cmd];
    final pathExtRaw = _hostEnv['PATHEXT'] ?? '.COM;.EXE;.BAT;.CMD';
    final exts = pathExtRaw
        .split(';')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return <String>[
      for (final ext in exts) '$cmd${ext.toLowerCase()}',
      for (final ext in exts) '$cmd${ext.toUpperCase()}',
    ];
  }

  List<String> _defaultStandardDirs(AgentKind agent) {
    final paths = _isWindows ? p.windows : p.posix;
    final override = _hostEnv['MCODE_INSTALL_DIR'];
    final mcodeRoot = override != null && override.trim().isNotEmpty
        ? override
        : paths.join(env.homeDir, '.minimax-code');
    if (_isWindows) {
      final localAppData = _hostEnv['LOCALAPPDATA'];
      final appData = _hostEnv['APPDATA'];
      return <String>[
        if (agent == AgentKind.mcode) mcodeRoot,
        if (localAppData != null && localAppData.isNotEmpty)
          p.windows.join(
            localAppData,
            'Programs',
            'cursor',
            'resources',
            'app',
            'bin',
          ),
        if (appData != null && appData.isNotEmpty)
          p.windows.join(appData, 'npm'),
        p.join(env.homeDir, '.local', 'bin'),
      ];
    }

    return <String>[
      '/opt/homebrew/bin',
      '/usr/local/bin',
      p.join(env.homeDir, '.local', 'bin'),
      p.join(env.homeDir, '.npm-global', 'bin'),
      p.join(env.homeDir, '.bun', 'bin'),
      if (agent == AgentKind.opencode) p.join(env.homeDir, '.opencode', 'bin'),
      if (agent == AgentKind.mcode) paths.join(mcodeRoot, 'bin'),
    ];
  }

  String get _nvmNodeVersions => p.join(
        _hostEnv['NVM_DIR'] ?? p.join(env.homeDir, '.nvm'),
        'versions',
        'node',
      );

  String? _findNvmCodex() {
    final versions = Directory(_nvmNodeVersions);
    if (!versions.existsSync()) return null;

    try {
      final installed = <(List<int>, String)>[];
      final nodeVersion = RegExp(r'^v(\d+)\.(\d+)\.(\d+)$');
      for (final entry in versions.listSync()) {
        if (entry is! Directory) continue;
        final match = nodeVersion.firstMatch(p.basename(entry.path));
        if (match == null) continue;
        final bin = p.join(entry.path, 'bin');
        final codex = p.join(bin, 'codex');
        if (_isExecutableFile(codex) && _isExecutableFile(p.join(bin, 'node'))) {
          final version = [for (var i = 1; i <= 3; i++) int.parse(match[i]!)];
          installed.add((version, codex));
        }
      }
      installed.sort((a, b) {
        for (var i = 0; i < 3; i++) {
          final order = b.$1[i].compareTo(a.$1[i]);
          if (order != 0) return order;
        }
        return 0;
      });
      return installed.firstOrNull?.$2;
    } on FileSystemException {
      return null;
    }
  }

  String? _codexNodeBin(AgentKind agent, String executable) {
    if (_isWindows || agent != AgentKind.codex) return null;
    final bin = p.dirname(executable);
    return p.isWithin(_nvmNodeVersions, bin) &&
            _isExecutableFile(p.join(bin, 'node'))
        ? bin
        : null;
  }

  String _pathWithNode(String bin) =>
      '$bin:${_hostEnv['PATH'] ?? '/usr/bin:/bin'}';

  List<String> _defaultMacAppBundleBinaries(AgentKind agent) {
    if (!_isMacOS) return const <String>[];
    return switch (agent) {
      AgentKind.agy => const <String>[
          '/Applications/Antigravity.app/Contents/Resources/app/bin/agy',
          '/Applications/Antigravity.app/Contents/MacOS/agy',
        ],
      AgentKind.cursor => const <String>[
          '/Applications/Cursor.app/Contents/Resources/app/bin/cursor',
        ],
      _ => const <String>[],
    };
  }

  bool _isExecutableFile(String path) {
    if (_isExecutableOverride != null) {
      return _isExecutableOverride(path);
    }
    final type = FileSystemEntity.typeSync(path, followLinks: true);
    if (type != FileSystemEntityType.file) return false;
    if (_isWindows) return true;
    try {
      final mode = File(path).statSync().mode;
      return (mode & 0x49) != 0;
    } on FileSystemException {
      return false;
    }
  }

  Future<String?> _probeVersion(AgentKind agent, String resolvedPath) async {
    try {
      final nodeBin = _codexNodeBin(agent, resolvedPath);
      final res = await _runner.run(
        executable: resolvedPath,
        arguments: const <String>['--version'],
        environment: <String, String>{
          ..._hostEnv,
          if (nodeBin != null) 'PATH': _pathWithNode(nodeBin),
        },
        timeout: const Duration(seconds: 3),
      );
      if (!res.isSuccess) return null;
      final firstLine = res.stdout
          .replaceAll('\r', '')
          .split('\n')
          .map((l) => l.trim())
          .firstWhere((l) => l.isNotEmpty, orElse: () => '');
      return firstLine.isEmpty ? null : firstLine;
    } catch (_) {
      return null;
    }
  }

  (String, List<String>) _wrapInTerminal({
    required TerminalKind terminal,
    required String cliExe,
    required List<String> cliArgs,
    required String cwd,
    required bool separateConsole,
    String? nodeBin,
  }) {
    final fullCmd =
        <String>[cliExe, ...cliArgs].map(_shellQuotePosix).join(' ');
    final pathPrefix = nodeBin == null
        ? ''
        : 'env PATH=${_shellQuotePosix(nodeBin)}:"\$PATH" ';
    final script = 'cd ${_shellQuotePosix(cwd)} && $pathPrefix$fullCmd';

    if (_isWindows) {
      switch (terminal) {
        case TerminalKind.windowsTerminal:
          if (separateConsole) {
            final command = _powerShellInvocation(cliExe, cliArgs, cwd);
            return (
              'wt.exe',
              <String>[
                '-d',
                cwd,
                'powershell.exe',
                '-NoExit',
                '-EncodedCommand',
                _encodePowerShell(command),
              ],
            );
          }
          return ('wt.exe', <String>['-d', cwd, cliExe, ...cliArgs]);
        case TerminalKind.powershell:
          final command = _powerShellInvocation(cliExe, cliArgs, cwd);
          if (separateConsole) {
            return _openWindowsConsole(
              'powershell.exe',
              '-NoExit -EncodedCommand ${_encodePowerShell(command)}',
              cwd,
            );
          }
          return (
            'powershell.exe',
            <String>[
              '-NoExit',
              '-Command',
              command,
            ],
          );
        case TerminalKind.cmd:
        case TerminalKind.system:
        default:
          final cmdArgs =
              cliArgs.isEmpty ? '' : ' ${cliArgs.map(_quoteCmd).join(' ')}';
          final command =
              'cd /d ${_quoteCmd(cwd)} && ${_quoteCmd(cliExe)}$cmdArgs';
          if (separateConsole) {
            return _openWindowsConsole('cmd.exe', '/d /k $command', cwd);
          }
          return (
            'cmd.exe',
            <String>['/k', command],
          );
      }
    }

    if (_isMacOS) {
      final needsScriptFile = script.contains('\n') ||
          script.contains('\r') ||
          utf8.encode(script).length > 512;
      switch (terminal) {
        case TerminalKind.iterm2:
          if (needsScriptFile) {
            final scriptPath = _tryWriteMacLaunchScript(
              cwd: cwd,
              fullCmd: fullCmd,
              nodeBin: nodeBin,
            );
            if (scriptPath != null) {
              final runnerCmd = '/bin/sh ${_shellQuotePosix(scriptPath)}';
              return (
                'osascript',
                <String>[
                  '-e',
                  'on run argv\n'
                      '  tell application "iTerm" to create window with default profile command (item 1 of argv)\n'
                      'end run',
                  runnerCmd,
                  script,
                ],
              );
            }
          }
          final command = '/bin/sh -c ${_shellQuotePosix(script)}';
          return (
            'osascript',
            <String>[
              '-e',
              'tell application "iTerm" to create window with default profile command "${_appleScriptEscape(command)}"',
            ],
          );
        case TerminalKind.warp:
          // Warp does not support passing arbitrary CLI commands/args via
          // `open -a Warp --args` or `warp://` without ~/.warp launch configs;
          // open the profile working directory directly.
          return ('open', <String>['-a', 'Warp', cwd]);
        case TerminalKind.ghostty:
          return (
            'open',
            <String>[
              '-a',
              'Ghostty',
              if (separateConsole) '-n',
              '--args',
              '--working-directory=$cwd',
              '-e',
              if (nodeBin != null) ...[
                '/usr/bin/env',
                'PATH=${_pathWithNode(nodeBin)}',
              ],
              cliExe,
              ...cliArgs,
            ],
          );
        case TerminalKind.terminalApp:
        case TerminalKind.system:
        default:
          if (needsScriptFile) {
            final scriptPath = _tryWriteMacLaunchScript(
              cwd: cwd,
              fullCmd: fullCmd,
              nodeBin: nodeBin,
            );
            if (scriptPath != null) {
              final runnerCmd =
                  'cd ${_shellQuotePosix(cwd)} && /bin/sh ${_shellQuotePosix(scriptPath)}';
              return (
                'osascript',
                <String>[
                  '-e',
                  'on run argv\n'
                      '  tell application "Terminal"\n'
                      '    activate\n'
                      '    do script (item 1 of argv)\n'
                      '  end tell\n'
                      'end run',
                  runnerCmd,
                  script,
                ],
              );
            }
          }
          return (
            'osascript',
            <String>[
              '-e',
              'tell application "Terminal" to do script "${_appleScriptEscape(script)}"',
            ],
          );
      }
    }

    if (!_isWindows && !_isMacOS) {
      // The terminal process outlives the desktop command request.
      return (
        '/bin/sh',
        <String>[
          '-c',
          r"""
if command -v xdg-terminal-exec >/dev/null; then
  xdg-terminal-exec "$@" </dev/null >/dev/null 2>&1 &
elif command -v x-terminal-emulator >/dev/null; then
  x-terminal-emulator -e "$@" </dev/null >/dev/null 2>&1 &
else
  printf '%s\n' 'No desktop terminal found. Install xdg-terminal-exec or x-terminal-emulator.' >&2
  exit 127
fi
""",
          'agent-sync',
          cliExe,
          ...cliArgs,
        ],
      );
    }

    return (cliExe, cliArgs);
  }

  static String _powerShellInvocation(
    String executable,
    List<String> arguments,
    String cwd,
  ) {
    final command =
        <String>[executable, ...arguments].map(_quotePowerShell).join(' ');
    return 'Set-Location -LiteralPath ${_quotePowerShell(cwd)}; & $command';
  }

  static (String, List<String>) _openWindowsConsole(
    String shell,
    String arguments,
    String cwd,
  ) {
    final command = 'Start-Process -FilePath ${_quotePowerShell(shell)} '
        '-WorkingDirectory ${_quotePowerShell(cwd)} '
        '-ArgumentList ${_quotePowerShell(arguments)} -ErrorAction Stop';
    return (
      'powershell.exe',
      <String>[
        '-NoProfile',
        '-NonInteractive',
        '-EncodedCommand',
        _encodePowerShell(command),
      ],
    );
  }

  static String _encodePowerShell(String command) {
    final bytes = <int>[];
    for (final unit in command.codeUnits) {
      bytes.add(unit & 0xff);
      bytes.add(unit >> 8);
    }
    return base64Encode(bytes);
  }

  static String _shellQuotePosix(String value) {
    return "'${value.replaceAll("'", "'\\''")}'";
  }

  static String _quotePowerShell(String value) {
    return "'${value.replaceAll("'", "''")}'";
  }

  static String _quoteCmd(String value) {
    // Strip/replace control chars (`\r`, `\n`, `\x00`) that split commands,
    // double `"` (`""`) so cmd.exe keeps quote parity (unlike `\"` which breaks
    // out of quotes in cmd.exe), and escape `%` as `%%` to prevent `%VAR%`
    // expansion. Also double trailing backslashes before closing `"` for
    // Windows CommandLineToArgvW parity.
    final normalized = value
        .replaceAll('\r\n', ' ')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('\x00', '')
        .replaceAll('"', '""')
        .replaceAll('%', '%%');
    final trailingBackslashes = RegExp(r'(\\+)$').firstMatch(normalized);
    final escaped = trailingBackslashes == null
        ? normalized
        : '$normalized${trailingBackslashes.group(1)}';
    return '"$escaped"';
  }

  String? _tryWriteMacLaunchScript({
    required String cwd,
    required String fullCmd,
    String? nodeBin,
  }) {
    try {
      final launchDir = Directory(p.join(env.appDataDir, 'launch'))
        ..createSync(recursive: true);
      final now = DateTime.now();
      for (final entity in launchDir.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.startsWith('handoff-') || !name.endsWith('.sh')) continue;
        try {
          final stat = entity.statSync();
          if (now.difference(stat.modified) > const Duration(minutes: 15)) {
            entity.deleteSync();
          }
        } catch (_) {
          // Best-effort cleanup of stale launch scripts.
        }
      }
      final scriptPath = p.join(
        launchDir.path,
        'handoff-${now.microsecondsSinceEpoch}-${_launchSeq++}.sh',
      );
      final buffer = StringBuffer()
        ..writeln('#!/bin/sh')
        ..writeln('rm -f "\$0"')
        ..writeln('cd ${_shellQuotePosix(cwd)} || exit 1');
      if (nodeBin != null) {
        buffer
          ..writeln('PATH=${_shellQuotePosix(nodeBin)}:"\$PATH"')
          ..writeln('export PATH');
      }
      buffer.writeln('exec $fullCmd');
      File(scriptPath).writeAsStringSync(buffer.toString());
      return scriptPath;
    } catch (_) {
      return null;
    }
  }

  static String _appleScriptEscape(String value) {
    return value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  }
}
