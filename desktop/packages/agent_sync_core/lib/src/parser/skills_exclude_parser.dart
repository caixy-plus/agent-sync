import 'dart:convert';
import 'dart:io';

import '../models/enums.dart';
import '../models/skill_models.dart';

/// Parses and losslessly serializes `skills/skills-exclude.md` with exact
/// parity to `load_excluded_skills()` in `lib/sync.sh:259-313`.
class SkillsExcludeParser {
  const SkillsExcludeParser();

  static final RegExp _headingPrefix = RegExp(r'^\s*##\s+');
  static final RegExp _headingTrailingNote = RegExp(r'\s*(\(|—|--|:).*$');
  static final RegExp _headingTokenSplit = RegExp(r'[,/\s]+');
  static final RegExp _bulletPrefix = RegExp(r'^[-*]\s+');
  static final RegExp _bulletReasonSep = RegExp(r'\s+(—|--|:)(.*)$');
  static final RegExp _validSkillName = RegExp(r'^[A-Za-z0-9._-]+$');

  SkillsExcludeDoc parse(String content) {
    final rawLines = _splitNormalizedLines(content);
    final preamble = <String>[];
    final sections = <SkillsExcludeSection>[];

    String? currentHeading;
    var currentTargets = <ExclusionTarget>[];
    var currentLines = <SkillsExcludeLine>[];

    void flushSection() {
      final heading = currentHeading;
      if (heading != null) {
        sections.add(
          SkillsExcludeSection(
            headingLine: heading,
            targets: List<ExclusionTarget>.unmodifiable(currentTargets),
            lines: List<SkillsExcludeLine>.unmodifiable(currentLines),
          ),
        );
      }
    }

    for (final original in rawLines) {
      if (_headingPrefix.hasMatch(original)) {
        flushSection();
        currentHeading = original;
        currentTargets = _parseHeadingTargets(original);
        currentLines = <SkillsExcludeLine>[];
        continue;
      }

      if (currentHeading == null) {
        preamble.add(original);
        continue;
      }

      currentLines.add(
        _parseSectionLine(original, hasActiveTargets: currentTargets.isNotEmpty),
      );
    }

    flushSection();

    return SkillsExcludeDoc(
      preambleLines: List<String>.unmodifiable(preamble),
      sections: List<SkillsExcludeSection>.unmodifiable(sections),
    );
  }

  SkillsExcludeDoc parseFile(String filePath) {
    final file = File(filePath);
    if (!file.existsSync()) {
      return const SkillsExcludeDoc(
        preambleLines: <String>[
          '# Skill Exclusions (Per-Agent)',
        ],
        sections: <SkillsExcludeSection>[],
      );
    }
    try {
      return parse(file.readAsStringSync());
    } on FileSystemException {
      try {
        final decoded = utf8.decode(
          file.readAsBytesSync(),
          allowMalformed: true,
        );
        return parse(decoded);
      } on FileSystemException {
        return const SkillsExcludeDoc(
          preambleLines: <String>[
            '# Skill Exclusions (Per-Agent)',
          ],
          sections: <SkillsExcludeSection>[],
        );
      }
    }
  }

  /// Exact mirror of `load_excluded_skills()` in `lib/sync.sh:259-313`.
  Set<String> loadExcludedSkills(
    String content, {
    required ExclusionTarget target,
  }) {
    final doc = parse(content);
    final result = <String>{};
    for (final section in doc.sections) {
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

  /// Lossless LF-only serialization preserving comments, prose, placeholders,
  /// and unknown headings.
  String format(SkillsExcludeDoc doc) {
    final out = <String>[...doc.preambleLines];
    for (final section in doc.sections) {
      out.add(section.headingLine);
      for (final line in section.lines) {
        out.add(line.rawLine);
      }
    }
    while (out.isNotEmpty && out.last.isEmpty) {
      out.removeLast();
    }
    if (out.isEmpty) return '';
    return '${out.join('\n')}\n';
  }

  void writeFile(String filePath, SkillsExcludeDoc doc) {
    final file = File(filePath);
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    file.writeAsStringSync(format(doc));
  }

  /// Updates exclusion state for [skillName] on a specific [target] while
  /// preserving surrounding lines, comments, and multi-target sections.
  SkillsExcludeDoc setSkillExclusion(
    SkillsExcludeDoc doc, {
    required String skillName,
    required ExclusionTarget target,
    required bool excluded,
    String? reason,
  }) {
    final trimmedName = skillName.trim();
    if (trimmedName.isEmpty) return doc;
    final cleanReason = _normalizeReason(reason);

    final updatedSections = <SkillsExcludeSection>[];
    final carryToTargets = <ExclusionTarget, String?>{};
    var alreadyPresentInTarget = false;

    for (final section in doc.sections) {
      final matchesDirect = section.targets.contains(target);
      final matchesAll = !excluded &&
          target != ExclusionTarget.all &&
          section.targets.contains(ExclusionTarget.all);
      if (!matchesDirect && !matchesAll) {
        updatedSections.add(section);
        continue;
      }

      if (excluded) {
        final newLines = <SkillsExcludeLine>[];
        var foundHere = false;
        for (final line in section.lines) {
          if (line.entry?.skillName == trimmedName) {
            foundHere = true;
            alreadyPresentInTarget = true;
            if (section.targets.length == 1) {
              newLines.add(
                _buildEntryLine(trimmedName, cleanReason ?? line.entry?.reason),
              );
            } else {
              newLines.add(line);
            }
          } else {
            newLines.add(line);
          }
        }
        updatedSections.add(
          foundHere ? section.copyWith(lines: newLines) : section,
        );
      } else {
        final newLines = <SkillsExcludeLine>[];
        String? removedReason;
        var removed = false;
        for (final line in section.lines) {
          if (line.entry?.skillName == trimmedName) {
            removed = true;
            removedReason ??= line.entry?.reason;
          } else {
            newLines.add(line);
          }
        }
        if (removed && (section.targets.length > 1 || matchesAll)) {
          for (final other in section.targets) {
            if (other == ExclusionTarget.all) {
              for (final concrete in ExclusionTarget.values.where(
                (t) => t != ExclusionTarget.all,
              )) {
                if (concrete != target) {
                  carryToTargets.putIfAbsent(concrete, () => removedReason);
                }
              }
            } else if (other != target) {
              carryToTargets.putIfAbsent(other, () => removedReason);
            }
          }
        }
        updatedSections.add(
          removed ? section.copyWith(lines: newLines) : section,
        );
      }
    }

    var resultDoc = SkillsExcludeDoc(
      preambleLines: doc.preambleLines,
      sections: updatedSections,
    );

    if (excluded && !alreadyPresentInTarget) {
      resultDoc = _insertIntoTargetSection(
        resultDoc,
        target: target,
        skillName: trimmedName,
        reason: cleanReason,
      );
    }

    if (!excluded && carryToTargets.isNotEmpty) {
      for (final entry in carryToTargets.entries) {
        resultDoc = _insertIntoTargetSection(
          resultDoc,
          target: entry.key,
          skillName: trimmedName,
          reason: entry.value,
        );
      }
    }

    return resultDoc;
  }

  /// Replaces the full target set and optional reason for [skillName].
  SkillsExcludeDoc setAllExclusionsForSkill(
    SkillsExcludeDoc doc, {
    required String skillName,
    required Set<ExclusionTarget> targets,
    String? reason,
  }) {
    final trimmedName = skillName.trim();
    if (trimmedName.isEmpty) return doc;
    final cleanReason = _normalizeReason(reason);

    var current = doc;
    // Pass 1: unexclude targets no longer selected (splits multi-target
    // sections into single-target sections when needed).
    for (final target in ExclusionTarget.values) {
      if (!targets.contains(target)) {
        current = setSkillExclusion(
          current,
          skillName: trimmedName,
          target: target,
          excluded: false,
        );
      }
    }

    // Pass 2: apply selected exclusions and explicit reason.
    for (final target in ExclusionTarget.values) {
      if (targets.contains(target)) {
        current = setSkillExclusion(
          current,
          skillName: trimmedName,
          target: target,
          excluded: true,
          reason: reason,
        );
      }
    }

    // Pass 3: if an explicit non-empty reason was provided and the skill still
    // resides in a multi-target section (all of whose targets are selected),
    // update its entry line reason in place.
    if (cleanReason != null) {
      var changed = false;
      final updatedSections = <SkillsExcludeSection>[];
      for (final section in current.sections) {
        if (section.targets.length > 1 &&
            section.targets.every(targets.contains)) {
          var sectionChanged = false;
          final updatedLines = <SkillsExcludeLine>[];
          for (final line in section.lines) {
            if (line.entry?.skillName == trimmedName &&
                line.entry?.reason != cleanReason) {
              updatedLines.add(_buildEntryLine(trimmedName, cleanReason));
              sectionChanged = true;
              changed = true;
            } else {
              updatedLines.add(line);
            }
          }
          updatedSections.add(
            sectionChanged ? section.copyWith(lines: updatedLines) : section,
          );
        } else {
          updatedSections.add(section);
        }
      }
      if (changed) {
        current = SkillsExcludeDoc(
          preambleLines: current.preambleLines,
          sections: List<SkillsExcludeSection>.unmodifiable(updatedSections),
        );
      }
    }

    return current;
  }

  SkillsExcludeDoc _insertIntoTargetSection(
    SkillsExcludeDoc doc, {
    required ExclusionTarget target,
    required String skillName,
    String? reason,
  }) {
    final sections = List<SkillsExcludeSection>.from(doc.sections);
    final idx = sections.indexWhere(
      (s) => s.targets.length == 1 && s.targets.first == target,
    );

    final newEntryLine = _buildEntryLine(skillName, reason);

    if (idx < 0) {
      if (sections.isNotEmpty &&
          (sections.last.lines.isEmpty ||
              sections.last.lines.last.rawLine.isNotEmpty)) {
        final lastLines = <SkillsExcludeLine>[
          ...sections.last.lines,
          const SkillsExcludeLine.raw(''),
        ];
        sections[sections.length - 1] = sections.last.copyWith(lines: lastLines);
      }
      sections.add(
        SkillsExcludeSection(
          headingLine: '## ${target.headingName}',
          targets: <ExclusionTarget>[target],
          lines: <SkillsExcludeLine>[
            const SkillsExcludeLine.raw(''),
            newEntryLine,
          ],
        ),
      );
      return SkillsExcludeDoc(
        preambleLines: doc.preambleLines,
        sections: sections,
      );
    }

    final targetSection = sections[idx];
    final lines = List<SkillsExcludeLine>.from(targetSection.lines);
    final alreadyHas = lines.any((l) => l.entry?.skillName == skillName);
    if (alreadyHas) return doc;

    // Insert before trailing blank lines so section spacing remains intact.
    var insertAt = lines.length;
    while (insertAt > 0 && lines[insertAt - 1].rawLine.trim().isEmpty) {
      insertAt--;
    }
    if (insertAt == 0) {
      lines.insert(0, const SkillsExcludeLine.raw(''));
      insertAt = 1;
    }
    lines.insert(insertAt, newEntryLine);
    sections[idx] = targetSection.copyWith(lines: lines);

    return SkillsExcludeDoc(
      preambleLines: doc.preambleLines,
      sections: sections,
    );
  }

  static SkillsExcludeLine _buildEntryLine(String skillName, String? reason) {
    final cleanReason = _normalizeReason(reason);
    final raw = cleanReason == null
        ? '- `$skillName`'
        : '- `$skillName` — $cleanReason';
    return SkillsExcludeLine.entry(
      entry: ExclusionEntry(
        skillName: skillName,
        reason: cleanReason,
        rawLine: raw,
      ),
      rawLine: raw,
    );
  }

  static String? _normalizeReason(String? reason) {
    if (reason == null) return null;
    final trimmed = reason.replaceAll('\r', '').replaceAll('\n', ' ').trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static List<String> _splitNormalizedLines(String content) {
    if (content.isEmpty) return const <String>[];
    final lines = content.split('\n').map((line) {
      if (line.endsWith('\r')) {
        return line.substring(0, line.length - 1);
      }
      return line;
    }).toList();
    if (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    return lines;
  }

  static List<ExclusionTarget> _parseHeadingTargets(String headingLine) {
    var hdr = headingLine.replaceFirst(_headingPrefix, '');
    hdr = hdr.replaceFirst(_headingTrailingNote, '');
    hdr = hdr.trim().toLowerCase();
    if (hdr.isEmpty) return const <ExclusionTarget>[];

    final targets = <ExclusionTarget>[];
    for (final rawToken in hdr.split(_headingTokenSplit)) {
      if (rawToken.isEmpty) continue;
      final parsed = ExclusionTarget.tryParse(rawToken);
      if (parsed != null && !targets.contains(parsed)) {
        targets.add(parsed);
      }
    }
    return targets;
  }

  static SkillsExcludeLine _parseSectionLine(
    String original, {
    required bool hasActiveTargets,
  }) {
    final hashIdx = original.indexOf('#');
    final withoutComment =
        hashIdx >= 0 ? original.substring(0, hashIdx) : original;
    var trailingComment =
        hashIdx >= 0 ? original.substring(hashIdx) : null;
    final trimmed = withoutComment.trim();

    if (trimmed.isEmpty ||
        trimmed.startsWith('>') ||
        trimmed.startsWith('<!--') ||
        !hasActiveTargets) {
      return SkillsExcludeLine.raw(original);
    }

    var candidate = trimmed;
    var isBullet = false;
    String? reason;

    if (_bulletPrefix.hasMatch(candidate)) {
      isBullet = true;
      candidate = candidate.replaceFirst(_bulletPrefix, '');
      final sepMatch = _bulletReasonSep.firstMatch(candidate);
      if (sepMatch != null) {
        // An explicit reason separator appeared before `#`, so treat `#` as
        // part of the user-authored reason (matching `lib/sync.sh` skill
        // extraction while avoiding silent truncation of `#issue` notes).
        final fullAfterBullet = original.trim().replaceFirst(_bulletPrefix, '');
        final fullSepMatch = _bulletReasonSep.firstMatch(fullAfterBullet);
        final rawReason =
            (fullSepMatch?.group(2) ?? sepMatch.group(2))?.trim() ?? '';
        if (rawReason.isNotEmpty) {
          reason = rawReason;
        }
        trailingComment = null;
        candidate = candidate.substring(0, sepMatch.start);
      }
      candidate = candidate.trim();
    }

    var usesBackticks = false;
    if (candidate.length >= 2 &&
        candidate.startsWith('`') &&
        candidate.endsWith('`')) {
      usesBackticks = true;
      candidate = candidate.substring(1, candidate.length - 1).trim();
    }

    final hasInternalWhitespace = RegExp(r'\s').hasMatch(candidate);
    if (_validSkillName.hasMatch(candidate) &&
        (isBullet || !hasInternalWhitespace)) {
      return SkillsExcludeLine.entry(
        entry: ExclusionEntry(
          skillName: candidate,
          reason: reason,
          rawLine: original,
        ),
        rawLine: original,
        trailingComment: trailingComment,
        usesBackticks: usesBackticks,
      );
    }

    return SkillsExcludeLine.raw(original);
  }
}
