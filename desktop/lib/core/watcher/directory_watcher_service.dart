import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import '../logs/app_log_service.dart';
import 'skill_directory_change.dart';

typedef WatcherEventStreamFactory =
    Stream<WatchEvent> Function(String directoryPath);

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
    this.skillChanges = const [],
  });

  final WatchActivityKind kind;
  final DateTime timestamp;
  final String? path;
  final String? message;
  final List<SkillDirectoryChange> skillChanges;
}

/// Watches `<agentsDir>` and agent target rule/skill/plugin directories using
/// `package:watcher`, with 500ms debounce, 1s post-sync cooldown, ignore filters,
/// and [SyncLock] coordination.
///
/// Reports changes to local skills for review without modifying their files.
class DirectoryWatcherService {
  DirectoryWatcherService({
    required this.env,
    required this.engine,
    this.logService,
    this.legacyWatcherLoaded,
    WatcherEventStreamFactory? watcherFactory,
    Duration debounceDuration = const Duration(milliseconds: 500),
    this.cooldownDuration = const Duration(seconds: 1),
    this.skillDirectoryPollInterval = const Duration(seconds: 2),
    DateTime Function()? now,
    SyncLock Function(String agentsDir)? lockFactory,
  }) : _watcherFactory = watcherFactory,
       _debounceDuration = debounceDuration,
       _now = now ?? DateTime.now,
       _lockFactory =
           lockFactory ??
           ((String dir) => SyncLock(
             agentsDir: dir,
             maxAttempts: 1,
             retryDelay: Duration.zero,
           ));

  final EnvContext env;
  final AgentSyncEngine engine;
  final AppLogService? logService;
  final Future<bool> Function()? legacyWatcherLoaded;
  final WatcherEventStreamFactory? _watcherFactory;
  Duration _debounceDuration;
  final Duration cooldownDuration;
  final Duration skillDirectoryPollInterval;
  final DateTime Function() _now;
  final SyncLock Function(String agentsDir) _lockFactory;

  final Map<String, StreamSubscription<WatchEvent>> _watchSubscriptions = {};
  final Map<String, StreamSubscription<WatchEvent>> _skillSubscriptions = {};
  Set<String> _watchRoots = const <String>{};
  final StreamController<WatchActivity> _activityController =
      StreamController<WatchActivity>.broadcast();

  String? _agentsDir;
  Timer? _debounceTimer;
  String? _pendingTriggerPath;
  bool _isRunning = false;
  bool _isSyncing = false;
  bool _disposed = false;
  int _watchGeneration = 0;
  Future<void>? _activeSyncFuture;
  CancellationToken? _activeSyncCancelToken;
  DateTime? _cooldownUntil;
  SkillDirectoryInventory? _skillInventory;
  final Set<String> _pendingSkillPaths = {};
  Timer? _skillBatchTimer;
  Timer? _skillDirectoryTimer;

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

  /// Returns `true` for internal and ephemeral paths.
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
    final generation = ++_watchGeneration;
    await _stop();
    if (_disposed || generation != _watchGeneration) return;

    final legacyLoaded = await legacyWatcherLoaded?.call() == true;
    if (_disposed || generation != _watchGeneration) return;
    if (legacyLoaded) {
      _log(LogLevel.info, LogCategory.watch, '旧版后台任务正在监听，已暂停桌面端自动同步');
      return;
    }
    final normalized = p.normalize(agentsDir);
    _agentsDir = normalized;

    final skillTargetDirs = const AgentTargetParser().allSkillTargetDirs(env).map(p.normalize).toSet();
    final inventory = SkillDirectoryInventory(skillTargetDirs, normalized);
    _skillInventory = inventory;
    final watchDirs = <String>{
      normalized,
      p.join(env.homeDir, '.gemini', 'config', 'rules'),
      p.join(env.homeDir, '.claude', 'rules'),
      p.join(env.homeDir, '.cursor', 'rules'),
      p.join(env.homeDir, '.config', 'opencode', 'plugins'),
    };
    _watchRoots = watchDirs;

    _reconcileWatchDirs();

    _isRunning = true;
    _refreshSkillDirectories(inventory, initial: true);
    _skillDirectoryTimer = Timer.periodic(
      skillDirectoryPollInterval,
      (_) {
        _reconcileWatchDirs();
        _refreshSkillDirectories(inventory);
      },
    );
    _log(
      LogLevel.info,
      LogCategory.watch,
      'Started watching $normalized (${_watchSubscriptions.length + _skillSubscriptions.length} directories)',
    );
    _emit(WatchActivityKind.started, path: normalized);
  }

  Future<void> updateAgentsDir(String newAgentsDir) async {
    if (_disposed) return;
    await start(agentsDir: newAgentsDir);
  }

  Future<void> stop() {
    _watchGeneration++;
    return _stop();
  }

  /// Extends the post-sync cooldown window after an external manual sync,
  /// branch checkout, or template application so its target writes do not
  /// schedule a redundant auto-sync loop.
  void markExternalSyncCompleted() {
    _cooldownUntil = _now().add(cooldownDuration);
  }

  void _reconcileWatchDirs() {
    final generation = _watchGeneration;
    for (final dirPath in _watchRoots) {
      if (!Directory(dirPath).existsSync()) {
        final sub = _watchSubscriptions.remove(dirPath);
        if (sub != null) unawaited(sub.cancel());
        continue;
      }
      if (_watchSubscriptions.containsKey(dirPath)) continue;
      StreamSubscription<WatchEvent>? sub;
      sub = _listenToDirectory(
        dirPath,
        _handleWatchEvent,
        onDone: () {
          if (generation == _watchGeneration &&
              identical(_watchSubscriptions[dirPath], sub)) {
            _watchSubscriptions.remove(dirPath);
          }
        },
      );
      if (sub != null) _watchSubscriptions[dirPath] = sub;
    }
  }

  Future<void> _stop() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _pendingTriggerPath = null;
    _skillBatchTimer?.cancel();
    _skillDirectoryTimer?.cancel();
    _flushSkillChanges();
    _skillInventory = null;
    _watchRoots = const <String>{};
    final wasRunning = _isRunning;
    _isRunning = false;
    final subscriptions = [
      ..._watchSubscriptions.values,
      ..._skillSubscriptions.values,
    ];
    _watchSubscriptions.clear();
    _skillSubscriptions.clear();
    _activeSyncCancelToken?.cancel();
    final inFlight = _activeSyncFuture;
    if (wasRunning) {
      _log(LogLevel.info, LogCategory.watch, 'Stopped directory watcher');
      _emit(WatchActivityKind.stopped, path: _agentsDir);
    }
    for (final sub in subscriptions) {
      await sub.cancel();
    }
    if (inFlight != null) {
      await inFlight;
    }
  }

  Future<void> dispose() async {
    _flushSkillChanges();
    _disposed = true;
    await stop();
    await _activityController.close();
  }

  StreamSubscription<WatchEvent>? _listenToDirectory(
    String path,
    void Function(WatchEvent) onEvent, {
    Stream<WatchEvent>? events,
    void Function()? onDone,
  }) {
    final generation = _watchGeneration;
    try {
      final stream =
          events ??
          _watcherFactory?.call(path) ??
          DirectoryWatcher(path).events;
      return stream.listen(
        (event) {
          if (generation == _watchGeneration) onEvent(event);
        },
        onDone: onDone,
        onError: (Object err, StackTrace st) {
          if (generation != _watchGeneration) return;
          _log(
            LogLevel.warn,
            LogCategory.watch,
            'Watcher error on $path: $err',
          );
          _emit(WatchActivityKind.error, path: path, message: err.toString());
        },
      );
    } on FileSystemException catch (err) {
      _log(
        LogLevel.warn,
        LogCategory.watch,
        'Cannot watch $path: ${err.message}',
      );
      return null;
    }
  }

  void _refreshSkillDirectories(
    SkillDirectoryInventory inventory, {
    bool initial = false,
  }) {
    for (final root in inventory.roots) {
      try {
        final exists = SkillDirectoryInventory.isRealDirectory(root);
        if (!exists) {
          final sub = _skillSubscriptions.remove(root);
          if (sub != null) unawaited(sub.cancel());
        } else if (!_skillSubscriptions.containsKey(root)) {
          _attachSkillWatcher(root, inventory);
        }
        final changed = inventory.poll(root, exists: exists, initial: initial);
        _queueSkillPaths(changed.difference(_pendingSkillPaths));
      } on FileSystemException catch (err) {
        _log(
          LogLevel.warn,
          LogCategory.watch,
          'Cannot scan $root: ${err.message}',
        );
      }
    }
  }

  void _attachSkillWatcher(String root, SkillDirectoryInventory inventory) {
    final watcher = _watcherFactory == null ? DirectoryWatcher(root) : null;
    Map<String, SkillFileStamps>? before;
    if (watcher != null) {
      try {
        before = inventory.snapshotFiles(root, shouldIgnorePath);
      } on FileSystemException catch (err) {
        _log(
          LogLevel.warn,
          LogCategory.watch,
          'Cannot snapshot $root: ${err.message}',
        );
      }
    }
    late final StreamSubscription<WatchEvent>? sub;
    sub = _listenToDirectory(
      root,
      (event) => _handleSkillEvent(root, event),
      events: watcher?.events,
      onDone: () {
        if (identical(_skillSubscriptions[root], sub)) {
          _skillSubscriptions.remove(root);
        }
      },
    );
    if (sub == null) return;
    _skillSubscriptions[root] = sub;
    if (watcher != null && before != null) {
      unawaited(
        _reconcileWatcherStartup(root, inventory, watcher, sub, before),
      );
    }
  }

  Future<void> _reconcileWatcherStartup(
    String root,
    SkillDirectoryInventory inventory,
    DirectoryWatcher watcher,
    StreamSubscription<WatchEvent> sub,
    Map<String, SkillFileStamps> before,
  ) async {
    // Native watchers can drop events while building their initial file index.
    await watcher.ready;
    if (!identical(_skillSubscriptions[root], sub) ||
        !identical(_skillInventory, inventory)) {
      return;
    }
    try {
      final changed = inventory.changesSince(root, before, shouldIgnorePath);
      _queueSkillPaths(changed.difference(_pendingSkillPaths));
    } on FileSystemException catch (err) {
      _log(
        LogLevel.warn,
        LogCategory.watch,
        'Cannot reconcile $root: ${err.message}',
      );
    }
  }

  void _handleSkillEvent(String root, WatchEvent event) {
    if (_disposed || !_isRunning || shouldIgnorePath(event.path)) return;
    final path = p.normalize(event.path);
    if (!p.isWithin(root, path)) return;
    final name = p.split(p.relative(path, from: root)).first;
    if (name.startsWith('.')) return;
    _queueSkillPaths([p.join(root, name)]);
  }

  void _queueSkillPaths(Iterable<String> paths) {
    if (paths.isEmpty) return;
    _pendingSkillPaths.addAll(paths);
    _skillBatchTimer?.cancel();
    _skillBatchTimer = Timer(_debounceDuration, _flushSkillChanges);
  }

  void _flushSkillChanges() {
    if (_pendingSkillPaths.isEmpty) return;
    final paths = Set<String>.of(_pendingSkillPaths);
    _pendingSkillPaths.clear();
    try {
      final changes =
          _skillInventory?.reconcile(paths) ?? const <SkillDirectoryChange>[];
      if (changes.isNotEmpty) {
        _log(
          LogLevel.info,
          LogCategory.watch,
          'Detected ${changes.length} local skill changes',
        );
      }
      _emit(
        WatchActivityKind.skillDirectoryChanged,
        path: paths.length == 1 ? paths.single : null,
        skillChanges: changes,
      );
    } on FileSystemException catch (err) {
      _log(
        LogLevel.warn,
        LogCategory.watch,
        'Cannot inspect skill changes: ${err.message}',
      );
    }
  }

  void _handleWatchEvent(WatchEvent event) {
    if (_disposed || !_isRunning) return;
    if (shouldIgnorePath(event.path)) return;

    final currentNow = _now();
    if (_isSyncing) return;
    if (_cooldownUntil != null && currentNow.isBefore(_cooldownUntil!)) {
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
      _log(LogLevel.error, LogCategory.sync, 'Auto-sync threw exception: $err');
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
    List<SkillDirectoryChange> skillChanges = const [],
  }) {
    if (!_disposed && !_activityController.isClosed) {
      _activityController.add(
        WatchActivity(
          kind: kind,
          skillChanges: List.unmodifiable(skillChanges),
          timestamp: _now(),
          path: path,
          message: message,
        ),
      );
    }
  }
}
