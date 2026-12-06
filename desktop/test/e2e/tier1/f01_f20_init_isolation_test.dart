import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/onboarding/onboarding_screen.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/shared/widgets/app_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/isolated_sandbox.dart';

String _stdoutText(ProcessResult result) => '${result.stdout}';

String _stderrText(ProcessResult result) => '${result.stderr}';

void main() {
  group('Tier 1 Group A — F01 First-Run & Template Init', () {
    test('E2E-T1-F01-01 detects missing config dir and completes minimal init + sync + doctor', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      expect(Directory(sandbox.agentsDir).existsSync(), isFalse);
      expect(
        File(p.join(sandbox.agentsDir, 'global', 'instructions.md')).existsSync(),
        isFalse,
      );

      final initRes = await sandbox.runCli(
        <String>['init', '--template', 'minimal'],
      );
      expect(initRes.exitCode, 0, reason: _stderrText(initRes));
      expect(_stdoutText(initRes), contains('template: minimal'));

      for (final rel in <String>[
        '.gitattributes',
        '.gitignore',
        p.join('experience', 'INDEX.md'),
        p.join('experience', 'README.md'),
        p.join('global', 'instructions.md'),
        p.join('global', 'claude', 'instructions.md'),
        p.join('rules', 'tool-guidance.md'),
        p.join('skills', 'skills-exclude.md'),
      ]) {
        expect(
          File(p.join(sandbox.agentsDir, rel)).existsSync(),
          isTrue,
          reason: 'Expected minimal file $rel',
        );
      }

      expect(Directory(p.join(sandbox.agentsDir, 'agents')).existsSync(), isFalse);
      expect(
        Directory(p.join(sandbox.agentsDir, 'skills', 'code-review')).existsSync(),
        isFalse,
      );

      final syncRes = await sandbox.runCli(<String>['sync', '-v']);
      expect(syncRes.exitCode, 0, reason: _stderrText(syncRes));

      final doctorRes = await sandbox.runCli(<String>['doctor']);
      expect(doctorRes.exitCode, 0, reason: _stdoutText(doctorRes));
      expect(_stdoutText(doctorRes), contains('Summary: 0 failure(s)'));
      assertFiveAgentTargetsExist(sandbox.homeDir);
    });

    test('E2E-T1-F01-02 standard init + sync + doctor populates 14 skills, 3 rules, 3 subagents, and 5-agent links', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final initRes = await sandbox.runCli(
        <String>['init', '--template', 'standard'],
      );
      expect(initRes.exitCode, 0, reason: _stderrText(initRes));
      expect(_stdoutText(initRes), contains('template: standard'));

      for (final ruleName in <String>['tool-guidance.md', 'frontend-ui.md', 'rust.md']) {
        expect(
          File(p.join(sandbox.agentsDir, 'rules', ruleName)).existsSync(),
          isTrue,
          reason: 'Missing rule $ruleName',
        );
      }
      for (final agentName in <String>['README.md', ...kStandardSubagents]) {
        expect(
          File(p.join(sandbox.agentsDir, 'agents', agentName)).existsSync(),
          isTrue,
          reason: 'Missing subagent $agentName',
        );
      }
      for (final skill in kStandardSkills) {
        expect(
          File(p.join(sandbox.agentsDir, 'skills', skill, 'SKILL.md')).existsSync(),
          isTrue,
          reason: 'Missing skill $skill',
        );
      }
      expect(
        Directory(p.join(sandbox.agentsDir, 'skills', 'kimi-cu')).existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(sandbox.agentsDir, 'skills', 'release-engineering')).existsSync(),
        isFalse,
      );
      expect(
        File(p.join(sandbox.agentsDir, 'rules', 'agy-browser-gui-routing.md')).existsSync(),
        isFalse,
      );

      final syncRes = await sandbox.runCli(<String>['sync', '-v']);
      expect(syncRes.exitCode, 0, reason: _stderrText(syncRes));

      final doctorRes = await sandbox.runCli(<String>['doctor']);
      expect(doctorRes.exitCode, 0, reason: _stdoutText(doctorRes));
      expect(_stdoutText(doctorRes), contains('Summary: 0 failure(s)'));
      assertFiveAgentTargetsExist(sandbox.homeDir);

      for (final skill in kStandardSkills) {
        expect(
          File(p.join(sandbox.homeDir, '.claude', 'skills', skill, 'SKILL.md')).existsSync(),
          isTrue,
        );
      }
    });

    test('E2E-T1-F01-03 init --git creates main branch without remote origin and passes sync + doctor', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final initRes = await sandbox.runCli(
        <String>['init', '--template', 'standard', '--git'],
      );
      expect(initRes.exitCode, 0, reason: _stderrText(initRes));
      expect(_stdoutText(initRes), contains('no remote configured'));

      final insideRes = await sandbox.runGit(
        sandbox.agentsDir,
        <String>['rev-parse', '--is-inside-work-tree'],
      );
      expect(insideRes.exitCode, 0);
      expect(_stdoutText(insideRes).trim(), 'true');

      final branchRes = await sandbox.runGit(
        sandbox.agentsDir,
        <String>['symbolic-ref', '--short', 'HEAD'],
      );
      expect(branchRes.exitCode, 0);
      expect(_stdoutText(branchRes).trim(), 'main');

      final remoteRes = await sandbox.runGit(sandbox.agentsDir, <String>['remote']);
      expect(remoteRes.exitCode, 0);
      expect(_stdoutText(remoteRes).trim(), isEmpty);

      final syncRes = await sandbox.runCli(<String>['sync']);
      expect(syncRes.exitCode, 0, reason: _stderrText(syncRes));

      final doctorRes = await sandbox.runCli(<String>['doctor']);
      expect(doctorRes.exitCode, 0, reason: _stdoutText(doctorRes));
    });

    test('E2E-T1-F01-04 custom target directory init + sync + doctor leaves default .agent-config absent', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final customDir = p.join(sandbox.rootDir, 'custom-workspace', 'team-agents');
      final initRes = await sandbox.runCli(
        <String>['init', '--template', 'minimal'],
        agentsDir: customDir,
      );
      expect(initRes.exitCode, 0, reason: _stderrText(initRes));

      final syncRes = await sandbox.runCli(
        <String>['sync'],
        agentsDir: customDir,
      );
      expect(syncRes.exitCode, 0, reason: _stderrText(syncRes));

      final doctorRes = await sandbox.runCli(
        <String>['doctor'],
        agentsDir: customDir,
      );
      expect(doctorRes.exitCode, 0, reason: _stdoutText(doctorRes));

      expect(File(p.join(customDir, 'global', 'instructions.md')).existsSync(), isTrue);
      expect(Directory(sandbox.agentsDir).existsSync(), isFalse);
      assertFiveAgentTargetsExist(sandbox.homeDir);
    });

    testWidgets('E2E-T1-F01-05 AgentSyncApp pumps OnboardingScreen under missing AGENTS_DIR and completes init into OverviewScreen', (
      WidgetTester tester,
    ) async {
      final sandbox = await tester.runAsync(IsolatedSandbox.create);
      expect(sandbox, isNotNull);
      addTearDown(() => tester.runAsync(sandbox!.verifyHostUntouchedAndDispose));

      expect(Directory(sandbox!.agentsDir).existsSync(), isFalse);

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        themeMode: ThemeMode.light,
        windowSize: AppMetrics.defaultWindowSize,
      );

      expect(find.byType(AgentSyncApp), findsOneWidget);
      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(find.text('agent-sync'), findsOneWidget);
      expect(find.text('欢迎使用 agent-sync'), findsOneWidget);
      expect(find.text('standard（标准工程模板）'), findsOneWidget);
      expect(find.text('minimal（极简模板）'), findsOneWidget);
      expect(find.widgetWithText(TextField, sandbox.agentsDir), findsOneWidget);
      expect(handle.env.appDataDir, sandbox.stateDir);
      expect(handle.windowBridge.lastSize, AppMetrics.defaultWindowSize);
      expect(handle.trayBridge.lastTooltip, contains('Agent Sync'));
      expect(handle.autoLaunchBridge.calls, isEmpty);

      await tester.tap(find.text('minimal（极简模板）'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('初始化并一键同步 6 个智能体'));
      await tester.tap(find.text('初始化并一键同步 6 个智能体'));
      await pumpUntilSettled(tester);

      expect(find.byType(AppShell), findsOneWidget);
      expect(find.byType(OverviewScreen), findsOneWidget);
      expect(find.text('多智能体配置总览'), findsOneWidget);
      assertFiveAgentTargetsExist(sandbox.homeDir);
    });
  });

  group('Tier 1 Group A — F20 Single Instance & Non-Sandboxed Isolation', () {
    test('E2E-T1-F20-01 EnvContext resolves isolated paths and injects test-safe childEnv flags', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final env = EnvContext.fromEnvironment(
        environment: <String, String>{
          'HOME': sandbox.homeDir,
          'AGENTS_DIR': sandbox.agentsDir,
          'AGENT_SYNC_DESKTOP_STATE_DIR': sandbox.stateDir,
          'AGENT_SYNC_TOOL_DIR': sandbox.toolDir,
        },
        isWindowsOverride: false,
      );

      expect(env.homeDir, sandbox.homeDir);
      expect(env.defaultAgentsDir, sandbox.agentsDir);
      expect(env.appDataDir, sandbox.stateDir);
      expect(env.toolDir, sandbox.toolDir);
      expect(env.isIsolatedTestMode, isTrue);

      final customAgents = p.join(sandbox.rootDir, 'other-profile');
      final child = env.childEnv(agentsDir: customAgents);
      expect(child['HOME'], sandbox.homeDir);
      expect(child['AGENTS_DIR'], p.normalize(customAgents));
      expect(child['AGENT_SYNC_TOOL_DIR'], sandbox.toolDir);
      expect(child['AGENTS_NO_NOTIFY'], '1');
      expect(child['AGENTS_NO_SCHEDULE_LOAD'], '1');
    });

    test('E2E-T1-F20-02 macOS DebugProfile and Release entitlements explicitly disable app-sandbox', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final debugEntitlements = File(
        p.join(sandbox.toolDir, 'desktop', 'macos', 'Runner', 'DebugProfile.entitlements'),
      );
      final releaseEntitlements = File(
        p.join(sandbox.toolDir, 'desktop', 'macos', 'Runner', 'Release.entitlements'),
      );

      expect(await debugEntitlements.exists(), isTrue);
      expect(await releaseEntitlements.exists(), isTrue);

      final sandboxOffPattern = RegExp(
        r'<key>com\.apple\.security\.app-sandbox</key>\s*<false/>',
      );
      expect(sandboxOffPattern.hasMatch(await debugEntitlements.readAsString()), isTrue);
      expect(sandboxOffPattern.hasMatch(await releaseEntitlements.readAsString()), isTrue);
    });

    test('E2E-T1-F20-03 desktop package avoids shared_preferences and NSUserDefaults across pubspec and lib', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final pubspecText = await File(
        p.join(sandbox.toolDir, 'desktop', 'pubspec.yaml'),
      ).readAsString();
      expect(pubspecText, isNot(contains('shared_preferences')));

      final libDir = Directory(p.join(sandbox.toolDir, 'desktop', 'lib'));
      await for (final entity in libDir.list(recursive: true, followLinks: false)) {
        if (entity is File && entity.path.endsWith('.dart')) {
          final text = await entity.readAsString();
          expect(text, isNot(contains('shared_preferences')));
          expect(text, isNot(contains('NSUserDefaults')));
        }
      }
    });

    testWidgets('E2E-T1-F20-04 --hidden boot keeps window hidden, configures tray, and restores on showMainWindow', (
      WidgetTester tester,
    ) async {
      final sandbox = await tester.runAsync(IsolatedSandbox.create);
      expect(sandbox, isNotNull);
      addTearDown(() => tester.runAsync(sandbox!.verifyHostUntouchedAndDispose));

      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final auto = FakeAutoLaunchBridge();
      final coordinator = WindowTrayCoordinator(
        env: sandbox!.envContext,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: auto,
        isMacOSOverride: true,
      );

      await coordinator.initialize(startHidden: true, minimizeToTrayOnClose: true);
      expect(win.isVisible, isFalse);
      expect(win.lastSkipTaskbar, isTrue);
      expect(tray.findMenuItem('show_window'), isNotNull);
      expect(tray.findMenuItem('quit'), isNotNull);
      expect(auto.calls, isEmpty);

      await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        coordinator: coordinator,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: auto,
      );
      expect(find.byType(OnboardingScreen), findsOneWidget);

      await coordinator.showMainWindow();
      expect(win.isVisible, isTrue);
      expect(win.isFocused, isTrue);
      expect(win.lastSkipTaskbar, isFalse);
    });

    test('E2E-T1-F20-05 AppDelegate single-instance isolation and WindowTrayCoordinator quit cleanup', () async {
      final sandbox = await IsolatedSandbox.create();
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final appDelegate = await File(
        p.join(sandbox.toolDir, 'desktop', 'macos', 'Runner', 'AppDelegate.swift'),
      ).readAsString();
      expect(appDelegate, contains('AGENT_SYNC_DESKTOP_STATE_DIR'));
      expect(appDelegate, contains('NSRunningApplication.runningApplications'));
      expect(appDelegate, contains('applicationShouldTerminateAfterLastWindowClosed'));
      expect(appDelegate, contains('applicationShouldHandleReopen'));

      var beforeQuitCalled = false;
      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final coordinator = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: FakeAutoLaunchBridge(),
        onBeforeQuit: () {
          beforeQuitCalled = true;
        },
      );

      await coordinator.initialize(startHidden: false);
      await coordinator.quit();

      expect(beforeQuitCalled, isTrue);
      expect(tray.isDestroyed, isTrue);
      expect(win.isDestroyed, isTrue);
    });
  });
}
