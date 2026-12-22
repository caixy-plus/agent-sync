import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('EnvContext', () {
    test('resolves defaults from HOME without reading real user directory', () {
      final ctx = EnvContext.fromEnvironment(
        environment: <String, String>{'HOME': '/sandbox/alice'},
        toolDirOverride: '/sandbox/tool',
        isWindowsOverride: false,
      );

      expect(ctx.homeDir, '/sandbox/alice');
      expect(ctx.defaultAgentsDir, '/sandbox/alice/.agent-config');
      expect(ctx.appDataDir, '/sandbox/alice/.config/agent-sync');
      expect(ctx.toolDir, '/sandbox/tool');
      expect(ctx.isIsolatedTestMode, isFalse);
    });

    test('respects explicit env overrides and marks isolated test mode', () {
      final ctx = EnvContext.fromEnvironment(
        environment: <String, String>{
          'HOME': '/sandbox/bob',
          'AGENTS_DIR': '/sandbox/custom-agents',
          'AGENT_SYNC_DESKTOP_STATE_DIR': '/sandbox/state',
          'AGENT_SYNC_TOOL_DIR': '/sandbox/repo',
        },
        isWindowsOverride: false,
      );

      expect(ctx.homeDir, '/sandbox/bob');
      expect(ctx.defaultAgentsDir, '/sandbox/custom-agents');
      expect(ctx.appDataDir, '/sandbox/state');
      expect(ctx.toolDir, '/sandbox/repo');
      expect(ctx.isIsolatedTestMode, isTrue);
    });

    test('falls back to USERPROFILE and HOMEDRIVE+HOMEPATH on Windows', () {
      final userProfileCtx = EnvContext.fromEnvironment(
        environment: <String, String>{'USERPROFILE': r'C:\Sandbox\Carol'},
        toolDirOverride: r'C:\Sandbox\Tool',
        isWindowsOverride: true,
      );
      expect(userProfileCtx.homeDir, r'C:\Sandbox\Carol');
      expect(
        userProfileCtx.defaultAgentsDir,
        r'C:\Sandbox\Carol\.agent-config',
      );
      expect(
        userProfileCtx.appDataDir,
        r'C:\Sandbox\Carol\.config\agent-sync',
      );

      final driveCtx = EnvContext.fromEnvironment(
        environment: <String, String>{
          'HOMEDRIVE': 'D:',
          'HOMEPATH': r'\Sandbox\Dave',
        },
        toolDirOverride: r'D:\Sandbox\Tool',
        isWindowsOverride: true,
      );
      expect(driveCtx.homeDir, r'D:\Sandbox\Dave');
    });

    test('auto-discovers repo TOOL_DIR containing bin/agent-sync', () {
      final tempRoot = Directory.systemTemp.createTempSync('agent_sync_env_');
      addTearDown(() => tempRoot.deleteSync(recursive: true));

      final fakeRepo = Directory(p.join(tempRoot.path, 'repo'))..createSync();
      final binDir = Directory(p.join(fakeRepo.path, 'bin'))..createSync();
      File(p.join(binDir.path, 'agent-sync')).writeAsStringSync('#!/bin/sh\n');
      final nestedCwd = Directory(p.join(fakeRepo.path, 'desktop', 'sub'))
        ..createSync(recursive: true);

      final ctx = EnvContext.fromEnvironment(
        environment: <String, String>{'HOME': p.join(tempRoot.path, 'home')},
        currentWorkingDir: nestedCwd.path,
        executablePath: p.join(tempRoot.path, 'other', 'runner'),
      );

      expect(ctx.toolDir, p.normalize(fakeRepo.path));
    });

    test('auto-discovers repo TOOL_DIR from 10+ level deep .app executablePath', () {
      final tempRoot = Directory.systemTemp.createTempSync('agent_sync_deep_');
      addTearDown(() => tempRoot.deleteSync(recursive: true));

      final fakeRepo = Directory(p.join(tempRoot.path, 'repo'))..createSync();
      final binDir = Directory(p.join(fakeRepo.path, 'bin'))..createSync();
      File(p.join(binDir.path, 'agent-sync')).writeAsStringSync('#!/bin/sh\n');

      // Simulate macOS Debug .app bundle 10 parent levels below fakeRepo:
      // desktop/build/macos/Build/Products/Debug/agent_sync_desktop.app/Contents/MacOS/agent_sync_desktop
      final deepExe = p.joinAll(<String>[
        fakeRepo.path,
        'desktop',
        'build',
        'macos',
        'Build',
        'Products',
        'Debug',
        'agent_sync_desktop.app',
        'Contents',
        'MacOS',
        'agent_sync_desktop',
      ]);
      Directory(p.dirname(deepExe)).createSync(recursive: true);

      final ctx = EnvContext.fromEnvironment(
        environment: <String, String>{'HOME': p.join(tempRoot.path, 'home')},
        currentWorkingDir: tempRoot.path,
        executablePath: deepExe,
      );

      expect(ctx.toolDir, p.normalize(fakeRepo.path));
    });

    test('childEnv injects isolation flags strictly based on isIsolatedTestMode', () {
      final isolated = EnvContext.fromEnvironment(
        environment: <String, String>{
          'HOME': '/sandbox/isolated',
          'AGENTS_NO_SCHEDULE_LOAD': '1',
        },
        toolDirOverride: '/sandbox/tool',
        isWindowsOverride: false,
      );
      final isoEnv = isolated.childEnv(
        agentsDir: '/sandbox/isolated/work-profile/',
        isWindowsOverride: false,
      );
      expect(isoEnv['HOME'], '/sandbox/isolated');
      expect(isoEnv['AGENTS_DIR'], '/sandbox/isolated/work-profile');
      expect(isoEnv['AGENT_SYNC_TOOL_DIR'], '/sandbox/tool');
      expect(isoEnv['AGENTS_NO_NOTIFY'], '1');
      expect(isoEnv['AGENTS_NO_SCHEDULE_LOAD'], '1');
      expect(isoEnv.containsKey('USERPROFILE'), isFalse);

      final live = EnvContext.fromEnvironment(
        environment: <String, String>{'HOME': r'C:\Sandbox\Live'},
        toolDirOverride: r'C:\Sandbox\Tool',
        isIsolatedTestModeOverride: false,
        isWindowsOverride: true,
      );
      final liveEnv = live.childEnv(
        agentsDir: r'C:\Sandbox\Live\.agent-config',
        isWindowsOverride: true,
      );
      expect(liveEnv['USERPROFILE'], r'C:\Sandbox\Live');
      expect(liveEnv['AGENTS_DIR'], r'C:\Sandbox\Live\.agent-config');
      expect(liveEnv['AGENT_SYNC_TOOL_DIR'], r'C:\Sandbox\Tool');
      expect(liveEnv['AGENTS_NO_NOTIFY'], '1');
      expect(liveEnv.containsKey('AGENTS_NO_SCHEDULE_LOAD'), isFalse);
    });

    test('homeDirOverride without explicit environment isolates mcodeDataDir inside sandbox home', () {
      final ctx = EnvContext.fromEnvironment(
        homeDirOverride: '/sandbox/override-home',
        toolDirOverride: '/sandbox/tool',
        isWindowsOverride: false,
      );
      expect(ctx.mcodeDataDir, '/sandbox/override-home/.minimax');
      expect(ctx.mcodeDataDirOverride, isNull);
    });
  });
}
