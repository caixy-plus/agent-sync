import 'dart:async';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;

/// Unified log stream merging `.generated/sync.log` (via [LogTailer]) and
/// structured in-app events from watcher/engine/scheduler services.
class AppLogService {
  AppLogService({
    this.maxEntries = 1000,
    this.parser = const LogParser(),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final int maxEntries;
  final LogParser parser;
  final DateTime Function() _now;

  final List<LogEntry> _entries = <LogEntry>[];
  final StreamController<List<LogEntry>> _controller =
      StreamController<List<LogEntry>>.broadcast();

  LogTailer? _tailer;
  StreamSubscription<LogEntry>? _tailSub;
  bool _disposed = false;

  List<LogEntry> get entries => List<LogEntry>.unmodifiable(_entries);
  Stream<List<LogEntry>> get stream => _controller.stream;

  /// Attaches (or switches) the file tailer to `<agentsDir>/.generated/sync.log`.
  Future<void> attachAgentsDir(
    String agentsDir, {
    Duration pollInterval = const Duration(milliseconds: 500),
    bool loadExisting = true,
  }) async {
    if (_disposed) return;
    await _detachTailer();

    final logPath = p.join(agentsDir, '.generated', 'sync.log');
    final tailer = LogTailer(
      logFilePath: logPath,
      parser: parser,
      pollInterval: pollInterval,
    );
    _tailer = tailer;

    if (loadExisting) {
      final existing = tailer.readExisting();
      if (existing.isNotEmpty) {
        for (final entry in existing) {
          _appendEntry(entry);
        }
        _emitSnapshot();
      }
    }

    _tailSub = tailer.stream.listen((LogEntry entry) {
      _appendEntry(entry);
      _emitSnapshot();
    });
    tailer.start(emitExisting: false);
  }

  /// Polls the attached [LogTailer] immediately (primarily for deterministic tests).
  void pollFileNow() {
    _tailer?.pollNow();
  }

  /// Appends an in-app structured log entry.
  void log(
    LogLevel level,
    LogCategory category,
    String message, {
    String source = 'app',
    int? exitCode,
  }) {
    if (_disposed) return;
    _appendEntry(
      LogEntry(
        timestamp: _now(),
        level: level,
        category: category,
        message: message,
        source: source,
        exitCode: exitCode,
      ),
    );
    _emitSnapshot();
  }

  List<LogEntry> filter({
    LogLevel? level,
    LogCategory? category,
    String? query,
  }) {
    final normalizedQuery = query?.trim().toLowerCase();
    return List<LogEntry>.unmodifiable(
      _entries.where((entry) {
        if (level != null && entry.level != level) return false;
        if (category != null && entry.category != category) return false;
        if (normalizedQuery != null && normalizedQuery.isNotEmpty) {
          final hay =
              '${entry.message} ${entry.source} ${entry.category.name} ${entry.level.name}'
                  .toLowerCase();
          if (!hay.contains(normalizedQuery)) return false;
        }
        return true;
      }),
    );
  }

  void clear() {
    _entries.clear();
    _emitSnapshot();
  }

  String exportText({
    LogLevel? level,
    LogCategory? category,
    String? query,
  }) {
    final items = filter(level: level, category: category, query: query);
    if (items.isEmpty) return '';
    return '${items.map(parser.formatEntry).join('\n')}\n';
  }

  Future<void> dispose() async {
    _disposed = true;
    await _detachTailer();
    await _controller.close();
  }

  Future<void> _detachTailer() async {
    await _tailSub?.cancel();
    _tailSub = null;
    await _tailer?.dispose();
    _tailer = null;
  }

  void _appendEntry(LogEntry entry) {
    _entries.add(entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
  }

  void _emitSnapshot() {
    if (!_disposed && !_controller.isClosed) {
      _controller.add(List<LogEntry>.unmodifiable(_entries));
    }
  }
}
