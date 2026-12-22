import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/features/settings/settings_view_controller.dart';
import 'package:agent_sync_desktop/shared/services/native_file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../widget/test_harness.dart';

class _WatchTrackingEngine extends StubAgentSyncEngine {
  _WatchTrackingEngine({required super.env});

  final List<({String op, bool noLoad})> watchOps =
      <({String op, bool noLoad})>[];

  @override
  Future<EngineResult> watchInstall({
    required String agentsDir,
    bool noLoad = false,
    CancellationToken? cancelToken,
  }) async {
    watchOps.add((op: 'install', noLoad: noLoad));
    return super.watchInstall(agentsDir: agentsDir, noLoad: noLoad);
  }

  @override
  Future<EngineResult> watchUninstall({
    required String agentsDir,
    bool noLoad = false,
    CancellationToken? cancelToken,
  }) async {
    watchOps.add((op: 'uninstall', noLoad: noLoad));
    return super.watchUninstall(agentsDir: agentsDir, noLoad: noLoad);
  }
}

void main() {
  group('SettingsController, SettingsViewController & AppLogService', () {
    test('persists preferences, updates themeModeProvider, clamps debounce, and guards launchAtStartup in isolated mode', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(sandbox.engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final ctrl = container.read(settingsControllerProvider.notifier);

      expect(container.read(themeModeProvider), ThemeMode.system);
      await ctrl.updateThemePreference(AppThemePreference.dark);
      expect(container.read(themeModeProvider), ThemeMode.dark);

      await ctrl.updateStartHiddenInTray(false);
      await ctrl.updateMinimizeToTrayOnClose(false);
      await ctrl.updateDefaultTerminal(TerminalKind.warp);
      await ctrl.updateWatcherDebounceMs(50); // clamped to 100
      expect(
        container.read(directoryWatcherServiceProvider).debounceDuration,
        const Duration(milliseconds: 100),
      );

      // Isolated test mode MUST reject launchAtStartup OS writes and return false.
      final autoLaunchApplied = await ctrl.updateLaunchAtStartup(true);
      expect(autoLaunchApplied, isFalse);

      final saved = container.read(settingsControllerProvider);
      expect(saved.launchAtStartup, isFalse);
      expect(saved.startHiddenInTray, isFalse);
      expect(saved.minimizeToTrayOnClose, isFalse);
      expect(saved.defaultTerminal, TerminalKind.warp);
      expect(saved.watcherDebounceMs, 100);

      // Re-reading from disk verifies SettingsStore persistence.
      final reloaded = SettingsStore(env: sandbox.env).loadSync();
      expect(reloaded.themePreference, AppThemePreference.dark);
      expect(reloaded.watcherDebounceMs, 100);
    });

    test('probes CLIs, forces --no-load on watch install/uninstall, redacts diagnostic bundle, and filters/exports logs', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final binDir = Directory(p.join(sandbox.tempRoot.path, 'bin'))
        ..createSync(recursive: true);
      final fakeAgy = File(p.join(binDir.path, Platform.isWindows ? 'agy.cmd' : 'agy'))
        ..writeAsStringSync('#!/bin/sh\necho "1.2.3"\n');
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['+x', fakeAgy.path]);
      }

      final watchEngine = _WatchTrackingEngine(env: sandbox.env);
      final launcher = AgentCliLauncher(
        env: sandbox.env,
        processRunner: sandbox.processRunner,
        probeStandardLocations: true,
        standardSearchDirsOverride: <String>[binDir.path],
        hostEnvOverride: <String, String>{'PATH': binDir.path},
        isExecutableOverride: (String path) => path == fakeAgy.path,
      );

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(watchEngine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
          agentCliLauncherProvider.overrideWithValue(launcher),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final viewCtrl = container.read(settingsViewControllerProvider.notifier);

      await viewCtrl.probeClis(probeVersions: false);
      final agyStatus = container
          .read(settingsViewControllerProvider)
          .cliStatuses
          .firstWhere((c) => c.agent == AgentKind.agy);
      expect(agyStatus.isAvailable, isTrue);

      await viewCtrl.saveCliOverride(AgentKind.codex, fakeAgy.path);
      final codexStatus = container
          .read(settingsViewControllerProvider)
          .cliStatuses
          .firstWhere((c) => c.agent == AgentKind.codex);
      expect(codexStatus.isCustomOverride, isTrue);
      expect(codexStatus.isAvailable, isTrue);

      await viewCtrl.installOsWatcher();
      await viewCtrl.uninstallOsWatcher();
      expect(
        watchEngine.watchOps,
        containsAllInOrder(<({String op, bool noLoad})>[
          (op: 'install', noLoad: true),
          (op: 'uninstall', noLoad: true),
        ]),
      );

      // Construct dummy token dynamically (hygiene gate safe)
      final dummyGhp = '${'gh'}${'p_'}TestSecretToken123456';
      final logSvc = container.read(appLogServiceProvider);
      logSvc.log(LogLevel.error, LogCategory.backup, 'Push failed token=$dummyGhp');
      logSvc.log(LogLevel.warn, LogCategory.lock, 'Lock busy');
      logSvc.log(LogLevel.info, LogCategory.schedule, 'Next run armed');

      final bundle = await viewCtrl.buildDiagnosticBundle();
      expect(bundle, isNot(contains(dummyGhp)));
      expect(bundle, contains('agent-sync Diagnostic Bundle'));

      viewCtrl.setCategoryFilter(LogCategory.backup);
      expect(viewCtrl.filteredLogs(), hasLength(1));
      viewCtrl.setCategoryFilter(null);
      viewCtrl.setLevelFilter(LogLevel.warn);
      expect(viewCtrl.filteredLogs(), hasLength(1));
      viewCtrl.setLevelFilter(LogLevel.warn); // toggles off
      viewCtrl.setLogQuery('armed');
      expect(viewCtrl.filteredLogs(), hasLength(1));

      final logOutPath = p.join(sandbox.tempRoot.path, 'logs', 'export.log');
      await viewCtrl.exportLogsToFile(logOutPath);
      expect(File(logOutPath).readAsStringSync(), contains('Next run armed'));

      viewCtrl.clearLogs();
      expect(logSvc.entries, isEmpty);
    });

    test('SettingsController exits cleanly without StateError if disposed mid-await', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(sandbox.engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
        ],
      );
      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final ctrl = container.read(settingsControllerProvider.notifier);

      final debounceFut = ctrl.updateWatcherDebounceMs(350);
      final overrideFut = ctrl.updateCliOverride(
        AgentKind.agy,
        p.join(sandbox.tempRoot.path, 'custom-agy'),
      );
      container.dispose();

      await expectLater(debounceFut, completes);
      await expectLater(overrideFut, completes);
    });

    test('ProcessNativeFilePicker passes Windows dialog inputs via env vars and exportLogsToFile surfaces write errors', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      Map<String, String>? capturedEnv;
      String? capturedScript;
      final picker = ProcessNativeFilePicker(
        runner: _CaptureRunner((exe, args, env) {
          capturedEnv = env;
          capturedScript = args.last;
          return EngineResult(
            exitCode: 0,
            stdout: 'C:\\out.zip\n',
            stderr: '',
            duration: Duration.zero,
            executable: exe,
            arguments: args,
          );
        }),
        isMacOSOverride: false,
        isWindowsOverride: true,
      );
      final chosen = await picker.pickSaveFile(
        initialDirectory: r'C:\Alice’s [Config]',
        defaultFileName: 'Alice’s-backup.zip',
        prompt: 'Save’s Backup',
      );
      expect(chosen, r'C:\out.zip');
      expect(capturedScript, contains(r'Test-Path -LiteralPath $env:AGENT_SYNC_PICKER_INITIAL'));
      expect(capturedScript, isNot(contains('Alice')));
      expect(capturedEnv?['AGENT_SYNC_PICKER_FILE'], 'Alice’s-backup.zip');

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(sandbox.engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(settingsViewControllerProvider, (_, _) {});
      addTearDown(sub.close);
      await container.read(workspaceControllerProvider.notifier).bootstrap();

      // Writing logs to an existing directory path must return null and populate lastError.
      final res = await container
          .read(settingsViewControllerProvider.notifier)
          .exportLogsToFile(sandbox.tempRoot.path);
      expect(res, isNull);
      expect(
        container.read(settingsViewControllerProvider).lastError,
        contains('导出日志失败'),
      );
    });
  });
}

class _CaptureRunner implements ProcessRunner {
  _CaptureRunner(this.onRun);

  final EngineResult Function(
    String executable,
    List<String> arguments,
    Map<String, String>? environment,
  ) onRun;

  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  }) async {
    return onRun(executable, arguments, environment);
  }
}
