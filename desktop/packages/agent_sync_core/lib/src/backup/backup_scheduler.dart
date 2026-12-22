import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../engine/agent_sync_engine.dart';
import '../env/env_context.dart';
import '../lock/sync_lock.dart';
import '../models/backup_schedule_models.dart';
import '../models/enums.dart';
import 'cron_expression.dart';
import 'git_backup_helper.dart';

/// Scheduled Git backup orchestrator persisted in
/// `<env.appDataDir>/backup_schedule.json`.
///
/// Active ONLY when `config.enabled == true` AND the active profile directory
/// has `.git`, an `origin` remote, and a non-detached `HEAD`.
class BackupScheduler {
  BackupScheduler({
    required this.env,
    required this.engine,
    required this.gitHelper,
    required Future<String?> Function() activeAgentsDirProvider,
    SyncLock Function(String agentsDir)? lockFactory,
    this.configureWakeService,
    DateTime Function()? now,
    Duration maxTimerChunk = const Duration(minutes: 1),
    bool? isWindowsOverride,
  })  : _activeAgentsDirProvider = activeAgentsDirProvider,
        _lockFactory =
            lockFactory ?? ((String dir) => SyncLock(agentsDir: dir)),
        _now = now ?? DateTime.now,
        _maxTimerChunk = maxTimerChunk,
        _isWindows = isWindowsOverride ?? Platform.isWindows;

  final EnvContext env;
  final AgentSyncEngine engine;
  final GitBackupHelper gitHelper;
  final Future<String?> Function() _activeAgentsDirProvider;
  final SyncLock Function(String agentsDir) _lockFactory;
  final DateTime Function() _now;
  final Future<void> Function(BackupScheduleConfig)? configureWakeService;
  final Duration _maxTimerChunk;
  final bool _isWindows;

  final StreamController<BackupScheduleState> _stateController =
      StreamController<BackupScheduleState>.broadcast();
  final StreamController<BackupScheduleEvent> _eventsController =
      StreamController<BackupScheduleEvent>.broadcast();

  Timer? _timer;
  BackupScheduleState? _currentState;
  bool _running = false;
  bool _isExecuting = false;
  bool _disposed = false;
  int _configEpoch = 0;
  int _refreshGeneration = 0;

  static const BackupScheduleRunResult _disposedRunResult =
      BackupScheduleRunResult(
    executed: false,
    wasNoOp: true,
    skippedLocked: false,
    skippedClean: false,
    status: BackupStatus.aborted,
    errorMessage: 'BackupScheduler has been disposed.',
  );

  String get scheduleFilePath => p.join(env.appDataDir, 'backup_schedule.json');

  Stream<BackupScheduleState> get stateStream => _stateController.stream;
  Stream<BackupScheduleEvent> get events => _eventsController.stream;
  BackupScheduleState? get currentState => _currentState;
  bool get isTimerArmed => _timer != null;

  /// Computes the next scheduled timestamp strictly after [from].
  static DateTime computeNextRun(BackupScheduleConfig config, DateTime from) {
    final cron = CronExpression.fromConfig(config);
    return cron.nextAfter(from);
  }

  /// Loads persisted `<appDataDir>/backup_schedule.json` (or default disabled
  /// config if absent) and evaluates the Git activation gate.
  Future<BackupScheduleState> load() async {
    final epoch = _configEpoch;
    final raw = _readPersistedSync();
    final baseState = raw ??
        const BackupScheduleState(
          config: BackupScheduleConfig(),
          isActive: false,
          inactiveReason: 'Scheduled backup is disabled.',
        );
    final evaluated = await _evaluateActivation(baseState);
    if (_disposed) return evaluated;
    if (epoch != _configEpoch && _currentState != null) {
      return _currentState!;
    }
    _updateState(
      evaluated,
      persist: raw != null &&
          (evaluated.nextRunAt != raw.nextRunAt ||
              evaluated.isActive != raw.isActive),
    );
    return evaluated;
  }

  /// Validates and persists updated schedule configuration, then refreshes the
  /// timer if running.
  Future<BackupScheduleState> updateConfig(BackupScheduleConfig config) async {
    // Validate cron / HH:MM before saving.
    final nextRun = config.enabled ? computeNextRun(config, _now().toLocal()).toUtc() : null;
    final myEpoch = ++_configEpoch;
    BackupScheduleState current;
    if (_currentState != null) {
      current = _currentState!;
    } else {
      try {
        current = await load();
      } on BackupScheduleException {
        current = BackupScheduleState(config: config, isActive: false);
      }
      if (_disposed) {
        return BackupScheduleState(config: config, isActive: false);
      }
      if (myEpoch != _configEpoch && _currentState != null) {
        return _currentState!;
      }
    }
    final updated = current.copyWith(
      config: config,
      nextRunAt: nextRun,
      clearNextRunAt: !config.enabled,
    );
    final evaluated = await _evaluateActivation(updated);
    if (_disposed) return evaluated;
    if (myEpoch != _configEpoch && _currentState != null) {
      return _currentState!;
    }
    // Reconcile launchd before publishing a successful settings change.
    await configureWakeService?.call(config);
    if (_disposed || myEpoch != _configEpoch) return _currentState ?? evaluated;
    _updateState(evaluated, persist: true);
    _emitEvent(
      BackupScheduleEventType.configUpdated,
      'Backup schedule updated (${config.frequency.name}, enabled=${config.enabled}).',
    );
    _armTimerIfEligible(evaluated);
    return evaluated;
  }

  Future<void> start() async {
    if (_disposed) return;
    _running = true;
    final state = await load();
    if (_disposed || !_running) return;
    _armTimerIfEligible(state);
    if (state.config.enabled) await configureWakeService?.call(state.config);
  }

  Future<void> stop() async {
    _running = false;
    _timer?.cancel();
    _timer = null;
  }

  /// Re-evaluates Git readiness (e.g. after profile switch or `git init`) and
  /// re-arms or disarms the periodic timer.
  Future<BackupScheduleState> refreshSchedule() async {
    final generation = ++_refreshGeneration;
    final epoch = _configEpoch;
    var current = _currentState ?? await load();
    while (!_disposed && generation == _refreshGeneration && epoch == _configEpoch) {
      final evaluated = await _evaluateActivation(current);
      if (_disposed || generation != _refreshGeneration || epoch != _configEpoch) {
        break;
      }
      // A backup can advance run history and its deadline during Git inspection.
      // Re-evaluate against that state before publishing the active profile gate.
      if (!identical(current, _currentState)) {
        current = _currentState!;
        continue;
      }
      _updateState(evaluated, persist: true);
      _armTimerIfEligible(evaluated);
      return evaluated;
    }
    return _currentState ?? current;
  }

  /// Executes a backup if `isActive` and `now >= nextRunAt` (or `nextRunAt == null`).
  Future<BackupScheduleRunResult> runIfDue() async {
    final state = _currentState ?? await load();
    if (!state.isActive) {
      return BackupScheduleRunResult(
        executed: false,
        wasNoOp: true,
        skippedLocked: false,
        skippedClean: false,
        status: BackupStatus.aborted,
        errorMessage: state.inactiveReason ?? 'Scheduler is inactive.',
      );
    }

    final currentNow = _now().toUtc();
    final nextRun = state.nextRunAt;
    if (nextRun != null && currentNow.isBefore(nextRun)) {
      return const BackupScheduleRunResult(
        executed: false,
        wasNoOp: true,
        skippedLocked: false,
        skippedClean: false,
        status: BackupStatus.clean,
      );
    }

    return triggerNow(ignoreSkipIfClean: false);
  }

  /// Triggers a scheduled backup run immediately:
  /// 1. Verifies Git + `origin` + non-detached `HEAD`
  /// 2. Acquires `SyncLock(agentsDir)`
  /// 3. Honors `config.skipIfClean` unless [ignoreSkipIfClean] is `true`
  /// 4. Runs `engine.checkAll(agentsDir)` BEFORE `backupPush`
  /// 5. Calls `engine.backupPush(..., acquireLock: false, verifyBefore: false)`
  Future<BackupScheduleRunResult> triggerNow({
    bool ignoreSkipIfClean = false,
  }) async {
    if (_disposed) return _disposedRunResult;
    if (_isExecuting) {
      return const BackupScheduleRunResult(
        executed: false,
        wasNoOp: true,
        skippedLocked: true,
        skippedClean: false,
        status: BackupStatus.aborted,
        errorMessage: 'Backup run already in progress.',
      );
    }
    _isExecuting = true;

    try {
      final baseState = _currentState ?? await load();
      if (_disposed) return _disposedRunResult;

      final agentsDir = await _activeAgentsDirProvider();
      if (_disposed) return _disposedRunResult;

      if (agentsDir == null ||
          agentsDir.trim().isEmpty ||
          !Directory(agentsDir).existsSync()) {
        const msg = 'No active profile directory found.';
        final latest = _latestBase(baseState);
        final nextState = latest.copyWith(
          isActive: false,
          inactiveReason: msg,
          lastRunAt: _now().toUtc(),
          lastStatus: BackupStatus.error,
          lastError: msg,
        );
        _updateState(nextState, persist: true);
        _emitEvent(BackupScheduleEventType.failed, msg, status: BackupStatus.error);
        return const BackupScheduleRunResult(
          executed: false,
          wasNoOp: false,
          skippedLocked: false,
          skippedClean: false,
          status: BackupStatus.error,
          errorMessage: msg,
        );
      }

      final normalizedRunDir = p.normalize(agentsDir);
      Future<bool> isStillActive() async {
        final current = await _activeAgentsDirProvider();
        return current != null && p.normalize(current) == normalizedRunDir;
      }

      final inspection = await gitHelper.inspectRepo(agentsDir);
      if (_disposed) return _disposedRunResult;
      if (!await isStillActive()) {
        await refreshSchedule();
        return const BackupScheduleRunResult(
          executed: false,
          wasNoOp: true,
          skippedLocked: false,
          skippedClean: false,
          status: BackupStatus.aborted,
          errorMessage: 'Active profile changed while backup was starting.',
        );
      }

      if (!inspection.isGitRepo) {
        return _recordNotReady(
          _latestBase(baseState),
          BackupStatus.notGitRepo,
          'Active profile is not a git repository.',
        );
      }
      if (!inspection.hasOriginRemote) {
        return _recordNotReady(
          _latestBase(baseState),
          BackupStatus.noRemote,
          "No 'origin' git remote configured.",
        );
      }
      if (inspection.detachedHead) {
        return _recordNotReady(
          _latestBase(baseState),
          BackupStatus.detachedHead,
          'Active profile is in detached HEAD state.',
        );
      }
      if (inspection.hasConflicts) {
        return _recordNotReady(
          _latestBase(baseState),
          BackupStatus.behindOrDiverged,
          'Unresolved git conflict or in-progress merge/rebase detected; resolve before backing up.',
        );
      }

      _emitEvent(
        BackupScheduleEventType.started,
        'Starting scheduled backup for $agentsDir (${inspection.branch}).',
      );

      final lock = _lockFactory(agentsDir);
      try {
        return await lock.runWithLock(() async {
          if (_disposed) return _disposedRunResult;
          final runAt = _now().toUtc();

          // Re-inspect under lock for clean/unpushed short-circuit.
          final lockedInspect = await gitHelper.inspectRepo(agentsDir);
          if (_disposed) return _disposedRunResult;
          if (!await isStillActive()) {
            unawaited(refreshSchedule());
            return const BackupScheduleRunResult(
              executed: false,
              wasNoOp: true,
              skippedLocked: false,
              skippedClean: false,
              status: BackupStatus.aborted,
              errorMessage: 'Active profile changed during scheduled backup.',
            );
          }

          if (lockedInspect.hasConflicts) {
            return _recordNotReady(
              _latestBase(baseState),
              BackupStatus.behindOrDiverged,
              'Unresolved git conflict or in-progress merge/rebase detected; resolve before backing up.',
            );
          }

          final preCheckLatest = _latestBase(baseState);
          final preCheckNextRun = preCheckLatest.config.enabled
              ? _computeNextRunForPersisted(preCheckLatest.config, runAt)
              : null;

          if (preCheckLatest.config.skipIfClean &&
              !ignoreSkipIfClean &&
              lockedInspect.isClean) {
            final cleanState = preCheckLatest.copyWith(
              isActive: preCheckLatest.config.enabled,
              clearInactiveReason: preCheckLatest.config.enabled,
              lastRunAt: runAt,
              lastSuccessAt: runAt,
              lastStatus: BackupStatus.clean,
              clearLastError: true,
              clearLastPullRebaseHint: true,
              nextRunAt: preCheckNextRun,
              clearNextRunAt: preCheckNextRun == null,
            );
            _updateState(cleanState, persist: true);
            _emitEvent(
              BackupScheduleEventType.skippedClean,
              'Skipped backup: working tree and origin/${lockedInspect.branch} are clean.',
              status: BackupStatus.clean,
            );
            _armTimerIfEligible(cleanState);
            return BackupScheduleRunResult(
              executed: true,
              wasNoOp: true,
              skippedLocked: false,
              skippedClean: true,
              status: BackupStatus.clean,
              branch: lockedInspect.branch,
            );
          }

          // Run full `checkAll` gate before committing/pushing.
          final check = await engine.checkAll(agentsDir: agentsDir);
          if (_disposed) return _disposedRunResult;

          if (!check.passed) {
            final latest = _latestBase(baseState);
            final nextRun = latest.config.enabled
                ? _computeNextRunForPersisted(latest.config, runAt)
                : null;
            final errMsg = check.allViolations.isNotEmpty
                ? check.allViolations.join('\n')
                : 'Pre-backup validation check failed.';
            final failedState = latest.copyWith(
              isActive: latest.config.enabled,
              clearInactiveReason: latest.config.enabled,
              lastRunAt: runAt,
              lastStatus: BackupStatus.checkFailed,
              lastError: errMsg,
              clearLastPullRebaseHint: true,
              nextRunAt: nextRun,
              clearNextRunAt: nextRun == null,
            );
            _updateState(failedState, persist: true);
            _emitEvent(
              BackupScheduleEventType.checkFailed,
              errMsg,
              status: BackupStatus.checkFailed,
            );
            _armTimerIfEligible(failedState);
            return BackupScheduleRunResult(
              executed: true,
              wasNoOp: false,
              skippedLocked: false,
              skippedClean: false,
              status: BackupStatus.checkFailed,
              branch: lockedInspect.branch,
              checkReport: check,
              errorMessage: errMsg,
            );
          }

          final pushConfig = _latestBase(baseState).config;
          final pushRes = await engine.backupPush(
            agentsDir: agentsDir,
            message: pushConfig.commitMessage,
            syncBefore: true,
            verifyBefore: false,
            acquireLock: false,
          );
          if (_disposed) return _disposedRunResult;
          if (!await isStillActive()) {
            unawaited(refreshSchedule());
            return BackupScheduleRunResult(
              executed: true,
              wasNoOp: pushRes.wasNoOp,
              skippedLocked: false,
              skippedClean: false,
              status: pushRes.status,
              commitSha: pushRes.commitSha,
              branch: pushRes.branch ?? lockedInspect.branch,
              checkReport: check,
              backupResult: pushRes,
            );
          }

          final latest = _latestBase(baseState);
          final finishedAt = _now().toUtc();
          final nextAfterPush = latest.config.enabled
              ? _computeNextRunForPersisted(latest.config, finishedAt)
              : null;

          if (pushRes.status == BackupStatus.pushed ||
              pushRes.status == BackupStatus.clean) {
            final okState = latest.copyWith(
              isActive: latest.config.enabled,
              clearInactiveReason: latest.config.enabled,
              lastRunAt: finishedAt,
              lastSuccessAt: finishedAt,
              lastCommitSha: pushRes.commitSha ?? latest.lastCommitSha,
              lastStatus: pushRes.status,
              clearLastError: true,
              clearLastPullRebaseHint: true,
              nextRunAt: nextAfterPush,
              clearNextRunAt: nextAfterPush == null,
            );
            _updateState(okState, persist: true);
            _emitEvent(
              BackupScheduleEventType.completed,
              pushRes.wasNoOp
                  ? 'Backup completed (already up to date).'
                  : 'Backup pushed ${pushRes.commitSha ?? ''} to origin/${pushRes.branch ?? ''}.',
              status: pushRes.status,
              commitSha: pushRes.commitSha,
            );
            _armTimerIfEligible(okState);
            return BackupScheduleRunResult(
              executed: true,
              wasNoOp: pushRes.wasNoOp,
              skippedLocked: false,
              skippedClean: false,
              status: pushRes.status,
              commitSha: pushRes.commitSha,
              branch: pushRes.branch ?? lockedInspect.branch,
              checkReport: check,
              backupResult: pushRes,
            );
          }

          if (pushRes.status == BackupStatus.behindOrDiverged) {
            final branchName =
                pushRes.branch ?? lockedInspect.branch ?? 'main';
            final rebaseHint = pushRes.pullRebaseHint ??
                'git -C "$agentsDir" pull --rebase origin "$branchName"';
            String? snapshot;
            try {
              snapshot = await gitHelper.pushRecoverySnapshot(agentsDir);
            } on Exception {
              snapshot = null;
            }
            if (_disposed) return _disposedRunResult;
            if (!await isStillActive()) {
              unawaited(refreshSchedule());
              return BackupScheduleRunResult(
                executed: true,
                wasNoOp: false,
                skippedLocked: false,
                skippedClean: false,
                status: BackupStatus.behindOrDiverged,
                branch: branchName,
                checkReport: check,
                backupResult: pushRes,
              );
            }
            final current = _latestBase(baseState);
            final divergedError = snapshot != null
                ? '已将本地提交备份到 origin/$snapshot，$branchName 需要合并。'
                : '远端分支 origin/$branchName 已分叉，已安全中止推送。请先变基或转交智能体合并冲突。';
            final divergedState = current.copyWith(
              isActive: current.config.enabled,
              clearInactiveReason: current.config.enabled,
              lastRunAt: finishedAt,
              lastStatus: BackupStatus.behindOrDiverged,
              lastError: divergedError,
              lastPullRebaseHint: rebaseHint,
              nextRunAt: current.config.enabled
                  ? _computeNextRunForPersisted(current.config, finishedAt)
                  : null,
              clearNextRunAt: !current.config.enabled,
            );
            _updateState(divergedState, persist: true);
            _emitEvent(
              BackupScheduleEventType.diverged,
              rebaseHint,
              status: BackupStatus.behindOrDiverged,
            );
            _armTimerIfEligible(divergedState);
            return BackupScheduleRunResult(
              executed: true,
              wasNoOp: false,
              skippedLocked: false,
              skippedClean: false,
              status: BackupStatus.behindOrDiverged,
              branch: branchName,
              checkReport: check,
              backupResult: pushRes,
              errorMessage: divergedState.lastError,
              pullRebaseHint: rebaseHint,
            );
          }

          final retry = latest.config.enabled && pushRes.status == BackupStatus.error
              ? _retryDeadline(finishedAt, nextAfterPush!)
              : nextAfterPush;
          final errState = latest.copyWith(
            isActive: latest.config.enabled,
            clearInactiveReason: latest.config.enabled,
            lastRunAt: finishedAt,
            lastStatus: pushRes.status,
            lastError: pushRes.errorMessage ?? 'Scheduled backup failed.',
            lastPullRebaseHint: pushRes.pullRebaseHint,
            clearLastPullRebaseHint: pushRes.pullRebaseHint == null,
            nextRunAt: retry,
            clearNextRunAt: retry == null,
          );
          _updateState(errState, persist: true);
          _emitEvent(
            BackupScheduleEventType.failed,
            errState.lastError!,
            status: pushRes.status,
          );
          _armTimerIfEligible(errState);
          return BackupScheduleRunResult(
            executed: true,
            wasNoOp: false,
            skippedLocked: false,
            skippedClean: false,
            status: pushRes.status,
            branch: pushRes.branch ?? lockedInspect.branch,
            checkReport: check,
            backupResult: pushRes,
            errorMessage: errState.lastError,
            pullRebaseHint: pushRes.pullRebaseHint,
          );
        });
      } on SyncLockBusyException catch (e) {
        if (_disposed) return _disposedRunResult;
        final latest = _latestBase(baseState);
        final runAt = _now().toUtc();
        final nextRun = latest.config.enabled
            ? _retryDeadline(runAt, _computeNextRunForPersisted(latest.config, runAt))
            : null;
        final lockedState = latest.copyWith(
          lastRunAt: runAt,
          nextRunAt: nextRun,
          clearNextRunAt: nextRun == null,
        );
        _updateState(lockedState, persist: true);
        _emitEvent(
          BackupScheduleEventType.skippedLocked,
          e.toString(),
          status: BackupStatus.aborted,
        );
        _armTimerIfEligible(lockedState);
        return BackupScheduleRunResult(
          executed: false,
          wasNoOp: true,
          skippedLocked: true,
          skippedClean: false,
          status: BackupStatus.aborted,
          errorMessage: e.toString(),
        );
      } on Exception catch (err) {
        if (_disposed) return _disposedRunResult;
        final current = _latestBase(baseState);
        final now = _now().toUtc();
        final next = current.config.enabled
            ? _retryDeadline(now, _computeNextRunForPersisted(current.config, now))
            : null;
        final failed = current.copyWith(
          lastRunAt: now,
          lastStatus: BackupStatus.error,
          lastError: err.toString(),
          nextRunAt: next,
          clearNextRunAt: next == null,
        );
        _updateState(failed, persist: true);
        _emitEvent(BackupScheduleEventType.failed, err.toString(), status: BackupStatus.error);
        _armTimerIfEligible(failed);
        return BackupScheduleRunResult(executed: true, wasNoOp: false,
            skippedLocked: false, skippedClean: false, status: BackupStatus.error,
            errorMessage: err.toString());
      }
    } finally {
      _isExecuting = false;
    }
  }

  Future<BackupScheduleState?> clearFailureAfterManualSuccess({
    String? commitSha,
  }) async {
    if (_disposed || _currentState == null) return _currentState;
    final current = _currentState!;
    if (current.lastStatus != null &&
        current.lastStatus != BackupStatus.pushed &&
        current.lastStatus != BackupStatus.clean) {
      final updated = current.copyWith(
        lastSuccessAt: _now().toUtc(),
        lastCommitSha: commitSha ?? current.lastCommitSha,
        lastStatus: BackupStatus.pushed,
        clearLastError: true,
        clearLastPullRebaseHint: true,
      );
      _updateState(updated, persist: true);
      return updated;
    }
    return current;
  }

  Future<void> dispose() async {
    _disposed = true;
    await stop();
    await _stateController.close();
    await _eventsController.close();
  }

  Future<BackupScheduleState> _evaluateActivation(
    BackupScheduleState base,
  ) async {
    if (!base.config.enabled) {
      return base.copyWith(
        isActive: false,
        inactiveReason: 'Scheduled backup is disabled.',
        clearNextRunAt: true,
      );
    }

    final agentsDir = await _activeAgentsDirProvider();
    if (agentsDir == null ||
        agentsDir.trim().isEmpty ||
        !Directory(agentsDir).existsSync()) {
      return base.copyWith(
        isActive: false,
        inactiveReason: 'Active profile directory does not exist.',
        clearNextRunAt: true,
      );
    }

    final checkDiverged = base.lastStatus == BackupStatus.behindOrDiverged;
    final inspection = await gitHelper.inspectRepo(
      agentsDir,
      fetchRemote: checkDiverged,
    );
    if (!inspection.isGitRepo) {
      return base.copyWith(
        isActive: false,
        inactiveReason: 'Active profile is not a git repository.',
        clearNextRunAt: true,
      );
    }
    if (!inspection.hasOriginRemote) {
      return base.copyWith(
        isActive: false,
        inactiveReason: "No 'origin' git remote configured.",
        clearNextRunAt: true,
      );
    }
    if (inspection.detachedHead) {
      return base.copyWith(
        isActive: false,
        inactiveReason: 'Active profile is in detached HEAD state.',
        clearNextRunAt: true,
      );
    }
    if (inspection.hasConflicts) {
      return base.copyWith(
        isActive: false,
        inactiveReason:
            'Unresolved git conflict or in-progress merge/rebase detected.',
        clearNextRunAt: true,
      );
    }

    final isLocalConflictError = checkDiverged &&
        base.lastPullRebaseHint == null &&
        (base.lastError?.contains('conflict') == true ||
            base.lastError?.contains('merge/rebase') == true);
    final clearDiverged = isLocalConflictError ||
        (checkDiverged &&
            inspection.fetchError == null &&
            !inspection.isDiverged);
    final nextRun = base.nextRunAt ??
        _computeNextRunForPersisted(base.config, _now().toUtc());
    return base.copyWith(
      isActive: true,
      clearInactiveReason: true,
      nextRunAt: nextRun,
      clearLastStatus: clearDiverged,
      clearLastError: clearDiverged,
      clearLastPullRebaseHint: clearDiverged,
    );
  }

  DateTime _retryDeadline(DateTime from, DateTime regular) {
    final retry = from.add(const Duration(minutes: 15));
    return retry.isBefore(regular) ? retry : regular;
  }

  DateTime _computeNextRunForPersisted(
    BackupScheduleConfig config,
    DateTime from,
  ) {
    try {
      return computeNextRun(config, from.toLocal()).toUtc();
    } on FormatException catch (e) {
      throw BackupScheduleException(
        'Invalid schedule configuration in $scheduleFilePath: ${e.message}',
      );
    }
  }

  BackupScheduleRunResult _recordNotReady(
    BackupScheduleState baseState,
    BackupStatus status,
    String reason,
  ) {
    final nextState = baseState.copyWith(
      isActive: false,
      inactiveReason: reason,
      lastRunAt: _now().toUtc(),
      lastStatus: status,
      lastError: reason,
      clearNextRunAt: true,
    );
    _updateState(nextState, persist: true);
    _emitEvent(BackupScheduleEventType.failed, reason, status: status);
    return BackupScheduleRunResult(
      executed: false,
      wasNoOp: false,
      skippedLocked: false,
      skippedClean: false,
      status: status,
      errorMessage: reason,
    );
  }

  BackupScheduleState _latestBase(BackupScheduleState fallback) =>
      _currentState ?? fallback;

  void _armTimerIfEligible(BackupScheduleState state) {
    if (_running && !_disposed && state.config.enabled && state.isActive) {
      _armTimer(state);
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _armTimer(BackupScheduleState state) {
    _timer?.cancel();
    _timer = null;
    if (!_running ||
        _disposed ||
        !state.config.enabled ||
        !state.isActive ||
        state.nextRunAt == null) {
      return;
    }

    final deadline = state.nextRunAt!;
    final offset = deadline.toLocal().timeZoneOffset;
    final remaining = deadline.difference(_now());
    final delay = remaining <= Duration.zero
        ? Duration.zero
        : (remaining < _maxTimerChunk ? remaining : _maxTimerChunk);

    _timer = Timer(delay, () async {
      if (!_running || _disposed) return;
      if (offset != deadline.toLocal().timeZoneOffset) {
        await load();
      }
      await runIfDue();
      if (_running && !_disposed && _currentState != null) {
        _armTimerIfEligible(_currentState!);
      }
    });
  }

  void _updateState(BackupScheduleState state, {required bool persist}) {
    if (_disposed) return;
    _currentState = state;
    if (persist) {
      _writePersistedSync(state);
    }
    if (!_stateController.isClosed) {
      _stateController.add(state);
    }
  }

  void _emitEvent(
    BackupScheduleEventType type,
    String message, {
    BackupStatus? status,
    String? commitSha,
  }) {
    if (_disposed || _eventsController.isClosed) return;
    _eventsController.add(
      BackupScheduleEvent(
        type: type,
        timestamp: _now().toUtc(),
        message: message,
        status: status,
        commitSha: commitSha,
      ),
    );
  }

  BackupScheduleState? _readPersistedSync() {
    final file = File(scheduleFilePath);
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<String, dynamic>) {
        throw BackupScheduleException(
          'Invalid JSON object in $scheduleFilePath',
        );
      }
      var state = BackupScheduleState.fromJson(decoded);
      if (state.config.enabled) {
        try {
          CronExpression.fromConfig(state.config);
          final next = state.nextRunAt;
          if (next != null) {
            final savedOffset = decoded['calendarOffsetMinutes'];
            final offsetChanged = savedOffset is int &&
                savedOffset != next.toLocal().timeZoneOffset.inMinutes;
            if (savedOffset == null || (next.isAfter(_now()) && offsetChanged)) {
              final nextDeadline = state.config.frequency == BackupFrequency.hourly
                  ? (next.isAfter(_now())
                      ? computeNextRun(state.config, _now().toLocal()).toUtc()
                      : next)
                  : () {
                      final wallTime = next.add(
                        Duration(minutes: savedOffset is int ? savedOffset : 0),
                      );
                      return DateTime(
                        wallTime.year,
                        wallTime.month,
                        wallTime.day,
                        wallTime.hour,
                        wallTime.minute,
                        wallTime.second,
                        wallTime.millisecond,
                        wallTime.microsecond,
                      ).toUtc();
                    }();
              state = state.copyWith(nextRunAt: nextDeadline);
              _writePersistedSync(state);
            }
          }
        } on FormatException catch (e) {
          throw BackupScheduleException(
            'Invalid schedule configuration in $scheduleFilePath: ${e.message}',
          );
        }
      }
      return state;
    } on FormatException catch (e) {
      throw BackupScheduleException(
        'Corrupt JSON in $scheduleFilePath: ${e.message}',
      );
    } on TypeError catch (e) {
      throw BackupScheduleException(
        'Invalid field types in $scheduleFilePath: $e',
      );
    }
  }

  void _writePersistedSync(BackupScheduleState state) {
    final parent = Directory(p.dirname(scheduleFilePath));
    if (!parent.existsSync()) {
      parent.createSync(recursive: true);
    }
    final encoded =
        '${const JsonEncoder.withIndent('  ').convert({
          ...state.toJson(),
          'calendarOffsetMinutes': state.nextRunAt?.toLocal().timeZoneOffset.inMinutes,
        })}\n';
    final tmpPath =
        '$scheduleFilePath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}';
    final tmpFile = File(tmpPath);
    try {
      tmpFile.writeAsStringSync(encoded, flush: true);
      try {
        tmpFile.renameSync(scheduleFilePath);
      } on FileSystemException {
        if (_isWindows && File(scheduleFilePath).existsSync()) {
          File(scheduleFilePath).writeAsStringSync(encoded, flush: true);
        } else {
          rethrow;
        }
      }
    } finally {
      if (tmpFile.existsSync()) {
        try {
          tmpFile.deleteSync();
        } on FileSystemException {
          // Best-effort cleanup.
        }
      }
    }
  }
}
