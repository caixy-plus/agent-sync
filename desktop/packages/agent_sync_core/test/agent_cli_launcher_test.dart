import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('AgentCliLauncher & SettingsStore & SecretRedactor', () {
    late Directory tempRoot;
    late String homeDir;
    late String agentsDir;
    late String appDataDir;
    late String fakeBinDir;
    late EnvContext env;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_launch_test_');
      homeDir = p.join(tempRoot.path, 'home');
      agentsDir = p.join(homeDir, '.agent-config');
      appDataDir = p.join(tempRoot.path, 'app_data');
      fakeBinDir = p.join(tempRoot.path, 'fake_bin');
      Directory(homeDir).createSync(recursive: true);
      Directory(agentsDir).createSync(recursive: true);
      Directory(appDataDir).createSync(recursive: true);
      Directory(fakeBinDir).createSync(recursive: true);

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: agentsDir,
        appDataDirOverride: appDataDir,
        toolDirOverride: tempRoot.path,
        isIsolatedTestModeOverride: true,
      );
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('probes PATH deterministically, respects cliOverrides, ignores non-executable POSIX files, and supports Windows .cmd', () async {
      final claudeBin = File(p.join(fakeBinDir, Platform.isWindows ? 'claude.cmd' : 'claude'))
        ..writeAsStringSync('#!/bin/sh\necho claude 1.0\n');
      final nonExecCodex = File(p.join(fakeBinDir, 'codex'))
        ..writeAsStringSync('#!/bin/sh\necho codex\n');
      final mcodeBin = File(
        p.join(fakeBinDir, Platform.isWindows ? 'mcode.cmd' : 'mcode'),
      )..writeAsStringSync('#!/bin/sh\necho mcode 1.0\n');
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['755', claudeBin.path]);
        Process.runSync('chmod', <String>['644', nonExecCodex.path]);
        Process.runSync('chmod', <String>['755', mcodeBin.path]);
      }

      final customAgy = File(p.join(tempRoot.path, 'custom-agy'))
        ..writeAsStringSync('#!/bin/sh\necho agy\n');
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['755', customAgy.path]);
      }

      final launcher = AgentCliLauncher(
        env: env,
        hostEnvOverride: <String, String>{'PATH': fakeBinDir},
        probeStandardLocations: false,
      );

      await launcher.saveSettings(
        DesktopSettings(
          themePreference: AppThemePreference.dark,
          defaultTerminal: TerminalKind.iterm2,
          cliOverrides: <String, String>{'agy': customAgy.path},
        ),
      );
      expect(File(p.join(appDataDir, 'settings.json')).existsSync(), isTrue);

      final loaded = await launcher.loadSettings();
      expect(loaded.themePreference, AppThemePreference.dark);
      expect(loaded.defaultTerminal, TerminalKind.iterm2);
      expect(loaded.cliOverrides['agy'], customAgy.path);

      final statuses = await launcher.probeAll(settings: loaded);
      final byAgent = <AgentKind, CliProbeStatus>{
        for (final s in statuses) s.agent: s,
      };

      expect(byAgent[AgentKind.agy]!.isAvailable, isTrue);
      expect(byAgent[AgentKind.agy]!.isCustomOverride, isTrue);
      expect(byAgent[AgentKind.agy]!.resolvedPath, p.normalize(customAgy.path));

      expect(byAgent[AgentKind.claude]!.isAvailable, isTrue);
      expect(byAgent[AgentKind.claude]!.resolvedPath, p.normalize(claudeBin.path));

      if (!Platform.isWindows) {
        // Non-executable codex file on POSIX must not be reported available.
        expect(byAgent[AgentKind.codex]!.isAvailable, isFalse);
      }
      expect(byAgent[AgentKind.opencode]!.isAvailable, isFalse);

      // MiniMax Code CLI is probed as 'mcode' on PATH like every other agent.
      expect(byAgent[AgentKind.mcode]!.command, 'mcode');
      expect(byAgent[AgentKind.mcode]!.isAvailable, isTrue);
      expect(
        byAgent[AgentKind.mcode]!.resolvedPath,
        p.normalize(mcodeBin.path),
      );

      // Windows .cmd probing with isWindowsOverride: true
      const winBin = r'C:\sandbox\win_bin';
      final winCursorCmd = p.windows.join(winBin, 'cursor.cmd');
      final winLauncher = AgentCliLauncher(
        env: env,
        isWindowsOverride: true,
        isMacOSOverride: false,
        hostEnvOverride: <String, String>{
          'PATH': winBin,
          'PATHEXT': '.COM;.EXE;.BAT;.CMD',
        },
        probeStandardLocations: false,
        isExecutableOverride: (candidate) =>
            candidate.toLowerCase() == winCursorCmd.toLowerCase(),
      );
      final winCursor = await winLauncher.probeAgent(AgentKind.cursor);
      expect(winCursor.isAvailable, isTrue);
      expect(winCursor.resolvedPath?.toLowerCase(), winCursorCmd.toLowerCase());
    });

    test('finds the MCode installer launcher outside the desktop PATH', () async {
      final standardRoot = p.join(homeDir, '.minimax-code');
      final customRoot = p.join(tempRoot.path, 'custom install');
      for (final root in [standardRoot, customRoot]) {
        final exe = Platform.isWindows
            ? p.join(root, 'mcode.cmd')
            : p.join(root, 'bin', 'mcode');
        final launcher = AgentCliLauncher(
          env: env,
          hostEnvOverride: {
            'PATH': '',
            if (root == customRoot) 'MCODE_INSTALL_DIR': root,
          },
          isExecutableOverride: (candidate) => candidate == exe,
        );
        expect((await launcher.probeAgent(AgentKind.mcode)).resolvedPath, exe);
      }
    });

    test('desktop PATH still detects OpenCode in its user install directory', () async {
      final openCode = p.join(homeDir, '.opencode', 'bin', 'opencode');
      final launcher = AgentCliLauncher(
        env: env,
        isWindowsOverride: false,
        hostEnvOverride: const {'PATH': '/usr/bin:/bin:/usr/sbin:/sbin'},
        isExecutableOverride: (path) => path == openCode,
      );

      final probe = await launcher.probeAgent(AgentKind.opencode);
      expect(probe.resolvedPath, openCode);
    });

    test('desktop PATH finds the Cursor Agent CLI', () async {
      final cursor = p.join(
        fakeBinDir,
        Platform.isWindows ? 'cursor-agent.exe' : 'cursor-agent',
      );
      final launcher = AgentCliLauncher(
        env: env,
        hostEnvOverride: {'PATH': fakeBinDir},
        isExecutableOverride: (path) => path.toLowerCase() == cursor.toLowerCase(),
      );

      final probe = await launcher.probeAgent(AgentKind.cursor);
      expect(probe.resolvedPath, cursor);
      expect(probe.command, 'cursor');
    });

    if (!Platform.isWindows) {
      test('Codex installed with NVM runs with its Node under a desktop PATH', () async {
        final versions = p.join(homeDir, '.nvm', 'versions', 'node');
        final oldBin = Directory(p.join(versions, 'v22.9.0', 'bin'))
          ..createSync(recursive: true);
        final newBin = Directory(p.join(versions, 'v22.23.4', 'bin'))
          ..createSync(recursive: true);
        for (final bin in [oldBin, newBin]) {
          final codex = File(p.join(bin.path, 'codex'))
            ..writeAsStringSync('#!/usr/bin/env node\n');
          final node = File(p.join(bin.path, 'node'))
            ..writeAsStringSync(
              '#!/bin/sh\nprintf "%s\\n" "codex from ${p.basename(bin.parent.path)}"\n',
            );
          final chmod = Process.runSync('/bin/chmod', ['755', node.path, codex.path]);
          expect(chmod.exitCode, 0);
        }
        final launcher = AgentCliLauncher(
          env: env,
          hostEnvOverride: const {'PATH': '/usr/bin:/bin:/usr/sbin:/sbin'},
        );

        final probe = await launcher.probeAgent(AgentKind.codex, probeVersion: true);
        expect(probe.resolvedPath, p.join(newBin.path, 'codex'));
        expect(probe.version, 'codex from v22.23.4');

        final launch = await launcher.launch(
          CliLaunchRequest(agent: AgentKind.codex, activeProfilePath: agentsDir),
        );
        expect(launch.engineResult?.stdout.trim(), 'codex from v22.23.4');
      });
    }

    test('launch executes CLI in activeProfilePath cwd with env.childEnv', () async {
      final claudeBin = File(p.join(fakeBinDir, Platform.isWindows ? 'claude.cmd' : 'claude'))
        ..writeAsStringSync('#!/bin/sh\necho ok\n');
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['755', claudeBin.path]);
      }

      String? capturedExe;
      List<String>? capturedArgs;
      String? capturedCwd;
      Map<String, String>? capturedEnv;

      final runner = _FakeProcessRunner((
        exe,
        args,
        environment,
        workingDir,
      ) {
        capturedExe = exe;
        capturedArgs = args;
        capturedCwd = workingDir;
        capturedEnv = environment;
        return EngineResult(
          exitCode: 0,
          stdout: 'launched',
          stderr: '',
          duration: Duration.zero,
          executable: exe,
          arguments: args,
        );
      });

      final launcher = AgentCliLauncher(
        env: env,
        processRunner: runner,
        hostEnvOverride: <String, String>{'PATH': fakeBinDir},
        probeStandardLocations: false,
      );

      final res = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.claude,
          activeProfilePath: agentsDir,
          prompt: 'Fix drift cleanly',
          promptArgMode: PromptArgMode.printFlag,
        ),
      );

      expect(res.launched, isTrue);
      expect(capturedExe, p.normalize(claudeBin.path));
      expect(capturedArgs, <String>['--print', 'Fix drift cleanly']);
      expect(capturedCwd, agentsDir);
      expect(capturedEnv?['HOME'], homeDir);
      expect(capturedEnv?['AGENTS_DIR'], p.normalize(agentsDir));
      expect(capturedEnv?['AGENTS_NO_NOTIFY'], '1');

      // Unavailable CLI returns launched: false without throwing.
      final missingRes = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.opencode,
          activeProfilePath: agentsDir,
        ),
      );
      expect(missingRes.launched, isFalse);
      expect(missingRes.errorMessage, isNotEmpty);

      final macLauncher = AgentCliLauncher(
        env: env,
        processRunner: runner,
        isMacOSOverride: true,
        isWindowsOverride: false,
        probeStandardLocations: false,
        isExecutableOverride: (candidate) => candidate == claudeBin.path,
      );
      final termRes = await macLauncher.launch(
        CliLaunchRequest(
          agent: AgentKind.claude,
          activeProfilePath: agentsDir,
          prompt: 'Check drift',
          inTerminal: true,
          terminalOverride: TerminalKind.iterm2,
        ),
        settings: DesktopSettings(cliOverrides: {'claude': claudeBin.path}),
      );
      expect(termRes.launched, isTrue);
      expect(capturedExe, 'osascript');
      expect(capturedArgs!.last, contains('iTerm'));

      final winLauncher = AgentCliLauncher(
        env: env,
        processRunner: _FakeProcessRunner((exe, args, _, _) {
          capturedExe = exe;
          capturedArgs = args;
          return EngineResult(
            exitCode: exe == 'explorer.exe' ? 1 : 0,
            stdout: '',
            stderr: '',
            duration: Duration.zero,
            executable: exe,
            arguments: args,
          );
        }),
        isWindowsOverride: true,
        isMacOSOverride: false,
        hostEnvOverride: <String, String>{
          'PATH': fakeBinDir,
          'PATHEXT': '.EXE;.CMD',
        },
        probeStandardLocations: false,
        isExecutableOverride: (p0) => p0 == p.join(fakeBinDir, 'claude.exe'),
      );
      final wtRes = await winLauncher.launch(
        CliLaunchRequest(
          agent: AgentKind.claude,
          activeProfilePath: agentsDir,
          inTerminal: true,
          terminalOverride: TerminalKind.windowsTerminal,
        ),
      );
      expect(wtRes.launched, isTrue);
      expect(capturedExe, 'wt.exe');

      // PowerShell terminal wrapping forwards quoted cliArgs and cwd safely.
      final psRes = await winLauncher.launch(
        CliLaunchRequest(
          agent: AgentKind.claude,
          activeProfilePath: agentsDir,
          extraArgs: const <String>['--verbose'],
          prompt: "Check 'drift' & \$env:VAR",
          promptArgMode: PromptArgMode.printFlag,
          inTerminal: true,
          terminalOverride: TerminalKind.powershell,
        ),
      );
      expect(psRes.launched, isTrue);
      expect(capturedExe, 'powershell.exe');
      expect(capturedArgs, hasLength(3));
      expect(capturedArgs![0], '-NoExit');
      expect(capturedArgs![1], '-Command');
      expect(
        capturedArgs![2],
        "Set-Location -LiteralPath '$agentsDir'; & '${p.join(fakeBinDir, 'claude.exe')}' '--verbose' '--print' 'Check ''drift'' & \$env:VAR'",
      );

      // cmd.exe terminal wrapping forwards quoted cliArgs and sanitizes newlines.
      final cmdRes = await winLauncher.launch(
        CliLaunchRequest(
          agent: AgentKind.claude,
          activeProfilePath: agentsDir,
          extraArgs: const <String>['--verbose'],
          prompt: 'Check "drift"\nline2',
          promptArgMode: PromptArgMode.printFlag,
          inTerminal: true,
          terminalOverride: TerminalKind.cmd,
        ),
      );
      expect(cmdRes.launched, isTrue);
      expect(capturedExe, 'cmd.exe');
      expect(capturedArgs, hasLength(2));
      expect(capturedArgs![0], '/k');
      expect(
        capturedArgs![1],
        'cd /d "$agentsDir" && "${p.join(fakeBinDir, 'claude.exe')}" "--verbose" "--print" "Check ""drift"" line2"',
      );

      final openRes = await winLauncher.openDirectory(agentsDir);
      expect(openRes.isSuccess, isTrue);
    });

    test('SecretRedactor & buildDiagnosticBundle scrub tokens, API keys, bearer headers, and basic auth URLs without corrupting benign paths', () async {
      final ghToken = '${'gh'}${'p_'}AbCdEf1234567890';
      final ghPat = '${'github'}_pat_1234567890abcdef';
      final skToken = '${'sk'}-proj1234567890abcdef';
      final googleKey = '${'AI'}${'za'}SyD1234567890abcdef';
      final bearer = 'Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig';
      final urlSecret = 'https://alice:supersecretpass@example.com/repo.git';

      // Benign paths and identifiers containing token-like substrings mid-word must stay intact.
      final benignPath = '/home/dev/de${'sk'}-workspace-config/agent-sync';
      final benignTask = 'ta${'sk'}-runner-profile';
      final benignDisk = 'di${'sk'}-backup-test';
      final benignHighP = '${'high'}${'p_'}12345678';
      final benignPat = '${'my'}${'github'}_pat_1234567890';
      final benignGoogle = '${'my'}${'AI'}${'za'}SyD1234567890';

      expect(SecretRedactor.redact(benignPath), benignPath);
      expect(SecretRedactor.redact(benignTask), benignTask);
      expect(SecretRedactor.redact(benignDisk), benignDisk);
      expect(SecretRedactor.redact(benignHighP), benignHighP);
      expect(SecretRedactor.redact(benignPat), benignPat);
      expect(SecretRedactor.redact(benignGoogle), benignGoogle);

      // Real tokens at start-of-string, after '=', ':', space, '(', and inside quotes must still be redacted.
      expect(SecretRedactor.redact(skToken), '<REDACTED_API_KEY>');
      expect(SecretRedactor.redact('token=$skToken'), 'token=<REDACTED>');
      expect(SecretRedactor.redact('key:$skToken'), 'key:<REDACTED_API_KEY>');
      expect(SecretRedactor.redact('use $skToken now'), 'use <REDACTED_API_KEY> now');
      expect(SecretRedactor.redact('($skToken)'), '(<REDACTED_API_KEY>)');
      expect(SecretRedactor.redact('"$skToken"'), '"<REDACTED_API_KEY>"');
      expect(SecretRedactor.redact("'$skToken'"), "'<REDACTED_API_KEY>'");
      expect(SecretRedactor.redact('"$ghToken"'), '"<REDACTED_GH_TOKEN>"');
      expect(SecretRedactor.redact('"$ghPat"'), '"<REDACTED_GH_PAT>"');
      expect(SecretRedactor.redact('"$googleKey"'), '"<REDACTED_GOOGLE_KEY>"');
      expect(
        SecretRedactor.redact(urlSecret),
        'https://<REDACTED>@example.com/repo.git',
      );
      expect(SecretRedactor.redact(bearer), 'Bearer <REDACTED>');

      final launcher = AgentCliLauncher(
        env: env,
        hostEnvOverride: const <String, String>{'PATH': ''},
        probeStandardLocations: false,
      );

      final bundle = await launcher.buildDiagnosticBundle(
        activeAgentsDir: benignPath,
        activeProfileName: benignTask,
        gitBranch: benignDisk,
        recentLogs: <LogEntry>[
          LogEntry(
            timestamp: DateTime.utc(2026, 12, 3, 12, 0),
            level: LogLevel.error,
            category: LogCategory.backup,
            source: 'app',
            message:
                'push failed url=$urlSecret auth="$bearer" token=$ghToken api_key=$skToken gkey=$googleKey',
          ),
        ],
      );

      expect(bundle, contains(benignPath));
      expect(bundle, contains(benignTask));
      expect(bundle, contains(benignDisk));
      expect(bundle, isNot(contains(ghToken)));
      expect(bundle, isNot(contains(skToken)));
      expect(bundle, isNot(contains(googleKey)));
      expect(bundle, isNot(contains('supersecretpass')));
      expect(bundle, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(bundle, contains('https://<REDACTED>@example.com/repo.git'));
      expect(bundle, contains('token=<REDACTED>'));
      expect(bundle, contains('api_key=<REDACTED>'));

      // Quoted assignments, JSON keys, and single-token PAT URLs.
      expect(SecretRedactor.redact('token="my_quoted_secret"'), 'token="<REDACTED>"');
      expect(SecretRedactor.redact("password: 'single_secret'"), "password: '<REDACTED>'");
      expect(
        SecretRedactor.redact('{"api_key": "json_secret_value"}'),
        '{"api_key": "<REDACTED>"}',
      );
      expect(
        SecretRedactor.redact('https://custompat12345@gitlab.example.com/org/repo.git'),
        'https://<REDACTED>@gitlab.example.com/org/repo.git',
      );
    });

    test('DesktopSettings.fromJson validates watcherDebounceMs bounds (100..10000) and falls back to 500', () {
      expect(
        DesktopSettings.fromJson(<String, dynamic>{'watcherDebounceMs': 99})
            .watcherDebounceMs,
        500,
      );
      expect(
        DesktopSettings.fromJson(<String, dynamic>{'watcherDebounceMs': 100})
            .watcherDebounceMs,
        100,
      );
      expect(
        DesktopSettings.fromJson(<String, dynamic>{'watcherDebounceMs': 10000})
            .watcherDebounceMs,
        10000,
      );
      expect(
        DesktopSettings.fromJson(<String, dynamic>{'watcherDebounceMs': 10001})
            .watcherDebounceMs,
        500,
      );
      expect(
        DesktopSettings.fromJson(<String, dynamic>{'watcherDebounceMs': '300'})
            .watcherDebounceMs,
        500,
      );
    });

    test('DesktopSettings.fromJson and SettingsStore.loadSync handle type-mismatched JSON fields without TypeError', () {
      final parsed = DesktopSettings.fromJson(<String, dynamic>{
        'themeMode': 123,
        'defaultTerminal': 123,
        'launchAtStartup': 'yes',
        'startHiddenInTray': 0,
        'minimizeToTrayOnClose': <dynamic>[],
        'watcherDebounceMs': 99999,
        'cliOverrides': <String, dynamic>{
          'agy': 123,
          'codex': true,
          'claude': '  /usr/local/bin/claude  ',
        },
      });
      expect(parsed.themePreference, AppThemePreference.system);
      expect(parsed.defaultTerminal, TerminalKind.system);
      expect(parsed.launchAtStartup, isFalse);
      expect(parsed.startHiddenInTray, isTrue);
      expect(parsed.minimizeToTrayOnClose, isTrue);
      expect(parsed.watcherDebounceMs, 500);
      expect(parsed.cliOverrides, <String, String>{
        'claude': '/usr/local/bin/claude',
      });

      final parsedBadOverrides = DesktopSettings.fromJson(<String, dynamic>{
        'cliOverrides': <dynamic>['not', 'a', 'map'],
      });
      expect(parsedBadOverrides.cliOverrides, isEmpty);

      final settingsFile = File(p.join(appDataDir, 'settings.json'));
      settingsFile.writeAsStringSync(
        '{"themeMode": 123, "defaultTerminal": 123, "watcherDebounceMs": 99999, "cliOverrides": {"agy": 123}}',
      );
      final loaded = SettingsStore(env: env).loadSync();
      expect(loaded.themePreference, AppThemePreference.system);
      expect(loaded.defaultTerminal, TerminalKind.system);
      expect(loaded.watcherDebounceMs, 500);
      expect(loaded.cliOverrides, isEmpty);
    });

    test('starts independent Windows consoles for interactive conversations', () async {
      final bin = p.join(fakeBinDir, 'claude.cmd');
      final launcher = AgentCliLauncher(
        env: env,
        processRunner: _FakeProcessRunner((exe, args, _, _) => EngineResult(
          exitCode: 0, stdout: '', stderr: '', duration: Duration.zero,
          executable: exe, arguments: args,
        )),
        isWindowsOverride: true,
        isMacOSOverride: false,
        isExecutableOverride: (candidate) => candidate == bin,
      );
      String decode(String command) {
        final bytes = base64Decode(command);
        return String.fromCharCodes([
          for (var i = 0; i < bytes.length; i += 2)
            bytes[i] | (bytes[i + 1] << 8),
        ]);
      }

      for (final terminal in [
        TerminalKind.system,
        TerminalKind.powershell,
        TerminalKind.windowsTerminal,
      ]) {
        final result = await launcher.launch(
          CliLaunchRequest(
            agent: AgentKind.claude,
            activeProfilePath: agentsDir,
            prompt: "技能 'test'",
            inTerminal: true,
            separateConsole: true,
            terminalOverride: terminal,
          ),
          settings: DesktopSettings(cliOverrides: {'claude': bin}),
        );
        if (terminal == TerminalKind.windowsTerminal) {
          expect(result.executable, 'wt.exe');
          expect(result.arguments.take(5),
              ['-d', agentsDir, 'powershell.exe', '-NoExit', '-EncodedCommand']);
          expect(decode(result.arguments.last), contains("& '$bin' '技能 ''test'''"));
          continue;
        }
        expect(result.executable, 'powershell.exe');
        expect(result.arguments.take(3), ['-NoProfile', '-NonInteractive', '-EncodedCommand']);
        final script = decode(result.arguments.last);
        expect(script, startsWith('Start-Process -FilePath'));
        expect(script, contains("-WorkingDirectory '$agentsDir'"));
        expect(script, isNot(contains('-Wait')));
        if (terminal == TerminalKind.system) {
          expect(script, contains("-FilePath 'cmd.exe'"));
          expect(script, contains('技能'));
        } else {
          expect(script, contains("-FilePath 'powershell.exe'"));
          final childCommand = RegExp(r'-NoExit -EncodedCommand ([A-Za-z0-9+/=]+)')
              .firstMatch(script)!.group(1)!;
          expect(decode(childCommand), contains("'技能 ''test'''"));
        }
      }
    });

    test('runs the conversation in a shell on iTerm and falls back from Warp', () async {
      final bin = p.join(fakeBinDir, 'claude');
      final launcher = AgentCliLauncher(
        env: env,
        processRunner: _FakeProcessRunner((exe, args, _, _) => EngineResult(
          exitCode: 0, stdout: '', stderr: '', duration: Duration.zero,
          executable: exe, arguments: args,
        )),
        isMacOSOverride: true,
        isWindowsOverride: false,
        isExecutableOverride: (candidate) => candidate == bin,
      );
      for (final terminal in [TerminalKind.iterm2, TerminalKind.warp]) {
        final result = await launcher.launch(
          CliLaunchRequest(
            agent: AgentKind.claude,
            activeProfilePath: agentsDir,
            prompt: 'Discuss the skill',
            inTerminal: true,
            separateConsole: true,
            terminalOverride: terminal,
          ),
          settings: DesktopSettings(cliOverrides: {'claude': bin}),
        );
        expect(result.executable, 'osascript');
        expect(result.arguments.last, contains('Discuss the skill'));
        expect(
          result.arguments.last,
          contains(terminal == TerminalKind.iterm2 ? '/bin/sh -c' : 'Terminal'),
        );
      }
    });

    test('escapes Windows cmd.exe metacharacters without quote breakout or %VAR% expansion, and preserves cwd on Ghostty', () async {
      String? capturedExe;
      List<String>? capturedArgs;
      final runner = _FakeProcessRunner((exe, args, envMap, cwd) {
        capturedExe = exe;
        capturedArgs = args;
        return EngineResult(
          exitCode: 0,
          stdout: '',
          stderr: '',
          duration: Duration.zero,
          executable: exe,
          arguments: args,
        );
      });

      final winBin = p.join(fakeBinDir, 'claude.exe');
      final winLauncher = AgentCliLauncher(
        env: env,
        processRunner: runner,
        isWindowsOverride: true,
        isMacOSOverride: false,
        hostEnvOverride: <String, String>{'PATH': fakeBinDir},
        probeStandardLocations: false,
        isExecutableOverride: (candidate) => candidate == winBin,
      );

      final advPrompt = 'hello " & calc.exe & echo "%PATH%\r\nline2\\';
      final cmdRes = await winLauncher.launch(
        CliLaunchRequest(
          agent: AgentKind.claude,
          activeProfilePath: agentsDir,
          prompt: advPrompt,
          inTerminal: true,
          terminalOverride: TerminalKind.cmd,
        ),
      );
      expect(cmdRes.launched, isTrue);
      expect(capturedExe, 'cmd.exe');
      expect(capturedArgs, hasLength(2));
      expect(capturedArgs![0], '/k');
      final cmdLine = capturedArgs![1];
      expect(cmdLine, isNot(contains(r'hello \"')));
      expect(cmdLine, isNot(contains(r'\" &')));
      expect(cmdLine, contains('"" & calc.exe & echo ""%%PATH%%'));
      expect(cmdLine, isNot(contains('\n')));
      expect(cmdLine, isNot(contains('\r')));
      expect(cmdLine, endsWith(r'\\"'));

      final macBin = p.join(fakeBinDir, 'claude');
      final macLauncher = AgentCliLauncher(
        env: env,
        processRunner: runner,
        isWindowsOverride: false,
        isMacOSOverride: true,
        probeStandardLocations: false,
        isExecutableOverride: (candidate) => candidate == macBin,
      );

      final ghosttyRes = await macLauncher.launch(
        CliLaunchRequest(
          agent: AgentKind.claude,
          activeProfilePath: agentsDir,
          prompt: 'fix bug',
          inTerminal: true,
          terminalOverride: TerminalKind.ghostty,
        ),
        settings: DesktopSettings(cliOverrides: {'claude': macBin}),
      );
      expect(ghosttyRes.launched, isTrue);
      expect(capturedExe, 'open');
      expect(
        capturedArgs,
        <String>[
          '-a',
          'Ghostty',
          '--args',
          '--working-directory=$agentsDir',
          '-e',
          macBin,
          'fix bug',
        ],
      );
    });

    test('resolves interactive prompt flags per agent without duplicating explicit flags', () async {
      final captured = <String, List<String>>{};
      final runner = _FakeProcessRunner((exe, args, _, _) {
        captured[p.basename(exe)] = args;
        return EngineResult(
          exitCode: 0,
          stdout: '',
          stderr: '',
          duration: Duration.zero,
          executable: exe,
          arguments: args,
        );
      });

      final bins = <AgentKind, String>{
        for (final agent in <AgentKind>[
          AgentKind.agy,
          AgentKind.opencode,
          AgentKind.claude,
          AgentKind.codex,
          AgentKind.mcode,
        ])
          agent: p.join(fakeBinDir, agent.cliCommand),
      };

      final launcher = AgentCliLauncher(
        env: env,
        processRunner: runner,
        isMacOSOverride: true,
        isWindowsOverride: false,
        probeStandardLocations: false,
        isExecutableOverride: (candidate) => bins.values.contains(candidate),
      );

      final overrides = <String, String>{
        for (final entry in bins.entries) entry.key.cliCommand: entry.value,
      };
      const prompt = 'Resolve git divergence carefully';

      for (final agent in bins.keys) {
        final res = await launcher.launch(
          CliLaunchRequest(
            agent: agent,
            activeProfilePath: agentsDir,
            prompt: prompt,
            inTerminal: false,
          ),
          settings: DesktopSettings(cliOverrides: overrides),
        );
        expect(res.launched, isTrue, reason: res.errorMessage);
      }

      expect(captured['agy'], <String>['--prompt-interactive', prompt]);
      expect(captured['opencode'], <String>['--prompt', prompt]);
      expect(captured['claude'], <String>[prompt]);
      expect(captured['codex'], <String>[prompt]);
      expect(captured['mcode'], <String>[prompt]);

      // Explicit caller prompt flag must not be duplicated.
      final explicitRes = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.agy,
          activeProfilePath: agentsDir,
          extraArgs: const <String>['--prompt-interactive'],
          prompt: prompt,
          inTerminal: false,
        ),
        settings: DesktopSettings(cliOverrides: overrides),
      );
      expect(explicitRes.launched, isTrue, reason: explicitRes.errorMessage);
      expect(captured['agy'], <String>['--prompt-interactive', prompt]);
    });

    test('launches multiline >1500-byte macOS Terminal and iTerm2 handoffs via self-cleaning scripts', () async {
      final traceFile = File(p.join(appDataDir, 'agy_trace.txt'));
      final fakeAgy = File(p.join(fakeBinDir, 'agy-multiline'))
        ..writeAsStringSync(
          '#!/bin/sh\n'
          'printf "%s\\n" "\$1" > ${_traceQuote(traceFile.path)}\n'
          'printf "%s" "\$2" >> ${_traceQuote(traceFile.path)}\n',
        );
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['+x', fakeAgy.path]);
      }

      final macLauncher = AgentCliLauncher(
        env: env,
        processRunner: _FakeProcessRunner((exe, args, _, _) => EngineResult(
              exitCode: 0,
              stdout: '',
              stderr: '',
              duration: Duration.zero,
              executable: exe,
              arguments: args,
            )),
        isMacOSOverride: true,
        isWindowsOverride: false,
        probeStandardLocations: false,
        isExecutableOverride: (candidate) => candidate == fakeAgy.path,
      );

      final longPrompt = [
        'Task: Resolve Git branch divergence with "quotes", \'single\', \$HOME, and `id`.',
        '说明：保留双边规则与技能配置，绝不执行 force push。',
        for (var i = 0; i < 30; i++)
          "- Drift item $i: ${p.join(agentsDir, 'rules', 'rule-$i.md')}",
      ].join('\n');
      expect(utf8.encode(longPrompt).length, greaterThan(1500));

      for (final terminal in <TerminalKind>[
        TerminalKind.terminalApp,
        TerminalKind.iterm2,
      ]) {
        if (traceFile.existsSync()) traceFile.deleteSync();
        final res = await macLauncher.launch(
          CliLaunchRequest(
            agent: AgentKind.agy,
            activeProfilePath: agentsDir,
            prompt: longPrompt,
            inTerminal: true,
            terminalOverride: terminal,
          ),
          settings: DesktopSettings(cliOverrides: <String, String>{'agy': fakeAgy.path}),
        );
        expect(res.launched, isTrue);
        expect(res.executable, 'osascript');
        expect(res.arguments[0], '-e');
        expect(res.arguments, hasLength(4));
        expect(
          res.arguments[1],
          contains(terminal == TerminalKind.iterm2 ? 'iTerm' : 'Terminal'),
        );

        final runnerCmd = res.arguments[2];
        expect(runnerCmd, isNot(contains('\n')));
        expect(runnerCmd, isNot(contains('\r')));
        expect(utf8.encode(runnerCmd).length, lessThan(512));
        expect(res.arguments[3], contains('--prompt-interactive'));

        if (!Platform.isWindows) {
          final match = RegExp(r'/bin/sh (\x27[^\x27]+\x27|\S+)')
              .firstMatch(runnerCmd);
          expect(match, isNotNull, reason: runnerCmd);
          final rawPath = match!.group(1)!;
          final scriptPath = rawPath.startsWith("'")
              ? rawPath.substring(1, rawPath.length - 1).replaceAll("'\\''", "'")
              : rawPath;
          expect(File(scriptPath).existsSync(), isTrue);

          final run = Process.runSync('/bin/sh', <String>[scriptPath]);
          expect(run.exitCode, 0, reason: run.stderr.toString());
          expect(File(scriptPath).existsSync(), isFalse);
          expect(traceFile.existsSync(), isTrue);
          expect(
            traceFile.readAsStringSync(),
            '--prompt-interactive\n$longPrompt',
          );
        }
      }
    });

    test('prefers cursor-agent ahead of cursor, adds agent subcommand for cursor wrapper, and wraps iTerm2 in /bin/sh -c even when separateConsole is false', () async {
      final ideDir = Directory(p.join(tempRoot.path, 'ide-bin'))
        ..createSync(recursive: true);
      final agentDir = Directory(p.join(tempRoot.path, 'agent-bin'))
        ..createSync(recursive: true);
      final cursorIde = p.join(ideDir.path, 'cursor');
      final cursorAgent = p.join(agentDir.path, 'cursor-agent');
      final runner = _FakeProcessRunner(
        (exe, args, _, _) => EngineResult(
          exitCode: 0,
          stdout: '',
          stderr: '',
          duration: Duration.zero,
          executable: exe,
          arguments: args,
        ),
      );

      final launcherWithBoth = AgentCliLauncher(
        env: env,
        processRunner: runner,
        isMacOSOverride: true,
        isWindowsOverride: false,
        hostEnvOverride: <String, String>{'PATH': '${ideDir.path}:${agentDir.path}'},
        probeStandardLocations: false,
        isExecutableOverride: (cand) => cand == cursorIde || cand == cursorAgent,
      );
      final probed = await launcherWithBoth.probeAgent(AgentKind.cursor);
      expect(probed.resolvedPath, cursorAgent);

      final launcherIdeOnly = AgentCliLauncher(
        env: env,
        processRunner: runner,
        isMacOSOverride: true,
        isWindowsOverride: false,
        hostEnvOverride: <String, String>{'PATH': ideDir.path},
        probeStandardLocations: false,
        isExecutableOverride: (cand) => cand == cursorIde,
      );
      final res = await launcherIdeOnly.launch(
        CliLaunchRequest(
          agent: AgentKind.cursor,
          activeProfilePath: agentsDir,
          prompt: 'Check drift',
          inTerminal: true,
          separateConsole: false,
          terminalOverride: TerminalKind.iterm2,
        ),
      );
      expect(res.executable, 'osascript');
      expect(res.arguments.last, contains('/bin/sh -c'));
      expect(
        res.arguments.last,
        contains(r"'\\''agent'\\'' '\\''Check drift'\\''"),
      );

      // Preserves --print and keeps 'agent' ahead of extraArgs.
      final printRes = await launcherIdeOnly.launch(
        CliLaunchRequest(
          agent: AgentKind.cursor,
          activeProfilePath: agentsDir,
          prompt: 'Check drift',
          promptArgMode: PromptArgMode.printFlag,
          extraArgs: const <String>['--model', 'sonnet'],
          inTerminal: false,
        ),
      );
      expect(
        printRes.arguments,
        <String>['agent', '--model', 'sonnet', '--print', 'Check drift'],
      );

      // Windows cursor.cmd path is recognized via _contextForPath even on POSIX hosts.
      const winBin = r'C:\win-bin';
      final winCursorCmd = p.windows.join(winBin, 'cursor.cmd');
      final winLauncher = AgentCliLauncher(
        env: env,
        processRunner: runner,
        isMacOSOverride: false,
        isWindowsOverride: true,
        hostEnvOverride: <String, String>{
          'PATH': winBin,
          'PATHEXT': '.CMD;.EXE',
        },
        probeStandardLocations: false,
        isExecutableOverride: (cand) =>
            cand.toLowerCase() == winCursorCmd.toLowerCase(),
      );
      final winRes = await winLauncher.launch(
        CliLaunchRequest(
          agent: AgentKind.cursor,
          activeProfilePath: agentsDir,
          prompt: 'Check drift',
          promptArgMode: PromptArgMode.printFlag,
          inTerminal: false,
        ),
      );
      expect(winRes.arguments, <String>['agent', '--print', 'Check drift']);
    });
  });
}

String _traceQuote(String value) {
  return "'${value.replaceAll("'", "'\\''")}'";
}

class _FakeProcessRunner implements ProcessRunner {
  _FakeProcessRunner(this.onRun);

  final EngineResult Function(
    String executable,
    List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
  ) onRun;

  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration? timeout,
    CancellationToken? cancelToken,
  }) async {
    return onRun(executable, arguments, environment, workingDirectory);
  }
}
