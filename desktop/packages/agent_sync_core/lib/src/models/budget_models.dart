import 'enums.dart';

/// Records a line exceeding the per-line character cap (`300`).
class LineLengthViolation {
  const LineLengthViolation({
    required this.lineNumber,
    required this.length,
  });

  final int lineNumber;
  final int length;
}

/// 3D instruction budget measurements for a single always-loaded markdown file.
class FileBudgetMetrics {
  const FileBudgetMetrics({
    required this.path,
    required this.lines,
    required this.maxLines,
    required this.bytes,
    required this.maxBytes,
    required this.maxLineChars,
    required this.maxAllowedLineChars,
    required this.longestLineNumber,
    required this.longLinesOverLimit,
    required this.status,
  });

  final String path;
  final int lines;
  final int maxLines;
  final int bytes;
  final int maxBytes;
  final int maxLineChars;
  final int maxAllowedLineChars;
  final int longestLineNumber;
  final List<LineLengthViolation> longLinesOverLimit;
  final BudgetStatus status;

  bool get passed => status != BudgetStatus.error;
}

/// Per-rule byte budget entry for `rules/*.md`.
class RuleBudgetItem {
  const RuleBudgetItem({
    required this.fileName,
    required this.path,
    required this.bytes,
    required this.maxBytes,
    required this.lineCount,
    required this.status,
  });

  final String fileName;
  final String path;
  final int bytes;
  final int maxBytes;
  final int lineCount;
  final BudgetStatus status;
}

/// Workspace-wide 3D instruction & modular rule budget evaluation.
class BudgetMetrics {
  const BudgetMetrics({
    required this.ruleFiles,
    required this.rulesTotalBytes,
    required this.rulesTotalCapBytes,
    required this.overallStatus,
    required this.violations,
    this.primaryFile,
    this.claudeFile,
    this.consolidatedFile,
  });

  final FileBudgetMetrics? primaryFile;
  final FileBudgetMetrics? claudeFile;
  final FileBudgetMetrics? consolidatedFile;
  final List<RuleBudgetItem> ruleFiles;
  final int rulesTotalBytes;
  final int rulesTotalCapBytes;
  final BudgetStatus overallStatus;
  final List<String> violations;

  bool get allPassed => overallStatus != BudgetStatus.error;
}
