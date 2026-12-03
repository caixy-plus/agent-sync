import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import '../logs/app_log_service.dart';

typedef WatcherEventStreamFactory = Stream<WatchEvent> Function(
  String directoryPath,
);

enum WatchActivityKind {
  started,
  stopped,
  changeDetected,
  skillDirectoryChanged,
  syncCompleted,
  syncFailed,
  syncSkippedLocked,
  error,
}

class WatchActivity {
  const WatchActivity({
    required this.kind,
    required this.timestamp,
    this.path,
    this.message,
  });

  final WatchActivityKind kind;
  final DateTime timestamp;
  final String? path;
  final String? message;
}

/// Watches `<agentsDir>` and agent target rule/skill/plugin directories using
/// `package:watcher`, with 500ms debounce, 1s post-sync cooldown, ignore filters,
/// and [SyncLock] coordination.
///
/// Never invokes `--adopt` when target skill directories change; instead emits
/// [WatchActivityKind.skillDirectoryChanged] notifications for read-only review.
class DirectoryWatcherService {
  DirectoryWatcherService({
    required this.env,
    required this.engine,
    this.logService,
    this.legacyWatcherLoaded,
    WatcherEventStreamFactory? watcherFactory,
    Duration debounceDuration = const Duration(milliseconds: 500),
    this.cooldownDuration = const Duration(seconds: 1),
    DateTime Function()? now,
    SyncLock Function(String agentsDir)? lockFactory,
  })  : _watcherFactory =
            watcherFactory ?? ((String dir) => DirectoryWatcher(dir).events),
        _debounceDuration = debounceDuration,
        _now = now ?? DateTime.now,
        _lockFactory = lockFactory ??
            ((String dir) => SyncLock(
                  agentsDir: dir,
                  maxAttempts: 1,
                  retryDelay: Duration.zero,
                ));

  final EnvContext env;
  final AgentSyncEngine engine;
  final AppLogService? logService;
  final Future<bool> Function()? legacyWatcherLoaded;
  final WatcherEventStreamFactory _watcherFactory;
  Duration _debounceDuration;
  final Duration cooldownDuration;
  final DateTime Function() _now;
  final SyncLock Function(String agentsDir) _lockFactory;

  final List<StreamSubscription<WatchEvent>> _subscriptions =
      <StreamSubscription<WatchEvent>>[];
  final StreamController<WatchActivity> _activityController =
      StreamController<WatchActivity>.broadcast();

  String? _agentsDir;
  Timer? _debounceTimer;
  String? _pendingTriggerPath;
  bool _isRunning = false;
  bool _isSyncing = false;
  bool _disposed = false;
  Future<void>? _activeSyncFuture;
  CancellationToken? _activeSyncCancelToken;
  DateTime? _cooldownUntil;
  DateTime? _lastSkillNotifyAt;

  String? get activeAgentsDir => _agentsDir;
  Duration get debounceDuration => _debounceDuration;
  bool get isRunning => _isRunning;
  bool get isSyncing => _isSyncing;
  Stream<WatchActivity> get activities => _activityController.stream;

  void updateDebounceDuration(Duration next) {
    _debounceDuration = next.isNegative ? Duration.zero : next;
    final hadActiveTimer = _debounceTimer?.isActive ?? false;
    final pendingPath = _pendingTriggerPath;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (hadActiveTimer && pendingPath != null && _isRunning && !_disposed) {
      _scheduleDebounce(pendingPath);
    } else {
      _pendingTriggerPath = null;
    }
  }

  /// Returns `true` for internal/ephemeral paths matching
  /// `hooks/agents-md-hook.sh:371` (`is_sync_trigger_path`).
  static bool shouldIgnorePath(String path) {
    final segments = p.split(path);
    for (final seg in segments) {
      if (seg == '.generated' ||
          seg == '.git' ||
          seg == 'sync.lock' ||
          seg.contains('.bak-') ||
          seg.contains('.conflict-')) {
        return true;
      }
    }
    final base = p.basename(path);
    if (base == '.DS_Store' ||
        base == 'sync.log' ||
        base == 'sync-launchd.log') {
      return true;
    }
    return false;
  }

  Future<void> start({required String agentsDir}) async {
    if (_disposed) return;
    await stop();

    if (await legacyWatcherLoaded?.call() == true) {
      _log(LogLevel.info, LogCategory.watch, '旧版后台任务正在监听，已暂停桌面端自动同步');
      return;
    }
    if (_disposed) return;
    final normalized = p.normalize(agentsDir);
    _agentsDir = normalized;

    final skillTargetDirs = _skillTargetDirs()
        .map(p.normalize)
        .toSet();
    final watchDirs = <String>{
      normalized,
      p.join(env.homeDir, '.gemini', 'config', 'rules'),
      p.join(env.homeDir, '.claude', 'rules'),
      p.join(env.homeDir, '.cursor', 'rules'),
      p.join(env.homeDir, '.config', 'opencode', 'plugins'),
      ...skillTargetDirs,
    };

    for (final dirPath in watchDirs) {
      if (!Directory(dirPath).existsSync()) {
        continue;
      }
      final isSkillTarget = skillTargetDirs.contains(p.normalize(dirPath));
      try {
        final sub = _watcherFactory(dirPath).listen(
          (WatchEvent event) => _handleWatchEvent(
            event,
            isSkillTargetDir: isSkillTarget,
          ),
          onError: (Object err, StackTrace st) {
            _log(
              LogLevel.warn,
              LogCategory.watch,
              'Watcher error on $dirPath: $err',
            );
            _emit(
              WatchActivityKind.error,
              path: dirPath,
              message: err.toString(),
            );
          },
          cancelOnError: false,
        );
        _subscriptions.add(sub);
      } on FileSystemException catch (err) {
        _log(
          LogLevel.warn,
          LogCategory.watch,
          'Skipped unreadable watch dir $dirPath: ${err.message}',
        );
      }
    }

    _isRunning = true;
    _log(
      LogLevel.info,
      LogCategory.watch,
      'Started watching $normalized (${_subscriptions.length} directories)',
    );
    _emit(WatchActivityKind.started, path: normalized);
  }

  Future<void> updateAgentsDir(String newAgentsDir) async {
    if (_disposed) return;
    await start(agentsDir: newAgentsDir);
  }

  Future<void> stop() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _pendingTriggerPath = null;
    final wasRunning = _isRunning;
    _isRunning = false;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    _activeSyncCancelToken?.cancel();
    final inFlight = _activeSyncFuture;
    if (inFlight != null) {
      await inFlight;
    }
    if (wasRunning) {
      _log(LogLevel.info, LogCategory.watch, 'Stopped directory watcher');
      _emit(WatchActivityKind.stopped, path: _agentsDir);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await stop();
    await _activityController.close();
  }

  void _handleWatchEvent(
    WatchEvent event, {
    required bool isSkillTargetDir,
  }) {
    if (_disposed || !_isRunning) return;
    if (shouldIgnorePath(event.path)) return;

    final currentNow = _now();
    if (_isSyncing) return;
    if (_cooldownUntil != null && currentNow.isBefore(_cooldownUntil!)) {
      return;
    }

    if (isSkillTargetDir) {
      // Never auto-adopt target skills; notify UI for read-only inspection only.
      if (_lastSkillNotifyAt != null &&
          currentNow.difference(_lastSkillNotifyAt!) < cooldownDuration) {
        return;
      }
      _lastSkillNotifyAt = currentNow;
      _log(
        LogLevel.info,
        LogCategory.watch,
        'Detected target skill directory change (read-only notice): ${event.path}',
      );
      _emit(WatchActivityKind.skillDirectoryChanged, path: event.path);
      return;
    }

    _emit(WatchActivityKind.changeDetected, path: event.path);
    _scheduleDebounce(event.path);
  }

  void _scheduleDebounce(String triggerPath) {
    _debounceTimer?.cancel();
    _pendingTriggerPath = triggerPath;
    _debounceTimer = Timer(_debounceDuration, () {
      final path = _pendingTriggerPath ?? triggerPath;
      _debounceTimer = null;
      _pendingTriggerPath = null;
      _triggerSync(path);
    });
  }

  Future<void> _triggerSync(String triggerPath) {
    final activeDir = _agentsDir;
    if (_disposed || !_isRunning || activeDir == null) {
      return Future<void>.value();
    }
    if (_isSyncing || _activeSyncFuture != null) {
      return _activeSyncFuture ?? Future<void>.value();
    }

    final future = _runSync(triggerPath, activeDir);
    _activeSyncFuture = future;
    return future;
  }

  Future<void> _runSync(String triggerPath, String activeDir) async {
    final cancelToken = CancellationToken();
    _activeSyncCancelToken = cancelToken;
    final lock = _lockFactory(activeDir);
    var lockAcquired = false;

    try {
      lockAcquired = await lock.acquire();
      if (!lockAcquired) {
        _log(
          LogLevel.warn,
          LogCategory.watch,
          'Skipped auto-sync: lock busy at ${lock.lockPath}',
        );
        _emit(
          WatchActivityKind.syncSkippedLocked,
          path: triggerPath,
          message: 'Sync lock busy',
        );
        return;
      }

      if (_disposed || !_isRunning || cancelToken.isCancelled) {
        return;
      }

      _isSyncing = true;
      // Pass `acquireLock: false` because this watcher already holds `lock`
      // and must not self-deadlock inside `CliEngineAdapter.sync()`.
      final result = await engine.sync(
        agentsDir: activeDir,
        scope: SyncScope.all,
        quiet: true,
        acquireLock: false,
        cancelToken: cancelToken,
      );
      if (_disposed || !_isRunning) {
        return;
      }
      if (result.isSuccess) {
        _log(
          LogLevel.info,
          LogCategory.sync,
          'Auto-sync completed (trigger: ${p.basename(triggerPath)})',
        );
        _emit(WatchActivityKind.syncCompleted, path: triggerPath);
      } else {
        _log(
          LogLevel.error,
          LogCategory.sync,
          'Auto-sync failed (rc=${result.exitCode}): ${result.combinedOutput}',
          exitCode: result.exitCode,
        );
        _emit(
          WatchActivityKind.syncFailed,
          path: triggerPath,
          message: result.combinedOutput,
        );
      }
    } catch (err) {
      _log(
        LogLevel.error,
        LogCategory.sync,
        'Auto-sync threw exception: $err',
      );
      _emit(
        WatchActivityKind.syncFailed,
        path: triggerPath,
        message: err.toString(),
      );
    } finally {
      _isSyncing = false;
      _cooldownUntil = _now().add(cooldownDuration);
      if (lockAcquired) {
        await lock.release();
      }
      if (identical(_activeSyncCancelToken, cancelToken)) {
        _activeSyncCancelToken = null;
      }
      _activeSyncFuture = null;
    }
  }

  List<String> _skillTargetDirs() {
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

  void _log(
    LogLevel level,
    LogCategory category,
    String message, {
    int? exitCode,
  }) {
    logService?.log(
      level,
      category,
      message,
      source: 'watcher',
      exitCode: exitCode,
    );
  }

  void _emit(
    WatchActivityKind kind, {
    String? path,
    String? message,
  }) {
    if (!_disposed && !_activityController.isClosed) {
      _activityController.add(
        WatchActivity(
          kind: kind,
          timestamp: _now(),
          path: path,
          message: message,
        ),
      );
    }
  }
}
