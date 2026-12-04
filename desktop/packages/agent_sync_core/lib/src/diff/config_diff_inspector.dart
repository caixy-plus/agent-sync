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
import 'line_diff.dart';

/// Read-only cross-agent configuration drift inspector comparing canonical SSOT
/// (`global/instructions.md`, `global/claude/instructions.md`, `rules/*.md`,
/// `agents/*.md`) against deployed targets across AGY, Claude, Codex, Cursor,
/// and OpenCode.
class ConfigDiffInspector {
  const ConfigDiffInspector();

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
      globalRaw = _safeReadString(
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
        final overrideRaw = _safeReadString(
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
      _inspectRenderedTarget(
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
        _inspectRenderedTarget(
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
      _inspectRenderedTarget(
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
        final expectedConsolidated = targetRenderer.renderConsolidatedAgentsMd(
          globalInstructionsRaw: globalRaw,
          canonicalRules: canonicalRules.map((e) => e.rule).toList(),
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

    // 4. Subagents.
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
        final raw = _safeReadString(entry.path, errorsOut, 'rules:$name');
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
    if (!Directory(subagentsDir).existsSync()) return;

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
        final raw = _safeReadString(entry.path, errorsOut, 'subagents:$name');
        if (raw == null) continue;
        final subagent = frontmatterParser.parseSubagent(raw, path: entry.path);

        final agyTarget = p.join(
          home,
          '.gemini',
          'config',
          'plugins',
          'agent-config-subagents',
          'agents',
          '${subagent.name}.md',
        );
        _inspectRenderedTarget(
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

        final claudeTarget = p.join(
          home,
          '.claude',
          'agents',
          '${subagent.name}.md',
        );
        _inspectRenderedTarget(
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
      final resolved = _resolveLinkTarget(targetPath);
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
          p.normalize(resolved) == p.normalize(_safeResolve(canonicalPath));
      if (pointsToTarget && !isConsolidated) {
        return;
      }

      final actualText = _safeReadString(targetPath, errorsOut, 'diff:$id');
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

    final actualText = _safeReadString(targetPath, errorsOut, 'diff:$id');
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

  /// Unified probe for managed rendered target files (`rule` with SHA-256
  /// marker classification, and `subagent` plain renders).
  void _inspectRenderedTarget({
    required List<DiffFile> diffs,
    required List<DiffAgentError>? errorsOut,
    required FrontmatterParser frontmatterParser,
    required TargetRenderer targetRenderer,
    required String id,
    required AgentKind agent,
    required DiffCategory category,
    required String canonicalPath,
    required String targetPath,
    required String expectedContent,
    String? expectedSourceSha,
    bool isCursorMdc = false,
  }) {
    final isRule = expectedSourceSha != null;
    final expectedRenderSha = isRule
        ? frontmatterParser
            .parseRule(
              expectedContent,
              path: targetPath,
              isCursorMdc: isCursorMdc,
            )
            .renderSha256
        : null;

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
          summary: isRule
              ? 'Rendered rule file is missing from ${agent.displayName}.'
              : 'Rendered ${category.name} missing from ${agent.displayName}.',
          unifiedDiff: lineDiff.unifiedDiff,
          hunks: lineDiff.hunks,
          expectedRenderSha256: expectedRenderSha,
          expectedSourceSha256: expectedSourceSha,
          isCanonicalNewer: true,
        ),
      );
      return;
    }

    if (entityType == FileSystemEntityType.link) {
      final resolved = _resolveLinkTarget(targetPath);
      final broken = resolved == null || !File(resolved).existsSync();
      final actualText =
          broken ? '' : (_safeReadString(targetPath, errorsOut, 'diff:$id') ?? '');
      final lineDiff = computeLineDiff(
        oldText: actualText,
        newText: expectedContent,
        oldLabel: targetPath,
        newLabel: canonicalPath,
      );
      diffs.add(
        DiffFile(
          id: id,
          agent: agent,
          category: category,
          driftKind:
              broken ? DiffDriftKind.brokenSymlink : DiffDriftKind.symlinkMismatch,
          canonicalPath: canonicalPath,
          targetPath: targetPath,
          summary: broken
              ? (isRule
                  ? 'Target rule symlink is broken.'
                  : 'Target ${category.name} symlink is broken.')
              : (isRule
                  ? 'Target rule is a symlink instead of a managed rendered file.'
                  : 'Target ${category.name} is a symlink instead of a rendered file.'),
          unifiedDiff: lineDiff.unifiedDiff,
          hunks: lineDiff.hunks,
          expectedRenderSha256: expectedRenderSha,
          expectedSourceSha256: expectedSourceSha,
        ),
      );
      return;
    }

    final actualText = _safeReadString(targetPath, errorsOut, 'diff:$id');
    if (actualText == null) return;
    final lineDiff = computeLineDiff(
      oldText: actualText,
      newText: expectedContent,
      oldLabel: targetPath,
      newLabel: canonicalPath,
    );
    if (!lineDiff.hasChanges) return;

    if (!isRule) {
      diffs.add(
        DiffFile(
          id: id,
          agent: agent,
          category: category,
          driftKind: DiffDriftKind.contentDrifted,
          canonicalPath: canonicalPath,
          targetPath: targetPath,
          summary: 'Target ${category.name} differs from canonical render.',
          unifiedDiff: lineDiff.unifiedDiff,
          hunks: lineDiff.hunks,
          isLocallyEdited: true,
        ),
      );
      return;
    }

    final actualRule = frontmatterParser.parseRule(
      actualText,
      path: targetPath,
      isCursorMdc: isCursorMdc,
    );
    final strippedActual =
        targetRenderer.stripManagedMarkerFromDocument(actualText);
    final computedActualRenderSha = PureSha256.stringHex12(strippedActual);
    final isLocallyEdited = actualRule.renderSha256 == null ||
        computedActualRenderSha != actualRule.renderSha256;
    final isCanonicalNewer = actualRule.sourceSha256 != null &&
        actualRule.sourceSha256 != expectedSourceSha;

    final summary = isLocallyEdited && isCanonicalNewer
        ? 'Both target rule and canonical rule changed.'
        : isLocallyEdited
            ? 'Target rule was edited locally.'
            : isCanonicalNewer
                ? 'Canonical rule updated since last sync.'
                : 'Target rule content differs from expected render.';

    diffs.add(
      DiffFile(
        id: id,
        agent: agent,
        category: category,
        driftKind: DiffDriftKind.contentDrifted,
        canonicalPath: canonicalPath,
        targetPath: targetPath,
        summary: summary,
        unifiedDiff: lineDiff.unifiedDiff,
        hunks: lineDiff.hunks,
        expectedRenderSha256: expectedRenderSha,
        actualRenderSha256: actualRule.renderSha256,
        expectedSourceSha256: expectedSourceSha,
        actualSourceSha256: actualRule.sourceSha256,
        isLocallyEdited: isLocallyEdited,
        isCanonicalNewer: isCanonicalNewer,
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

      final content = _safeReadString(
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

  static String? _resolveLinkTarget(String linkPath) {
    try {
      final raw = Link(linkPath).targetSync();
      final joined = p.isAbsolute(raw) ? raw : p.join(p.dirname(linkPath), raw);
      return _safeResolve(joined);
    } on FileSystemException {
      return null;
    }
  }

  static String _safeResolve(String path) {
    try {
      return File(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return p.normalize(path);
    }
  }

  static String? _safeReadString(
    String path,
    List<DiffAgentError>? errorsOut,
    String scope,
  ) {
    try {
      return File(path).readAsStringSync();
    } on FileSystemException catch (e) {
      errorsOut?.add(
        DiffAgentError(
          scope: scope,
          path: path,
          message: e.message,
          osErrorCode: e.osError?.errorCode,
        ),
      );
      return null;
    }
  }
}

class _CanonicalRuleEntry {
  const _CanonicalRuleEntry(this.rule, this.rawContent);

  final RuleFile rule;
  final String rawContent;
}
