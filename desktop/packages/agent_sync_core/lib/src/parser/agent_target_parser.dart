import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/agent_target_models.dart';
import '../models/enums.dart';
import '../models/skill_models.dart';
import 'frontmatter_document.dart';
import 'skills_exclude_parser.dart';

/// Strictly read-only inspector across all 6 coding agents (`AGY`, `Claude Code`,
/// `Codex`, `Cursor`, `MiniMax Code`, `OpenCode`) and shared
/// `~/.agents/skills/`.
///
/// Never creates, modifies, adopts, or deletes any target file.
class AgentTargetParser {
  const AgentTargetParser({
    this.skillsExcludeParser = const SkillsExcludeParser(),
  });

  final SkillsExcludeParser skillsExcludeParser;

  static const String codexBlockBegin =
      '# BEGIN managed-by: agent-sync (skills-exclude)';
  static const String codexLegacyBlockBegin =
      '# BEGIN managed-by: ~/.agent-config/scripts/sync-agent-links.sh (skills-exclude)';

  /// Lists all 8 skill target directories (public + 3 primary/4 pruned paths +
  /// the MiniMax Code shared skills dir) used by `lib/sync.sh:585-591`.
  List<String> allSkillTargetDirs(EnvContext env) {
    final home = env.homeDir;
    return <String>[
      p.join(home, '.agents', 'skills'),
      p.join(home, '.claude', 'skills'),
      p.join(home, '.gemini', 'config', 'skills'),
      p.join(home, '.codex', 'skills'),
      p.join(home, '.cursor', 'skills'),
      p.join(home, '.config', 'opencode', 'skills'),
      p.join(home, '.gemini', 'antigravity-cli', 'skills'),
      p.join(env.mcodeDataDir, 'skills'),
    ];
  }

  /// Counts synced skill directories in shared `<home>/.agents/skills/`.
  int countSharedPublicSkills(EnvContext env) {
    final dir = Directory(p.join(env.homeDir, '.agents', 'skills'));
    return _countValidSkillEntries(dir.path);
  }

  /// Inspects all 6 agents in canonical display order.
  List<AgentTargetStatus> inspectAll({
    required EnvContext env,
    required String agentsDir,
    SkillsExcludeDoc? excludeDoc,
  }) {
    final doc = excludeDoc ??
        skillsExcludeParser.parseFile(
          p.join(agentsDir, 'skills', 'skills-exclude.md'),
        );
    return <AgentTargetStatus>[
      for (final agent in AgentKind.values)
        inspectAgent(
          agent,
          env: env,
          agentsDir: agentsDir,
          excludeDoc: doc,
        ),
    ];
  }

  /// Inspects a single [AgentKind] read-only.
  AgentTargetStatus inspectAgent(
    AgentKind agent, {
    required EnvContext env,
    required String agentsDir,
    SkillsExcludeDoc? excludeDoc,
  }) {
    final doc = excludeDoc ??
        skillsExcludeParser.parseFile(
          p.join(agentsDir, 'skills', 'skills-exclude.md'),
        );
    final home = env.homeDir;
    final canonicalAgents = p.join(agentsDir, 'global', 'instructions.md');
    final canonicalClaude =
        p.join(agentsDir, 'global', 'claude', 'instructions.md');
    final consolidatedPath =
        p.join(agentsDir, '.generated', 'AGENTS.consolidated.md');
    final hasConsolidated = File(consolidatedPath).existsSync();

    final issues = <String>[];

    switch (agent) {
      case AgentKind.agy:
        final configRoot = p.join(home, '.gemini');
        final primaryInstr = p.join(home, '.gemini', 'config', 'AGENTS.md');
        final secondaryInstr = p.join(home, '.gemini', 'GEMINI.md');
        final primaryRes = _inspectInstructionFile(
          primaryInstr,
          expectedSource: canonicalAgents,
        );
        final secondaryRes = _inspectInstructionFile(
          secondaryInstr,
          expectedSource: canonicalAgents,
        );
        if (primaryRes.issue != null) issues.add(primaryRes.issue!);
        if (secondaryRes.issue != null) issues.add(secondaryRes.issue!);

        final skillsDir = p.join(home, '.gemini', 'config', 'skills');
        final skillsJsonExcl = _readAgySkillsJsonExclusions(
          p.join(home, '.gemini', 'config', 'skills.json'),
        );
        final docExcl = doc.excludedSkillsFor(ExclusionTarget.agy);
        final excludedCount =
            skillsJsonExcl.isNotEmpty ? skillsJsonExcl.length : docExcl.length;
        final skillsCount = _countValidSkillEntries(skillsDir, issues: issues);

        final rulesDir = p.join(home, '.gemini', 'config', 'rules');
        final rulesCount = _countFilesWithExt(rulesDir, '.md');
        final subagentsDir = p.join(
          home,
          '.gemini',
          'config',
          'plugins',
          'agent-config-subagents',
          'agents',
        );
        final subagentsCount = _countFilesWithExt(subagentsDir, '.md');
        final health = _computeHealth(
          primaryState: primaryRes.state,
          secondaryState: secondaryRes.state,
          issues: issues,
        );

        return AgentTargetStatus(
          agent: agent,
          displayName: agent.displayName,
          configRoot: configRoot,
          instructionPath: primaryInstr,
          instructionState: primaryRes.state,
          instructionTarget: primaryRes.targetPath,
          secondaryInstructionPath: secondaryInstr,
          secondaryInstructionState: secondaryRes.state,
          skillsDir: skillsDir,
          skillsCount: skillsCount,
          excludedSkillsCount: excludedCount,
          rulesDir: rulesDir,
          rulesCount: rulesCount,
          rulesConsolidated: false,
          subagentsCount: subagentsCount,
          health: health,
          summaryLine:
              'Skills $skillsCount (excl $excludedCount) · Rules $rulesCount · Subagents $subagentsCount',
          issues: List<String>.unmodifiable(issues),
        );

      case AgentKind.claude:
        final configRoot = p.join(home, '.claude');
        final expectedSource =
            File(canonicalClaude).existsSync() ? canonicalClaude : canonicalAgents;
        final instrPath = p.join(configRoot, 'CLAUDE.md');
        final instrRes = _inspectInstructionFile(
          instrPath,
          expectedSource: expectedSource,
        );
        if (instrRes.issue != null) issues.add(instrRes.issue!);

        final skillsDir = p.join(configRoot, 'skills');
        final skillsCount = _countValidSkillEntries(skillsDir, issues: issues);
        final excludedCount = doc.excludedSkillsFor(ExclusionTarget.claude).length;

        final rulesDir = p.join(configRoot, 'rules');
        final rulesCount = _countFilesWithExt(rulesDir, '.md');
        final subagentsDir = p.join(configRoot, 'agents');
        final subagentsCount = _countFilesWithExt(subagentsDir, '.md');

        final health = _computeHealth(
          primaryState: instrRes.state,
          issues: issues,
        );

        return AgentTargetStatus(
          agent: agent,
          displayName: agent.displayName,
          configRoot: configRoot,
          instructionPath: instrPath,
          instructionState: instrRes.state,
          instructionTarget: instrRes.targetPath,
          skillsDir: skillsDir,
          skillsCount: skillsCount,
          excludedSkillsCount: excludedCount,
          rulesDir: rulesDir,
          rulesCount: rulesCount,
          rulesConsolidated: false,
          subagentsCount: subagentsCount,
          health: health,
          summaryLine:
              'Skills $skillsCount (excl $excludedCount) · Rules $rulesCount · Subagents $subagentsCount',
          issues: List<String>.unmodifiable(issues),
        );

      case AgentKind.codex:
        final configRoot = p.join(home, '.codex');
        final expectedSource =
            hasConsolidated ? consolidatedPath : canonicalAgents;
        final instrPath = p.join(configRoot, 'AGENTS.md');
        final instrRes = _inspectInstructionFile(
          instrPath,
          expectedSource: expectedSource,
          isConsolidatedSource: hasConsolidated,
        );
        if (instrRes.issue != null) issues.add(instrRes.issue!);

        final sharedSkillsDir = p.join(home, '.agents', 'skills');
        final sharedCount = _countValidSkillEntries(sharedSkillsDir, issues: issues);
        final tomlExcl =
            _readCodexTomlExclusions(p.join(configRoot, 'config.toml'));
        final docCodexExcl = doc.excludedSkillsFor(ExclusionTarget.codex);
        final docPublicExcl = doc.excludedSkillsFor(ExclusionTarget.public);
        final excludedCount = tomlExcl.isNotEmpty
            ? tomlExcl.toSet().union(docPublicExcl).length
            : docCodexExcl.union(docPublicExcl).length;

        final health = _computeHealth(
          primaryState: instrRes.state,
          issues: issues,
        );

        return AgentTargetStatus(
          agent: agent,
          displayName: agent.displayName,
          configRoot: configRoot,
          instructionPath: instrPath,
          instructionState: instrRes.state,
          instructionTarget: instrRes.targetPath,
          skillsDir: sharedSkillsDir,
          skillsCount: sharedCount,
          excludedSkillsCount: excludedCount,
          rulesDir: null,
          rulesCount: 0,
          rulesConsolidated: hasConsolidated,
          subagentsCount: 0,
          health: health,
          summaryLine: hasConsolidated
              ? 'Consolidated AGENTS.md · Shared Skills $sharedCount'
              : 'Direct AGENTS.md · Shared Skills $sharedCount',
          issues: List<String>.unmodifiable(issues),
        );

      case AgentKind.cursor:
        final configRoot = p.join(home, '.cursor');
        final instrPath = p.join(configRoot, 'AGENTS.md');
        final instrRes = _inspectInstructionFile(
          instrPath,
          expectedSource: canonicalAgents,
        );
        if (instrRes.issue != null) issues.add(instrRes.issue!);

        final sharedSkillsDir = p.join(home, '.agents', 'skills');
        final sharedCount = _countValidSkillEntries(sharedSkillsDir, issues: issues);
        final excludedCount = doc.excludedSkillsFor(ExclusionTarget.public).length;

        final rulesDir = p.join(configRoot, 'rules');
        final rulesCount = _countFilesWithExt(rulesDir, '.mdc');

        final health = _computeHealth(
          primaryState: instrRes.state,
          issues: issues,
        );

        return AgentTargetStatus(
          agent: agent,
          displayName: agent.displayName,
          configRoot: configRoot,
          instructionPath: instrPath,
          instructionState: instrRes.state,
          instructionTarget: instrRes.targetPath,
          skillsDir: sharedSkillsDir,
          skillsCount: sharedCount,
          excludedSkillsCount: excludedCount,
          rulesDir: rulesDir,
          rulesCount: rulesCount,
          rulesConsolidated: false,
          subagentsCount: 0,
          health: health,
          summaryLine: 'Shared Skills $sharedCount · Rules (.mdc) $rulesCount',
          issues: List<String>.unmodifiable(issues),
        );

      case AgentKind.mcode:
        final configRoot = env.mcodeDataDir;
        final instrPath = p.join(configRoot, 'AGENTS.md');
        final instrRes = _inspectInstructionFile(
          instrPath,
          expectedSource: canonicalAgents,
        );
        if (instrRes.issue != null) issues.add(instrRes.issue!);

        final skillsDir = p.join(configRoot, 'skills');
        final skillsCount = _countValidSkillEntries(skillsDir, issues: issues);
        if (!Directory(skillsDir).existsSync()) {
          issues.add('Missing MiniMax Code skills directory: $skillsDir (run agent-sync sync)');
        }
        final excludedCount = doc.excludedSkillsFor(ExclusionTarget.mcode).length;

        final subagentsDir = p.join(configRoot, 'agents');
        final subagentsCount = _countMcodeAgentDirs(subagentsDir);

        return AgentTargetStatus(
          agent: agent,
          displayName: agent.displayName,
          configRoot: configRoot,
          instructionPath: instrPath,
          instructionState: instrRes.state,
          instructionTarget: instrRes.targetPath,
          skillsDir: skillsDir,
          skillsCount: skillsCount,
          excludedSkillsCount: excludedCount,
          rulesDir: null,
          rulesCount: 0,
          rulesConsolidated: false,
          subagentsCount: subagentsCount,
          health: _computeHealth(primaryState: instrRes.state, issues: issues),
          summaryLine:
              'AGENTS.md · Skills $skillsCount (excl $excludedCount) · Agents $subagentsCount',
          issues: List<String>.unmodifiable(issues),
        );

      case AgentKind.opencode:
        final configRoot = p.join(home, '.config', 'opencode');
        final expectedSource =
            hasConsolidated ? consolidatedPath : canonicalAgents;
        final instrPath = p.join(configRoot, 'AGENTS.md');
        final instrRes = _inspectInstructionFile(
          instrPath,
          expectedSource: expectedSource,
          isConsolidatedSource: hasConsolidated,
        );
        if (instrRes.issue != null) issues.add(instrRes.issue!);

        final sharedSkillsDir = p.join(home, '.agents', 'skills');
        final sharedCount = _countValidSkillEntries(sharedSkillsDir, issues: issues);
        final excludedCount = doc.excludedSkillsFor(ExclusionTarget.public).length;

        final health = _computeHealth(
          primaryState: instrRes.state,
          issues: issues,
        );

        return AgentTargetStatus(
          agent: agent,
          displayName: agent.displayName,
          configRoot: configRoot,
          instructionPath: instrPath,
          instructionState: instrRes.state,
          instructionTarget: instrRes.targetPath,
          skillsDir: sharedSkillsDir,
          skillsCount: sharedCount,
          excludedSkillsCount: excludedCount,
          rulesDir: null,
          rulesCount: 0,
          rulesConsolidated: hasConsolidated,
          subagentsCount: 0,
          health: health,
          summaryLine: hasConsolidated
              ? 'Consolidated AGENTS.md'
              : 'Direct AGENTS.md',
          issues: List<String>.unmodifiable(issues),
        );
    }
  }

  static _InstructionInspectResult _inspectInstructionFile(
    String targetPath, {
    required String expectedSource,
    bool isConsolidatedSource = false,
  }) {
    final entityType = FileSystemEntity.typeSync(targetPath, followLinks: false);
    if (entityType == FileSystemEntityType.notFound) {
      return _InstructionInspectResult(
        state: InstructionLinkState.missing,
        issue: 'Missing instruction file: $targetPath',
      );
    }

    if (entityType == FileSystemEntityType.link) {
      final link = Link(targetPath);
      String rawTarget;
      try {
        rawTarget = link.targetSync();
      } on FileSystemException {
        return _InstructionInspectResult(
          state: InstructionLinkState.broken,
          issue: 'Broken symlink: $targetPath',
        );
      }

      final resolvedTarget = _safeResolvePath(
        p.isAbsolute(rawTarget)
            ? rawTarget
            : p.join(p.dirname(targetPath), rawTarget),
      );
      if (!File(resolvedTarget).existsSync()) {
        return _InstructionInspectResult(
          state: InstructionLinkState.broken,
          targetPath: resolvedTarget,
          issue: 'Dangling symlink target: $targetPath -> $resolvedTarget',
        );
      }

      final resolvedExpected = _safeResolvePath(expectedSource);
      if (p.normalize(resolvedTarget) == p.normalize(resolvedExpected)) {
        return _InstructionInspectResult(
          state: isConsolidatedSource
              ? InstructionLinkState.consolidated
              : InstructionLinkState.linked,
          targetPath: resolvedTarget,
        );
      }

      return _InstructionInspectResult(
        state: InstructionLinkState.drifted,
        targetPath: resolvedTarget,
        issue:
            'Symlink points to unexpected source: $targetPath -> $resolvedTarget',
      );
    }

    if (entityType != FileSystemEntityType.file) {
      return _InstructionInspectResult(
        state: InstructionLinkState.drifted,
        issue: 'Expected file or symlink, found $entityType: $targetPath',
      );
    }

    // Regular file (e.g. Windows hardlink / copy fallback or manual copy).
    final targetFile = File(targetPath);
    final sourceFile = File(expectedSource);
    if (!sourceFile.existsSync()) {
      return _InstructionInspectResult(
        state: InstructionLinkState.drifted,
        issue: 'Canonical source missing for $targetPath',
      );
    }

    final List<int> targetBytes;
    final List<int> sourceBytes;
    try {
      targetBytes = targetFile.readAsBytesSync();
      sourceBytes = sourceFile.readAsBytesSync();
    } on FileSystemException catch (e) {
      return _InstructionInspectResult(
        state: InstructionLinkState.drifted,
        issue: 'Unreadable instruction file $targetPath: ${e.message}',
      );
    }
    if (_bytesEqual(targetBytes, sourceBytes)) {
      return _InstructionInspectResult(
        state: isConsolidatedSource
            ? InstructionLinkState.consolidated
            : InstructionLinkState.copied,
        targetPath: expectedSource,
      );
    }

    return _InstructionInspectResult(
      state: InstructionLinkState.drifted,
      issue: 'Regular file content differs from canonical source: $targetPath',
    );
  }

  static List<String> _readAgySkillsJsonExclusions(String jsonPath) {
    final file = File(jsonPath);
    if (!file.existsSync()) return const <String>[];
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic> && decoded['exclude'] is List) {
        return (decoded['exclude'] as List<dynamic>)
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } on FormatException {
      // Ignore malformed user skills.json.
    } on FileSystemException {
      // Ignore unreadable skills.json.
    }
    return const <String>[];
  }

  static List<String> _readCodexTomlExclusions(String tomlPath) {
    final file = File(tomlPath);
    if (!file.existsSync()) return const <String>[];
    final String raw;
    try {
      raw = file.readAsStringSync();
    } on FileSystemException {
      return const <String>[];
    }
    final lines = raw.replaceAll('\r', '').split('\n');
    var inBlock = false;
    final names = <String>[];
    for (final line in lines) {
      final t = line.trim();
      if (t == codexBlockBegin || t == codexLegacyBlockBegin) {
        inBlock = true;
        continue;
      }
      if (inBlock && t.startsWith('# END managed-by:')) {
        inBlock = false;
        continue;
      }
      if (inBlock && t.startsWith('name = ')) {
        var val = t.substring('name = '.length).trim();
        if (val.length >= 2 && val.startsWith('"') && val.endsWith('"')) {
          val = val.substring(1, val.length - 1);
        }
        if (val.isNotEmpty) names.add(val);
      }
    }
    return names;
  }

  static int _countValidSkillEntries(String dirPath, {List<String>? issues}) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return 0;
    final List<FileSystemEntity> entities;
    try {
      entities = dir.listSync(followLinks: false);
    } on FileSystemException {
      return 0;
    }
    var count = 0;
    for (final entity in entities) {
      final name = p.basename(entity.path);
      if (name.startsWith('.') ||
          name.contains('.bak-') ||
          name.contains('.conflict-')) {
        continue;
      }
      if (File(p.join(entity.path, 'SKILL.md')).existsSync()) {
        count++;
      } else if (issues != null && entity is Link && !Directory(entity.path).existsSync()) {
        issues.add('Broken skill link: ${entity.path} (check its source before relinking)');
      }
    }
    return count;
  }

  /// Counts MiniMax Code custom agent directories
  /// (`<data-dir>/agents/<name>/agent.md`), skipping dot-prefixed
  /// directories such as the built-in `agents/.builtin/` folder.
  static int _countMcodeAgentDirs(String agentsRoot) {
    final dir = Directory(agentsRoot);
    if (!dir.existsSync()) return 0;
    final List<FileSystemEntity> entities;
    try {
      entities = dir.listSync(followLinks: false);
    } on FileSystemException {
      return 0;
    }
    var count = 0;
    for (final entity in entities) {
      final name = p.basename(entity.path);
      if (name.startsWith('.') ||
          name.contains('.bak-') ||
          name.contains('.conflict-')) {
        continue;
      }
      if (FileSystemEntity.typeSync(entity.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        continue;
      }
      if (File(p.join(entity.path, 'agent.md')).existsSync()) {
        count++;
      }
    }
    return count;
  }

  static int _countFilesWithExt(String dirPath, String ext) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return 0;
    final List<FileSystemEntity> entities;
    try {
      entities = dir.listSync(followLinks: false);
    } on FileSystemException {
      return 0;
    }
    var count = 0;
    for (final entity in entities) {
      final name = p.basename(entity.path);
      if (FrontmatterDocument.isIgnoredMarkdownName(name, ext)) continue;
      if (FileSystemEntity.typeSync(entity.path, followLinks: false) ==
          FileSystemEntityType.file) {
        count++;
      }
    }
    return count;
  }

  static HealthSeverity _computeHealth({
    required InstructionLinkState primaryState,
    InstructionLinkState? secondaryState,
    required List<String> issues,
  }) {
    if (primaryState == InstructionLinkState.missing ||
        primaryState == InstructionLinkState.broken ||
        secondaryState == InstructionLinkState.missing ||
        secondaryState == InstructionLinkState.broken) {
      return HealthSeverity.error;
    }
    if (primaryState == InstructionLinkState.drifted ||
        secondaryState == InstructionLinkState.drifted ||
        issues.isNotEmpty) {
      return HealthSeverity.warning;
    }
    return HealthSeverity.healthy;
  }

  static String _safeResolvePath(String path) {
    try {
      return File(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return p.normalize(path);
    }
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _InstructionInspectResult {
  const _InstructionInspectResult({
    required this.state,
    this.targetPath,
    this.issue,
  });

  final InstructionLinkState state;
  final String? targetPath;
  final String? issue;
}
