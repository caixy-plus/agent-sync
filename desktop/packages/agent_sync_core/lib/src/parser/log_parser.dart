import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/enums.dart';
import '../models/log_models.dart';

/// Parses `.generated/sync.log` and structured app log lines into [LogEntry].
class LogParser {
  const LogParser();

  static final RegExp _triggeredHeader = RegExp(
    r'^===\s+\[(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})\]\s+triggered sync \(rc=(\d+)\)\s+===$',
  );
  static final RegExp _structuredLine = RegExp(
    r'^\[([^\]]+)\]\s+\[(INFO|WARN|ERROR|ERR)\]\s+\[([A-Z]+)\]\s+(.*)$',
  );

  List<LogEntry> parseSyncLog(String content) {
    if (content.trim().isEmpty) return const <LogEntry>[];

    final lines = content.replaceAll('\r', '').split('\n');
    final entries = <LogEntry>[];
    var currentTimestamp = DateTime.now();
    var currentExitCode = 0;

    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      if (line.trim().isEmpty) continue;

      final headerMatch = _triggeredHeader.firstMatch(line.trim());
      if (headerMatch != null) {
        currentTimestamp =
            DateTime.tryParse(headerMatch.group(1)!.replaceFirst(' ', 'T')) ??
                DateTime.now();
        currentExitCode = int.tryParse(headerMatch.group(2)!) ?? 0;
        entries.add(
          LogEntry(
            timestamp: currentTimestamp,
            level: currentExitCode == 0 ? LogLevel.info : LogLevel.error,
            category: LogCategory.sync,
            message: 'triggered sync (rc=$currentExitCode)',
            source: 'sync.log',
            exitCode: currentExitCode,
            rawLine: line,
          ),
        );
        continue;
      }

      final structured = parseLine(line);
      if (structured != null) {
        entries.add(structured);
        continue;
      }

      final level = _inferLevel(line, defaultExitCode: currentExitCode);
      final category = _inferCategory(line);
      entries.add(
        LogEntry(
          timestamp: currentTimestamp,
          level: level,
          category: category,
          message: line.trim(),
          source: 'sync.log',
          exitCode: currentExitCode == 0 ? null : currentExitCode,
          rawLine: line,
        ),
      );
    }

    return List<LogEntry>.unmodifiable(entries);
  }

  LogEntry? parseLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;
    final match = _structuredLine.firstMatch(trimmed);
    if (match == null) return null;

    final tsRaw = match.group(1)!.trim();
    final levelRaw = match.group(2)!.trim();
    final catRaw = match.group(3)!.trim();
    final msg = match.group(4)!.trim();

    final timestamp = DateTime.tryParse(tsRaw.replaceFirst(' ', 'T')) ??
        DateTime.now();
    final level = switch (levelRaw) {
      'WARN' => LogLevel.warn,
      'ERROR' || 'ERR' => LogLevel.error,
      _ => LogLevel.info,
    };
    final category = switch (catRaw) {
      'WATCH' => LogCategory.watch,
      'CHECK' => LogCategory.check,
      'BACKUP' => LogCategory.backup,
      'SCHED' || 'SCHEDULE' => LogCategory.schedule,
      'DOCTOR' => LogCategory.doctor,
      'LOCK' => LogCategory.lock,
      'SYS' || 'SYSTEM' => LogCategory.system,
      _ => LogCategory.sync,
    };

    return LogEntry(
      timestamp: timestamp,
      level: level,
      category: category,
      message: msg,
      source: 'app',
      rawLine: trimmed,
    );
  }

  String formatEntry(LogEntry entry) {
    final ts = _formatTimestamp(entry.timestamp);
    final levelTag = switch (entry.level) {
      LogLevel.info => 'INFO',
      LogLevel.warn => 'WARN',
      LogLevel.error => 'ERROR',
    };
    final catTag = switch (entry.category) {
      LogCategory.sync => 'SYNC',
      LogCategory.watch => 'WATCH',
      LogCategory.check => 'CHECK',
      LogCategory.backup => 'BACKUP',
      LogCategory.schedule => 'SCHED',
      LogCategory.doctor => 'DOCTOR',
      LogCategory.lock => 'LOCK',
      LogCategory.system => 'SYSTEM',
    };
    return '[$ts] [$levelTag] [$catTag] ${entry.message}';
  }

  static LogLevel _inferLevel(String line, {int defaultExitCode = 0}) {
    final lower = line.toLowerCase();
    if (lower.startsWith('error:') ||
        lower.contains(' error:') ||
        lower.contains('[fail]') ||
        lower.contains('failed')) {
      return LogLevel.error;
    }
    if (lower.startsWith('warn:') ||
        lower.contains(' warn:') ||
        lower.startsWith('conflict:') ||
        lower.contains('[warn]')) {
      return LogLevel.warn;
    }
    return defaultExitCode == 0 ? LogLevel.info : LogLevel.error;
  }

  static LogCategory _inferCategory(String line) {
    final lower = line.toLowerCase();
    if (lower.contains('watch')) return LogCategory.watch;
    if (lower.contains('lock')) return LogCategory.lock;
    if (lower.contains('backup')) return LogCategory.backup;
    if (lower.contains('doctor')) return LogCategory.doctor;
    if (lower.contains('check') || lower.contains('exceeds')) {
      return LogCategory.check;
    }
    return LogCategory.sync;
  }

  static String _formatTimestamp(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm:$ss';
  }
}

/// Incrementally tails `.generated/sync.log` across file creation, appends,
/// and log rotation / truncation (`tail -n 300`).
class LogTailer {
  LogTailer({
    required this.logFilePath,
    this.parser = const LogParser(),
    this.pollInterval = const Duration(milliseconds: 500),
  });

  final String logFilePath;
  final LogParser parser;
  final Duration pollInterval;

  final StreamController<LogEntry> _controller =
      StreamController<LogEntry>.broadcast();

  Timer? _timer;
  int _byteOffset = 0;
  DateTime _lastTimestamp = DateTime.now();
  int _lastExitCode = 0;
  bool _disposed = false;

  Stream<LogEntry> get stream => _controller.stream;
  int get byteOffset => _byteOffset;

  List<LogEntry> readExisting() {
    final file = File(logFilePath);
    if (!file.existsSync()) {
      _byteOffset = 0;
      return const <LogEntry>[];
    }
    final bytes = file.readAsBytesSync();
    _byteOffset = bytes.length;
    final content = utf8.decode(bytes, allowMalformed: true);
    final entries = parser.parseSyncLog(content);
    if (entries.isNotEmpty) {
      _lastTimestamp = entries.last.timestamp;
      _lastExitCode = entries.last.exitCode ?? 0;
    }
    return entries;
  }

  void start({bool emitExisting = false}) {
    if (_disposed) return;
    if (emitExisting) {
      for (final entry in readExisting()) {
        _controller.add(entry);
      }
    } else {
      final file = File(logFilePath);
      _byteOffset = file.existsSync() ? file.lengthSync() : 0;
    }
    _timer?.cancel();
    _timer = Timer.periodic(pollInterval, (_) => pollNow());
  }

  /// Polls once immediately; also useful in deterministic unit tests.
  void pollNow() {
    if (_disposed) return;
    final file = File(logFilePath);
    if (!file.existsSync()) {
      _byteOffset = 0;
      return;
    }

    final length = file.lengthSync();
    if (length < _byteOffset) {
      // File was truncated or rotated (e.g. `tail -n 300`).
      _byteOffset = 0;
    }
    if (length == _byteOffset) return;

    final raf = file.openSync(mode: FileMode.read);
    try {
      raf.setPositionSync(_byteOffset);
      final delta = raf.readSync(length - _byteOffset);
      _byteOffset = length;
      final text = utf8.decode(delta, allowMalformed: true);
      final entries = _parseDelta(text);
      for (final entry in entries) {
        if (!_controller.isClosed) {
          _controller.add(entry);
        }
      }
    } finally {
      raf.closeSync();
    }
  }

  List<LogEntry> _parseDelta(String deltaText) {
    final parsed = parser.parseSyncLog(deltaText);
    if (parsed.isEmpty) return const <LogEntry>[];
    final out = <LogEntry>[];
    for (final entry in parsed) {
      if (entry.rawLine != null &&
          LogParser._triggeredHeader.hasMatch(entry.rawLine!.trim())) {
        _lastTimestamp = entry.timestamp;
        _lastExitCode = entry.exitCode ?? 0;
        out.add(entry);
      } else {
        out.add(
          LogEntry(
            timestamp: entry.source == 'app' ? entry.timestamp : _lastTimestamp,
            level: entry.level,
            category: entry.category,
            message: entry.message,
            source: entry.source,
            exitCode: _lastExitCode == 0 ? entry.exitCode : _lastExitCode,
            rawLine: entry.rawLine,
          ),
        );
      }
    }
    return out;
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    await _controller.close();
  }
}
