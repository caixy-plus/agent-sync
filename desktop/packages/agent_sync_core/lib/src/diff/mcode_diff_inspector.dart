import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/diff_models.dart';
import '../models/enums.dart';
import '../parser/frontmatter_document.dart';
import '../parser/frontmatter_parser.dart';
import '../parser/skills_exclude_parser.dart';
import '../parser/target_renderer.dart';
import 'diff_target_probe.dart';
import 'line_diff.dart';

/// Read-only MiniMax Code (MCode) skill and custom agent drift inspector.
///
/// MCode owns the frontmatter of installed custom agents.
class McodeDiffInspector {
  const McodeDiffInspector({
    DiffTargetProbe probe = const DiffTargetProbe(),
  }) : _probe = probe;

  final DiffTargetProbe _probe;

  void inspect({
    required EnvContext env,
    required String normalizedAgentsDir,
    required bool includeSubagents,
    required bool managedOnly,
    required FrontmatterParser frontmatterParser,
    required TargetRenderer targetRenderer,
    required List<DiffFile> diffs,
    required List<DiffAgentError>? errorsOut,
  }) {
    _inspectSkills(
      diffs: diffs,
      errorsOut: errorsOut,
      canonicalSkillsDir: p.join(normalizedAgentsDir, 'skills'),
      mcodeSkillsDir: p.join(env.mcodeDataDir, 'skills'),
      excludedSkills: const SkillsExcludeParser()
          .parseFile(
            p.join(normalizedAgentsDir, 'skills', 'skills-exclude.md'),
          )
          .excludedSkillsFor(ExclusionTarget.mcode),
      reportExtra: !managedOnly,
    );
    if (includeSubagents) {
      _inspectAgents(
        diffs: diffs,
        errorsOut: errorsOut,
        canonicalAgentsDir: p.join(normalizedAgentsDir, 'agents'),
        mcodeAgentsDir: p.join(env.mcodeDataDir, 'agents'),
        reportExtra: !managedOnly,
        frontmatterParser: frontmatterParser,
        targetRenderer: targetRenderer,
      );
    }
  }

  /// Read-only probe of MiniMax Code shared skills
  /// (`<data-dir>/skills/<name>`) against the canonical `<agentsDir>/skills/`
  /// skill set.
  ///
  /// Reports missing skill links, links pointing at the wrong source, copied
  /// skills whose content drifted, and extra skill links that are not part of
  /// the canonical skill set.
  void _inspectSkills({
    required List<DiffFile> diffs,
    required List<DiffAgentError>? errorsOut,
    required String canonicalSkillsDir,
    required String mcodeSkillsDir,
    required Set<String> excludedSkills,
    required bool reportExtra,
  }) {
    final canonicalSkillNames = _listCanonicalSkillNames(
      canonicalSkillsDir,
      errorsOut: errorsOut,
    );

    for (final name in canonicalSkillNames) {
      // Excluded skills are intentionally not linked into the target.
      if (excludedSkills.contains(name)) continue;
      final canonicalPath = p.join(canonicalSkillsDir, name);
      final canonicalSkillMd = p.join(canonicalPath, 'SKILL.md');
      final targetPath = p.join(mcodeSkillsDir, name);
      final entityType =
          FileSystemEntity.typeSync(targetPath, followLinks: false);

      if (entityType == FileSystemEntityType.notFound) {
        final canonicalContent = _probe.safeReadString(
          canonicalSkillMd,
          errorsOut,
          'skills:mcode:$name',
        );
        final lineDiff = computeLineDiff(
          oldText: '',
          newText: canonicalContent ?? '',
          oldLabel: targetPath,
          newLabel: canonicalSkillMd,
        );
        diffs.add(
          DiffFile(
            id: 'mcode:skill:$name',
            agent: AgentKind.mcode,
            category: DiffCategory.skill,
            driftKind: DiffDriftKind.missingTarget,
            canonicalPath: canonicalPath,
            targetPath: targetPath,
            summary: 'Shared skill link is missing from MiniMax Code.',
            unifiedDiff: lineDiff.unifiedDiff,
            hunks: lineDiff.hunks,
            isCanonicalNewer: true,
          ),
        );
        continue;
      }

      if (entityType == FileSystemEntityType.link) {
        final resolved = _probe.resolveLinkTarget(targetPath);
        final expected = _probe.safeResolve(canonicalPath);
        if (resolved != null &&
            p.normalize(resolved) == p.normalize(expected)) {
          continue;
        }
        final isBroken = resolved == null || !Directory(resolved).existsSync();
        diffs.add(
          DiffFile(
            id: 'mcode:skill:$name',
            agent: AgentKind.mcode,
            category: DiffCategory.skill,
            driftKind: isBroken
                ? DiffDriftKind.brokenSymlink
                : DiffDriftKind.symlinkMismatch,
            canonicalPath: canonicalPath,
            targetPath: targetPath,
            summary: isBroken
                ? 'Shared skill link is broken in MiniMax Code.'
                : 'Shared skill link points to $resolved instead of $canonicalPath.',
            unifiedDiff: '',
            hunks: const <DiffHunk>[],
            isLocallyEdited: true,
          ),
        );
        continue;
      }

      // Regular directory (e.g. Windows copy fallback): compare SKILL.md.
      final targetSkillMd = p.join(targetPath, 'SKILL.md');
      final canonicalContent = _probe.safeReadString(
        canonicalSkillMd,
        errorsOut,
        'skills:mcode:$name',
      );
      final targetContent = _probe.safeReadString(
        targetSkillMd,
        errorsOut,
        'skills:mcode:$name',
      );
      if (canonicalContent == null || targetContent == null) continue;
      final lineDiff = computeLineDiff(
        oldText: targetContent,
        newText: canonicalContent,
        oldLabel: targetSkillMd,
        newLabel: canonicalSkillMd,
      );
      if (!lineDiff.hasChanges) continue;
      diffs.add(
        DiffFile(
          id: 'mcode:skill:$name',
          agent: AgentKind.mcode,
          category: DiffCategory.skill,
          driftKind: DiffDriftKind.contentDrifted,
          canonicalPath: canonicalSkillMd,
          targetPath: targetSkillMd,
          summary: 'Shared skill content differs from the canonical skill.',
          unifiedDiff: lineDiff.unifiedDiff,
          hunks: lineDiff.hunks,
          isLocallyEdited: true,
        ),
      );
    }

    if (FileSystemEntity.typeSync(mcodeSkillsDir, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }

    final List<FileSystemEntity> entries;
    try {
      entries = Directory(mcodeSkillsDir).listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException catch (e) {
      errorsOut?.add(
        DiffAgentError(
          scope: 'skills:mcode',
          path: mcodeSkillsDir,
          message: e.message,
          osErrorCode: e.osError?.errorCode,
        ),
      );
      return;
    }

    final resolvedCanonicalSkillsDir = _probe.safeResolve(canonicalSkillsDir);
    for (final entry in entries) {
      final name = p.basename(entry.path);
      if (name.startsWith('.') ||
          name.contains('.bak-') ||
          name.contains('.conflict-')) {
        continue;
      }
      final isCanonical = canonicalSkillNames.contains(name);
      final isExcluded = excludedSkills.contains(name);
      final entryType =
          FileSystemEntity.typeSync(entry.path, followLinks: false);

      if (entryType == FileSystemEntityType.link) {
        final resolved = _probe.resolveLinkTarget(entry.path);
        final pointsIntoCanonical = resolved != null &&
            p.isWithin(resolvedCanonicalSkillsDir, resolved);
        if (isCanonical && !isExcluded) {
          continue;
        }
        if (pointsIntoCanonical || (resolved == null || !Directory(resolved).existsSync())) {
          final isBroken = resolved == null || !Directory(resolved).existsSync();
          diffs.add(
            DiffFile(
              id: 'mcode:skill-stale:$name',
              agent: AgentKind.mcode,
              category: DiffCategory.skill,
              driftKind: isBroken
                  ? DiffDriftKind.brokenSymlink
                  : DiffDriftKind.unmanagedExtraTarget,
              canonicalPath: isCanonical ? p.join(canonicalSkillsDir, name) : '',
              targetPath: entry.path,
              summary: isBroken
                  ? 'Skill link is broken in MiniMax Code.'
                  : (isExcluded
                      ? 'Excluded skill link is still present in MiniMax Code.'
                      : 'Stale managed skill link in MiniMax Code (canonical skill removed).'),
              unifiedDiff: '',
              hunks: const <DiffHunk>[],
              isLocallyEdited: true,
            ),
          );
          continue;
        }
      }

      if (!reportExtra) continue;
      if (isCanonical) continue;
      final skillMdPath = p.join(entry.path, 'SKILL.md');
      final content = File(skillMdPath).existsSync()
          ? _probe.safeReadString(
              skillMdPath,
              errorsOut,
              'skills:mcode:$name',
            )
          : null;
      final lineDiff = computeLineDiff(
        oldText: content ?? '',
        newText: '',
        oldLabel: skillMdPath,
        newLabel: '(unmanaged)',
      );
      diffs.add(
        DiffFile(
          id: 'mcode:skill-extra:$name',
          agent: AgentKind.mcode,
          category: DiffCategory.skill,
          driftKind: DiffDriftKind.unmanagedExtraTarget,
          canonicalPath: '',
          targetPath: entry.path,
          summary:
              'Extra shared skill in MiniMax Code (absent from the canonical skill set).',
          unifiedDiff: lineDiff.unifiedDiff,
          hunks: lineDiff.hunks,
          isLocallyEdited: true,
        ),
      );
    }
  }

  /// Lists canonical skill directory names (`<canonicalSkillsDir>/<name>`
  /// holding a `SKILL.md`).
  List<String> _listCanonicalSkillNames(
    String canonicalSkillsDir, {
    required List<DiffAgentError>? errorsOut,
  }) {
    if (FileSystemEntity.typeSync(canonicalSkillsDir, followLinks: false) !=
        FileSystemEntityType.directory) {
      return const <String>[];
    }

    final List<FileSystemEntity> entries;
    try {
      entries = Directory(canonicalSkillsDir).listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException catch (e) {
      errorsOut?.add(
        DiffAgentError(
          scope: 'skills',
          path: canonicalSkillsDir,
          message: e.message,
          osErrorCode: e.osError?.errorCode,
        ),
      );
      return const <String>[];
    }

    final names = <String>[];
    for (final entry in entries) {
      final name = p.basename(entry.path);
      if (name.startsWith('.') ||
          name.contains('.bak-') ||
          name.contains('.conflict-')) {
        continue;
      }
      if (FileSystemEntity.typeSync(entry.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        continue;
      }
      if (File(p.join(entry.path, 'SKILL.md')).existsSync()) {
        names.add(name);
      }
    }
    return names;
  }

  /// Read-only probe of MiniMax Code custom agents
  /// (`<data-dir>/agents/<name>/agent.md`) against canonical
  /// `<agentsDir>/agents/*.md`.
  ///
  /// MCode owns the frontmatter of installed agents, so agent-sync only ever
  /// creates them: an agent directory that agent-sync did not create is
  /// reported as an unmanaged extra and must never be overwritten.
  void _inspectAgents({
    required List<DiffFile> diffs,
    required List<DiffAgentError>? errorsOut,
    required String canonicalAgentsDir,
    required String mcodeAgentsDir,
    required bool reportExtra,
    required FrontmatterParser frontmatterParser,
    required TargetRenderer targetRenderer,
  }) {
    if (FileSystemEntity.typeSync(canonicalAgentsDir, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }

    final expectedAgentNames = <String>{};
    try {
      final entries = Directory(canonicalAgentsDir).listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final entry in entries) {
        if (FileSystemEntity.typeSync(entry.path, followLinks: false) !=
            FileSystemEntityType.file) {
          continue;
        }
        final name = p.basename(entry.path);
        if (FrontmatterDocument.isIgnoredMarkdownName(name, '.md')) continue;
        final raw =
            _probe.safeReadString(entry.path, errorsOut, 'subagents:$name');
        if (raw == null) continue;
        final subagent = frontmatterParser.parseSubagent(raw, path: entry.path);
        // Match the CLI's safe directory-name contract before reading any target.
        if (!RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*$').hasMatch(subagent.name)) {
          errorsOut?.add(DiffAgentError(
            scope: 'subagents:mcode',
            path: entry.path,
            message: 'Invalid MiniMax Code agent name. Use a single directory name.',
          ));
          continue;
        }
        expectedAgentNames.add(subagent.name);

        final targetPath = p.join(mcodeAgentsDir, subagent.name, 'agent.md');
        final targetType =
            FileSystemEntity.typeSync(targetPath, followLinks: false);
        if (targetType == FileSystemEntityType.notFound) {
          _probe.inspectRenderedTarget(
            diffs: diffs,
            errorsOut: errorsOut,
            frontmatterParser: frontmatterParser,
            targetRenderer: targetRenderer,
            id: 'mcode:subagent:${subagent.name}',
            agent: AgentKind.mcode,
            category: DiffCategory.subagent,
            canonicalPath: subagent.path,
            targetPath: targetPath,
            expectedContent: targetRenderer.renderMcodeAgent(subagent),
          );
          continue;
        }

        // Existing MCode agents belong to MCode after their initial creation.
        if (!reportExtra) continue;
        final actualText = _probe.safeReadString(
          targetPath,
          errorsOut,
          'mcode:subagent:${subagent.name}',
        );
        if (actualText == null) continue;

        // Existing MCode agents belong to MCode after initial creation,
        // so never compare their rendered frontmatter for content drift.
        if (targetRenderer.extractManagedMarker(actualText) == null) {
          diffs.add(
            DiffFile(
              id: 'mcode:subagent-extra:${subagent.name}',
              agent: AgentKind.mcode,
              category: DiffCategory.subagent,
              driftKind: DiffDriftKind.unmanagedExtraTarget,
              canonicalPath: subagent.path,
              targetPath: targetPath,
              summary:
                  'MiniMax Code agent directory was not created by agent-sync.',
              unifiedDiff: '',
              hunks: const <DiffHunk>[],
              isLocallyEdited: true,
            ),
          );
        }
      }
    } on FileSystemException catch (e) {
      errorsOut?.add(
        DiffAgentError(
          scope: 'subagents:mcode',
          path: canonicalAgentsDir,
          message: e.message,
          osErrorCode: e.osError?.errorCode,
        ),
      );
      return;
    }

    if (!reportExtra) return;
    if (FileSystemEntity.typeSync(mcodeAgentsDir, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }

    final List<FileSystemEntity> entries;
    try {
      entries = Directory(mcodeAgentsDir).listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException catch (e) {
      errorsOut?.add(
        DiffAgentError(
          scope: 'subagents:mcode',
          path: mcodeAgentsDir,
          message: e.message,
          osErrorCode: e.osError?.errorCode,
        ),
      );
      return;
    }

    for (final entry in entries) {
      final name = p.basename(entry.path);
      if (name.startsWith('.') ||
          name.contains('.bak-') ||
          name.contains('.conflict-')) {
        continue;
      }
      if (FileSystemEntity.typeSync(entry.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        continue;
      }
      if (expectedAgentNames.contains(name)) continue;
      diffs.add(
        DiffFile(
          id: 'mcode:subagent-extra:$name',
          agent: AgentKind.mcode,
          category: DiffCategory.subagent,
          driftKind: DiffDriftKind.unmanagedExtraTarget,
          canonicalPath: '',
          targetPath: entry.path,
          summary:
              'MiniMax Code agent directory was not created by agent-sync.',
          unifiedDiff: '',
          hunks: const <DiffHunk>[],
          isLocallyEdited: true,
        ),
      );
    }
  }
}
