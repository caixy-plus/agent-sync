import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Thrown when [SyncLock.runWithLock] cannot acquire `<agentsDir>/.generated/sync.lock`.
class SyncLockBusyException implements Exception {
  const SyncLockBusyException(this.lockPath);

  final String lockPath;

  @override
  String toString() =>
      'SyncLockBusyException: sync lock is currently held at $lockPath';
}

/// Cross-process directory lock matching `lib/sync.sh` (`acquire_sync_lock`).
///
/// **CRITICAL PARITY INVARIANT**: `<agentsDir>/.generated/sync.lock` MUST
/// remain an empty directory (never write `pid` or metadata files inside it)
/// because `lib/sync.sh` releases and evicts stale locks via `rmdir "$LOCK_DIR"`.
class SyncLock {
  SyncLock({
    required this.agentsDir,
    this.maxAttempts = 4,
    this.retryDelay = const Duration(seconds: 1),
    this.staleTimeout = const Duration(seconds: 300),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final String agentsDir;
  final int maxAttempts;
  final Duration retryDelay;
  final Duration staleTimeout;
  final DateTime Function() _now;

  bool _held = false;

  String get lockPath =>
      p.normalize(p.join(agentsDir, '.generated', 'sync.lock'));
  bool get isHeldByThisInstance => _held;

  /// Returns whether the lock directory currently exists on disk.
  bool get isLocked => Directory(lockPath).existsSync();

  /// Attempts to acquire the empty directory lock with stale-lock eviction
  /// (`> staleTimeout` based on directory `modified` timestamp) and bounded
  /// retries (`maxAttempts`, waiting `retryDelay` between failed attempts).
  ///
  /// Non-reentrant on the same [SyncLock] instance: if [_held] is already
  /// `true`, waits/retries across `maxAttempts` until released or returns
  /// `false` so concurrent callers cannot overlap or prematurely release.
  Future<bool> acquire() async {
    final generatedDir = Directory(p.join(agentsDir, '.generated'));
    if (!generatedDir.existsSync()) {
      generatedDir.createSync(recursive: true);
    }

    var attempt = 0;
    var staleEvictions = 0;
    while (attempt < maxAttempts) {
      if (!_held) {
        final dir = Directory(lockPath);
        if (!dir.existsSync() && _tryAtomicMkdir(lockPath)) {
          _held = true;
          return true;
        }

        // Lock directory exists (or raced on mkdir). Inspect mtime for staleness.
        if (_tryEvictIfStale(dir) && staleEvictions < 2) {
          staleEvictions++;
          continue;
        }
      }
      attempt++;
      if (attempt < maxAttempts && retryDelay > Duration.zero) {
        await Future<void>.delayed(retryDelay);
      }
    }
    return false;
  }

  /// Uses the OS atomic directory creation (`mkdir` fails with exit != 0 when
  /// the directory already exists), because Dart's `Directory.createSync` is
  /// idempotent and succeeds on existing directories.
  static bool _tryAtomicMkdir(String path) {
    if (Platform.isWindows) {
      final parent = p.dirname(path);
      final name = p.basename(path);
      // Avoid embedding quotes in cmd.exe arguments (Dart's Win32 arg escaper
      // rewrites inner `"` to `\"`, which cmd.exe does not unescape).
      if (!parent.startsWith(r'\\') &&
          RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(name)) {
        return Process.runSync(
              'cmd',
              <String>['/d', '/c', 'mkdir', name],
              workingDirectory: parent,
            ).exitCode ==
            0;
      }
      return Process.runSync(
            'powershell',
            const <String>[
              '-NoProfile',
              '-NonInteractive',
              '-Command',
              r'$null = New-Item -ItemType Directory -LiteralPath $env:AGY_LOCK_DIR -ErrorAction Stop',
            ],
            environment: <String, String>{'AGY_LOCK_DIR': path},
          ).exitCode ==
          0;
    }
    try {
      return Process.runSync('/bin/mkdir', <String>[path]).exitCode == 0;
    } on ProcessException {
      return Process.runSync('mkdir', <String>[path]).exitCode == 0;
    }
  }

  /// Releases the lock directory ONLY if held by this [SyncLock] instance.
  Future<void> release() async {
    if (!_held) return;
    final dir = Directory(lockPath);
    try {
      dir.deleteSync(recursive: false);
    } on PathNotFoundException {
      // Already removed.
    } on FileSystemException {
      // Best-effort non-recursive removal matching `rmdir "$LOCK_DIR" || true`.
    } finally {
      _held = false;
    }
  }

  /// Acquires the lock, executes [action], and guarantees [release] in `finally`.
  /// Throws [SyncLockBusyException] if the lock cannot be acquired.
  Future<T> runWithLock<T>(Future<T> Function() action) async {
    final acquired = await acquire();
    if (!acquired) {
      throw SyncLockBusyException(lockPath);
    }
    try {
      return await action();
    } finally {
      await release();
    }
  }

  bool _tryEvictIfStale(Directory dir) {
    try {
      if (!dir.existsSync()) return true;
      final stat = dir.statSync();
      if (stat.type == FileSystemEntityType.notFound) return true;
      final age = _now().difference(stat.modified);
      if (age > staleTimeout) {
        dir.deleteSync(recursive: false);
        return true;
      }
    } on PathNotFoundException {
      return true;
    } on FileSystemException {
      return false;
    }
    return false;
  }
}
