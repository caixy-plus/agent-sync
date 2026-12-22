import '../models/engine_models.dart';
import '../models/enums.dart';

/// Parses `lib/backup.sh` dry-run and push outputs into [BackupPreview] and
/// [BackupResult], including silent pre-backup validator exit-1 failures.
class BackupOutputParser {
  const BackupOutputParser();

  // Older engines discarded validator output and only returned a failure code.
  static bool _validationFailed(EngineResult result, String raw) =>
      !result.isSuccess &&
      (raw.isEmpty || raw.contains('ERROR: pre-backup validation failed'));

  static final RegExp _cleanPattern = RegExp(
    r'OK\s+[—-]\s+(.+?)\s+\(([^)]+)\)\s+is clean and up to date with origin/',
  );
  static final RegExp _pendingHeaderPattern = RegExp(
    r'^===\s+Pending Backup\s+\((.+?)\s+on\s+([^)]+)\)\s+===$',
  );
  static final RegExp _pushedPattern = RegExp(
    r'OK\s+[—-]\s+backed up\s+([0-9a-fA-F]+)\s+to\s+origin/(\S+?)\.?(?:\s|$)',
  );
  static final RegExp _divergedPattern = RegExp(
    r'ERROR:\s+local\s+(\S+)\s+is behind origin/\S+\s+by\s+(\d+)\s+commit\(s\)\s+\(ahead=(\d+)\)',
  );

  BackupPreview parseDryRun(
    EngineResult result, {
    String? originUrl,
  }) {
    final raw = result.combinedOutput;
    final lines = raw.replaceAll('\r', '').split('\n');

    if (result.cancelled) {
      return BackupPreview(
        status: BackupStatus.aborted,
        isGitRepo: true,
        hasOriginRemote: originUrl != null && originUrl.isNotEmpty,
        detachedHead: false,
        originUrl: originUrl,
        uncommittedFiles: const <String>[],
        unpushedCommits: const <String>[],
        isClean: false,
        rawOutput: raw,
        errorMessage: 'Backup dry-run cancelled.',
      );
    }

    if (result.timedOut) {
      return BackupPreview(
        status: BackupStatus.error,
        isGitRepo: true,
        hasOriginRemote: originUrl != null && originUrl.isNotEmpty,
        detachedHead: false,
        originUrl: originUrl,
        uncommittedFiles: const <String>[],
        unpushedCommits: const <String>[],
        isClean: false,
        rawOutput: raw,
        errorMessage: 'Backup dry-run timed out.',
      );
    }

    if (raw.contains('config directory not found:')) {
      return BackupPreview(
        status: BackupStatus.error,
        isGitRepo: false,
        hasOriginRemote: false,
        detachedHead: false,
        uncommittedFiles: const <String>[],
        unpushedCommits: const <String>[],
        isClean: false,
        rawOutput: raw,
        originUrl: originUrl,
        errorMessage: _firstErrorLine(lines) ?? 'Config directory not found.',
      );
    }

    if (raw.contains('is not a git repository.')) {
      return BackupPreview(
        status: BackupStatus.notGitRepo,
        isGitRepo: false,
        hasOriginRemote: false,
        detachedHead: false,
        uncommittedFiles: const <String>[],
        unpushedCommits: const <String>[],
        isClean: false,
        rawOutput: raw,
        originUrl: originUrl,
        errorMessage: _firstErrorLine(lines) ?? 'Not a git repository.',
      );
    }

    if (raw.contains("no 'origin' git remote configured")) {
      return BackupPreview(
        status: BackupStatus.noRemote,
        isGitRepo: true,
        hasOriginRemote: false,
        detachedHead: false,
        uncommittedFiles: const <String>[],
        unpushedCommits: const <String>[],
        isClean: false,
        rawOutput: raw,
        originUrl: originUrl,
        errorMessage:
            _firstErrorLine(lines) ?? "No 'origin' git remote configured.",
      );
    }

    if (raw.contains('detached HEAD in ')) {
      return BackupPreview(
        status: BackupStatus.detachedHead,
        isGitRepo: true,
        hasOriginRemote: true,
        detachedHead: true,
        uncommittedFiles: const <String>[],
        unpushedCommits: const <String>[],
        isClean: false,
        rawOutput: raw,
        originUrl: originUrl,
        errorMessage: _firstErrorLine(lines) ?? 'Detached HEAD state.',
      );
    }

    final cleanMatch = _cleanPattern.firstMatch(raw);
    if (cleanMatch != null && result.isSuccess) {
      return BackupPreview(
        status: BackupStatus.clean,
        isGitRepo: true,
        hasOriginRemote: true,
        detachedHead: false,
        branch: cleanMatch.group(2)?.trim(),
        originUrl: originUrl,
        uncommittedFiles: const <String>[],
        unpushedCommits: const <String>[],
        isClean: true,
        rawOutput: raw,
      );
    }

    if (raw.contains('=== Pending Backup')) {
      String? branch;
      final uncommitted = <String>[];
      final unpushed = <String>[];
      var section = '';

      for (final rawLine in lines) {
        final line = rawLine.trimRight();
        final headerMatch = _pendingHeaderPattern.firstMatch(line.trim());
        if (headerMatch != null) {
          branch = headerMatch.group(2)?.trim();
          continue;
        }
        if (line.trim() == '-- Uncommitted changes:') {
          section = 'uncommitted';
          continue;
        }
        if (line.trim() == '-- Unpushed commits:') {
          section = 'unpushed';
          continue;
        }
        if (line.trim().startsWith('Dry run complete')) {
          section = '';
          continue;
        }
        if (line.trim().isEmpty) continue;
        if (section == 'uncommitted') {
          uncommitted.add(line);
        } else if (section == 'unpushed') {
          unpushed.add(line);
        }
      }

      return BackupPreview(
        status: BackupStatus.pendingChanges,
        isGitRepo: true,
        hasOriginRemote: true,
        detachedHead: false,
        branch: branch,
        originUrl: originUrl,
        uncommittedFiles: List<String>.unmodifiable(uncommitted),
        unpushedCommits: List<String>.unmodifiable(unpushed),
        isClean: false,
        rawOutput: raw,
      );
    }

    if (_validationFailed(result, raw)) {
      return BackupPreview(
        status: BackupStatus.checkFailed,
        isGitRepo: true,
        hasOriginRemote: true,
        detachedHead: false,
        originUrl: originUrl,
        uncommittedFiles: const <String>[],
        unpushedCommits: const <String>[],
        isClean: false,
        rawOutput: raw,
        errorMessage: raw.isEmpty
            ? 'Pre-backup validation check failed silently; run checkAll() for violation details.'
            : raw,
      );
    }

    return BackupPreview(
      status: BackupStatus.error,
      isGitRepo: true,
      hasOriginRemote: originUrl != null && originUrl.isNotEmpty,
      detachedHead: false,
      originUrl: originUrl,
      uncommittedFiles: const <String>[],
      unpushedCommits: const <String>[],
      isClean: false,
      rawOutput: raw,
      errorMessage:
          _firstErrorLine(lines) ?? (raw.isEmpty ? 'Backup dry-run failed.' : raw),
    );
  }

  BackupResult parsePush(EngineResult result) {
    final raw = result.combinedOutput;
    final lines = raw.replaceAll('\r', '').split('\n');

    if (result.cancelled) {
      return BackupResult(
        status: BackupStatus.aborted,
        success: false,
        wasNoOp: false,
        isDiverged: false,
        aheadCount: 0,
        behindCount: 0,
        errorMessage: 'Backup cancelled.',
        rawResult: result,
      );
    }

    if (result.timedOut) {
      return BackupResult(
        status: BackupStatus.error,
        success: false,
        wasNoOp: false,
        isDiverged: false,
        aheadCount: 0,
        behindCount: 0,
        errorMessage: 'Backup command timed out.',
        rawResult: result,
      );
    }

    final pushedMatch = _pushedPattern.firstMatch(raw);
    if (pushedMatch != null && result.isSuccess) {
      return BackupResult(
        status: BackupStatus.pushed,
        success: true,
        commitSha: pushedMatch.group(1)?.trim(),
        branch: pushedMatch.group(2)?.trim(),
        wasNoOp: false,
        isDiverged: false,
        aheadCount: 0,
        behindCount: 0,
        rawResult: result,
      );
    }

    final cleanMatch = _cleanPattern.firstMatch(raw);
    if (cleanMatch != null && result.isSuccess) {
      return BackupResult(
        status: BackupStatus.clean,
        success: true,
        branch: cleanMatch.group(2)?.trim(),
        wasNoOp: true,
        isDiverged: false,
        aheadCount: 0,
        behindCount: 0,
        rawResult: result,
      );
    }

    final divergedMatch = _divergedPattern.firstMatch(raw);
    if (divergedMatch != null) {
      final branch = divergedMatch.group(1)!;
      final behind = int.tryParse(divergedMatch.group(2)!) ?? 0;
      final ahead = int.tryParse(divergedMatch.group(3)!) ?? 0;
      String? hint;
      for (final line in lines) {
        if (line.contains('pull --rebase')) {
          hint = line.trim();
          break;
        }
      }
      return BackupResult(
        status: BackupStatus.behindOrDiverged,
        success: false,
        branch: branch,
        wasNoOp: false,
        isDiverged: true,
        aheadCount: ahead,
        behindCount: behind,
        errorMessage: divergedMatch.group(0),
        pullRebaseHint: hint,
        rawResult: result,
      );
    }

    if (raw.contains('is not a git repository.')) {
      return BackupResult(
        status: BackupStatus.notGitRepo,
        success: false,
        wasNoOp: false,
        isDiverged: false,
        aheadCount: 0,
        behindCount: 0,
        errorMessage: _firstErrorLine(lines) ?? 'Not a git repository.',
        rawResult: result,
      );
    }

    if (raw.contains("no 'origin' git remote configured")) {
      return BackupResult(
        status: BackupStatus.noRemote,
        success: false,
        wasNoOp: false,
        isDiverged: false,
        aheadCount: 0,
        behindCount: 0,
        errorMessage:
            _firstErrorLine(lines) ?? "No 'origin' git remote configured.",
        rawResult: result,
      );
    }

    if (raw.contains('detached HEAD in ')) {
      return BackupResult(
        status: BackupStatus.detachedHead,
        success: false,
        wasNoOp: false,
        isDiverged: false,
        aheadCount: 0,
        behindCount: 0,
        errorMessage: _firstErrorLine(lines) ?? 'Detached HEAD state.',
        rawResult: result,
      );
    }

    if (raw.contains('non-interactive stdin without -y') ||
        raw.trim() == 'Aborted.') {
      return BackupResult(
        status: BackupStatus.aborted,
        success: false,
        wasNoOp: false,
        isDiverged: false,
        aheadCount: 0,
        behindCount: 0,
        errorMessage: _firstErrorLine(lines) ?? 'Backup aborted.',
        rawResult: result,
      );
    }

    if (_validationFailed(result, raw)) {
      return BackupResult(
        status: BackupStatus.checkFailed,
        success: false,
        wasNoOp: false,
        isDiverged: false,
        aheadCount: 0,
        behindCount: 0,
        errorMessage: raw.isEmpty
            ? 'Pre-backup sync or validation check failed silently; run checkAll() for violation details.'
            : raw,
        rawResult: result,
      );
    }

    return BackupResult(
      status: BackupStatus.error,
      success: false,
      wasNoOp: false,
      isDiverged: false,
      aheadCount: 0,
      behindCount: 0,
      errorMessage:
          _firstErrorLine(lines) ?? (raw.isEmpty ? 'Backup failed.' : raw),
      rawResult: result,
    );
  }

  static String? _firstErrorLine(List<String> lines) {
    for (final line in lines) {
      final t = line.trim();
      if (t.startsWith('ERROR:')) return t;
    }
    for (final line in lines) {
      final t = line.trim();
      if (t.isNotEmpty) return t;
    }
    return null;
  }
}
