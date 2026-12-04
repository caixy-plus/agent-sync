import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;

/// Serializes launchd registration with the desktop's settings updates.
class MacosBackupWakeService {
  MacosBackupWakeService(this.env);
  final EnvContext env;
  Future<void> _pending = Future<void>.value();

  Future<void> configure(BackupScheduleConfig config) {
    final result = _pending.then((_) => _configure(config));
    _pending = result.catchError((Object _) {});
    return result;
  }

  Future<void> _configure(BackupScheduleConfig config) async {
    if (!Platform.isMacOS || env.isIsolatedTestMode) return;
    final contents = File(Platform.resolvedExecutable).parent.parent;
    final bundle = contents.parent.path;
    if (!bundle.endsWith('.app')) return;
    final script = p.join(
      contents.path,
      'Resources',
      'agent-sync',
      'lib',
      'macos-backup-service.sh',
    );
    final result = await Process.run('/bin/bash', [
      script,
      config.enabled ? 'install' : 'remove',
      bundle,
      p.join(env.appDataDir, 'backup_schedule.json'),
      config.frequency.name,
      config.timeOfDay.trim(),
      config.weekday.toString(),
    ]);
    if (result.exitCode != 0) {
      throw BackupScheduleException('macOS 后台备份任务配置失败：${result.stderr}');
    }
  }
}
