import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/onboarding/onboarding_screen.dart';
import 'package:agent_sync_desktop/shared/widgets/confirm_dialog.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

String _stdoutText(ProcessResult result) => '${result.stdout}';

String _stderrText(ProcessResult result) => '${result.stderr}';

void main() {
  group('Tier 2 Group A — F01 Boundaries & Negative Cases', () {
    test('E2E-T2-F01-01 non-destructive re-init preserves user-edited instructions while adding missing files', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      expect((await sandbox.runCli(<String>['init', '--template', 'minimal'])).exitCode, 0);

      final globalInstructions = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
      final toolRule = File(p.join(sandbox.agentsDir, 'rules', 'tool-guidance.md'));
      await globalInstructions.writeAsString(
        '${await globalInstructions.readAsString()}\n# USER_CUSTOM_GLOBAL_EDIT\n',
      );
      await toolRule.writeAsString(
        '${await toolRule.readAsString()}\n# USER_CUSTOM_RULE_EDIT\n',
      );

      final reinit = await sandbox.runCli(<String>['init', '--template', 'standard']);
      expect(reinit.exitCode, 0, reason: _stderrText(reinit));
      expect(_stdoutText(reinit), contains('existing skipped'));

      expect(await globalInstructions.readAsString(), contains('USER_CUSTOM_GLOBAL_EDIT'));
      expect(await toolRule.readAsString(), contains('USER_CUSTOM_RULE_EDIT'));
      expect(File(p.join(sandbox.agentsDir, 'agents', 'diff-auditor.md')).existsSync(), isTrue);
    });

    testWidgets('E2E-T2-F01-02 invalid template name exits 1 and OnboardingScreen rejects corrupt .zip import', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late File corruptZip;
      late ProcessResult cliRes;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        cliRes = await sandbox.runCli(<String>['init', '--template', 'nonexistent-tpl']);
        corruptZip = File(p.join(sandbox.exportsDir, 'corrupt-onboarding.zip'))
          ..writeAsStringSync('not-a-zip');
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(cliRes.exitCode, 1);
      expect(_stderrText(cliRes), contains('invalid --template'));
      expect(
        File(p.join(sandbox.agentsDir, 'global', 'instructions.md')).existsSync(),
        isFalse,
      );

      final picker = E2EStubNativeFilePicker()..nextZipFile = corruptZip.path;
      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        filePicker: picker,
      );
      expect(find.byType(OnboardingScreen), findsOneWidget);

      await tester.ensureVisible(find.text('或从已有 .zip 配置包导入...'));
      await tester.tap(find.text('或从已有 .zip 配置包导入...'));
      await tester.pumpAndSettle();

      expect(find.byType(ConfirmDialog), findsOneWidget);
      expect(find.text('无法解析 .zip 配置包'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.byType(OnboardingScreen), findsOneWidget);
    });

    test('E2E-T2-F01-03 non-existent nested parent with dotdot segments is created and canonicalized', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final anchor = Directory(p.join(sandbox.rootDir, 'nested', 'a', 'b'));
      await anchor.create(recursive: true);
      final rawTarget = '${sandbox.rootDir}/nested/a/b/../agents-root';
      final canonicalTarget = p.normalize(p.join(sandbox.rootDir, 'nested', 'a', 'agents-root'));

      final initRes = await sandbox.runCli(
        <String>['init', '--template', 'minimal', '--agents-dir', rawTarget, '--home', sandbox.homeDir],
        appendAgentsDirFlag: false,
      );
      expect(initRes.exitCode, 0, reason: _stderrText(initRes));
      expect(_stdoutText(initRes), contains(canonicalTarget));
      expect(File(p.join(canonicalTarget, 'global', 'instructions.md')).existsSync(), isTrue);
      expect((await sandbox.runCli(<String>['sync'], agentsDir: canonicalTarget)).exitCode, 0);
      expect((await sandbox.runCli(<String>['doctor'], agentsDir: canonicalTarget)).exitCode, 0);
    });

    test('E2E-T2-F01-04 missing git binary on PATH during init --git logs warning and exits 0', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      if (Platform.isWindows) {
        return;
      }

      final noGitBin = Directory(p.join(sandbox.rootDir, 'no_git_bin'));
      await noGitBin.create(recursive: true);

      const requiredTools = <String>[
        'cat',
        'mkdir',
        'cp',
        'find',
        'sort',
        'dirname',
        'awk',
        'sed',
        'stat',
        'date',
        'rmdir',
        'rm',
        'chmod',
        'tr',
      ];
      for (final tool in requiredTools) {
        final whichRes = Process.runSync('which', <String>[tool]);
        if (whichRes.exitCode == 0) {
          final resolved = '${whichRes.stdout}'.trim().split('\n').first.trim();
          if (resolved.isNotEmpty) {
            await Link(p.join(noGitBin.path, tool)).create(resolved);
          }
        }
      }

      final initRes = await sandbox.runCli(
        <String>['init', '--template', 'minimal', '--git'],
        extraEnv: <String, String>{'PATH': noGitBin.path},
      );
      expect(initRes.exitCode, 0, reason: _stderrText(initRes));
      expect(_stderrText(initRes), contains('git not found; skipped --git initialization'));
      expect(Directory(p.join(sandbox.agentsDir, '.git')).existsSync(), isFalse);
      expect(File(p.join(sandbox.agentsDir, 'global', 'instructions.md')).existsSync(), isTrue);
    });

    testWidgets('E2E-T2-F01-05 blocked parent target and blank targetDir surface ErrorBanner on OnboardingScreen without side effects', (
      WidgetTester tester,
    ) async {
      late IsolatedSandbox sandbox;
      late String badTarget;
      late ProcessResult cliRes;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create();
        final blockingFile = File(p.join(sandbox.rootDir, 'blocked-parent'));
        await blockingFile.writeAsString('not-a-directory');
        badTarget = p.join(blockingFile.path, 'agent-config');
        cliRes = await sandbox.runCli(
          <String>['init', '--template', 'minimal'],
          agentsDir: badTarget,
        );
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(cliRes.exitCode, isNot(0));
      expect(Directory(sandbox.agentsDir).existsSync(), isFalse);

      await pumpAgentSyncApp(tester, sandbox: sandbox);
      expect(find.byType(OnboardingScreen), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '   ');
      await tester.ensureVisible(find.text('初始化并一键同步 5 个智能体'));
      await tester.tap(find.text('初始化并一键同步 5 个智能体'));
      await pumpUntilSettled(tester);

      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(find.text('目标目录不能为空'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, badTarget);
      await tester.ensureVisible(find.text('初始化并一键同步 5 个智能体'));
      await tester.tap(find.text('初始化并一键同步 5 个智能体'));
      await pumpUntilSettled(tester);

      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(find.text('初始化配置目录失败'), findsOneWidget);
      expect(Directory(sandbox.agentsDir).existsSync(), isFalse);
    });
  });

  group('Tier 2 Group A — F20 Isolation & Residency Boundaries', () {
    test('E2E-T2-F20-01 EnvContext override precedence, whitespace handling, and Windows fallback', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final fallbackEnv = EnvContext.fromEnvironment(
        environment: <String, String>{
          'HOME': sandbox.homeDir,
          'AGENTS_DIR': '   ',
          'AGENT_SYNC_DESKTOP_STATE_DIR': ' ',
          'AGENT_SYNC_TOOL_DIR': sandbox.toolDir,
        },
        isWindowsOverride: false,
      );
      expect(fallbackEnv.defaultAgentsDir, p.join(sandbox.homeDir, '.agent-config'));
      expect(fallbackEnv.appDataDir, p.join(sandbox.homeDir, '.config', 'agent-sync-desktop'));

      final customHome = p.join(sandbox.rootDir, 'override-home');
      final customAgents = p.join(sandbox.rootDir, 'override-agents');
      final customState = p.join(sandbox.rootDir, 'override-state');
      final overrideEnv = EnvContext.fromEnvironment(
        environment: <String, String>{
          'HOME': sandbox.homeDir,
          'AGENTS_DIR': sandbox.agentsDir,
          'AGENT_SYNC_DESKTOP_STATE_DIR': sandbox.stateDir,
          'AGENT_SYNC_TOOL_DIR': sandbox.toolDir,
        },
        homeDirOverride: customHome,
        defaultAgentsDirOverride: customAgents,
        appDataDirOverride: customState,
        isWindowsOverride: false,
      );
      expect(overrideEnv.homeDir, customHome);
      expect(overrideEnv.defaultAgentsDir, customAgents);
      expect(overrideEnv.appDataDir, customState);

      final winEnv = EnvContext.fromEnvironment(
        environment: <String, String>{
          'HOMEDRIVE': 'D:',
          'HOMEPATH': r'\Sandbox\WinUser',
          'AGENT_SYNC_TOOL_DIR': r'D:\Sandbox\agent-sync',
        },
        isWindowsOverride: true,
        isIsolatedTestModeOverride: true,
      );
      expect(winEnv.homeDir, r'D:\Sandbox\WinUser');
      expect(winEnv.defaultAgentsDir, r'D:\Sandbox\WinUser\.agent-config');
      expect(winEnv.appDataDir, r'D:\Sandbox\WinUser\.config\agent-sync-desktop');
    });

    test('E2E-T2-F20-02 isolated test mode strictly blocks AutoLaunchBridge calls on startup toggle', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final auto = FakeAutoLaunchBridge();
      final coordinator = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: FakeWindowBridge(),
        trayBridge: FakeTrayBridge(),
        autoLaunchBridge: auto,
        isMacOSOverride: true,
      );

      await coordinator.initialize(startHidden: false);
      expect(await coordinator.setLaunchAtStartup(true), isFalse);
      expect(await coordinator.setLaunchAtStartup(false), isFalse);
      expect(await coordinator.isLaunchAtStartupEnabled(), isFalse);
      expect(auto.calls, isEmpty);
    });

    test('E2E-T2-F20-03 onWindowClose honors minimizeToTrayOnClose=true vs false cleanly', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      var quitHookCalled = false;

      final coordinator = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: FakeAutoLaunchBridge(),
        isMacOSOverride: true,
        onBeforeQuit: () {
          quitHookCalled = true;
        },
      );

      await coordinator.initialize(startHidden: false, minimizeToTrayOnClose: true);
      win.calls.clear();

      coordinator.onWindowClose();
      await Future<void>.delayed(Duration.zero);
      expect(win.isVisible, isFalse);
      expect(win.isDestroyed, isFalse);
      expect(quitHookCalled, isFalse);

      await coordinator.setMinimizeToTrayOnClose(false);
      coordinator.onWindowClose();
      await Future<void>.delayed(Duration.zero);
      expect(quitHookCalled, isTrue);
      expect(tray.isDestroyed, isTrue);
      expect(win.isDestroyed, isTrue);
    });

    test('E2E-T2-F20-04 full CLI pipeline with real toolDir never leaks to real host home', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final customProfile = p.join(sandbox.rootDir, 'isolated-run', 'profile');
      expect((await sandbox.runCli(<String>['init', '--template', 'standard', '--git'], agentsDir: customProfile)).exitCode, 0);
      expect((await sandbox.runCli(<String>['sync'], agentsDir: customProfile)).exitCode, 0);
      expect((await sandbox.runCli(<String>['doctor'], agentsDir: customProfile)).exitCode, 0);
      expect((await sandbox.runCli(<String>['check', customProfile])).exitCode, 0);
      expect((await sandbox.runCli(<String>['check-skills', p.join(customProfile, 'skills')])).exitCode, 0);
      expect((await sandbox.runCli(<String>['check-links', p.join(customProfile, 'global', 'instructions.md')])).exitCode, 0);
    });

    testWidgets('E2E-T2-F20-05 AgentSyncApp renders Dark mode at 840x560 min viewport with zero exceptions and exact tokens', (
      WidgetTester tester,
    ) async {
      final sandbox = await tester.runAsync(IsolatedSandbox.create);
      expect(sandbox, isNotNull);
      addTearDown(() => tester.runAsync(sandbox!.verifyHostUntouchedAndDispose));

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox!,
        themeMode: ThemeMode.dark,
        windowSize: AppMetrics.minWindowSize,
      );

      expect(tester.takeException(), isNull);
      expect(handle.windowBridge.lastMinimumSize, AppMetrics.minWindowSize);
      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(find.text('欢迎使用 agent-sync'), findsOneWidget);

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.backgroundColor, AppThemeTokens.darkTokens().bgCanvas);

      final darkTheme = AppTheme.dark();
      expect(darkTheme.cardTheme.color, AppThemeTokens.darkTokens().bgSurface);
      expect(darkTheme.scaffoldBackgroundColor, const Color(0xFF14161A));
      expect(darkTheme.cardTheme.color, const Color(0xFF1C1F26));
    });
  });
}
