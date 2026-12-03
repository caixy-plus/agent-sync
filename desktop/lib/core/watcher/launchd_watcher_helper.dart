import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;

/// Snapshot of macOS `launchd` WatchPaths plist coordination.
class LaunchdWatcherInfo {
  const LaunchdWatcherInfo({
    required this.plistPath,
    required this.exists,
    required this.matchesActiveProfile,
    required this.isLoaded,
    this.configuredAgentsDir,
    this.legacyLoaded = false,
  });

  final String plistPath;
  final bool exists;
  final String? configuredAgentsDir;
  final bool matchesActiveProfile;
  final bool isLoaded;
  final bool legacyLoaded;
}

/// Inspects `<env.homeDir>/Library/LaunchAgents/com.agent-sync.auto-sync.plist`
/// strictly within [EnvContext.homeDir] and skips `launchctl` when
/// [EnvContext.isIsolatedTestMode] is true.
class LaunchdWatcherHelper {
  LaunchdWatcherHelper({
    required this.env,
    ProcessRunner? processRunner,
    bool? isMacOSOverride,
    Future<String?> Function()? uidProvider,
  })  : _runner = processRunner ?? const DartIoProcessRunner(),
        _isMacOS = isMacOSOverride ?? Platform.isMacOS,
        _uidProvider = uidProvider;

  static const String watchLabel = 'com.agent-sync.auto-sync';

  final EnvContext env;
  final ProcessRunner _runner;
  final bool _isMacOS;
  final Future<String?> Function()? _uidProvider;

  static final RegExp _agentsDirKeyPattern = RegExp(
    r'<key>AGENTS_DIR</key>\s*<string>([^<]*)</string>',
    multiLine: true,
  );

  String get plistPath => p.posix.join(
        env.homeDir,
        'Library',
        'LaunchAgents',
        '$watchLabel.plist',
      );

  Future<LaunchdWatcherInfo> inspect({
    required String activeAgentsDir,
  }) async {
    final file = File(plistPath);
    final exists = file.existsSync();
    String? configuredDir;

    if (exists) {
      try {
        final xml = file.readAsStringSync();
        final match = _agentsDirKeyPattern.firstMatch(xml);
        if (match != null) {
          configuredDir = _xmlUnescape(match.group(1)!.trim());
        }
      } on FileSystemException {
        configuredDir = null;
      }
    }

    final normalizedActive = p.posix.normalize(activeAgentsDir);
    final matchesProfile = configuredDir != null &&
        p.posix.normalize(configuredDir) == normalizedActive;

    return LaunchdWatcherInfo(
      plistPath: plistPath,
      exists: exists,
      configuredAgentsDir: configuredDir,
      matchesActiveProfile: matchesProfile,
      isLoaded: exists && await _isLoaded(watchLabel),
      legacyLoaded: await legacyWatcherLoaded(),
    );
  }

  Future<bool> legacyWatcherLoaded() async {
    const label = 'com.agent-config.auto-sync';
    if (!_isMacOS || env.isIsolatedTestMode) return false;
    final file = File(p.join(env.homeDir, 'Library', 'LaunchAgents', '$label.plist'));
    return file.existsSync() && await _isLoaded(label);
  }

  Future<bool> _isLoaded(String label) async {
    if (!_isMacOS || env.isIsolatedTestMode) return false;
    final uid = await _resolveUid();
    if (uid == null || uid.isEmpty) return false;
    final result = await _runner.run(
      executable: 'launchctl',
      arguments: <String>['print', 'gui/$uid/$label'],
      timeout: const Duration(seconds: 5),
    );
    return result.isSuccess;
  }

  Future<String?> _resolveUid() async {
    if (_uidProvider != null) {
      return _uidProvider();
    }
    final res = await _runner.run(
      executable: 'id',
      arguments: const <String>['-u'],
      timeout: const Duration(seconds: 5),
    );
    if (!res.isSuccess) return null;
    final uid = res.stdout.trim();
    return uid.isEmpty ? null : uid;
  }

  static String _xmlUnescape(String value) => value
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
}
