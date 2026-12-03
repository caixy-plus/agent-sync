import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/cli_quick_launcher_bar.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/features/settings/widgets/cli_and_watcher_card.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

class _FailingTerminalProcessRunner extends E2ESyncProcessRunner {
  _FailingTerminalProcessRunner();

  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  }) async {
    final base = p.basename(executable).toLowerCase();
    final isTerminal = base == 'osascript' ||
        base == 'wt.exe' ||
        base == 'cmd.exe' ||
        base == 'powershell.exe' ||
        (base == 'open' && arguments.contains('-a'));
    if (isTerminal) {
      return EngineResult(
        exitCode: 42,
        stdout: '',
        stderr: 'ERR: auth missing',
        duration: Duration.zero,
        executable: executable,
        arguments: List<String>.unmodifiable(arguments),
      );
    }
    return super.run(
      executable: executable,
      arguments: arguments,
      environment: environment,
      workingDirectory: workingDirectory,
      timeout: timeout,
      cancelToken: cancelToken,
    );
  }
}

void main() {
  group('Tier 2 Group B — F04: AI CLI Quick Launcher Boundaries', () {
    testWidgets(
      'E2E-T2-F04-01: missing CLI binary fails cleanly via AgentCliLauncher and pill tap navigates to SettingsScreen',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late CliProbeStatus probed;
        late CliLaunchResult launchRes;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f04_01_');
          await initAndSync(sandbox, template: TemplateKind.minimal);

          final launcher = createSandboxCliLauncher(sandbox);
          probed = await launcher.probeAgent(AgentKind.claude);
          launchRes = await launcher.launch(
            CliLaunchRequest(
              agent: AgentKind.claude,
              activeProfilePath: sandbox.agentsDir,
              extraArgs: const <String>['--version'],
              inTerminal: false,
            ),
          );
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        expect(probed.isAvailable, isFalse);
        expect(launchRes.launched, isFalse);
        expect(launchRes.errorMessage, contains('not found'));

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.overview,
        );
        expect(find.byType(OverviewScreen), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(CliQuickLauncherBar),
            matching: find.text('Claude Code'),
          ),
        );
        await pumpUntilSettled(tester);

        expect(find.byType(SettingsScreen), findsOneWidget);
      },
    );

    test(
      'E2E-T2-F04-02: non-executable file in binDir is rejected by AgentCliLauncher probe and launch',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f04_02_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        await initAndSync(sandbox, template: TemplateKind.minimal);

        final nonExecPath = p.join(sandbox.binDir, 'claude');
        File(nonExecPath).writeAsStringSync('#!/bin/sh\necho should-not-run\n');
        if (!Platform.isWindows) {
          Process.runSync('chmod', <String>['644', nonExecPath]);
        }

        final launcher = createSandboxCliLauncher(sandbox);
        final probed = await launcher.probeAgent(AgentKind.claude);
        if (!Platform.isWindows) {
          expect(probed.isAvailable, isFalse);
          final res = await launcher.launch(
            CliLaunchRequest(
              agent: AgentKind.claude,
              activeProfilePath: sandbox.agentsDir,
              inTerminal: false,
            ),
          );
          expect(res.launched, isFalse);
        }
      },
    );

    test(
      'E2E-T2-F04-03: non-existent active profile cwd blocks AgentCliLauncher.launch without falling back',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f04_03_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        sandbox.createFakeCliBinary('agy');
        final missingProfileDir = p.join(sandbox.rootDir, 'deleted-profile');
        expect(Directory(missingProfileDir).existsSync(), isFalse);

        final launcher = createSandboxCliLauncher(sandbox);
        final res = await launcher.launch(
          CliLaunchRequest(
            agent: AgentKind.agy,
            activeProfilePath: missingProfileDir,
            extraArgs: const <String>['--status'],
            inTerminal: false,
          ),
        );
        expect(res.launched, isFalse);
        expect(res.errorMessage, contains('does not exist'));
        expect(sandbox.fakeCliTraceFile('agy').existsSync(), isFalse);
      },
    );

    testWidgets(
      'E2E-T2-F04-04: fake CLI non-zero exit code propagates via AgentCliLauncher and surfaces SnackBar on OverviewScreen',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late CliLaunchResult res;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f04_04_');
          await initAndSync(sandbox, template: TemplateKind.minimal);
          final failScript = p.join(sandbox.binDir, 'opencode');
          File(failScript).writeAsStringSync(
            '#!/bin/sh\necho "ERR: auth missing" >&2\nexit 42\n',
          );
          if (!Platform.isWindows) {
            Process.runSync('chmod', <String>['755', failScript]);
          }

          final launcher = createSandboxCliLauncher(sandbox);
          res = await launcher.launch(
            CliLaunchRequest(
              agent: AgentKind.opencode,
              activeProfilePath: sandbox.agentsDir,
              extraArgs: const <String>['run'],
              inTerminal: false,
            ),
          );
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        expect(res.launched, isFalse);
        expect(res.engineResult?.exitCode, 42);
        expect(res.errorMessage, contains('ERR: auth missing'));

        final failingRunner = _FailingTerminalProcessRunner();
        final uiLauncher = createSandboxCliLauncher(
          sandbox,
          processRunner: failingRunner,
        );
        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.overview,
          cliLauncher: uiLauncher,
        );

        await tester.tap(
          find.descendant(
            of: find.byType(CliQuickLauncherBar),
            matching: find.text('OpenCode'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.textContaining('ERR: auth missing'), findsOneWidget);
      },
    );

    test(
      'E2E-T2-F04-05: dangling symlink CLI binary in binDir is treated as unavailable by AgentCliLauncher',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f04_05_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final dangling = Link(p.join(sandbox.binDir, 'codex'));
        dangling.createSync(p.join(sandbox.rootDir, 'missing-target-binary'));

        final launcher = createSandboxCliLauncher(sandbox);
        final probed = await launcher.probeAgent(AgentKind.codex);
        expect(probed.isAvailable, isFalse);
      },
    );
  });

  group('Tier 2 Group B — F17: AI CLI Path Detection & Diagnostics Boundaries', () {
    testWidgets(
      'E2E-T2-F17-01: invalid custom override path shows overrideError in CliAndWatcherCard and clears via UI',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late Directory dirNotFile;
        late String missingPath;
        late CliProbeStatus agyProbe;
        late CliProbeStatus claudeProbe;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f17_01_');
          await initAndSync(sandbox, template: TemplateKind.minimal);

          dirNotFile = Directory(p.join(sandbox.rootDir, 'dir-as-cli'))
            ..createSync(recursive: true);
          missingPath = p.join(sandbox.rootDir, 'missing-cli-bin');

          final store = SettingsStore(env: sandbox.envContext);
          store.saveSync(
            DesktopSettings(
              cliOverrides: <String, String>{
                'agy': dirNotFile.path,
                'claude': missingPath,
              },
            ),
          );
          final launcher =
              createSandboxCliLauncher(sandbox, settingsStore: store);

          agyProbe = await launcher.probeAgent(AgentKind.agy);
          claudeProbe = await launcher.probeAgent(AgentKind.claude);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        expect(agyProbe.isAvailable, isFalse);
        expect(agyProbe.overrideError, isNotNull);
        expect(claudeProbe.isAvailable, isFalse);
        expect(claudeProbe.overrideError, isNotNull);

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.settings,
        );
        expect(find.byType(CliAndWatcherCard), findsOneWidget);
        expect(find.text(agyProbe.overrideError!), findsOneWidget);

        // Open AGY override dialog and clear custom override via '清除覆盖'.
        await tester.tap(find.byIcon(Icons.edit_outlined).first);
        await tester.pumpAndSettle();
        expect(find.text('清除覆盖'), findsOneWidget);
        await tester.tap(find.text('清除覆盖'));
        await pumpUntilSettled(tester);

        expect(find.text(agyProbe.overrideError!), findsNothing);

        // Re-open AGY override dialog, save a bad override path, verify red error renders.
        final badOverride = p.join(sandbox.rootDir, 'newly-missing-agy');
        await tester.tap(find.byIcon(Icons.edit_outlined).first);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, badOverride);
        await tester.tap(find.text('保存路径'));
        await pumpUntilSettled(tester);

        expect(find.textContaining('does not exist'), findsWidgets);
      },
    );

    test(
      'E2E-T2-F17-02: all CLIs missing from PATH keeps init/sync/doctor/checkAll 100% functional',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f17_02_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final launcher = createSandboxCliLauncher(sandbox);
        final statuses = await launcher.probeAll();
        expect(statuses.every((CliProbeStatus s) => !s.isAvailable), isTrue);

        final engine = await initAndSync(sandbox, template: TemplateKind.standard);
        final doctor = await engine.doctor(agentsDir: sandbox.agentsDir);
        final check = await engine.checkAll(agentsDir: sandbox.agentsDir);

        expect(doctor.isHealthy, isTrue);
        expect(check.passed, isTrue);
      },
    );

    test(
      'E2E-T2-F17-03: AgentCliLauncher.buildDiagnosticBundle & SecretRedactor redact ghp/sk/AIza/Bearer secrets dynamically',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f17_03_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final tokenA = '${'gh' 'p_'}AbCdEf1234567890';
        final tokenB = '${'sk' '-'}projTestSecret9876543210';
        final tokenC = '${'AI' 'za'}SyDummyKey1234567890abcd';
        const tokenD = 'Bearer dummy_jwt_token_xyz_123';

        final launcher = createSandboxCliLauncher(sandbox);
        final bundle = await launcher.buildDiagnosticBundle(
          activeAgentsDir: sandbox.agentsDir,
          recentLogs: <LogEntry>[
            LogEntry(
              timestamp: DateTime.utc(2026, 12, 3, 12, 0),
              level: LogLevel.warn,
              category: LogCategory.backup,
              message: 'auth $tokenA openai $tokenB gemini $tokenC header $tokenD',
              source: 'app',
            ),
          ],
        );

        expect(bundle, contains('Active AGENTS_DIR: ${sandbox.agentsDir}'));
        expect(bundle, isNot(contains(tokenA)));
        expect(bundle, isNot(contains(tokenB)));
        expect(bundle, isNot(contains(tokenC)));
        expect(bundle, isNot(contains('dummy_jwt_token_xyz_123')));
        expect(bundle, contains('<REDACTED_GH_TOKEN>'));
        expect(bundle, contains('<REDACTED_API_KEY>'));
        expect(bundle, contains('<REDACTED_GOOGLE_KEY>'));
        expect(bundle, contains('Bearer <REDACTED>'));
      },
    );

    test(
      'E2E-T2-F17-04: malformed non-UTF-8 bytes in sync.log do not crash diagnostic tailing',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f17_04_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final logFile = File(p.join(sandbox.agentsDir, '.generated', 'sync.log'));
        logFile.parent.createSync(recursive: true);
        logFile.writeAsBytesSync(<int>[
          ...utf8.encode('=== [2026-12-03 10:00:00] triggered sync (rc=0) ===\n'),
          0xff,
          0xfe,
          0xfd,
          ...utf8.encode(' trailing-ok\n'),
        ]);

        final tailer = LogTailer(logFilePath: logFile.path);
        addTearDown(tailer.dispose);

        final entries = tailer.readExisting();
        expect(entries.length, 2);
        expect(entries.first.category, LogCategory.sync);
        expect(entries.last.message, contains('trailing-ok'));
      },
    );

    testWidgets(
      'E2E-T2-F17-05: auto-launch toggle blocked and SettingsScreen watcher guard surfaces ErrorBanner in isolated mode',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f17_05_');
          await initAndSync(sandbox, template: TemplateKind.minimal);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final win = FakeWindowBridge();
        final tray = FakeTrayBridge();
        final auto = FakeAutoLaunchBridge();
        final coordinator = WindowTrayCoordinator(
          env: sandbox.envContext,
          windowBridge: win,
          trayBridge: tray,
          autoLaunchBridge: auto,
          isMacOSOverride: true,
        );
        await coordinator.initialize(startHidden: true);

        final enabledResult = await coordinator.setLaunchAtStartup(true);
        final checkEnabled = await coordinator.isLaunchAtStartupEnabled();

        expect(enabledResult, isFalse);
        expect(checkEnabled, isFalse);
        expect(auto.calls, isEmpty);
        expect(win.isVisible, isFalse);
        expect(win.lastSkipTaskbar, isTrue);

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.settings,
        );
        expect(find.byType(SettingsScreen), findsOneWidget);

        await tester.ensureVisible(find.text('启动进程监听'));
        await tester.tap(find.text('启动进程监听'));
        await pumpUntilSettled(tester);

        expect(find.byType(ErrorBanner), findsOneWidget);
        expect(find.text('隔离测试模式默认未开启系统 FSEvents 监听。'), findsOneWidget);
      },
    );
  });
}
