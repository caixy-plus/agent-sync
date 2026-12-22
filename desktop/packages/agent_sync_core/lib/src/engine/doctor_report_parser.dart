import '../models/engine_models.dart';
import '../models/enums.dart';

/// Parses `agent-sync doctor` stdout into a structured [DoctorReport].
class DoctorReportParser {
  const DoctorReportParser();

  static final RegExp _sectionPattern = RegExp(r'^(\d+\.\s+.+)$');
  static final RegExp _itemPattern = RegExp(r'^\s*\[(OK|WARN|FAIL)\]\s+(.*)$');
  static final RegExp _summaryPattern = RegExp(
    r'^Summary:\s*(\d+)\s+failure\(s\),\s*(\d+)\s+warning\(s\)',
  );
  static final RegExp _unixPathPattern = RegExp(r'((?:~|\/)[^\s\)]+)');
  static final RegExp _winPathPattern = RegExp(r'([A-Za-z]:[\\/][^\s\)]+)');

  DoctorReport parse(EngineResult result) {
    final lines = result.stdout.replaceAll('\r', '').split('\n');
    var toolDir = '';
    var configDir = '';
    var homeDir = '';
    var currentSection = 'General';
    final items = <DoctorCheckItem>[];
    int? parsedFailures;
    int? parsedWarnings;

    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;

      if (trimmed.startsWith('Tool dir:')) {
        toolDir = trimmed.substring('Tool dir:'.length).trim();
        continue;
      }
      if (trimmed.startsWith('Config dir:')) {
        configDir = trimmed.substring('Config dir:'.length).trim();
        continue;
      }
      if (trimmed.startsWith('Home dir:')) {
        homeDir = trimmed.substring('Home dir:'.length).trim();
        continue;
      }

      final sectionMatch = _sectionPattern.firstMatch(trimmed);
      if (sectionMatch != null) {
        currentSection = sectionMatch.group(1)!.trim();
        continue;
      }

      final itemMatch = _itemPattern.firstMatch(line);
      if (itemMatch != null) {
        final tag = itemMatch.group(1)!;
        final message = itemMatch.group(2)!.trim();
        final status = switch (tag) {
          'OK' => DoctorItemStatus.ok,
          'WARN' => DoctorItemStatus.warn,
          _ => DoctorItemStatus.fail,
        };
        items.add(
          DoctorCheckItem(
            section: currentSection,
            status: status,
            message: message,
            path: _extractPath(message),
          ),
        );
        continue;
      }

      final summaryMatch = _summaryPattern.firstMatch(trimmed);
      if (summaryMatch != null) {
        parsedFailures = int.tryParse(summaryMatch.group(1)!);
        parsedWarnings = int.tryParse(summaryMatch.group(2)!);
      }
    }

    final okCount =
        items.where((i) => i.status == DoctorItemStatus.ok).length;
    final warningCount = parsedWarnings ??
        items.where((i) => i.status == DoctorItemStatus.warn).length;
    final failureCount = parsedFailures ??
        items.where((i) => i.status == DoctorItemStatus.fail).length;

    return DoctorReport(
      toolDir: toolDir,
      configDir: configDir,
      homeDir: homeDir,
      items: List<DoctorCheckItem>.unmodifiable(items),
      failureCount: failureCount,
      warningCount: warningCount,
      okCount: okCount,
      exitCode: result.exitCode,
      rawOutput: result.combinedOutput,
    );
  }

  static String? _extractPath(String message) {
    final winMatch = _winPathPattern.firstMatch(message);
    if (winMatch != null) return _stripTrailingPunctuation(winMatch.group(1)!);
    final unixMatch = _unixPathPattern.firstMatch(message);
    if (unixMatch != null) return _stripTrailingPunctuation(unixMatch.group(1)!);
    return null;
  }

  static String _stripTrailingPunctuation(String path) =>
      path.replaceFirst(RegExp(r'[.,;:]+$'), '');
}
