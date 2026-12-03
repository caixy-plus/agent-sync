import 'enums.dart';

/// Unified log entry parsed from `.generated/sync.log` or emitted by in-app services.
class LogEntry {
  const LogEntry({
    required this.timestamp,
    required this.level,
    required this.category,
    required this.message,
    required this.source,
    this.exitCode,
    this.rawLine,
  });

  final DateTime timestamp;
  final LogLevel level;
  final LogCategory category;
  final String message;
  final String source;
  final int? exitCode;
  final String? rawLine;
}
