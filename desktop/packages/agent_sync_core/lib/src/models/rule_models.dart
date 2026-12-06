import 'enums.dart';

/// Parsed canonical or target modular rule file (`rules/*.md` or `*.mdc`).
class RuleFile {
  const RuleFile({
    required this.fileName,
    required this.stem,
    required this.path,
    required this.trigger,
    required this.description,
    required this.globs,
    required this.rawFrontmatter,
    required this.body,
    required this.bytes,
    required this.lineCount,
    required this.maxLineChars,
    required this.validationErrors,
    this.alwaysApply,
    this.renderSha256,
    this.sourceSha256,
  });

  final String fileName;
  final String stem;
  final String path;
  final RuleTrigger? trigger;
  final String description;
  final List<String> globs;
  final bool? alwaysApply;
  final String rawFrontmatter;
  final String body;
  final int bytes;
  final int lineCount;
  final int maxLineChars;
  final List<String> validationErrors;
  final String? renderSha256;
  final String? sourceSha256;

  bool get isValid => validationErrors.isEmpty;
}

/// Parsed canonical subagent definition (`agents/*.md`).
class SubagentFile {
  const SubagentFile({
    required this.fileName,
    required this.stem,
    required this.path,
    required this.name,
    required this.description,
    required this.tools,
    required this.mappedAgyTools,
    required this.mappedClaudeTools,
    required this.mappedMcodeTools,
    required this.targets,
    required this.body,
    required this.validationErrors,
    this.model,
  });

  final String fileName;
  final String stem;
  final String path;
  final String name;
  final String description;
  final String? model;
  final List<String> tools;
  final List<String> mappedAgyTools;
  final List<String> mappedClaudeTools;

  /// Canonical tool names mapped onto MiniMax Code (MCode) tool names
  /// (lowercase snake_case, e.g. `read`, `grep`, `bash`).
  final List<String> mappedMcodeTools;
  final List<AgentKind> targets;
  final String body;
  final List<String> validationErrors;

  bool get isValid => validationErrors.isEmpty;
}
