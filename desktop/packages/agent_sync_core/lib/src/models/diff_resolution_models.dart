import 'enums.dart';

/// Lifecycle status of a tracked diff/conflict resolution record.
enum DiffResolutionStatus {
  pending,
  resolved,
}

/// How a diff/conflict resolution record was initiated.
enum DiffResolutionSource {
  aiHandoff,
  copiedPrompt,
  autoDetected,
}

/// Line-level diff summary for a single changed file in a resolution or commit.
class DiffResolvedFileChange {
  const DiffResolvedFileChange({
    required this.relativePath,
    required this.changeKind,
    required this.addedLines,
    required this.removedLines,
    required this.unifiedDiff,
  });

  final String relativePath;

  /// One of `'modified'`, `'added'`, or `'deleted'`.
  final String changeKind;
  final int addedLines;
  final int removedLines;
  final String unifiedDiff;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'relativePath': relativePath,
        'changeKind': changeKind,
        'addedLines': addedLines,
        'removedLines': removedLines,
        'unifiedDiff': unifiedDiff,
      };

  static DiffResolvedFileChange? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final rel = raw['relativePath'];
    if (rel is! String || rel.isEmpty) return null;
    final kindRaw = raw['changeKind'];
    final kind = switch (kindRaw) {
      'added' || 'deleted' || 'modified' => kindRaw as String,
      _ => 'modified',
    };
    final added = raw['addedLines'] is int ? raw['addedLines'] as int : 0;
    final removed = raw['removedLines'] is int ? raw['removedLines'] as int : 0;
    final diff = raw['unifiedDiff'] is String ? raw['unifiedDiff'] as String : '';
    return DiffResolvedFileChange(
      relativePath: rel,
      changeKind: kind,
      addedLines: added < 0 ? 0 : added,
      removedLines: removed < 0 ? 0 : removed,
      unifiedDiff: diff,
    );
  }
}

/// Persisted record explaining what changed and why a diff/conflict was resolved.
class DiffResolutionRecord {
  const DiffResolutionRecord({
    required this.id,
    required this.profilePath,
    required this.profileName,
    required this.createdAt,
    required this.status,
    required this.source,
    required this.focus,
    this.resolvedAt,
    this.agent,
    this.userNote = '',
    this.reportFilePath,
    this.gitBranch,
    this.beforeHeadSha,
    this.afterHeadSha,
    this.beforeAheadCount = 0,
    this.beforeBehindCount = 0,
    this.beforeConflictedFiles = const <String>[],
    this.beforeAheadCommits = const <String>[],
    this.beforeBehindCommits = const <String>[],
    this.beforeDriftIds = const <String>[],
    this.beforeDriftSummaries = const <String>[],
    this.beforeUnmanagedPaths = const <String>[],
    this.beforeBudgetViolations = const <String>[],
    this.summary = '',
    this.why = '',
    this.hasAiRationale = false,
    this.changeNotes = const <String>[],
    this.resolvedFindings = const <String>[],
    this.fileChanges = const <DiffResolvedFileChange>[],
  });

  final String id;
  final String profilePath;
  final String profileName;
  final DateTime createdAt;
  final DateTime? resolvedAt;
  final DiffResolutionStatus status;
  final DiffResolutionSource source;
  final AgentKind? agent;
  final HandoffTaskFocus focus;
  final String userNote;
  final String? reportFilePath;
  final String? gitBranch;
  final String? beforeHeadSha;
  final String? afterHeadSha;
  final int beforeAheadCount;
  final int beforeBehindCount;
  final List<String> beforeConflictedFiles;
  final List<String> beforeAheadCommits;
  final List<String> beforeBehindCommits;
  final List<String> beforeDriftIds;
  final List<String> beforeDriftSummaries;
  final List<String> beforeUnmanagedPaths;
  final List<String> beforeBudgetViolations;
  final String summary;
  final String why;
  final bool hasAiRationale;
  final List<String> changeNotes;
  final List<String> resolvedFindings;
  final List<DiffResolvedFileChange> fileChanges;

  /// Passive `autoDetected` baselines stay hidden until something is resolved.
  bool get isVisibleInHistory =>
      status == DiffResolutionStatus.resolved ||
      source != DiffResolutionSource.autoDetected;

  DiffResolutionRecord copyWith({
    String? id,
    String? profilePath,
    String? profileName,
    DateTime? createdAt,
    DateTime? resolvedAt,
    bool clearResolvedAt = false,
    DiffResolutionStatus? status,
    DiffResolutionSource? source,
    AgentKind? agent,
    bool clearAgent = false,
    HandoffTaskFocus? focus,
    String? userNote,
    String? reportFilePath,
    bool clearReportFilePath = false,
    String? gitBranch,
    bool clearGitBranch = false,
    String? beforeHeadSha,
    bool clearBeforeHeadSha = false,
    String? afterHeadSha,
    bool clearAfterHeadSha = false,
    int? beforeAheadCount,
    int? beforeBehindCount,
    List<String>? beforeConflictedFiles,
    List<String>? beforeAheadCommits,
    List<String>? beforeBehindCommits,
    List<String>? beforeDriftIds,
    List<String>? beforeDriftSummaries,
    List<String>? beforeUnmanagedPaths,
    List<String>? beforeBudgetViolations,
    String? summary,
    String? why,
    bool? hasAiRationale,
    List<String>? changeNotes,
    List<String>? resolvedFindings,
    List<DiffResolvedFileChange>? fileChanges,
  }) {
    return DiffResolutionRecord(
      id: id ?? this.id,
      profilePath: profilePath ?? this.profilePath,
      profileName: profileName ?? this.profileName,
      createdAt: createdAt ?? this.createdAt,
      resolvedAt: clearResolvedAt ? null : (resolvedAt ?? this.resolvedAt),
      status: status ?? this.status,
      source: source ?? this.source,
      agent: clearAgent ? null : (agent ?? this.agent),
      focus: focus ?? this.focus,
      userNote: userNote ?? this.userNote,
      reportFilePath:
          clearReportFilePath ? null : (reportFilePath ?? this.reportFilePath),
      gitBranch: clearGitBranch ? null : (gitBranch ?? this.gitBranch),
      beforeHeadSha:
          clearBeforeHeadSha ? null : (beforeHeadSha ?? this.beforeHeadSha),
      afterHeadSha:
          clearAfterHeadSha ? null : (afterHeadSha ?? this.afterHeadSha),
      beforeAheadCount: beforeAheadCount ?? this.beforeAheadCount,
      beforeBehindCount: beforeBehindCount ?? this.beforeBehindCount,
      beforeConflictedFiles:
          beforeConflictedFiles ?? this.beforeConflictedFiles,
      beforeAheadCommits: beforeAheadCommits ?? this.beforeAheadCommits,
      beforeBehindCommits: beforeBehindCommits ?? this.beforeBehindCommits,
      beforeDriftIds: beforeDriftIds ?? this.beforeDriftIds,
      beforeDriftSummaries: beforeDriftSummaries ?? this.beforeDriftSummaries,
      beforeUnmanagedPaths: beforeUnmanagedPaths ?? this.beforeUnmanagedPaths,
      beforeBudgetViolations:
          beforeBudgetViolations ?? this.beforeBudgetViolations,
      summary: summary ?? this.summary,
      why: why ?? this.why,
      hasAiRationale: hasAiRationale ?? this.hasAiRationale,
      changeNotes: changeNotes ?? this.changeNotes,
      resolvedFindings: resolvedFindings ?? this.resolvedFindings,
      fileChanges: fileChanges ?? this.fileChanges,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'profilePath': profilePath,
        'profileName': profileName,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'resolvedAt': resolvedAt?.toUtc().toIso8601String(),
        'status': status.name,
        'source': source.name,
        'agent': agent?.name,
        'focus': focus.name,
        'userNote': userNote,
        'reportFilePath': reportFilePath,
        'gitBranch': gitBranch,
        'beforeHeadSha': beforeHeadSha,
        'afterHeadSha': afterHeadSha,
        'beforeAheadCount': beforeAheadCount,
        'beforeBehindCount': beforeBehindCount,
        'beforeConflictedFiles': beforeConflictedFiles,
        'beforeAheadCommits': beforeAheadCommits,
        'beforeBehindCommits': beforeBehindCommits,
        'beforeDriftIds': beforeDriftIds,
        'beforeDriftSummaries': beforeDriftSummaries,
        'beforeUnmanagedPaths': beforeUnmanagedPaths,
        'beforeBudgetViolations': beforeBudgetViolations,
        'summary': summary,
        'why': why,
        'hasAiRationale': hasAiRationale,
        'changeNotes': changeNotes,
        'resolvedFindings': resolvedFindings,
        'fileChanges': fileChanges.map((f) => f.toJson()).toList(),
      };

  static DiffResolutionRecord? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final id = raw['id'];
    final profilePath = raw['profilePath'];
    final createdAtRaw = raw['createdAt'];
    if (id is! String || id.isEmpty || profilePath is! String) return null;
    final createdAt = createdAtRaw is String
        ? DateTime.tryParse(createdAtRaw)?.toUtc()
        : null;
    if (createdAt == null) return null;

    final resolvedAtRaw = raw['resolvedAt'];
    final resolvedAt = resolvedAtRaw is String
        ? DateTime.tryParse(resolvedAtRaw)?.toUtc()
        : null;

    final status = _enumByName(
      DiffResolutionStatus.values,
      raw['status'],
      DiffResolutionStatus.resolved,
    );
    final source = _enumByName(
      DiffResolutionSource.values,
      raw['source'],
      DiffResolutionSource.autoDetected,
    );
    final agent = _nullableEnumByName(AgentKind.values, raw['agent']);
    final focus = _enumByName(
      HandoffTaskFocus.values,
      raw['focus'],
      HandoffTaskFocus.reconcileDiffAndSkills,
    );

    final fileChanges = <DiffResolvedFileChange>[];
    final rawFiles = raw['fileChanges'];
    if (rawFiles is List<dynamic>) {
      for (final item in rawFiles) {
        final parsed = DiffResolvedFileChange.fromJson(item);
        if (parsed != null) fileChanges.add(parsed);
      }
    }

    return DiffResolutionRecord(
      id: id,
      profilePath: profilePath,
      profileName: raw['profileName'] is String ? raw['profileName'] as String : '',
      createdAt: createdAt,
      resolvedAt: resolvedAt,
      status: status,
      source: source,
      agent: agent,
      focus: focus,
      userNote: raw['userNote'] is String ? raw['userNote'] as String : '',
      reportFilePath:
          raw['reportFilePath'] is String ? raw['reportFilePath'] as String : null,
      gitBranch: raw['gitBranch'] is String ? raw['gitBranch'] as String : null,
      beforeHeadSha:
          raw['beforeHeadSha'] is String ? raw['beforeHeadSha'] as String : null,
      afterHeadSha:
          raw['afterHeadSha'] is String ? raw['afterHeadSha'] as String : null,
      beforeAheadCount:
          raw['beforeAheadCount'] is int ? raw['beforeAheadCount'] as int : 0,
      beforeBehindCount:
          raw['beforeBehindCount'] is int ? raw['beforeBehindCount'] as int : 0,
      beforeConflictedFiles: _stringList(raw['beforeConflictedFiles']),
      beforeAheadCommits: _stringList(raw['beforeAheadCommits']),
      beforeBehindCommits: _stringList(raw['beforeBehindCommits']),
      beforeDriftIds: _stringList(raw['beforeDriftIds']),
      beforeDriftSummaries: _stringList(raw['beforeDriftSummaries']),
      beforeUnmanagedPaths: _stringList(raw['beforeUnmanagedPaths']),
      beforeBudgetViolations: _stringList(raw['beforeBudgetViolations']),
      summary: raw['summary'] is String ? raw['summary'] as String : '',
      why: raw['why'] is String ? raw['why'] as String : '',
      hasAiRationale: raw['hasAiRationale'] is bool
          ? raw['hasAiRationale'] as bool
          : false,
      changeNotes: _stringList(raw['changeNotes']),
      resolvedFindings: _stringList(raw['resolvedFindings']),
      fileChanges: List<DiffResolvedFileChange>.unmodifiable(fileChanges),
    );
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List<dynamic>) return const <String>[];
    return List<String>.unmodifiable(
      raw.whereType<String>().where((s) => s.isNotEmpty),
    );
  }

  static T _enumByName<T extends Enum>(
    List<T> values,
    Object? raw,
    T fallback,
  ) {
    if (raw is String) {
      for (final value in values) {
        if (value.name == raw) return value;
      }
    }
    return fallback;
  }

  static T? _nullableEnumByName<T extends Enum>(
    List<T> values,
    Object? raw,
  ) {
    if (raw is String) {
      for (final value in values) {
        if (value.name == raw) return value;
      }
    }
    return null;
  }
}

/// Recent Git commit summary with per-file unified diffs for read-only history.
class ProfileGitCommitRecord {
  const ProfileGitCommitRecord({
    required this.sha,
    required this.subject,
    required this.author,
    this.body = '',
    this.committedAt,
    this.fileChanges = const <DiffResolvedFileChange>[],
  });

  final String sha;
  final String subject;
  final String body;
  final String author;
  final DateTime? committedAt;
  final List<DiffResolvedFileChange> fileChanges;
}
