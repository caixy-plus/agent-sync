import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/backup_schedule_models.dart';
import '../models/budget_models.dart';
import '../models/diff_models.dart';
import '../models/diff_resolution_models.dart';
import '../models/enums.dart';
import '../models/profile_models.dart';
import '../launcher/secret_redactor.dart';
import 'line_diff.dart';

/// Persists diff/conflict resolution history and pre-fix baselines strictly
/// under `<appDataDir>` without mutating `AGENTS_DIR` or agent targets.
class DiffResolutionStore {
  DiffResolutionStore({required this.env});

  final EnvContext env;

  static int _seq = 0;
  static const int _maxRecords = 30;
  static const int _maxSingleFileBytes = 64 * 1024;
  static const int _maxTotalSnapshotBytes = 512 * 1024;
  static const int _maxUnifiedDiffBytes = 24 * 1024;
  static const Duration _staleArtifactAge = Duration(hours: 2);

  static const Set<String> _textExtensions = <String>{
    '.md',
    '.mdc',
    '.json',
    '.yaml',
    '.yml',
    '.toml',
    '.sh',
    '.ps1',
    '.cmd',
    '.txt',
  };

  static const List<String> _rootCanonicalFiles = <String>[
    'README.md',
    'AGENTS.md',
    'CLAUDE.md',
  ];

  static const List<String> _canonicalSubdirs = <String>[
    'global',
    'rules',
    'agents',
    'skills',
  ];

  String get _recordsPath => p.join(env.appDataDir, 'diff_resolutions.json');

  String get _resolutionsDirPath => p.join(env.appDataDir, 'resolutions');

  String _baselinePath(String id) =>
      p.join(_resolutionsDirPath, '$id.baseline.json');

  String _reportPath(String id) => p.join(_resolutionsDirPath, '$id.json');

  List<DiffResolutionRecord> loadAllSync() {
    final file = File(_recordsPath);
    if (!file.existsSync()) return const <DiffResolutionRecord>[];
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! List<dynamic>) return const <DiffResolutionRecord>[];
      final records = <DiffResolutionRecord>[];
      for (final raw in decoded) {
        final parsed = DiffResolutionRecord.fromJson(raw);
        if (parsed != null) records.add(parsed);
      }
      records.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return List<DiffResolutionRecord>.unmodifiable(records);
    } catch (_) {
      return const <DiffResolutionRecord>[];
    }
  }

  /// Creates or upgrades a pending resolution record with a baseline snapshot
  /// of canonical files and current findings. Applies best-effort POSIX
  /// `chmod 600` to the baseline file; no other subprocesses are executed.
  DiffResolutionRecord startHandoff({
    required String profilePath,
    required String profileName,
    required DiffResolutionSource source,
    required HandoffTaskFocus focus,
    AgentKind? agent,
    String userNote = '',
    ProfileGitStatus? gitStatus,
    DiffOverview? diffOverview,
    BudgetMetrics? budgetMetrics,
  }) {
    final normalizedProfile = p.normalize(profilePath);
    final records = loadAllSync().toList();
    final now = DateTime.now().toUtc();

    bool isBaselineClean(DiffResolutionRecord r) {
      final existingBaseline = _readBaselineSync(r.id);
      if (existingBaseline == null) return true;
      return _computeFileChanges(
        profilePath: normalizedProfile,
        beforeFiles: existingBaseline,
        afterFiles: _captureCanonicalFilesSync(normalizedProfile),
      ).isEmpty;
    }

    // Prefer an exact matching caller/agent record before upgrading a
    // copiedPrompt or autoDetected placeholder, so a newer copiedPrompt never
    // shadows an existing in-flight aiHandoff for the same agent.
    var reusableIdx = records.indexWhere((r) {
      if (p.normalize(r.profilePath) != normalizedProfile ||
          r.status != DiffResolutionStatus.pending) {
        return false;
      }
      return r.source == source && r.agent == agent && isBaselineClean(r);
    });
    if (reusableIdx < 0) {
      reusableIdx = records.indexWhere((r) {
        if (p.normalize(r.profilePath) != normalizedProfile ||
            r.status != DiffResolutionStatus.pending) {
          return false;
        }
        if (r.source == DiffResolutionSource.autoDetected) return true;
        if (r.source == DiffResolutionSource.copiedPrompt &&
            source == DiffResolutionSource.aiHandoff) {
          return isBaselineClean(r);
        }
        return false;
      });
    }

    final id = reusableIdx >= 0
        ? records[reusableIdx].id
        : 'res-${now.millisecondsSinceEpoch}-${_seq++}';
    // Always recapture baseline when creating or upgrading an autoDetected record.
    final isUpgradingAuto = reusableIdx >= 0 &&
        records[reusableIdx].source == DiffResolutionSource.autoDetected;
    final baselineFile = File(_baselinePath(id));
    if (reusableIdx < 0 || isUpgradingAuto || !baselineFile.existsSync()) {
      _writeBaselineSync(id, _captureCanonicalFilesSync(normalizedProfile));
    }

    final reportFile = _reportPath(id);
    final drifts = diffOverview?.driftFiles ?? const <DiffFile>[];
    final unmanaged = diffOverview?.unmanagedSkills ?? const <UnmanagedSkill>[];
    final budgetViolations = budgetMetrics?.violations ?? const <String>[];

    final record = DiffResolutionRecord(
      id: id,
      profilePath: normalizedProfile,
      profileName: profileName,
      createdAt: now,
      status: DiffResolutionStatus.pending,
      source: source,
      agent: agent,
      focus: focus,
      userNote: SecretRedactor.redact(userNote.trim()),
      reportFilePath: reportFile,
      gitBranch: gitStatus?.effectiveBranch,
      beforeHeadSha: gitStatus?.headSha,
      beforeAheadCount: gitStatus?.aheadCount ?? 0,
      beforeBehindCount: gitStatus?.behindCount ?? 0,
      beforeConflictedFiles: List<String>.unmodifiable(
        gitStatus?.conflictedFiles ?? const <String>[],
      ),
      beforeAheadCommits: List<String>.unmodifiable(
        gitStatus?.aheadCommits ?? const <String>[],
      ),
      beforeBehindCommits: List<String>.unmodifiable(
        gitStatus?.behindCommits ?? const <String>[],
      ),
      beforeDriftIds: List<String>.unmodifiable(drifts.map((d) => d.id)),
      beforeDriftSummaries: List<String>.unmodifiable(
        drifts.map(
          (d) => '${d.agent.displayName} ${p.basename(d.targetPath)} (${d.driftKind.name})',
        ),
      ),
      beforeUnmanagedPaths:
          List<String>.unmodifiable(unmanaged.map((u) => u.path)),
      beforeBudgetViolations: List<String>.unmodifiable(budgetViolations),
    );

    if (reusableIdx >= 0) {
      records[reusableIdx] = record;
    } else {
      records.insert(0, record);
    }
    _saveAllSync(records);
    return record;
  }

  /// Removes a tentative or unwanted record and cleans up its sidecar files.
  List<DiffResolutionRecord> discardRecord(String id) => removeRecord(id);

  List<DiffResolutionRecord> removeRecord(String id) {
    final records = loadAllSync().where((r) => r.id != id).toList();
    _deleteIfExists(_baselinePath(id));
    _deleteIfExists(_reportPath(id));
    return _saveAllSync(records);
  }

  List<DiffResolutionRecord> clearForProfile(String profilePath) {
    final normalized = p.normalize(profilePath);
    final current = loadAllSync();
    final kept = <DiffResolutionRecord>[];
    for (final record in current) {
      if (p.normalize(record.profilePath) == normalized) {
        _deleteIfExists(_baselinePath(record.id));
        _deleteIfExists(_reportPath(record.id));
      } else {
        kept.add(record);
      }
    }
    return _saveAllSync(kept);
  }

  /// Quickly ingests any AI report JSON files written for [activeProfilePath]
  /// (or any profile if `null`) without scanning canonical snapshots.
  List<DiffResolutionRecord> ingestPendingReportsSync(
    String? activeProfilePath,
  ) {
    final normalizedActive =
        activeProfilePath == null ? null : p.normalize(activeProfilePath);
    final records = loadAllSync().toList();
    var mutated = false;
    final now = DateTime.now().toUtc();

    for (var i = 0; i < records.length; i++) {
      final record = records[i];
      if (normalizedActive != null &&
          p.normalize(record.profilePath) != normalizedActive) {
        continue;
      }
      final reportPath = record.reportFilePath;
      if (reportPath == null || reportPath.isEmpty) continue;
      final reportFile = File(reportPath);
      if (!reportFile.existsSync()) continue;

      final parsed = _parseAndConsumeReport(reportFile);
      if (parsed == null) continue;

      var updated = record.copyWith(
        summary: parsed.summary.isNotEmpty
            ? SecretRedactor.redact(parsed.summary)
            : record.summary,
        why: parsed.why.isNotEmpty
            ? SecretRedactor.redact(parsed.why)
            : record.why,
        hasAiRationale: true,
        changeNotes: parsed.changes.isNotEmpty
            ? List<String>.unmodifiable(
                parsed.changes.map(SecretRedactor.redact),
              )
            : record.changeNotes,
      );

      if (updated.status == DiffResolutionStatus.pending) {
        final baseline = _readBaselineSync(record.id);
        final fileChanges = baseline == null
            ? updated.fileChanges
            : _computeFileChanges(
                profilePath: record.profilePath,
                beforeFiles: baseline,
                afterFiles: _captureCanonicalFilesSync(record.profilePath),
              );
        updated = updated.copyWith(
          status: DiffResolutionStatus.resolved,
          resolvedAt: now,
          fileChanges: fileChanges,
        );
      }
      records[i] = updated;
      mutated = true;
    }

    if (!mutated) return List<DiffResolutionRecord>.unmodifiable(records);
    return _saveAllSync(records);
  }

  /// Reconciles active profile workspace state against pending baselines and
  /// AI report files, transitioning resolved items into persistent history.
  List<DiffResolutionRecord> reconcileWorkspace({
    required String profilePath,
    required String profileName,
    ProfileGitStatus? gitStatus,
    BackupScheduleState? backupSchedule,
    DiffOverview? diffOverview,
    BudgetMetrics? budgetMetrics,
  }) {
    final normalizedProfile = p.normalize(profilePath);
    final records = loadAllSync().toList();
    final now = DateTime.now().toUtc();
    var mutated = false;

    final drifts = diffOverview?.driftFiles ?? const <DiffFile>[];
    final driftIds = drifts.map((d) => d.id).toSet();
    final unmanagedPaths =
        (diffOverview?.unmanagedSkills ?? const <UnmanagedSkill>[])
            .map((u) => u.path)
            .toSet();
    final budgetViolations = budgetMetrics?.violations ?? const <String>[];
    final hasGitConflict = gitStatus?.hasGitConflictOrDivergence ?? false;
    final hasActiveIssues =
        hasGitConflict || drifts.isNotEmpty || budgetViolations.isNotEmpty;

    Map<String, String>? currentFilesCache;
    Map<String, String> currentFiles() =>
        currentFilesCache ??= _captureCanonicalFilesSync(normalizedProfile);

    var hasPendingForProfile = false;

    for (var i = 0; i < records.length; i++) {
      final record = records[i];
      if (p.normalize(record.profilePath) != normalizedProfile) continue;

      final isPending = record.status == DiffResolutionStatus.pending;
      final reportFile =
          record.reportFilePath != null && record.reportFilePath!.isNotEmpty
              ? File(record.reportFilePath!)
              : null;
      final hasReportFile = reportFile != null && reportFile.existsSync();
      final baselineFile = File(_baselinePath(record.id));
      final needsPostIngestEnrichment = !isPending &&
          baselineFile.existsSync() &&
          record.resolvedFindings.isEmpty &&
          record.afterHeadSha == null;

      if (!isPending && !hasReportFile && !needsPostIngestEnrichment) continue;

      _ParsedAiReport? report;
      if (hasReportFile) {
        report = _parseAndConsumeReport(reportFile);
      }

      if (!isPending && report == null && !needsPostIngestEnrichment) continue;

      final baseline = _readBaselineSync(record.id);
      final fileChanges = baseline != null
          ? _computeFileChanges(
              profilePath: normalizedProfile,
              beforeFiles: baseline,
              afterFiles: currentFiles(),
            )
          : record.fileChanges;

      final isManagedOnlyScan = diffOverview?.managedOnly ?? false;
      final resolvedFindings = _computeResolvedFindings(
        record: record,
        gitStatus: gitStatus,
        currentDriftIds: driftIds,
        currentUnmanagedPaths: unmanagedPaths,
        currentBudgetViolations: budgetViolations,
        backupSchedule: backupSchedule,
        isManagedOnlyScan: isManagedOnlyScan,
      );

      final headChanged = record.beforeHeadSha != null &&
          gitStatus?.headSha != null &&
          record.beforeHeadSha != gitStatus!.headSha;

      final hasAiRationale = record.hasAiRationale || report != null;
      final allCleared = _allTrackedIssuesCleared(
        record: record,
        gitStatus: gitStatus,
        currentDriftIds: driftIds,
        currentUnmanagedPaths: unmanagedPaths,
        currentBudgetViolations: budgetViolations,
        isManagedOnlyScan: isManagedOnlyScan,
      );
      final hasTrackedBeforeIssues = record.beforeBehindCount > 0 ||
          record.beforeConflictedFiles.isNotEmpty ||
          record.beforeDriftIds.isNotEmpty ||
          record.beforeBudgetViolations.isNotEmpty ||
          record.beforeUnmanagedPaths.isNotEmpty;
      final shouldResolve = isPending &&
          (record.source == DiffResolutionSource.autoDetected
              ? resolvedFindings.isNotEmpty
              : (hasAiRationale ||
                  allCleared ||
                  (!hasTrackedBeforeIssues &&
                      (fileChanges.isNotEmpty || headChanged))));

      if (!isPending) {
        if (report != null || needsPostIngestEnrichment) {
          final mergedSummary = (report?.summary.isNotEmpty == true)
              ? SecretRedactor.redact(report!.summary)
              : record.summary;
          final mergedWhy = (report?.why.isNotEmpty == true)
              ? SecretRedactor.redact(report!.why)
              : record.why;
          final mergedNotes = (report?.changes.isNotEmpty == true)
              ? List<String>.unmodifiable(
                  report!.changes.map(SecretRedactor.redact),
                )
              : record.changeNotes;
          final mergedAfterHead = gitStatus?.headSha ?? record.afterHeadSha;
          final mergedResolved = resolvedFindings.isNotEmpty
              ? resolvedFindings
              : record.resolvedFindings;
          final changed = mergedSummary != record.summary ||
              mergedWhy != record.why ||
              hasAiRationale != record.hasAiRationale ||
              !_stringListsEqual(mergedNotes, record.changeNotes) ||
              !_fileChangesEqual(fileChanges, record.fileChanges) ||
              mergedAfterHead != record.afterHeadSha ||
              !_stringListsEqual(mergedResolved, record.resolvedFindings);
          if (changed) {
            records[i] = record.copyWith(
              summary: mergedSummary,
              why: mergedWhy,
              hasAiRationale: hasAiRationale,
              changeNotes: mergedNotes,
              fileChanges: fileChanges,
              afterHeadSha: mergedAfterHead,
              resolvedFindings: mergedResolved,
            );
            mutated = true;
          }
          if (allCleared) {
            _deleteIfExists(_baselinePath(record.id));
          }
        }
        continue;
      }

      if (!shouldResolve) {
        hasPendingForProfile = true;
        continue;
      }

      final fallback = _buildFallbackSummaryAndWhy(
        record: record,
        resolvedFindings: resolvedFindings,
        fileChanges: fileChanges,
        headChanged: headChanged,
        afterHeadSha: gitStatus?.headSha,
      );

      final finalSummary = SecretRedactor.redact(
        (report?.summary.isNotEmpty == true)
            ? report!.summary
            : fallback.summary,
      );
      final finalWhy = SecretRedactor.redact(
        (report?.why.isNotEmpty == true) ? report!.why : fallback.why,
      );
      final finalNotes = report?.changes.isNotEmpty == true
          ? List<String>.unmodifiable(
              report!.changes.map(SecretRedactor.redact),
            )
          : record.changeNotes;

      records[i] = record.copyWith(
        status: DiffResolutionStatus.resolved,
        resolvedAt: now,
        afterHeadSha: gitStatus?.headSha,
        summary: finalSummary,
        why: finalWhy,
        hasAiRationale: hasAiRationale,
        changeNotes: finalNotes,
        resolvedFindings: List<String>.unmodifiable(resolvedFindings),
        fileChanges: List<DiffResolvedFileChange>.unmodifiable(fileChanges),
      );
      mutated = true;

      if (allCleared &&
          (hasAiRationale || record.source != DiffResolutionSource.aiHandoff)) {
        _deleteIfExists(_baselinePath(record.id));
      }
    }

    if (!hasPendingForProfile && hasActiveIssues) {
      final id = 'res-${now.millisecondsSinceEpoch}-${_seq++}';
      _writeBaselineSync(id, currentFiles());
      records.insert(
        0,
        DiffResolutionRecord(
          id: id,
          profilePath: normalizedProfile,
          profileName: profileName,
          createdAt: now,
          status: DiffResolutionStatus.pending,
          source: DiffResolutionSource.autoDetected,
          focus: hasGitConflict && drifts.isEmpty
              ? HandoffTaskFocus.resolveGitConflict
              : (budgetViolations.isNotEmpty && drifts.isEmpty
                  ? HandoffTaskFocus.trim3DBudget
                  : HandoffTaskFocus.reconcileDiffAndSkills),
          reportFilePath: _reportPath(id),
          gitBranch: gitStatus?.effectiveBranch,
          beforeHeadSha: gitStatus?.headSha,
          beforeAheadCount: gitStatus?.aheadCount ?? 0,
          beforeBehindCount: gitStatus?.behindCount ?? 0,
          beforeConflictedFiles: List<String>.unmodifiable(
            gitStatus?.conflictedFiles ?? const <String>[],
          ),
          beforeAheadCommits: List<String>.unmodifiable(
            gitStatus?.aheadCommits ?? const <String>[],
          ),
          beforeBehindCommits: List<String>.unmodifiable(
            gitStatus?.behindCommits ?? const <String>[],
          ),
          beforeDriftIds: List<String>.unmodifiable(drifts.map((d) => d.id)),
          beforeDriftSummaries: List<String>.unmodifiable(
            drifts.map(
              (d) =>
                  '${d.agent.displayName} ${p.basename(d.targetPath)} (${d.driftKind.name})',
            ),
          ),
          beforeUnmanagedPaths: List<String>.unmodifiable(unmanagedPaths),
          beforeBudgetViolations: List<String>.unmodifiable(budgetViolations),
        ),
      );
      mutated = true;
    }

    _pruneStaleArtifacts(now, activeIds: records.map((r) => r.id).toSet());
    if (!mutated) return List<DiffResolutionRecord>.unmodifiable(records);
    return _saveAllSync(records);
  }

  List<DiffResolutionRecord> _saveAllSync(List<DiffResolutionRecord> records) {
    records.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final trimmed = records.length > _maxRecords
        ? records.sublist(0, _maxRecords)
        : records;
    if (records.length > _maxRecords) {
      for (final dropped in records.sublist(_maxRecords)) {
        _deleteIfExists(_baselinePath(dropped.id));
        _deleteIfExists(_reportPath(dropped.id));
      }
    }

    final file = File(_recordsPath);
    final temp = File('${file.path}.tmp.$pid');
    try {
      file.parent.createSync(recursive: true);
      temp.writeAsStringSync(
        jsonEncode(trimmed.map((r) => r.toJson()).toList()),
        flush: true,
      );
      temp.renameSync(file.path);
    } on FileSystemException {
      _deleteIfExists(temp.path);
    }
    return List<DiffResolutionRecord>.unmodifiable(trimmed);
  }

  Map<String, String> _captureCanonicalFilesSync(String profilePath) {
    final result = <String, String>{};
    final rootDir = Directory(profilePath);
    if (!rootDir.existsSync()) return result;

    String resolvedRoot;
    try {
      resolvedRoot = rootDir.resolveSymbolicLinksSync();
    } on FileSystemException {
      return result;
    }

    var totalBytes = 0;

    void tryReadFile(File file, String relativePath) {
      if (totalBytes >= _maxTotalSnapshotBytes) return;
      final name = p.basename(relativePath);
      if (name.contains('.bak-') || name.contains('.conflict-')) return;
      final ext = p.extension(name).toLowerCase();
      if (!_textExtensions.contains(ext)) return;

      try {
        final stat = file.statSync();
        if (stat.type != FileSystemEntityType.file) return;
        if (stat.size > _maxSingleFileBytes) return;
        if (totalBytes + stat.size > _maxTotalSnapshotBytes) return;
        final resolved = file.resolveSymbolicLinksSync();
        if (!p.isWithin(resolvedRoot, resolved) && resolved != resolvedRoot) {
          return;
        }
        final bytes = file.readAsBytesSync();
        final text = utf8.decode(bytes);
        final posixRel = relativePath.replaceAll(r'\', '/');
        result[posixRel] = text;
        totalBytes += bytes.length;
      } catch (_) {
        // Skip unreadable or non-UTF-8 files without aborting snapshot.
      }
    }

    for (final rootFile in _rootCanonicalFiles) {
      final candidate = File(p.join(profilePath, rootFile));
      if (candidate.existsSync()) {
        tryReadFile(candidate, rootFile);
      }
    }

    for (final subdir in _canonicalSubdirs) {
      final dir = Directory(p.join(profilePath, subdir));
      if (!dir.existsSync()) continue;
      try {
        final entities = dir.listSync(recursive: true, followLinks: false)
          ..sort((a, b) => a.path.compareTo(b.path));
        for (final entity in entities) {
          if (entity is! File) continue;
          final rel = p.relative(entity.path, from: profilePath);
          final segments = p.split(rel);
          if (segments.contains('.git') || segments.contains('.generated')) {
            continue;
          }
          tryReadFile(entity, rel);
        }
      } on FileSystemException {
        // Ignore inaccessible subdirectories during read-only snapshot.
      }
    }

    return result;
  }

  void _writeBaselineSync(String id, Map<String, String> files) {
    final target = File(_baselinePath(id));
    final temp = File('${target.path}.tmp.$pid');
    try {
      target.parent.createSync(recursive: true);
      temp.writeAsStringSync(
        jsonEncode(<String, dynamic>{'files': files}),
        flush: true,
      );
      if (!Platform.isWindows) {
        try {
          Process.runSync('chmod', <String>['600', temp.path]);
        } catch (_) {
          // Best-effort owner-only permissions on baseline snapshots.
        }
      }
      temp.renameSync(target.path);
    } on FileSystemException {
      _deleteIfExists(temp.path);
    }
  }

  Map<String, String>? _readBaselineSync(String id) {
    final file = File(_baselinePath(id));
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<String, dynamic>) return null;
      final filesRaw = decoded['files'];
      if (filesRaw is! Map<String, dynamic>) return null;
      final out = <String, String>{};
      for (final entry in filesRaw.entries) {
        if (entry.value is String) {
          out[entry.key] = entry.value as String;
        }
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  _ParsedAiReport? _parseAndConsumeReport(File file) {
    try {
      final raw = file.readAsStringSync().trim();
      _deleteIfExists(file.path);
      if (raw.isEmpty) return null;

      var candidate = raw;
      final fenceMatch = RegExp(
        r'^```(?:json)?\s*([\s\S]*?)\s*```$',
        caseSensitive: false,
      ).firstMatch(candidate);
      if (fenceMatch != null) {
        candidate = fenceMatch.group(1)?.trim() ?? candidate;
      }

      try {
        final decoded = jsonDecode(candidate);
        if (decoded is Map<String, dynamic>) {
          final summary = _firstString(decoded, const <String>['summary', 'title']);
          final why = _firstString(
            decoded,
            const <String>['why', 'reason', 'rationale'],
          );
          final changesRaw =
              decoded['changes'] ?? decoded['details'] ?? decoded['items'];
          final changes = <String>[];
          if (changesRaw is List<dynamic>) {
            for (final item in changesRaw) {
              if (item is String && item.trim().isNotEmpty) {
                changes.add(item.trim());
              }
            }
          } else if (changesRaw is String && changesRaw.trim().isNotEmpty) {
            changes.add(changesRaw.trim());
          }
          if (summary.isEmpty && why.isEmpty && changes.isEmpty) return null;
          return _ParsedAiReport(
            summary: summary,
            why: why,
            changes: changes,
          );
        }
      } catch (_) {
        // Fallback to plain-text report body.
      }

      final lines = raw
          .replaceAll('\r', '')
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (lines.isEmpty) return null;
      return _ParsedAiReport(
        summary: lines.first,
        why: lines.length > 1 ? lines.sublist(1).join('\n') : '',
        changes: const <String>[],
      );
    } catch (_) {
      return null;
    }
  }

  List<DiffResolvedFileChange> _computeFileChanges({
    required String profilePath,
    required Map<String, String> beforeFiles,
    required Map<String, String> afterFiles,
  }) {
    final allPaths = <String>{...beforeFiles.keys, ...afterFiles.keys}.toList()
      ..sort();
    final changes = <DiffResolvedFileChange>[];

    for (final relPath in allPaths) {
      final before = beforeFiles[relPath];
      final after = afterFiles[relPath];
      if (before == after) continue;

      if (after == null) {
        final onDisk = File(
          p.joinAll(<String>[profilePath, ...relPath.split('/')]),
        );
        // If omitted due to size cap rather than deleted, do not misreport as deleted.
        if (onDisk.existsSync()) continue;
      }

      final changeKind = before == null
          ? 'added'
          : (after == null ? 'deleted' : 'modified');
      final diff = computeLineDiff(
        oldText: before ?? '',
        newText: after ?? '',
        oldLabel: 'before/$relPath',
        newLabel: 'after/$relPath',
      );
      if (!diff.hasChanges) continue;

      var added = 0;
      var removed = 0;
      for (final hunk in diff.hunks) {
        for (final line in hunk.lines) {
          if (line.kind == DiffLineKind.added) added++;
          if (line.kind == DiffLineKind.removed) removed++;
        }
      }
      changes.add(
        DiffResolvedFileChange(
          relativePath: relPath,
          changeKind: changeKind,
          addedLines: added,
          removedLines: removed,
          unifiedDiff: _truncateDiff(SecretRedactor.redact(diff.unifiedDiff)),
        ),
      );
    }
    return changes;
  }

  List<String> _computeResolvedFindings({
    required DiffResolutionRecord record,
    required ProfileGitStatus? gitStatus,
    required Set<String> currentDriftIds,
    required Set<String> currentUnmanagedPaths,
    required List<String> currentBudgetViolations,
    required BackupScheduleState? backupSchedule,
    required bool isManagedOnlyScan,
  }) {
    final resolved = <String>[];

    final hadGitConflict = record.beforeBehindCount > 0 ||
        record.beforeConflictedFiles.isNotEmpty;
    final hasGitConflictNow = gitStatus?.hasGitConflictOrDivergence ?? false;
    if (hadGitConflict && gitStatus != null && !hasGitConflictNow) {
      final headPart = (record.beforeHeadSha != null &&
              gitStatus.headSha != null &&
              record.beforeHeadSha != gitStatus.headSha)
          ? '（HEAD ${record.beforeHeadSha} → ${gitStatus.headSha}）'
          : '';
      if (record.beforeConflictedFiles.isNotEmpty) {
        resolved.add(
          '已解决 Git 合并冲突：${record.beforeConflictedFiles.join('、')}$headPart',
        );
      } else {
        resolved.add(
          '已消除 Git 分支分叉（原领先 ${record.beforeAheadCount} / 落后 ${record.beforeBehindCount}）$headPart',
        );
      }
    } else if (backupSchedule?.lastStatus == BackupStatus.pushed &&
        record.beforeBehindCount > 0 &&
        !hasGitConflictNow) {
      resolved.add(
        'Git 分支已完成同步并成功推送（原领先 ${record.beforeAheadCount} / 落后 ${record.beforeBehindCount}）',
      );
    }

    for (var i = 0; i < record.beforeDriftIds.length; i++) {
      final driftId = record.beforeDriftIds[i];
      if (isManagedOnlyScan && driftId.contains('-extra:')) {
        continue;
      }
      if (!currentDriftIds.contains(driftId)) {
        final label = i < record.beforeDriftSummaries.length
            ? record.beforeDriftSummaries[i]
            : driftId;
        resolved.add('已修复配置漂移：$label');
      }
    }

    final clearedViolations = record.beforeBudgetViolations
        .where((v) => !currentBudgetViolations.contains(v))
        .toList();
    if (record.beforeBudgetViolations.isNotEmpty &&
        currentBudgetViolations.isEmpty) {
      resolved.add(
        '3D 指令预算已恢复达标（消除 ${record.beforeBudgetViolations.length} 项超限）',
      );
    } else if (clearedViolations.isNotEmpty) {
      resolved.add('已消除 ${clearedViolations.length} 项 3D 指令预算超限');
    }

    for (final skillPath in record.beforeUnmanagedPaths) {
      if (!currentUnmanagedPaths.contains(skillPath)) {
        if (isManagedOnlyScan &&
            FileSystemEntity.typeSync(skillPath, followLinks: false) !=
                FileSystemEntityType.notFound) {
          continue;
        }
        resolved.add('已处理独立技能：${p.basename(skillPath)}');
      }
    }

    return resolved;
  }

  bool _allTrackedIssuesCleared({
    required DiffResolutionRecord record,
    required ProfileGitStatus? gitStatus,
    required Set<String> currentDriftIds,
    required Set<String> currentUnmanagedPaths,
    required List<String> currentBudgetViolations,
    required bool isManagedOnlyScan,
  }) {
    final hadGit = record.beforeBehindCount > 0 ||
        record.beforeConflictedFiles.isNotEmpty;
    if (hadGit && (gitStatus?.hasGitConflictOrDivergence ?? true)) {
      return false;
    }
    if (record.beforeDriftIds.any(currentDriftIds.contains)) return false;
    if (isManagedOnlyScan &&
        record.beforeDriftIds.any((id) => id.contains('-extra:'))) {
      return false;
    }
    if (record.beforeUnmanagedPaths.any(currentUnmanagedPaths.contains)) {
      return false;
    }
    if (isManagedOnlyScan &&
        record.beforeUnmanagedPaths.any(
          (path) =>
              FileSystemEntity.typeSync(path, followLinks: false) !=
              FileSystemEntityType.notFound,
        )) {
      return false;
    }
    if (record.beforeBudgetViolations.isNotEmpty &&
        currentBudgetViolations.isNotEmpty) {
      return false;
    }
    return true;
  }

  static bool _stringListsEqual(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _fileChangesEqual(
    List<DiffResolvedFileChange> a,
    List<DiffResolvedFileChange> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].relativePath != b[i].relativePath ||
          a[i].changeKind != b[i].changeKind ||
          a[i].addedLines != b[i].addedLines ||
          a[i].removedLines != b[i].removedLines ||
          a[i].unifiedDiff != b[i].unifiedDiff) {
        return false;
      }
    }
    return true;
  }

  ({String summary, String why}) _buildFallbackSummaryAndWhy({
    required DiffResolutionRecord record,
    required List<String> resolvedFindings,
    required List<DiffResolvedFileChange> fileChanges,
    required bool headChanged,
    required String? afterHeadSha,
  }) {
    final parts = <String>[];
    if (resolvedFindings.isNotEmpty) {
      parts.add(resolvedFindings.first);
    } else if (fileChanges.isNotEmpty) {
      parts.add('变更了 ${fileChanges.length} 个配置套文件');
    } else if (headChanged && afterHeadSha != null) {
      parts.add('HEAD 已更新至 $afterHeadSha');
    } else {
      parts.add('已完成修复校验');
    }

    final summary = parts.join('；');
    final whyBuf = StringBuffer();
    if (record.source == DiffResolutionSource.aiHandoff ||
        record.source == DiffResolutionSource.copiedPrompt) {
      whyBuf.write('智能体未写入详细原因报告，已基于修复前后快照自动对比归因：');
    } else {
      whyBuf.write('自动检测到问题已消除：');
    }

    if (record.beforeBehindCount > 0 ||
        record.beforeConflictedFiles.isNotEmpty) {
      if (fileChanges.isNotEmpty) {
        whyBuf.write('通过合并/变基同步远端与本地提交并保留配置套文件内容变更，消除了分支分叉。');
      } else {
        whyBuf.write('Git 分支已重新对齐（可能已完成变基、合并或重置）。');
      }
    } else if (record.beforeDriftIds.isNotEmpty) {
      if (fileChanges.isNotEmpty) {
        whyBuf.write('已更新配置套源文件（SSOT）并重新同步至各智能体目标目录。');
      } else {
        whyBuf.write('未检测到配置套源文件改动，推断是通过重新执行同步（agent-sync sync）覆盖修复了目标文件漂移。');
      }
    } else if (record.beforeBudgetViolations.isNotEmpty) {
      whyBuf.write('已精简指令或规则文件，使其重新满足 3D 指令预算上限。');
    } else if (fileChanges.isNotEmpty) {
      whyBuf.write('检测到配置套文件发生实质变更。');
    } else {
      whyBuf.write('当前扫描状态已无对应异常。');
    }

    return (summary: summary, why: whyBuf.toString());
  }

  String _truncateDiff(String diff) {
    final bytes = utf8.encode(diff);
    if (bytes.length <= _maxUnifiedDiffBytes) return diff;
    final prefix = utf8.decode(
      bytes.sublist(0, _maxUnifiedDiffBytes),
      allowMalformed: true,
    );
    return '$prefix\n... (diff 已超过 24 KB，已截断显示)';
  }

  void _pruneStaleArtifacts(DateTime now, {required Set<String> activeIds}) {
    final dir = Directory(_resolutionsDirPath);
    if (!dir.existsSync()) return;
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        final id = name.endsWith('.baseline.json')
            ? name.substring(0, name.length - '.baseline.json'.length)
            : (name.endsWith('.json')
                ? name.substring(0, name.length - '.json'.length)
                : null);
        if (id == null) continue;
        final stat = entity.statSync();
        if (!activeIds.contains(id) &&
            now.difference(stat.modified.toUtc()) > _staleArtifactAge) {
          _deleteIfExists(entity.path);
        }
      }
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }

  static String _firstString(
    Map<String, dynamic> map,
    List<String> keys,
  ) {
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return '';
  }

  static void _deleteIfExists(String path) {
    try {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException {
      // Ignore cleanup errors.
    }
  }
}

class _ParsedAiReport {
  const _ParsedAiReport({
    required this.summary,
    required this.why,
    required this.changes,
  });

  final String summary;
  final String why;
  final List<String> changes;
}
