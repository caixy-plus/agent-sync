import 'enums.dart';

/// Read-only metadata for a non-symlink skill directory found outside SSOT.
class UnmanagedSkill {
  const UnmanagedSkill({
    required this.name,
    required this.dirName,
    required this.description,
    required this.targetDir,
    required this.agentLabel,
    required this.path,
    required this.fileCount,
    required this.totalBytes,
    required this.modifiedAt,
    required this.hasScripts,
    required this.frontmatterValid,
    required this.validationErrors,
    this.conflictsWithCanonical = false,
  });

  final String name;
  final String dirName;
  final String description;
  final String targetDir;
  final String agentLabel;
  final String path;
  final int fileCount;
  final int totalBytes;
  final DateTime modifiedAt;
  final bool hasScripts;
  final bool frontmatterValid;
  final List<String> validationErrors;
  final bool conflictsWithCanonical;
}

/// Single line inside a unified diff hunk.
class DiffLine {
  const DiffLine({
    required this.kind,
    required this.content,
    this.oldLineNumber,
    this.newLineNumber,
  });

  final DiffLineKind kind;
  final String content;
  final int? oldLineNumber;
  final int? newLineNumber;
}

/// Single `@@ -a,b +c,d @@` hunk inside a unified diff.
class DiffHunk {
  const DiffHunk({
    required this.oldStart,
    required this.oldCount,
    required this.newStart,
    required this.newCount,
    required this.header,
    required this.lines,
  });

  final int oldStart;
  final int oldCount;
  final int newStart;
  final int newCount;
  final String header;
  final List<DiffLine> lines;
}

/// Cross-agent configuration drift item comparing target file vs SSOT / rendered output.
class DiffFile {
  const DiffFile({
    required this.id,
    required this.agent,
    required this.category,
    required this.driftKind,
    required this.canonicalPath,
    required this.targetPath,
    required this.summary,
    required this.unifiedDiff,
    required this.hunks,
    this.expectedRenderSha256,
    this.actualRenderSha256,
    this.expectedSourceSha256,
    this.actualSourceSha256,
    this.isLocallyEdited = false,
    this.isCanonicalNewer = false,
  });

  final String id;
  final AgentKind agent;
  final DiffCategory category;
  final DiffDriftKind driftKind;
  final String canonicalPath;
  final String targetPath;
  final String summary;
  final String unifiedDiff;
  final List<DiffHunk> hunks;
  final String? expectedRenderSha256;
  final String? actualRenderSha256;
  final String? expectedSourceSha256;
  final String? actualSourceSha256;
  final bool isLocallyEdited;
  final bool isCanonicalNewer;
}

/// Non-fatal filesystem/permission error encountered during read-only inspection.
class DiffAgentError {
  const DiffAgentError({
    required this.scope,
    required this.path,
    required this.message,
    this.osErrorCode,
  });

  final String scope;
  final String path;
  final String message;
  final int? osErrorCode;
}

/// Complete read-only consistency & diff snapshot across all agents.
class DiffOverview {
  const DiffOverview({
    required this.agentsDir,
    required this.scannedAt,
    required this.unmanagedSkills,
    required this.driftFiles,
    required this.agentErrors,
    this.managedOnly = false,
  });

  final String agentsDir;
  final DateTime scannedAt;
  final List<UnmanagedSkill> unmanagedSkills;
  final List<DiffFile> driftFiles;
  final List<DiffAgentError> agentErrors;
  final bool managedOnly;

  int get totalIssueCount => unmanagedSkills.length + driftFiles.length;
  bool get hasDiffs => totalIssueCount > 0 || agentErrors.isNotEmpty;
  bool get isClean => !hasDiffs;
}
