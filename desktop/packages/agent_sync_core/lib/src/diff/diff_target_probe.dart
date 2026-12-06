import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/diff_models.dart';
import '../models/enums.dart';
import '../parser/frontmatter_parser.dart';
import '../parser/sha256.dart';
import '../parser/target_renderer.dart';
import 'line_diff.dart';

/// Shared low-level read-only file/symlink probes and rendered-target diff
/// classification used across agent config diff inspectors.
class DiffTargetProbe {
  const DiffTargetProbe();

  /// Unified probe for managed rendered target files (`rule` with SHA-256
  /// marker classification, and `subagent` plain renders).
  void inspectRenderedTarget({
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
      final resolved = resolveLinkTarget(targetPath);
      final broken = resolved == null || !File(resolved).existsSync();
      final actualText =
          broken ? '' : (safeReadString(targetPath, errorsOut, 'diff:$id') ?? '');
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

    final actualText = safeReadString(targetPath, errorsOut, 'diff:$id');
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

  String? resolveLinkTarget(String linkPath) {
    try {
      final raw = Link(linkPath).targetSync();
      final joined = p.isAbsolute(raw) ? raw : p.join(p.dirname(linkPath), raw);
      return safeResolve(joined);
    } on FileSystemException {
      return null;
    }
  }

  String safeResolve(String path) {
    try {
      return File(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return p.normalize(path);
    }
  }

  String? safeReadString(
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
