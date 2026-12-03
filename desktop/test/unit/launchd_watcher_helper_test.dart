import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/core/watcher/launchd_watcher_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _RecordingRunner implements ProcessRunner {
  int calls = 0;

  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  }) async {
    calls++;
    return EngineResult(
      exitCode: 0,
      stdout: '',
      stderr: '',
      duration: Duration.zero,
      executable: executable,
      arguments: arguments,
    );
  }
}

void main() {
  group('LaunchdWatcherHelper', () {
    late Directory tempRoot;
    late String homeDir;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_launchd_');
      homeDir = p.join(tempRoot.path, 'home');
      Directory(p.join(homeDir, 'Library', 'LaunchAgents'))
          .createSync(recursive: true);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('reads plist strictly from EnvContext.homeDir and skips launchctl in isolated mode', () async {
      final env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        toolDirOverride: '/sandbox/tool',
        isIsolatedTestModeOverride: true,
      );
      final runner = _RecordingRunner();
      final helper = LaunchdWatcherHelper(
        env: env,
        processRunner: runner,
        isMacOSOverride: true,
      );

      final missingInfo = await helper.inspect(
        activeAgentsDir: p.join(homeDir, '.agent-config'),
      );
      expect(missingInfo.exists, isFalse);
      expect(missingInfo.isLoaded, isFalse);
      expect(runner.calls, 0);

      final activeDir = p.join(homeDir, 'work-config');
      File(helper.plistPath).writeAsStringSync('''<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.agent-sync.auto-sync</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>AGENTS_DIR</key>
    <string>$activeDir</string>
  </dict>
</dict>
</plist>
''');

      final matched = await helper.inspect(activeAgentsDir: activeDir);
      expect(matched.exists, isTrue);
      expect(matched.configuredAgentsDir, activeDir);
      expect(matched.matchesActiveProfile, isTrue);
      expect(matched.isLoaded, isFalse);
      expect(runner.calls, 0);

      final mismatched = await helper.inspect(
        activeAgentsDir: p.join(homeDir, 'other-config'),
      );
      expect(mismatched.matchesActiveProfile, isFalse);
    });

    test('recognizes the loaded legacy sync job even without a new plist', () async {
      final env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        isIsolatedTestModeOverride: false,
      );
      final runner = _RecordingRunner();
      final helper = LaunchdWatcherHelper(
        env: env,
        processRunner: runner,
        isMacOSOverride: true,
        uidProvider: () async => '501',
      );
      File(p.join(homeDir, 'Library', 'LaunchAgents', 'com.agent-config.auto-sync.plist'))
          .writeAsStringSync('<plist/>');
      final info = await helper.inspect(activeAgentsDir: env.defaultAgentsDir);
      expect(info.exists, isFalse);
      expect(info.legacyLoaded, isTrue);
      expect(runner.calls, 1);
    });

    test('queries launchctl print only when not isolated on macOS', () async {
      final env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        toolDirOverride: '/sandbox/tool',
        isIsolatedTestModeOverride: false,
      );
      final runner = _RecordingRunner();
      final helper = LaunchdWatcherHelper(
        env: env,
        processRunner: runner,
        isMacOSOverride: true,
        uidProvider: () async => '501',
      );
      File(helper.plistPath).writeAsStringSync(
        '<plist><dict><key>AGENTS_DIR</key><string>/sandbox/a</string></dict></plist>',
      );

      final info = await helper.inspect(activeAgentsDir: '/sandbox/a');
      expect(info.isLoaded, isTrue);
      expect(runner.calls, 1);
    });
  });
}
