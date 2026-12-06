import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/cli_quick_launcher_bar.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/shared/widgets/app_shell.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 1 Group B — F04: AI CLI Quick Launcher Bar', () {
    test(
        'E2E-T1-F04-01: AgentCliLauncher runs fake AGY/Claude/OpenCode/Codex in active profile cwd',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f04_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal);
      final launcher = createSandboxCliLauncher(sandbox);
      final resolvedCwd = resolvedDirPath(sandbox.agentsDir);

      for (final agent in <AgentKind>[
        AgentKind.agy,
        AgentKind.claude,
        AgentKind.opencode,
        AgentKind.codex,
      ]) {
        sandbox.createFakeCliBinary(
          agent.cliCommand,
          stdoutText: 'launched-${agent.cliCommand}',
        );
        final res = await launcher.launch(
          CliLaunchRequest(
            agent: agent,
            activeProfilePath: sandbox.agentsDir,
            extraArgs: const <String>['--version'],
            inTerminal: false,
          ),
        );
        expect(res.launched, isTrue, reason: res.errorMessage);
        expect(res.engineResult?.stdout.trim(), 'launched-${agent.cliCommand}');

        final trace =
            sandbox.fakeCliTraceFile(agent.cliCommand).readAsStringSync();
        expect(trace, contains('cwd=$resolvedCwd'));
      }
    });

    test(
        'E2E-T1-F04-02: AgentCliLauncher spawned CLI inherits strictly isolated HOME and AGENTS_DIR',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f04_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal);

      final probeScript = p.join(sandbox.binDir, 'agy');
      File(probeScript).writeAsStringSync(
        '#!/bin/sh\n'
        'printf "HOME=%s\\nAGENTS_DIR=%s\\nTOOL=%s\\nNOTIFY=%s\\nSCHED=%s\\n" '
        '"\$HOME" "\$AGENTS_DIR" "\$AGENT_SYNC_TOOL_DIR" '
        '"\$AGENTS_NO_NOTIFY" "\$AGENTS_NO_SCHEDULE_LOAD"\n',
      );
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['755', probeScript]);
      }

      final launcher = createSandboxCliLauncher(sandbox);
      final res = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.agy,
          activeProfilePath: sandbox.agentsDir,
          inTerminal: false,
        ),
      );
      expect(res.launched, isTrue, reason: res.errorMessage);
      final out = res.engineResult!.stdout;
      expect(out, contains('HOME=${sandbox.homeDir}'));
      expect(out, contains('AGENTS_DIR=${sandbox.agentsDir}'));
      expect(out, contains('TOOL=${sandbox.toolDir}'));
      expect(out, contains('NOTIFY=1'));
      expect(out, contains('SCHED=1'));
    });

    test(
        'E2E-T1-F04-03: AgentCliLauncher preserves prompt args with spaces and paths verbatim',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f04_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.minimal);
      sandbox.createFakeCliBinary('claude');
      final prompt =
          'Review ${sandbox.agentsDir}/global/instructions.md without extra questions';

      final launcher = createSandboxCliLauncher(sandbox);
      final res = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.claude,
          activeProfilePath: sandbox.agentsDir,
          prompt: prompt,
          promptArgMode: PromptArgMode.printFlag,
          inTerminal: false,
        ),
      );
      expect(res.launched, isTrue, reason: res.errorMessage);

      final trace = sandbox.fakeCliTraceFile('claude').readAsStringSync();
      expect(trace, contains('cwd=${resolvedDirPath(sandbox.agentsDir)}'));
      expect(trace, contains(prompt));
    });

    test(
        'E2E-T1-F04-04: switching active profile via ProfileManager routes AgentCliLauncher cwd to new profile',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f04_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final manager = ProfileManager(
        env: sandbox.envContext,
        engine: CliEngineAdapter(env: sandbox.envContext),
      );
      addTearDown(manager.dispose);

      final profileA = p.join(sandbox.rootDir, 'profiles', 'work-a');
      final profileB = p.join(sandbox.rootDir, 'profiles', 'work-b');
      final a = await manager.createFromBuiltInTemplate(
        name: 'work-a',
        template: TemplateKind.minimal,
        targetPath: profileA,
        setActive: true,
      );
      final b = await manager.createFromBuiltInTemplate(
        name: 'work-b',
        template: TemplateKind.minimal,
        targetPath: profileB,
      );

      sandbox.createFakeCliBinary('codex');
      final launcher = createSandboxCliLauncher(sandbox);

      final active1 = await manager.getActiveProfile();
      expect(active1?.id, a.id);
      final resA = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.codex,
          activeProfilePath: active1!.path,
          extraArgs: const <String>['status'],
          inTerminal: false,
        ),
      );
      expect(resA.launched, isTrue);

      await manager.switchProfile(b.id);
      final active2 = await manager.getActiveProfile();
      expect(active2?.id, b.id);
      final resB = await launcher.launch(
        CliLaunchRequest(
          agent: AgentKind.codex,
          activeProfilePath: active2!.path,
          extraArgs: const <String>['status'],
          inTerminal: false,
        ),
      );
      expect(resB.launched, isTrue);

      final traceLines = sandbox
          .fakeCliTraceFile('codex')
          .readAsStringSync()
          .split('\n')
          .where((String l) => l.startsWith('cwd='))
          .toList();
      expect(traceLines, <String>[
        'cwd=${resolvedDirPath(profileA)}',
        'cwd=${resolvedDirPath(profileB)}',
      ]);
    });

    testWidgets(
        'E2E-T1-F04-05: OverviewScreen quick launcher renders detected CLIs and launches cleanly keeping canonical files intact',
        (WidgetTester tester) async {
      late IsolatedSandbox sandbox;
      late Map<String, String> before;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f04_05_');
        await initAndSync(sandbox, template: TemplateKind.standard);
        for (final cli in <String>['agy', 'claude', 'opencode', 'codex', 'mcode']) {
          sandbox.createFakeCliBinary(cli);
        }
        before = sandbox.snapshotTree(Directory(sandbox.agentsDir));
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final runner = E2ESyncProcessRunner(interceptTerminalCommands: true);
      final launcher = createSandboxCliLauncher(sandbox, processRunner: runner);
      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        processRunner: runner,
        cliLauncher: launcher,
      );

      expect(find.byType(OverviewScreen), findsOneWidget);
      expect(find.text('一键调用智能体管理当前配置目录'), findsOneWidget);
      final launcherBar = find.byType(CliQuickLauncherBar);
      expect(launcherBar, findsOneWidget);

      runner.calls.clear();
      const pillSpecs = <(AgentKind, String)>[
        (AgentKind.agy, 'AGY'),
        (AgentKind.claude, 'Claude Code'),
        (AgentKind.opencode, 'OpenCode'),
        (AgentKind.codex, 'Codex'),
        (AgentKind.mcode, 'MiniMax Code'),
      ];
      for (final (_, label) in pillSpecs) {
        final pill = find.descendant(
          of: launcherBar,
          matching: find.text(label),
        );
        expect(pill, findsOneWidget);
        await tester.ensureVisible(pill);
        await tester.tap(pill);
        await pumpUntilSettled(tester);
      }

      expect(runner.calls, hasLength(5));
      for (var i = 0; i < pillSpecs.length; i++) {
        final (agent, _) = pillSpecs[i];
        final call = runner.calls[i];
        expect(call.cwd, isNotNull);
        expect(
          resolvedDirPath(call.cwd!),
          resolvedDirPath(sandbox.agentsDir),
        );
        expect(call.env?['HOME'], sandbox.homeDir);
        expect(call.env?['AGENTS_DIR'], sandbox.agentsDir);
        expect(call.env?['AGENTS_NO_NOTIFY'], '1');
        expect(call.env?['AGENTS_NO_SCHEDULE_LOAD'], '1');
        final expectedCliPath = p.join(sandbox.binDir, agent.cliCommand);
        final fullInvocation = '${call.exe} ${call.args.join(' ')}';
        expect(fullInvocation, contains(expectedCliPath));
      }

      expect(sandbox.snapshotTree(Directory(sandbox.agentsDir)), equals(before));
    });
  });

  group('Tier 1 Group B — F17: AI CLI Path Detection & Diagnostics', () {
    test(
        'E2E-T1-F17-01: AgentCliLauncher.probeAll resolves executable agy/claude/opencode/codex/cursor in sandbox binDir',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f17_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final expected = <AgentKind, String>{};
      for (final agent in AgentKind.values) {
        expected[agent] = sandbox.createFakeCliBinary(agent.cliCommand);
      }

      final launcher = createSandboxCliLauncher(sandbox);
      final statuses = await launcher.probeAll();
      expect(statuses, hasLength(6));
      for (final st in statuses) {
        expect(st.isAvailable, isTrue, reason: '${st.command} should be found');
        expect(st.resolvedPath, expected[st.agent]);
      }
    });

    test(
        'E2E-T1-F17-02: SettingsStore cliOverrides takes precedence over PATH in AgentCliLauncher.probeAgent',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f17_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final pathClaude =
          sandbox.createFakeCliBinary('claude', stdoutText: 'from-path');
      final customDir = Directory(p.join(sandbox.rootDir, 'custom_cli'))
        ..createSync(recursive: true);
      final customClaude = p.join(customDir.path, 'claude-custom');
      File(customClaude).writeAsStringSync('#!/bin/sh\necho from-custom\n');
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['755', customClaude]);
      }

      final store = SettingsStore(env: sandbox.envContext);
      store.saveSync(
        DesktopSettings(
          cliOverrides: <String, String>{'claude': customClaude},
          defaultTerminal: TerminalKind.system,
        ),
      );

      final launcher = createSandboxCliLauncher(sandbox, settingsStore: store);
      final probed = await launcher.probeAgent(AgentKind.claude);

      expect(probed.isAvailable, isTrue);
      expect(probed.isCustomOverride, isTrue);
      expect(probed.resolvedPath, isNot(pathClaude));
      expect(probed.resolvedPath, customClaude);
    });

    test(
        'E2E-T1-F17-03: AgentCliLauncher.buildDiagnosticBundle collects sandbox env, doctor, 5-agent state, and logs',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f17_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final doctor = await engine.doctor(agentsDir: sandbox.agentsDir);
      final agents = const AgentTargetParser().inspectAll(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );

      final logFile = File(p.join(sandbox.agentsDir, '.generated', 'sync.log'));
      logFile.parent.createSync(recursive: true);
      logFile.writeAsStringSync(
        '=== [2026-12-03 10:00:00] triggered sync (rc=0) ===\n'
        'OK — 5 agents synced cleanly\n',
      );
      final parsedLogs =
          const LogParser().parseSyncLog(logFile.readAsStringSync());

      final launcher = createSandboxCliLauncher(sandbox);
      final cliStatuses = await launcher.probeAll();

      final bundle = await launcher.buildDiagnosticBundle(
        activeAgentsDir: sandbox.agentsDir,
        activeProfileName: 'default-config',
        doctorReport: doctor,
        agentStatuses: agents,
        cliStatuses: cliStatuses,
        recentLogs: parsedLogs,
      );

      expect(bundle, contains('Tool Dir: ${sandbox.toolDir}'));
      expect(bundle, contains('Active AGENTS_DIR: ${sandbox.agentsDir}'));
      expect(bundle, contains('OK: ${doctor.okCount}, WARN: ${doctor.warningCount}, FAIL: 0'));
      expect(bundle, contains('- AGY: healthy'));
      expect(bundle, contains('- OpenCode: healthy'));
      expect(bundle, contains('triggered sync (rc=0)'));
    });

    test(
        'E2E-T1-F17-04: CliEngineAdapter probes runtime shell and EnvContext stays isolated',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f17_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = CliEngineAdapter(env: sandbox.envContext);
      final runtime = await engine.checkRuntimeAvailable();
      expect(runtime.isAvailable, isTrue);
      expect(runtime.shellPath, isNotNull);

      final env = EnvContext.fromEnvironment(
        environment: <String, String>{
          'HOME': sandbox.homeDir,
          'AGENTS_DIR': p.join(sandbox.rootDir, 'custom-agents'),
          'AGENT_SYNC_DESKTOP_STATE_DIR': sandbox.stateDir,
          'AGENT_SYNC_TOOL_DIR': sandbox.toolDir,
        },
      );
      expect(env.homeDir, sandbox.homeDir);
      expect(env.defaultAgentsDir, p.join(sandbox.rootDir, 'custom-agents'));
      expect(env.appDataDir, sandbox.stateDir);
      expect(env.toolDir, sandbox.toolDir);
      expect(env.isIsolatedTestMode, isTrue);
    });

    testWidgets(
        'E2E-T1-F17-05: SettingsScreen re-probes CLIs, copies diagnostic bundle, and tray cycles across all 4 semantic states',
        (WidgetTester tester) async {
      late IsolatedSandbox sandbox;
      late String agyPath;
      installMockClipboard();
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f17_05_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
        agyPath = sandbox.createFakeCliBinary('agy');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        initialTab: AppTab.settings,
      );

      expect(find.byType(AppShell), findsOneWidget);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.text('后台常驻、CLI 探测与实时日志'), findsOneWidget);
      expect(find.text('智能体 CLI 探测与监听协同'), findsOneWidget);
      expect(find.text('复制诊断信息'), findsOneWidget);
      expect(find.text(agyPath), findsOneWidget);
      expect(handle.env.defaultAgentsDir, sandbox.agentsDir);
      expect(handle.env.appDataDir, sandbox.stateDir);

      late String claudePath;
      await tester.runAsync(() async {
        claudePath = sandbox.createFakeCliBinary('claude');
      });
      await tester.ensureVisible(find.text('重新探测'));
      await tester.tap(find.text('重新探测'));
      await pumpUntilSettled(tester);
      expect(find.text(claudePath), findsOneWidget);

      await tester.ensureVisible(find.text('复制诊断信息'));
      await tester.tap(find.text('复制诊断信息'));
      await pumpUntilSettled(tester);
      expect(find.text('已复制脱敏诊断信息到剪贴板'), findsOneWidget);

      final clip = await tester.runAsync(
        () => Clipboard.getData(Clipboard.kTextPlain),
      );
      expect(clip?.text, contains('=== agent-sync Diagnostic Bundle ==='));
      expect(clip?.text, contains('Active AGENTS_DIR: ${sandbox.agentsDir}'));
      expect(clip?.text, contains('- agy: available [$agyPath]'));
      expect(clip?.text, contains('- claude: available [$claudePath]'));

      for (final status in TrayHealthStatus.values) {
        await handle.coordinator.updateTrayState(
          status: status,
          summary: 'state-${status.name}',
        );
        expect(handle.coordinator.status, status);
        expect(
          handle.trayBridge.lastIconPath,
          'assets/icons/tray_${status.name}.${Platform.isMacOS ? 'pdf' : 'ico'}',
        );
        expect(handle.trayBridge.lastTooltip, 'Agent Sync — state-${status.name}');
      }
      await handle.coordinator.quit();
    });
  });
}
