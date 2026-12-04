import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/agent_target_models.dart';
import '../models/enums.dart';
import '../models/skill_models.dart';
import 'skills_exclude_parser.dart';

/// Strictly read-only inspector across all 5 coding agents (`AGY`, `Claude Code`,
/// `Codex`, `Cursor`, `OpenCode`) and shared `~/.agents/skills/`.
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
  static const String opencodeBridgeMarker =
      'Managed by agent-sync (Windows non-symlink ESM bridge)';

  /// Lists all 7 skill target directories (public + 3 primary/4 pruned paths)
  /// used by `lib/sync.sh:585-591`.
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
    ];
  }

  /// Counts synced skill directories in shared `<home>/.agents/skills/`.
  int countSharedPublicSkills(EnvContext env) {
    final dir = Directory(p.join(env.homeDir, '.agents', 'skills'));
    return _countValidSkillEntries(dir.path);
  }

  /// Inspects all 5 agents in canonical display order.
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
        final skillsCount = _countValidSkillEntries(skillsDir);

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
        final hookStatus = _inspectJsonHook(
          agent: agent,
          configPath: p.join(home, '.gemini', 'config', 'hooks.json'),
          expectedKeys: const <String>[
            'SessionStart',
            'PreToolUse',
            'PostToolUse',
            'PreInvocation',
            'Stop',
          ],
        );
        if (!hookStatus.registered) {
          issues.add(hookStatus.error ?? 'AGY hooks.json not registered');
        }

        final health = _computeHealth(
          primaryState: primaryRes.state,
          secondaryState: secondaryRes.state,
          hookRegistered: hookStatus.registered,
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
          hookStatus: hookStatus,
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
        final skillsCount = _countValidSkillEntries(skillsDir);
        final excludedCount = doc.excludedSkillsFor(ExclusionTarget.claude).length;

        final rulesDir = p.join(configRoot, 'rules');
        final rulesCount = _countFilesWithExt(rulesDir, '.md');
        final subagentsDir = p.join(configRoot, 'agents');
        final subagentsCount = _countFilesWithExt(subagentsDir, '.md');

        final hookStatus = _inspectJsonHook(
          agent: agent,
          configPath: p.join(configRoot, 'settings.json'),
          expectedKeys: const <String>['PreToolUse', 'PostToolUse', 'Stop'],
        );
        if (!hookStatus.registered) {
          issues.add(hookStatus.error ?? 'Claude settings.json hook missing');
        }

        final health = _computeHealth(
          primaryState: instrRes.state,
          hookRegistered: hookStatus.registered,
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
          hookStatus: hookStatus,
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
        final sharedCount = _countValidSkillEntries(sharedSkillsDir);
        final tomlExcl =
            _readCodexTomlExclusions(p.join(configRoot, 'config.toml'));
        final docCodexExcl = doc.excludedSkillsFor(ExclusionTarget.codex);
        final docPublicExcl = doc.excludedSkillsFor(ExclusionTarget.public);
        final excludedCount =
            tomlExcl.isNotEmpty ? tomlExcl.length : docCodexExcl.union(docPublicExcl).length;

        final hookStatus = _inspectJsonHook(
          agent: agent,
          configPath: p.join(configRoot, 'hooks.json'),
          expectedKeys: const <String>['PreToolUse', 'PostToolUse', 'Stop'],
        );
        if (!hookStatus.registered) {
          issues.add(hookStatus.error ?? 'Codex hooks.json missing');
        }

        final health = _computeHealth(
          primaryState: instrRes.state,
          hookRegistered: hookStatus.registered,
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
          hookStatus: hookStatus,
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
        final sharedCount = _countValidSkillEntries(sharedSkillsDir);
        final excludedCount = doc.excludedSkillsFor(ExclusionTarget.public).length;

        final rulesDir = p.join(configRoot, 'rules');
        final rulesCount = _countFilesWithExt(rulesDir, '.mdc');

        final hookStatus = _inspectJsonHook(
          agent: agent,
          configPath: p.join(configRoot, 'hooks.json'),
          expectedKeys: const <String>[
            'beforeShellExecution',
            'afterFileEdit',
            'stop',
          ],
        );
        if (!hookStatus.registered) {
          issues.add(hookStatus.error ?? 'Cursor hooks.json missing');
        }

        final health = _computeHealth(
          primaryState: instrRes.state,
          hookRegistered: hookStatus.registered,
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
          hookStatus: hookStatus,
          health: health,
          summaryLine: 'Shared Skills $sharedCount · Rules (.mdc) $rulesCount',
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
        final sharedCount = _countValidSkillEntries(sharedSkillsDir);
        final excludedCount = doc.excludedSkillsFor(ExclusionTarget.public).length;

        final hookStatus = _inspectOpenCodePlugin(
          configPath: p.join(configRoot, 'plugins', 'agents-md-guard.js'),
          expectedToolPlugin: p.join(env.toolDir, 'hooks', 'opencode-plugin.js'),
        );
        if (!hookStatus.registered) {
          issues.add(
            hookStatus.error ?? 'OpenCode plugin agents-md-guard.js missing',
          );
        }

        final health = _computeHealth(
          primaryState: instrRes.state,
          hookRegistered: hookStatus.registered,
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
          hookStatus: hookStatus,
          health: health,
          summaryLine: hasConsolidated
              ? 'Consolidated AGENTS.md · ESM Guard Plugin'
              : 'Direct AGENTS.md · ESM Guard Plugin',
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

  static HookStatus _inspectJsonHook({
    required AgentKind agent,
    required String configPath,
    required List<String> expectedKeys,
  }) {
    final file = File(configPath);
    if (!file.existsSync()) {
      return HookStatus(
        agent: agent,
        configPath: configPath,
        registered: false,
        events: const <String>[],
        error: 'Missing hook config: $configPath',
      );
    }

    String raw;
    try {
      raw = file.readAsStringSync();
    } on FileSystemException catch (e) {
      return HookStatus(
        agent: agent,
        configPath: configPath,
        registered: false,
        events: const <String>[],
        error: 'Unreadable hook config $configPath: ${e.message}',
      );
    }

    final hasGuardRef = raw.contains('agents-md-hook.sh');
    final foundEvents = <String>[];

    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        if (agent == AgentKind.agy) {
          final guard = decoded['agents-md-guard'];
          if (guard is Map<String, dynamic>) {
            for (final key in expectedKeys) {
              if (guard.containsKey(key)) foundEvents.add(key);
            }
          }
        } else {
          final hooks = decoded['hooks'];
          if (hooks is Map<String, dynamic>) {
            for (final key in expectedKeys) {
              if (hooks.containsKey(key)) foundEvents.add(key);
            }
          }
        }
      }
    } on FormatException catch (e) {
      return HookStatus(
        agent: agent,
        configPath: configPath,
        registered: false,
        events: const <String>[],
        error: 'Invalid JSON in $configPath: ${e.message}',
      );
    }

    return HookStatus(
      agent: agent,
      configPath: configPath,
      registered: hasGuardRef && foundEvents.isNotEmpty,
      events: List<String>.unmodifiable(foundEvents),
      error: hasGuardRef
          ? null
          : 'agents-md-hook.sh not registered in $configPath',
    );
  }

  static HookStatus _inspectOpenCodePlugin({
    required String configPath,
    required String expectedToolPlugin,
  }) {
    final entityType = FileSystemEntity.typeSync(configPath, followLinks: false);
    if (entityType == FileSystemEntityType.notFound) {
      return HookStatus(
        agent: AgentKind.opencode,
        configPath: configPath,
        registered: false,
        events: const <String>[],
        error: 'OpenCode plugin missing: $configPath',
      );
    }

    if (entityType == FileSystemEntityType.link) {
      try {
        final rawTarget = Link(configPath).targetSync();
        final resolvedTarget = _safeResolvePath(
          p.isAbsolute(rawTarget)
              ? rawTarget
              : p.join(p.dirname(configPath), rawTarget),
        );
        final target = File(resolvedTarget);
        final expected = File(expectedToolPlugin);
        final exists = target.existsSync();
        final registered = exists && expected.existsSync() &&
            (FileSystemEntity.identicalSync(target.path, expected.path) ||
                (target.lengthSync() == expected.lengthSync() &&
                    _bytesEqual(target.readAsBytesSync(), expected.readAsBytesSync())));
        return HookStatus(
          agent: AgentKind.opencode,
          configPath: configPath,
          registered: registered,
          events: registered
              ? const <String>['tool.execute.before', 'tool.execute.after']
              : const <String>[],
          error: !exists
              ? 'Dangling OpenCode plugin link: $resolvedTarget'
              : (registered ? null : 'OpenCode 插件路径已被其他文件占用：$resolvedTarget'),
        );
      } on FileSystemException catch (e) {
        return HookStatus(
          agent: AgentKind.opencode,
          configPath: configPath,
          registered: false,
          events: const <String>[],
          error: 'Broken OpenCode plugin symlink: ${e.message}',
        );
      }
    }

    if (entityType != FileSystemEntityType.file) {
      return HookStatus(
        agent: AgentKind.opencode,
        configPath: configPath,
        registered: false,
        events: const <String>[],
        error:
            'Expected OpenCode plugin file or symlink, found $entityType: $configPath',
      );
    }

    final file = File(configPath);
    final String raw;
    final List<int> fileBytes;
    try {
      raw = file.readAsStringSync();
      fileBytes = file.readAsBytesSync();
    } on FileSystemException catch (e) {
      return HookStatus(
        agent: AgentKind.opencode,
        configPath: configPath,
        registered: false,
        events: const <String>[],
        error: 'Unreadable OpenCode plugin $configPath: ${e.message}',
      );
    }
    final isBridge = raw.contains(opencodeBridgeMarker);
    var matchesToolCopy = false;
    if (File(expectedToolPlugin).existsSync()) {
      try {
        matchesToolCopy = _bytesEqual(
          fileBytes,
          File(expectedToolPlugin).readAsBytesSync(),
        );
      } on FileSystemException {
        matchesToolCopy = false;
      }
    }

    final registered = isBridge || matchesToolCopy;
    return HookStatus(
      agent: AgentKind.opencode,
      configPath: configPath,
      registered: registered,
      isBridge: isBridge,
      events: registered
          ? const <String>['tool.execute.before', 'tool.execute.after']
          : const <String>[],
      error: registered ? null : 'OpenCode plugin drifted at $configPath',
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

  static int _countValidSkillEntries(String dirPath) {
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
      if (!name.endsWith(ext)) continue;
      if (name.startsWith('.') ||
          name.contains('.bak-') ||
          name.contains('.conflict-')) {
        continue;
      }
      if (File(entity.path).existsSync()) {
        count++;
      }
    }
    return count;
  }

  static HealthSeverity _computeHealth({
    required InstructionLinkState primaryState,
    InstructionLinkState? secondaryState,
    required bool hookRegistered,
    required List<String> issues,
  }) {
    if (primaryState == InstructionLinkState.missing ||
        primaryState == InstructionLinkState.broken ||
        secondaryState == InstructionLinkState.missing ||
        secondaryState == InstructionLinkState.broken) {
      return HealthSeverity.error;
    }
    if (!hookRegistered ||
        primaryState == InstructionLinkState.drifted ||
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
