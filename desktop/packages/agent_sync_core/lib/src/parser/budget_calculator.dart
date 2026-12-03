import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/budget_models.dart';
import '../models/enums.dart';

/// Computes 3D instruction budgets and per-rule byte caps with exact parity to
/// `audit_instruction_file()` and `audit_modular_rule_file()` in
/// `hooks/agents-md-hook.sh:31-34, 384-445`.
class BudgetCalculator {
  const BudgetCalculator({bool? countLineCharsAsUtf8Bytes})
      : _countLineCharsAsUtf8Bytes = countLineCharsAsUtf8Bytes;

  final bool? _countLineCharsAsUtf8Bytes;

  /// Whether per-line lengths are measured in UTF-8 bytes (matching macOS BSD
  /// `awk` `length(line)` in `hooks/agents-md-hook.sh:412`) rather than
  /// Unicode scalar runes. Defaults to `Platform.isMacOS`.
  bool get countLineCharsAsUtf8Bytes =>
      _countLineCharsAsUtf8Bytes ?? Platform.isMacOS;

  static const int defaultMaxLines = 200;
  static const int defaultMaxBytes = 12288;
  static const int defaultMaxLineChars = 300;
  static const int defaultMaxRuleBytes = 24000;

  /// Counts lines matching `wc -l` + `+1` when non-empty and not ending in `\n`.
  int countCliLines(String content) {
    if (content.isEmpty) return 0;
    var count = 0;
    for (var i = 0; i < content.length; i++) {
      if (content.codeUnitAt(i) == 0x0A) {
        count++;
      }
    }
    if (!content.endsWith('\n')) {
      count++;
    }
    return count;
  }

  int measureMaxLineChars(String content, {bool? countAsUtf8Bytes}) {
    if (content.isEmpty) return 0;
    final lines = _splitLinesStrippingTrailingCr(content);
    var maxChars = 0;
    for (final line in lines) {
      final len = _measureLineLength(
        line,
        countAsUtf8Bytes: countAsUtf8Bytes,
      );
      if (len > maxChars) {
        maxChars = len;
      }
    }
    return maxChars;
  }

  FileBudgetMetrics measureContent(
    String content, {
    required String path,
    int maxLines = defaultMaxLines,
    int maxBytes = defaultMaxBytes,
    int maxLineChars = defaultMaxLineChars,
    bool? countLineCharsAsUtf8Bytes,
  }) {
    final bytes = utf8.encode(content).length;
    final linesCount = countCliLines(content);
    final rawLines = _splitLinesStrippingTrailingCr(content);

    var longest = 0;
    var longestLineNumber = 0;
    final overLimit = <LineLengthViolation>[];

    for (var i = 0; i < rawLines.length; i++) {
      final lineNumber = i + 1;
      final charLen = _measureLineLength(
        rawLines[i],
        countAsUtf8Bytes: countLineCharsAsUtf8Bytes,
      );
      if (charLen > longest) {
        longest = charLen;
        longestLineNumber = lineNumber;
      }
      if (charLen > maxLineChars) {
        overLimit.add(
          LineLengthViolation(lineNumber: lineNumber, length: charLen),
        );
      }
    }

    final status = _classify3DStatus(
      lines: linesCount,
      maxLines: maxLines,
      bytes: bytes,
      maxBytes: maxBytes,
      maxLineChars: longest,
      maxAllowedLineChars: maxLineChars,
    );

    return FileBudgetMetrics(
      path: path,
      lines: linesCount,
      maxLines: maxLines,
      bytes: bytes,
      maxBytes: maxBytes,
      maxLineChars: longest,
      maxAllowedLineChars: maxLineChars,
      longestLineNumber: longestLineNumber,
      longLinesOverLimit: List<LineLengthViolation>.unmodifiable(overLimit),
      status: status,
    );
  }

  int _measureLineLength(String line, {bool? countAsUtf8Bytes}) {
    final useUtf8Bytes = countAsUtf8Bytes ?? countLineCharsAsUtf8Bytes;
    return useUtf8Bytes ? utf8.encode(line).length : line.runes.length;
  }

  FileBudgetMetrics measureFile(
    String filePath, {
    int maxLines = defaultMaxLines,
    int maxBytes = defaultMaxBytes,
    int maxLineChars = defaultMaxLineChars,
  }) {
    final file = File(filePath);
    if (!file.existsSync()) {
      return FileBudgetMetrics(
        path: filePath,
        lines: 0,
        maxLines: maxLines,
        bytes: 0,
        maxBytes: maxBytes,
        maxLineChars: 0,
        maxAllowedLineChars: maxLineChars,
        longestLineNumber: 0,
        longLinesOverLimit: const <LineLengthViolation>[],
        status: BudgetStatus.healthy,
      );
    }
    try {
      return measureContent(
        file.readAsStringSync(),
        path: filePath,
        maxLines: maxLines,
        maxBytes: maxBytes,
        maxLineChars: maxLineChars,
      );
    } on FileSystemException {
      var safeBytes = 0;
      try {
        safeBytes = file.lengthSync();
      } on FileSystemException {
        safeBytes = 0;
      }
      return FileBudgetMetrics(
        path: filePath,
        lines: 0,
        maxLines: maxLines,
        bytes: safeBytes,
        maxBytes: maxBytes,
        maxLineChars: 0,
        maxAllowedLineChars: maxLineChars,
        longestLineNumber: 0,
        longLinesOverLimit: const <LineLengthViolation>[],
        status: BudgetStatus.error,
      );
    }
  }

  /// Evaluates `global/instructions.md`, `global/claude/instructions.md`,
  /// optional `.generated/AGENTS.consolidated.md`, and `rules/*.md`.
  BudgetMetrics evaluateWorkspace(
    String agentsDir, {
    bool includeConsolidatedIfPresent = true,
  }) {
    final violations = <String>[];

    final primaryPath = p.join(agentsDir, 'global', 'instructions.md');
    final primary = File(primaryPath).existsSync()
        ? measureFile(primaryPath)
        : null;
    if (primary != null) {
      _collectInstructionViolations(primary, violations);
    }

    final claudePath = p.join(agentsDir, 'global', 'claude', 'instructions.md');
    final claude =
        File(claudePath).existsSync() ? measureFile(claudePath) : null;
    if (claude != null) {
      _collectInstructionViolations(claude, violations);
    }

    final consolidatedPath =
        p.join(agentsDir, '.generated', 'AGENTS.consolidated.md');
    final consolidated =
        includeConsolidatedIfPresent && File(consolidatedPath).existsSync()
            ? measureFile(consolidatedPath)
            : null;
    if (consolidated != null) {
      _collectInstructionViolations(consolidated, violations);
    }

    final ruleItems = <RuleBudgetItem>[];
    var rulesTotalBytes = 0;
    var hasRulesDirError = false;
    final rulesDir = Directory(p.join(agentsDir, 'rules'));
    if (rulesDir.existsSync()) {
      List<File> ruleFiles;
      try {
        ruleFiles = rulesDir
            .listSync(followLinks: false)
            .whereType<File>()
            .where((f) {
              final base = p.basename(f.path);
              return base.endsWith('.md') &&
                  base != 'README.md' &&
                  !base.startsWith('.') &&
                  !base.contains('.bak-') &&
                  !base.contains('.conflict-');
            })
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
      } on FileSystemException catch (e) {
        hasRulesDirError = true;
        violations.add(
          '${rulesDir.path}: unreadable rules directory (${e.message})',
        );
        ruleFiles = const <File>[];
      }

      for (final f in ruleFiles) {
        try {
          final content = f.readAsStringSync();
          final bytes = utf8.encode(content).length;
          final lines = countCliLines(content);
          rulesTotalBytes += bytes;
          final status = classifyRatio(bytes, defaultMaxRuleBytes);
          if (status == BudgetStatus.error) {
            violations.add(
              '${f.path}: $bytes bytes exceeds $defaultMaxRuleBytes-byte per-file rule cap',
            );
          }
          ruleItems.add(
            RuleBudgetItem(
              fileName: p.basename(f.path),
              path: f.path,
              bytes: bytes,
              maxBytes: defaultMaxRuleBytes,
              lineCount: lines,
              status: status,
            ),
          );
        } on FileSystemException catch (e) {
          var bytes = 0;
          try {
            bytes = f.lengthSync();
          } on FileSystemException {
            bytes = 0;
          }
          rulesTotalBytes += bytes;
          violations.add(
            '${f.path}: unreadable or invalid UTF-8 rule file (${e.message})',
          );
          ruleItems.add(
            RuleBudgetItem(
              fileName: p.basename(f.path),
              path: f.path,
              bytes: bytes,
              maxBytes: defaultMaxRuleBytes,
              lineCount: 0,
              status: BudgetStatus.error,
            ),
          );
        }
      }
    }

    var overall = hasRulesDirError ? BudgetStatus.error : BudgetStatus.healthy;
    for (final s in <BudgetStatus>[
      if (primary != null) primary.status,
      if (claude != null) claude.status,
      if (consolidated != null) consolidated.status,
      for (final r in ruleItems) r.status,
    ]) {
      overall = _maxStatus(overall, s);
    }

    return BudgetMetrics(
      primaryFile: primary,
      claudeFile: claude,
      consolidatedFile: consolidated,
      ruleFiles: List<RuleBudgetItem>.unmodifiable(ruleItems),
      rulesTotalBytes: rulesTotalBytes,
      rulesTotalCapBytes: defaultMaxRuleBytes,
      overallStatus: overall,
      violations: List<String>.unmodifiable(violations),
    );
  }

  /// Classifies a single dimension:
  /// - `> 100%` -> [BudgetStatus.error]
  /// - `80%..100%` -> [BudgetStatus.warning]
  /// - `< 80%` -> [BudgetStatus.healthy]
  static BudgetStatus classifyRatio(int value, int cap) {
    if (cap <= 0) return BudgetStatus.healthy;
    if (value > cap) return BudgetStatus.error;
    if (value * 100 >= cap * 80) return BudgetStatus.warning;
    return BudgetStatus.healthy;
  }

  static BudgetStatus _classify3DStatus({
    required int lines,
    required int maxLines,
    required int bytes,
    required int maxBytes,
    required int maxLineChars,
    required int maxAllowedLineChars,
  }) {
    var status = BudgetStatus.healthy;
    status = _maxStatus(status, classifyRatio(lines, maxLines));
    status = _maxStatus(status, classifyRatio(bytes, maxBytes));
    status = _maxStatus(
      status,
      classifyRatio(maxLineChars, maxAllowedLineChars),
    );
    return status;
  }

  static BudgetStatus _maxStatus(BudgetStatus a, BudgetStatus b) {
    if (a == BudgetStatus.error || b == BudgetStatus.error) {
      return BudgetStatus.error;
    }
    if (a == BudgetStatus.warning || b == BudgetStatus.warning) {
      return BudgetStatus.warning;
    }
    return BudgetStatus.healthy;
  }

  static void _collectInstructionViolations(
    FileBudgetMetrics m,
    List<String> out,
  ) {
    final beforeCount = out.length;
    if (m.lines > m.maxLines) {
      out.add('${m.path}: ${m.lines} lines exceeds ${m.maxLines}-line budget');
    }
    if (m.bytes > m.maxBytes) {
      final kb = (m.bytes / 1024).toStringAsFixed(1);
      out.add(
        '${m.path}: ${m.bytes} bytes ($kb KB) exceeds ${m.maxBytes}-byte (12 KB) budget',
      );
    }
    final cap = m.longLinesOverLimit.length > 5 ? 5 : m.longLinesOverLimit.length;
    for (var i = 0; i < cap; i++) {
      final v = m.longLinesOverLimit[i];
      out.add(
        '${m.path}:${v.lineNumber}: line length ${v.length} exceeds ${m.maxAllowedLineChars} chars',
      );
    }
    if (m.longLinesOverLimit.length > 5) {
      out.add(
        '${m.path}: ... and ${m.longLinesOverLimit.length - 5} more lines exceeding ${m.maxAllowedLineChars} chars',
      );
    }
    if (m.status == BudgetStatus.error && out.length == beforeCount) {
      out.add('${m.path}: unreadable or invalid UTF-8 instruction file');
    }
  }

  static List<String> _splitLinesStrippingTrailingCr(String content) {
    if (content.isEmpty) return const <String>[];
    final lines = content.split('\n');
    if (content.endsWith('\n') && lines.isNotEmpty) {
      lines.removeLast();
    }
    return lines
        .map((l) => l.endsWith('\r') ? l.substring(0, l.length - 1) : l)
        .toList();
  }
}
