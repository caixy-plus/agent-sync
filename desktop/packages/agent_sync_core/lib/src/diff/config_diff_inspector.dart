import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/diff_models.dart';
import '../models/enums.dart';
import '../models/rule_models.dart';
import '../parser/frontmatter_document.dart';
import '../parser/frontmatter_parser.dart';
import '../parser/sha256.dart';
import '../parser/target_renderer.dart';
import 'diff_target_probe.dart';
import 'line_diff.dart';
import 'mcode_diff_inspector.dart';

/// Read-only cross-agent configuration drift inspector comparing canonical SSOT
/// (`global/instructions.md`, `global/claude/instructions.md`, `rules/*.md`,
/// `agents/*.md`) against deployed targets across AGY, Claude, Codex, Cursor,
/// MiniMax Code, and OpenCode.
class ConfigDiffInspector {
  const ConfigDiffInspector();

  static const DiffTargetProbe _probe = DiffTargetProbe();
  static const McodeDiffInspector _mcodeInspector = McodeDiffInspector(
    probe: _probe,
  );

  List<DiffFile> inspect({
    required EnvContext env,
    required String agentsDir,
    bool includeSubagents = true,
    bool managedOnly = false,
    FrontmatterParser frontmatterParser = const FrontmatterParser(),
    TargetRenderer targetRenderer = const TargetRenderer(),
    List<DiffAgentError>? errorsOut,
  }) {
    final normalizedAgentsDir = p.normalize(agentsDir);
    if (!Directory(normalizedAgentsDir).existsSync()) {
      errorsOut?.add(
        DiffAgentError(
          scope: 'profile',
          path: normalizedAgentsDir,
          message: 'Canonical config directory does not exist.',
        ),
      );
      return const <DiffFile>[];
    }

    final home = env.homeDir;
    final diffs = <DiffFile>[];

    // 1. Global instructions.
    final canonicalGlobalPath =
        p.join(normalizedAgentsDir, 'global', 'instructions.md');
    String? globalRaw;
    if (!File(canonicalGlobalPath).existsSync()) {
      errorsOut?.add(
        DiffAgentError(
          scope: 'instructions',
          path: canonicalGlobalPath,
          message: 'Canonical global/instructions.md not found.',
        ),
      );
    } else {
      globalRaw = _probe.safeReadString(
        canonicalGlobalPath,
        errorsOut,
        'instructions',
      );
    }

    if (globalRaw != null) {
      _inspectSymlinkTarget(
        diffs: diffs,
        errorsOut: errorsOut,
        id: 'agy:instruction:primary',
        agent: AgentKind.agy,
        canonicalPath: canonicalGlobalPath,
        expectedContent: globalRaw,
        targetPath: p.join(home, '.gemini', 'config', 'AGENTS.md'),
        isConsolidated: false,
      );
      _inspectSymlinkTarget(
        diffs: diffs,
        errorsOut: errorsOut,
        id: 'agy:instruction:legacy',
        agent: AgentKind.agy,
        canonicalPath: canonicalGlobalPath,
        expectedContent: globalRaw,
        targetPath: p.join(home, '.gemini', 'GEMINI.md'),
        isConsolidated: false,
      );

      final claudeOverridePath =
          p.join(normalizedAgentsDir, 'global', 'claude', 'instructions.md');
      var claudeCanonicalPath = canonicalGlobalPath;
      var claudeExpected = globalRaw;
      if (File(claudeOverridePath).existsSync()) {
        final overrideRaw = _probe.safeReadString(
          claudeOverridePath,
          errorsOut,
          'instructions:claude',
        );
        if (overrideRaw != null) {
          claudeExpected = overrideRaw;
          claudeCanonicalPath = claudeOverridePath;
        }
      }
      _inspectSymlinkTarget(
        diffs: diffs,
        errorsOut: errorsOut,
        id: 'claude:instruction:primary',
        agent: AgentKind.claude,
        canonicalPath: claudeCanonicalPath,
        expectedContent: claudeExpected,
        targetPath: p.join(home, '.claude', 'CLAUDE.md'),
        isConsolidated: false,
      );
      _inspectSymlinkTarget(
        diffs: diffs,
        errorsOut: errorsOut,
        id: 'cursor:instruction:primary',
        agent: AgentKind.cursor,
        canonicalPath: canonicalGlobalPath,
        expectedContent: globalRaw,
        targetPath: p.join(home, '.cursor', 'AGENTS.md'),
        isConsolidated: false,
      );
      _inspectSymlinkTarget(
        diffs: diffs,
        errorsOut: errorsOut,
        id: 'mcode:instruction:primary',
        agent: AgentKind.mcode,
        canonicalPath: canonicalGlobalPath,
        expectedContent: globalRaw,
        targetPath: p.join(env.mcodeDataDir, 'AGENTS.md'),
        isConsolidated: false,
      );
    }

    // 2. Modular rules (canonical `rules/*.md` vs AGY, Claude, Cursor).
    final canonicalRules = _loadCanonicalRules(
      rulesDir: p.join(normalizedAgentsDir, 'rules'),
      frontmatterParser: frontmatterParser,
      errorsOut: errorsOut,
    );

    final expectedAgyRuleNames = <String>{};
    final expectedClaudeRuleNames = <String>{};
    final expectedCursorRuleNames = <String>{};

    final agyRulesDir = p.join(home, '.gemini', 'config', 'rules');
    final claudeRulesDir = p.join(home, '.claude', 'rules');
    final cursorRulesDir = p.join(home, '.cursor', 'rules');

    for (final entry in canonicalRules) {
      final rule = entry.rule;
      final sourceSha = PureSha256.stringHex12(entry.rawContent);

      // AGY rule
      final agyFileName = '${rule.stem}.md';
      expectedAgyRuleNames.add(agyFileName);
      _probe.inspectRenderedTarget(
        diffs: diffs,
        errorsOut: errorsOut,
        frontmatterParser: frontmatterParser,
        targetRenderer: targetRenderer,
        id: 'agy:rule:${rule.stem}',
        agent: AgentKind.agy,
        category: DiffCategory.rule,
        canonicalPath: rule.path,
        targetPath: p.join(agyRulesDir, agyFileName),
        expectedContent: targetRenderer.renderAgyRule(
          rule,
          canonicalRawContent: entry.rawContent,
        ),
        expectedSourceSha: sourceSha,
        isCursorMdc: false,
      );

      // Claude rule (`always_on` & `glob` only)
      final claudeExpected = targetRenderer.renderClaudeRule(
        rule,
        canonicalRawContent: entry.rawContent,
      );
      if (claudeExpected != null) {
        final claudeFileName = '${rule.stem}.md';
        expectedClaudeRuleNames.add(claudeFileName);
        _probe.inspectRenderedTarget(
          diffs: diffs,
          errorsOut: errorsOut,
          frontmatterParser: frontmatterParser,
          targetRenderer: targetRenderer,
          id: 'claude:rule:${rule.stem}',
          agent: AgentKind.claude,
          category: DiffCategory.rule,
          canonicalPath: rule.path,
          targetPath: p.join(claudeRulesDir, claudeFileName),
          expectedContent: claudeExpected,
          expectedSourceSha: sourceSha,
          isCursorMdc: false,
        );
      }

      // Cursor `.mdc` rule
      final cursorFileName = '${rule.stem}.mdc';
      expectedCursorRuleNames.add(cursorFileName);
      _probe.inspectRenderedTarget(
        diffs: diffs,
        errorsOut: errorsOut,
        frontmatterParser: frontmatterParser,
        targetRenderer: targetRenderer,
        id: 'cursor:rule:${rule.stem}',
        agent: AgentKind.cursor,
        category: DiffCategory.rule,
        canonicalPath: rule.path,
        targetPath: p.join(cursorRulesDir, cursorFileName),
        expectedContent: targetRenderer.renderCursorMdc(
          rule,
          canonicalRawContent: entry.rawContent,
        ),
        expectedSourceSha: sourceSha,
        isCursorMdc: true,
      );
    }

    // Check unmanaged extra target rule files.
    if (!managedOnly) {
      _scanExtraRuleFiles(
        diffs: diffs,
        errorsOut: errorsOut,
        agent: AgentKind.agy,
        targetDir: agyRulesDir,
        extensions: const <String>['.md'],
        expectedFileNames: expectedAgyRuleNames,
      );
      _scanExtraRuleFiles(
        diffs: diffs,
        errorsOut: errorsOut,
        agent: AgentKind.claude,
        targetDir: claudeRulesDir,
        extensions: const <String>['.md'],
        expectedFileNames: expectedClaudeRuleNames,
      );
      _scanExtraRuleFiles(
        diffs: diffs,
        errorsOut: errorsOut,
        agent: AgentKind.cursor,
        targetDir: cursorRulesDir,
        extensions: const <String>['.mdc', '.md'],
        expectedFileNames: expectedCursorRuleNames,
      );
    }

    // 3. Consolidated instructions (Codex & OpenCode).
    if (globalRaw != null) {
      if (canonicalRules.isNotEmpty) {
        // Match the physical directories and home abbreviation used by sync.
        final root = _probe.safeResolve(home);
        final rules = p.join(_probe.safeResolve(normalizedAgentsDir), 'rules');
        final rulesPath = p.isWithin(root, rules)
            ? p.join('~', p.relative(rules, from: root))
            : rules;
        final expectedConsolidated = targetRenderer.renderConsolidatedAgentsMd(
          globalInstructionsRaw: globalRaw,
          canonicalRules: canonicalRules.map((e) => e.rule).toList(),
          rulesPath: rulesPath.replaceAll(p.separator, '/'),
        );
        final consolidatedPath = p.join(
          normalizedAgentsDir,
          '.generated',
          'AGENTS.consolidated.md',
        );
        _inspectSymlinkTarget(
          diffs: diffs,
          errorsOut: errorsOut,
          id: 'codex:instruction:consolidated',
          agent: AgentKind.codex,
          canonicalPath: consolidatedPath,
          expectedContent: expectedConsolidated,
          targetPath: p.join(home, '.codex', 'AGENTS.md'),
          isConsolidated: true,
        );
        _inspectSymlinkTarget(
          diffs: diffs,
          errorsOut: errorsOut,
          id: 'opencode:instruction:consolidated',
          agent: AgentKind.opencode,
          canonicalPath: consolidatedPath,
          expectedContent: expectedConsolidated,
          targetPath: p.join(home, '.config', 'opencode', 'AGENTS.md'),
          isConsolidated: true,
        );
      } else {
        _inspectSymlinkTarget(
          diffs: diffs,
          errorsOut: errorsOut,
          id: 'codex:instruction:primary',
          agent: AgentKind.codex,
          canonicalPath: canonicalGlobalPath,
          expectedContent: globalRaw,
          targetPath: p.join(home, '.codex', 'AGENTS.md'),
          isConsolidated: false,
        );
        _inspectSymlinkTarget(
          diffs: diffs,
          errorsOut: errorsOut,
          id: 'opencode:instruction:primary',
          agent: AgentKind.opencode,
          canonicalPath: canonicalGlobalPath,
          expectedContent: globalRaw,
          targetPath: p.join(home, '.config', 'opencode', 'AGENTS.md'),
          isConsolidated: false,
        );
      }
    }

    // 4. Subagents (AGY & Claude).
    if (includeSubagents) {
      _inspectSubagents(
        home: home,
        subagentsDir: p.join(normalizedAgentsDir, 'agents'),
        frontmatterParser: frontmatterParser,
        targetRenderer: targetRenderer,
        diffs: diffs,
        errorsOut: errorsOut,
      );
    }

    // 5. MiniMax Code (MCode) shared skills and custom agents.
    _mcodeInspector.inspect(
      env: env,
      normalizedAgentsDir: normalizedAgentsDir,
      includeSubagents: includeSubagents,
      managedOnly: managedOnly,
      frontmatterParser: frontmatterParser,
      targetRenderer: targetRenderer,
      diffs: diffs,
      errorsOut: errorsOut,
    );

    return diffs;
  }

  List<_CanonicalRuleEntry> _loadCanonicalRules({
    required String rulesDir,
    required FrontmatterParser frontmatterParser,
    required List<DiffAgentError>? errorsOut,
  }) {
    final canonicalRules = <_CanonicalRuleEntry>[];
    if (!Directory(rulesDir).existsSync()) return canonicalRules;

    try {
      final entries = Directory(rulesDir).listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final entry in entries) {
        if (FileSystemEntity.typeSync(entry.path, followLinks: false) !=
            FileSystemEntityType.file) {
          continue;
        }
        final name = p.basename(entry.path);
        if (FrontmatterDocument.isIgnoredMarkdownName(name, '.md')) continue;
        final raw = _probe.safeReadString(entry.path, errorsOut, 'rules:$name');
        if (raw == null) continue;
        final parsed = frontmatterParser.parseRule(raw, path: entry.path);
        if (!parsed.isValid) {
          errorsOut?.add(
            DiffAgentError(
              scope: 'rules:${parsed.stem}',
              path: entry.path,
              message: parsed.validationErrors.join('; '),
            ),
          );
        }
        if (parsed.trigger != null) {
          canonicalRules.add(_CanonicalRuleEntry(parsed, raw));
        }
      }
    } on FileSystemException catch (e) {
      errorsOut?.add(
        DiffAgentError(
          scope: 'rules',
          path: rulesDir,
          message: e.message,
          osErrorCode: e.osError?.errorCode,
        ),
      );
    }
    return canonicalRules;
  }

  void _inspectSubagents({
    required String home,
    required String subagentsDir,
    required FrontmatterParser frontmatterParser,
    required TargetRenderer targetRenderer,
    required List<DiffFile> diffs,
    required List<DiffAgentError>? errorsOut,
  }) {
    final agyAgentsDir = p.join(
      home,
      '.gemini',
      'config',
      'plugins',
      'agent-config-subagents',
      'agents',
    );
    final claudeAgentsDir = p.join(home, '.claude', 'agents');
    final expectedFilenames = <String>{};
    final caseInsensitiveFs = Platform.isMacOS || Platform.isWindows;
    String normalizeExpectedName(String name) =>
        caseInsensitiveFs ? name.toLowerCase() : name;

    if (Directory(subagentsDir).existsSync()) {
      try {
        final entries = Directory(subagentsDir).listSync(followLinks: false)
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
          if (!RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*$').hasMatch(subagent.name)) {
            errorsOut?.add(
              DiffAgentError(
                scope: 'subagents',
                path: entry.path,
                message: 'Invalid subagent name. Use a single filename token.',
              ),
            );
            continue;
          }
          expectedFilenames.add(normalizeExpectedName('${subagent.name}.md'));

          final agyTarget = p.join(agyAgentsDir, '${subagent.name}.md');
          _probe.inspectRenderedTarget(
            diffs: diffs,
            errorsOut: errorsOut,
            frontmatterParser: frontmatterParser,
            targetRenderer: targetRenderer,
            id: 'agy:subagent:${subagent.name}',
            agent: AgentKind.agy,
            category: DiffCategory.subagent,
            canonicalPath: subagent.path,
            targetPath: agyTarget,
            expectedContent: targetRenderer.renderAgySubagent(subagent),
          );

          final claudeTarget = p.join(claudeAgentsDir, '${subagent.name}.md');
          _probe.inspectRenderedTarget(
            diffs: diffs,
            errorsOut: errorsOut,
            frontmatterParser: frontmatterParser,
            targetRenderer: targetRenderer,
            id: 'claude:subagent:${subagent.name}',
            agent: AgentKind.claude,
            category: DiffCategory.subagent,
            canonicalPath: subagent.path,
            targetPath: claudeTarget,
            expectedContent: targetRenderer.renderClaudeSubagent(subagent),
          );
        }
      } on FileSystemException catch (e) {
        errorsOut?.add(
          DiffAgentError(
            scope: 'subagents',
            path: subagentsDir,
            message: e.message,
            osErrorCode: e.osError?.errorCode,
          ),
        );
      }
    }

    for (final (agent, targetDir) in <(AgentKind, String)>[
      (AgentKind.agy, agyAgentsDir),
      (AgentKind.claude, claudeAgentsDir),
    ]) {
      if (!Directory(targetDir).existsSync()) continue;
      try {
        final entries = Directory(targetDir).listSync(followLinks: false)
          ..sort((a, b) => a.path.compareTo(b.path));
        for (final entry in entries) {
          if (FileSystemEntity.typeSync(entry.path, followLinks: false) !=
              FileSystemEntityType.file) {
            continue;
          }
          final fileName = p.basename(entry.path);
          if (FrontmatterDocument.isIgnoredMarkdownName(fileName, '.md')) {
            continue;
          }
          if (expectedFilenames.contains(normalizeExpectedName(fileName))) {
            continue;
          }
          final actualText = _probe.safeReadString(
            entry.path,
            errorsOut,
            'subagents:${agent.name}:$fileName',
          );
          if (actualText == null ||
              targetRenderer.extractManagedMarker(actualText) == null) {
            continue;
          }
          final lineDiff = computeLineDiff(
            oldText: actualText,
            newText: '',
            oldLabel: entry.path,
            newLabel: '(removed)',
          );
          diffs.add(
            DiffFile(
              id: '${agent.name}:subagent-stale:${p.basenameWithoutExtension(fileName)}',
              agent: agent,
              category: DiffCategory.subagent,
              driftKind: DiffDriftKind.unmanagedExtraTarget,
              canonicalPath: '',
              targetPath: entry.path,
              summary:
                  'Stale managed subagent file (canonical subagent was removed).',
              unifiedDiff: lineDiff.unifiedDiff,
              hunks: lineDiff.hunks,
              isLocallyEdited: true,
            ),
          );
        }
      } on FileSystemException catch (e) {
        errorsOut?.add(
          DiffAgentError(
            scope: 'subagents:${agent.name}',
            path: targetDir,
            message: e.message,
            osErrorCode: e.osError?.errorCode,
          ),
        );
      }
    }
  }

  /// Unified probe for symlink-backed instruction targets (`instruction` and
  /// `consolidatedInstruction`).
  void _inspectSymlinkTarget({
    required List<DiffFile> diffs,
    required List<DiffAgentError>? errorsOut,
    required String id,
    required AgentKind agent,
    required String canonicalPath,
    required String expectedContent,
    required String targetPath,
    required bool isConsolidated,
  }) {
    final category = isConsolidated
        ? DiffCategory.consolidatedInstruction
        : DiffCategory.instruction;
    final entityType =
        FileSystemEntity.typeSync(targetPath, followLinks: false);

    if (entityType == FileSystemEntityType.notFound) {
      final lineDiff = computeLineDiff(
        oldText: '',
        newText: expectedContent,
        oldLabel: targetPath,
        newLabel: canonicalPath,
      );
      diffs.add(
        DiffFile(
          id: id,
          agent: agent,
          category: category,
          driftKind: DiffDriftKind.missingTarget,
          canonicalPath: canonicalPath,
          targetPath: targetPath,
          summary: isConsolidated
              ? 'Consolidated instruction file is missing.'
              : 'Target instruction file is missing.',
          unifiedDiff: lineDiff.unifiedDiff,
          hunks: lineDiff.hunks,
          isCanonicalNewer: true,
        ),
      );
      return;
    }

    if (entityType == FileSystemEntityType.link) {
      final resolved = _probe.resolveLinkTarget(targetPath);
      if (resolved == null || !File(resolved).existsSync()) {
        final lineDiff = computeLineDiff(
          oldText: '',
          newText: expectedContent,
          oldLabel: targetPath,
          newLabel: canonicalPath,
        );
        diffs.add(
          DiffFile(
            id: id,
            agent: agent,
            category: category,
            driftKind: DiffDriftKind.brokenSymlink,
            canonicalPath: canonicalPath,
            targetPath: targetPath,
            summary: isConsolidated
                ? 'Consolidated symlink is broken or dangling.'
                : 'Target symlink is broken or dangling.',
            unifiedDiff: lineDiff.unifiedDiff,
            hunks: lineDiff.hunks,
          ),
        );
        return;
      }

      final pointsToTarget =
          p.normalize(resolved) == p.normalize(_probe.safeResolve(canonicalPath));
      if (pointsToTarget && !isConsolidated) {
        return;
      }

      final actualText =
          _probe.safeReadString(targetPath, errorsOut, 'diff:$id');
      if (isConsolidated && actualText == null) return;
      final lineDiff = computeLineDiff(
        oldText: actualText ?? '',
        newText: expectedContent,
        oldLabel: targetPath,
        newLabel: canonicalPath,
      );

      if (!pointsToTarget) {
        diffs.add(
          DiffFile(
            id: id,
            agent: agent,
            category: category,
            driftKind: DiffDriftKind.symlinkMismatch,
            canonicalPath: canonicalPath,
            targetPath: targetPath,
            summary: 'Symlink points to $resolved instead of $canonicalPath.',
            unifiedDiff: lineDiff.unifiedDiff,
            hunks: lineDiff.hunks,
            isLocallyEdited: !isConsolidated,
          ),
        );
        return;
      }

      if (!lineDiff.hasChanges) return;

      diffs.add(
        DiffFile(
          id: id,
          agent: agent,
          category: category,
          driftKind: DiffDriftKind.staleConsolidated,
          canonicalPath: canonicalPath,
          targetPath: targetPath,
          summary:
              'Consolidated AGENTS.md is stale relative to global instructions or rules.',
          unifiedDiff: lineDiff.unifiedDiff,
          hunks: lineDiff.hunks,
          isCanonicalNewer: true,
        ),
      );
      return;
    }

    final actualText = _probe.safeReadString(targetPath, errorsOut, 'diff:$id');
    if (actualText == null) return;
    final lineDiff = computeLineDiff(
      oldText: actualText,
      newText: expectedContent,
      oldLabel: targetPath,
      newLabel: canonicalPath,
    );
    if (!lineDiff.hasChanges) return;

    diffs.add(
      DiffFile(
        id: id,
        agent: agent,
        category: category,
        driftKind: isConsolidated
            ? DiffDriftKind.staleConsolidated
            : DiffDriftKind.contentDrifted,
        canonicalPath: canonicalPath,
        targetPath: targetPath,
        summary: isConsolidated
            ? 'Consolidated AGENTS.md differs from generated canonical output.'
            : 'Instruction file content differs from canonical SSOT.',
        unifiedDiff: lineDiff.unifiedDiff,
        hunks: lineDiff.hunks,
        isLocallyEdited: !isConsolidated,
        isCanonicalNewer: isConsolidated,
      ),
    );
  }

  void _scanExtraRuleFiles({
    required List<DiffFile> diffs,
    required List<DiffAgentError>? errorsOut,
    required AgentKind agent,
    required String targetDir,
    required List<String> extensions,
    required Set<String> expectedFileNames,
  }) {
    if (FileSystemEntity.typeSync(targetDir, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }

    final List<FileSystemEntity> entries;
    try {
      entries = Directory(targetDir).listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException catch (e) {
      errorsOut?.add(
        DiffAgentError(
          scope: 'rules:${agent.name}',
          path: targetDir,
          message: e.message,
          osErrorCode: e.osError?.errorCode,
        ),
      );
      return;
    }

    for (final entry in entries) {
      if (FileSystemEntity.typeSync(entry.path, followLinks: false) !=
          FileSystemEntityType.file) {
        continue;
      }
      final name = p.basename(entry.path);
      final matchesManagedExt = extensions.any(
        (ext) => !FrontmatterDocument.isIgnoredMarkdownName(name, ext),
      );
      if (!matchesManagedExt) continue;
      if (expectedFileNames.contains(name)) continue;

      final content = _probe.safeReadString(
        entry.path,
        errorsOut,
        'rules:${agent.name}:$name',
      );
      if (content == null) continue;
      final lineDiff = computeLineDiff(
        oldText: content,
        newText: '',
        oldLabel: entry.path,
        newLabel: '(unmanaged)',
      );
      diffs.add(
        DiffFile(
          id: '${agent.name}:rule-extra:$name',
          agent: agent,
          category: DiffCategory.rule,
          driftKind: DiffDriftKind.unmanagedExtraTarget,
          canonicalPath: '',
          targetPath: entry.path,
          summary:
              'Unmanaged extra rule file in ${agent.displayName} (absent from SSOT or excluded by trigger).',
          unifiedDiff: lineDiff.unifiedDiff,
          hunks: lineDiff.hunks,
          isLocallyEdited: true,
        ),
      );
    }
  }
}

class _CanonicalRuleEntry {
  const _CanonicalRuleEntry(this.rule, this.rawContent);

  final RuleFile rule;
  final String rawContent;
}
