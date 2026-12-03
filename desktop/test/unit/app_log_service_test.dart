import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/core/logs/app_log_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('AppLogService', () {
    late Directory tempRoot;
    late String agentsDir;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_applog_');
      agentsDir = p.join(tempRoot.path, 'agents');
      Directory(p.join(agentsDir, '.generated')).createSync(recursive: true);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('merges sync.log tailer and in-app logs, enforces ring buffer, filters, clears, exports', () async {
      final logFile = File(p.join(agentsDir, '.generated', 'sync.log'));
      logFile.writeAsStringSync(
        '=== [2026-12-03 10:00:00] triggered sync (rc=0) ===\n',
      );

      final service = AppLogService(
        maxEntries: 4,
        now: () => DateTime(2026, 12, 3, 10, 1, 0),
      );
      addTearDown(service.dispose);

      await service.attachAgentsDir(
        agentsDir,
        pollInterval: const Duration(milliseconds: 50),
      );
      expect(service.entries, hasLength(1));

      // Append to file & poll.
      logFile.writeAsStringSync(
        'ERROR: broken rule frontmatter\n',
        mode: FileMode.append,
      );
      service.pollFileNow();
      await Future<void>.delayed(Duration.zero);
      expect(service.entries, hasLength(2));

      service.log(LogLevel.info, LogCategory.watch, 'Watcher started');
      service.log(LogLevel.warn, LogCategory.backup, 'Remote ahead');
      service.log(LogLevel.info, LogCategory.doctor, 'Doctor ok');

      // Ring buffer capped at 4 -> oldest entry evicted.
      expect(service.entries, hasLength(4));
      expect(service.entries.first.level, LogLevel.error);

      final warnings = service.filter(level: LogLevel.warn);
      expect(warnings.single.category, LogCategory.backup);

      final searched = service.filter(query: 'watcher');
      expect(searched.single.message, 'Watcher started');

      final exported = service.exportText(category: LogCategory.doctor);
      expect(exported, contains('[INFO] [DOCTOR] Doctor ok'));

      service.clear();
      expect(service.entries, isEmpty);
    });
  });
}
