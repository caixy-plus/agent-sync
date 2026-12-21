import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/features/diff/diff_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../widget/test_harness.dart';

void main() {
  group('DiffController', () {
    test('abbreviateHomePath replaces homeDir prefix visually without mutating full paths', () {
      expect(
        abbreviateHomePath('/sandbox/home/.claude/skills/foo', '/sandbox/home'),
        '~/.claude/skills/foo',
      );
      expect(
        abbreviateHomePath('/sandbox/home', '/sandbox/home'),
        '~',
      );
      expect(
        abbreviateHomePath('/opt/other/path', '/sandbox/home'),
        '/opt/other/path',
      );
    });

    test('focus presets and customNote regenerate prompt and clear manual edits', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);
      sandbox.addUnmanagedSkillToHome('extra-skill');

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(sandbox.engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
          processRunnerProvider.overrideWithValue(sandbox.processRunner),
          agentCliLauncherProvider.overrideWithValue(
            AgentCliLauncher(
              env: sandbox.env,
              processRunner: sandbox.processRunner,
              probeStandardLocations: false,
              standardSearchDirsOverride: const <String>[],
              hostEnvOverride: const <String, String>{},
              isExecutableOverride: (_) => false,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final ctrl = container.read(diffControllerProvider.notifier);
      final snap = container.read(workspaceControllerProvider);

      final defaultPrompt = ctrl.effectivePrompt(snap);
      expect(defaultPrompt, isNot(contains('extra-skill')));
      ctrl.toggleLocalInventory();
      expect(ctrl.effectivePrompt(snap), contains('extra-skill'));

      ctrl.setEditedPrompt('custom manual override');
      expect(ctrl.effectivePrompt(snap), 'custom manual override');

      ctrl.setFocus(HandoffTaskFocus.trim3DBudget);
      final budgetPrompt = ctrl.effectivePrompt(snap);
      expect(budgetPrompt, contains('3D instruction budget'));
      expect(container.read(diffControllerProvider).editedPrompt, isNull);

      ctrl.setCustomNote('Keep my local cursor rule intact');
      expect(
        ctrl.effectivePrompt(snap),
        contains('Keep my local cursor rule intact'),
      );
    });

    test('openUnmanagedSkillDir opens directory read-only and launchHandoff handles missing vs available CLI', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);
      sandbox.addUnmanagedSkillToHome('read-only-skill');

      final binDir = Directory(p.join(sandbox.tempRoot.path, 'bin'))
        ..createSync(recursive: true);
      final fakeClaude = File(p.join(binDir.path, Platform.isWindows ? 'claude.cmd' : 'claude'))
        ..writeAsStringSync('#!/bin/sh\nexit 0\n');
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['+x', fakeClaude.path]);
      }

      final launcher = AgentCliLauncher(
        env: sandbox.env,
        processRunner: sandbox.processRunner,
        probeStandardLocations: true,
        standardSearchDirsOverride: <String>[binDir.path],
        hostEnvOverride: <String, String>{'PATH': binDir.path},
        isExecutableOverride: (String path) => path == fakeClaude.path,
      );

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(sandbox.engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
          processRunnerProvider.overrideWithValue(sandbox.processRunner),
          agentCliLauncherProvider.overrideWithValue(launcher),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final ctrl = container.read(diffControllerProvider.notifier);

      final skillDir = p.join(sandbox.homeDir, '.claude', 'skills', 'read-only-skill');
      await ctrl.openUnmanagedSkillDir(skillDir);
      expect(sandbox.opener.openedDirs, contains(skillDir));
      expect(sandbox.engine.syncCalls, 0);

      final okRes = await ctrl.launchHandoff(AgentKind.claude);
      expect(okRes?.launched, isTrue);
      expect(container.read(diffControllerProvider).lastError, isNull);

      final missingRes = await ctrl.launchHandoff(AgentKind.codex);
      expect(missingRes?.launched, isFalse);
      expect(container.read(diffControllerProvider).lastError, isNotNull);
    });

    test('launchHandoff passes --prompt-interactive for AGY and --prompt for OpenCode', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final binDir = Directory(p.join(sandbox.tempRoot.path, 'bin'))
        ..createSync(recursive: true);
      final fakeAgy = File(p.join(binDir.path, Platform.isWindows ? 'agy.cmd' : 'agy'))
        ..writeAsStringSync('#!/bin/sh\nexit 0\n');
      final fakeOpencode = File(
        p.join(binDir.path, Platform.isWindows ? 'opencode.cmd' : 'opencode'),
      )..writeAsStringSync('#!/bin/sh\nexit 0\n');
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['+x', fakeAgy.path, fakeOpencode.path]);
      }

      final launcher = AgentCliLauncher(
        env: sandbox.env,
        processRunner: sandbox.processRunner,
        probeStandardLocations: true,
        standardSearchDirsOverride: <String>[binDir.path],
        hostEnvOverride: <String, String>{'PATH': binDir.path},
        isExecutableOverride: (String path) =>
            path == fakeAgy.path || path == fakeOpencode.path,
      );

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(sandbox.engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
          processRunnerProvider.overrideWithValue(sandbox.processRunner),
          agentCliLauncherProvider.overrideWithValue(launcher),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final ctrl = container.read(diffControllerProvider.notifier);

      final agyRes = await ctrl.launchHandoff(AgentKind.agy);
      expect(agyRes?.launched, isTrue);
      expect(
        sandbox.processRunner.calls.last.args.join(' '),
        contains('--prompt-interactive'),
      );

      final opencodeRes = await ctrl.launchHandoff(AgentKind.opencode);
      expect(opencodeRes?.launched, isTrue);
      expect(
        sandbox.processRunner.calls.last.args.join(' '),
        contains('--prompt'),
      );
    });

    test('resets editedPrompt, selectedDriftId, customNote, searchQuery, and lastError when active profile switches', () async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);

      final secondDir = p.join(sandbox.tempRoot.path, 'second-profile');
      seedCanonicalDir(secondDir);

      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(sandbox.env),
          agentSyncEngineProvider.overrideWithValue(sandbox.engine),
          nativeFilePickerProvider.overrideWithValue(sandbox.picker),
          desktopOpenerProvider.overrideWithValue(sandbox.opener),
          processRunnerProvider.overrideWithValue(sandbox.processRunner),
        ],
      );
      addTearDown(container.dispose);

      await container.read(workspaceControllerProvider.notifier).bootstrap();
      final manager = container.read(profileManagerProvider);
      final second = await manager.registerExistingProfile(
        name: 'second',
        path: secondDir,
        setActive: false,
      );

      final ctrl = container.read(diffControllerProvider.notifier);
      ctrl.selectDrift('drift-a');
      ctrl.setSearchQuery('cursor');
      ctrl.setCustomNote('note from profile 1');
      ctrl.setEditedPrompt('stale prompt from profile 1');

      expect(container.read(diffControllerProvider).selectedDriftId, 'drift-a');
      expect(container.read(diffControllerProvider).searchQuery, 'cursor');
      expect(container.read(diffControllerProvider).customNote, 'note from profile 1');
      expect(container.read(diffControllerProvider).editedPrompt, 'stale prompt from profile 1');

      final switched = await container
          .read(workspaceControllerProvider.notifier)
          .switchProfile(second.id);
      expect(switched.success, isTrue);

      final resetState = container.read(diffControllerProvider);
      expect(resetState.selectedDriftId, isNull);
      expect(resetState.searchQuery, isEmpty);
      expect(resetState.customNote, isEmpty);
      expect(resetState.editedPrompt, isNull);
      expect(resetState.lastError, isNull);
    });
  });
}
