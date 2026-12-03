import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  const parser = LogParser();

  group('LogParser', () {
    test('parses triggered sync.log blocks and structured app lines', () {
      const content = '''=== [2026-12-03 10:15:30] triggered sync (rc=1) ===
conflict: foo already exists; preserved as /sandbox/foo.conflict-123
ERROR: /sandbox/global/instructions.md not found
[2026-12-03 10:16:00] [WARN] [WATCH] Skipped auto-sync: lock busy
''';
      final entries = parser.parseSyncLog(content);
      expect(entries, hasLength(4));
      expect(entries[0].level, LogLevel.error);
      expect(entries[0].category, LogCategory.sync);
      expect(entries[0].exitCode, 1);

      expect(entries[1].level, LogLevel.warn);
      expect(entries[2].level, LogLevel.error);

      expect(entries[3].level, LogLevel.warn);
      expect(entries[3].category, LogCategory.watch);
      expect(entries[3].source, 'app');
    });
  });

  group('LogTailer', () {
    test('tails appends and resets offset on file truncation/rotation', () async {
      final tempDir = Directory.systemTemp.createTempSync('agent_sync_log_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final logPath = p.join(tempDir.path, 'sync.log');

      final tailer = LogTailer(
        logFilePath: logPath,
        pollInterval: const Duration(milliseconds: 50),
      );
      addTearDown(tailer.dispose);

      final observed = <LogEntry>[];
      final sub = tailer.stream.listen(observed.add);
      addTearDown(sub.cancel);

      tailer.start();
      // File created after start.
      File(logPath).writeAsStringSync(
        '=== [2026-12-03 11:00:00] triggered sync (rc=0) ===\n',
      );
      tailer.pollNow();
      await Future<void>.delayed(Duration.zero);
      expect(observed, hasLength(1));

      // Append more bytes.
      File(logPath).writeAsStringSync(
        'WARN: minor drift detected\n',
        mode: FileMode.append,
      );
      tailer.pollNow();
      await Future<void>.delayed(Duration.zero);
      expect(observed, hasLength(2));
      expect(observed.last.level, LogLevel.warn);

      // Truncate / rotate to smaller size.
      File(logPath).writeAsStringSync('ERROR: rotated error\n');
      tailer.pollNow();
      await Future<void>.delayed(Duration.zero);
      expect(observed, hasLength(3));
      expect(observed.last.level, LogLevel.error);
      expect(observed.last.message, 'ERROR: rotated error');
    });
  });
}
