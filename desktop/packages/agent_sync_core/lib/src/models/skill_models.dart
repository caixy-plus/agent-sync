import 'enums.dart';

/// Parsed canonical skill in `<agentsDir>/skills/<name>/`.
class SkillItem {
  const SkillItem({
    required this.name,
    required this.dirPath,
    required this.skillMdPath,
    required this.description,
    required this.hasScripts,
    required this.scriptFiles,
    required this.frontmatterValid,
    required this.validationErrors,
  });

  final String name;
  final String dirPath;
  final String skillMdPath;
  final String description;
  final bool hasScripts;
  final List<String> scriptFiles;
  final bool frontmatterValid;
  final List<String> validationErrors;
}

/// Single skill exclusion entry inside a `skills-exclude.md` section.
class ExclusionEntry {
  const ExclusionEntry({
    required this.skillName,
    this.reason,
    this.rawLine,
  });

  final String skillName;
  final String? reason;
  final String? rawLine;
}

/// Aggregated per-skill exclusion state across all `ExclusionTarget`s.
class ExclusionRule {
  const ExclusionRule({
    required this.skillName,
    required this.targets,
    required this.reasonsByTarget,
  });

  final String skillName;
  final Set<ExclusionTarget> targets;
  final Map<ExclusionTarget, String> reasonsByTarget;

  bool isExcludedFor(ExclusionTarget target) =>
      targets.contains(ExclusionTarget.all) || targets.contains(target);

  bool get hasAnyExclusion => targets.isNotEmpty;

  String? get primaryReason {
    if (reasonsByTarget.isEmpty) return null;
    if (reasonsByTarget.containsKey(ExclusionTarget.all)) {
      return reasonsByTarget[ExclusionTarget.all];
    }
    return reasonsByTarget.values.first;
  }
}

/// Represents a single line in a `skills-exclude.md` section for lossless round-trip.
class SkillsExcludeLine {
  const SkillsExcludeLine.raw(this.rawLine)
      : entry = null,
        trailingComment = null,
        usesBackticks = true;

  const SkillsExcludeLine.entry({
    required ExclusionEntry this.entry,
    required this.rawLine,
    this.trailingComment,
    this.usesBackticks = true,
  });

  final String rawLine;
  final ExclusionEntry? entry;
  final String? trailingComment;
  final bool usesBackticks;

  bool get isEntry => entry != null;
}

/// Represents a `## ...` section inside `skills-exclude.md`.
class SkillsExcludeSection {
  const SkillsExcludeSection({
    required this.headingLine,
    required this.targets,
    required this.lines,
  });

  final String headingLine;
  final List<ExclusionTarget> targets;
  final List<SkillsExcludeLine> lines;

  bool matchesTarget(ExclusionTarget target) =>
      targets.contains(ExclusionTarget.all) || targets.contains(target);

  SkillsExcludeSection copyWith({
    String? headingLine,
    List<ExclusionTarget>? targets,
    List<SkillsExcludeLine>? lines,
  }) {
    return SkillsExcludeSection(
      headingLine: headingLine ?? this.headingLine,
      targets: targets ?? this.targets,
      lines: lines ?? this.lines,
    );
  }
}

/// Lossless AST representation of `skills/skills-exclude.md`.
class SkillsExcludeDoc {
  const SkillsExcludeDoc({
    required this.preambleLines,
    required this.sections,
  });

  final List<String> preambleLines;
  final List<SkillsExcludeSection> sections;

  Set<String> excludedSkillsFor(ExclusionTarget target) {
    final result = <String>{};
    for (final section in sections) {
      if (!section.matchesTarget(target)) continue;
      for (final line in section.lines) {
        final entry = line.entry;
        if (entry != null) {
          result.add(entry.skillName);
        }
      }
    }
    return result;
  }

  List<ExclusionRule> toRules({
    Iterable<String> canonicalSkillNames = const <String>[],
  }) {
    final targetsBySkill = <String, Set<ExclusionTarget>>{};
    final reasonsBySkill = <String, Map<ExclusionTarget, String>>{};

    for (final name in canonicalSkillNames) {
      targetsBySkill.putIfAbsent(name, () => <ExclusionTarget>{});
      reasonsBySkill.putIfAbsent(name, () => <ExclusionTarget, String>{});
    }

    for (final section in sections) {
      for (final line in section.lines) {
        final entry = line.entry;
        if (entry == null) continue;
        final targets = targetsBySkill.putIfAbsent(
          entry.skillName,
          () => <ExclusionTarget>{},
        );
        final reasons = reasonsBySkill.putIfAbsent(
          entry.skillName,
          () => <ExclusionTarget, String>{},
        );
        for (final target in section.targets) {
          targets.add(target);
          if (entry.reason != null && entry.reason!.isNotEmpty) {
            reasons.putIfAbsent(target, () => entry.reason!);
          }
        }
      }
    }

    final sortedNames = targetsBySkill.keys.toList()..sort();
    return <ExclusionRule>[
      for (final name in sortedNames)
        ExclusionRule(
          skillName: name,
          targets: Set<ExclusionTarget>.unmodifiable(targetsBySkill[name]!),
          reasonsByTarget: Map<ExclusionTarget, String>.unmodifiable(
            reasonsBySkill[name]!,
          ),
        ),
    ];
  }
}
