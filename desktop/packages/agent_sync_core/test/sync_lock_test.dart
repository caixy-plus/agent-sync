import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('SyncLock', () {
    late Directory tempRoot;
    late String agentsDir;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_lock_test_');
      agentsDir = p.join(tempRoot.path, 'agents');
      Directory(agentsDir).createSync(recursive: true);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('creates and deletes an empty sync.lock directory (rmdir compatible)', () async {
      final lock = SyncLock(agentsDir: agentsDir);
      expect(await lock.acquire(), isTrue);
      expect(lock.isHeldByThisInstance, isTrue);

      final lockDir = Directory(lock.lockPath);
      expect(lockDir.existsSync(), isTrue);
      // Critical parity invariant: sync.lock MUST remain strictly empty.
      expect(lockDir.listSync(), isEmpty);

      // Simulate `rmdir "$LOCK_DIR"` compatibility check via non-recursive delete.
      await lock.release();
      expect(lock.isHeldByThisInstance, isFalse);
      expect(lockDir.existsSync(), isFalse);
    });

    test('concurrent second lock fails when held and throws SyncLockBusyException', () async {
      final first = SyncLock(agentsDir: agentsDir);
      final second = SyncLock(
        agentsDir: agentsDir,
        maxAttempts: 2,
        retryDelay: const Duration(milliseconds: 10),
      );

      expect(await first.acquire(), isTrue);
      expect(await second.acquire(), isFalse);

      await expectLater(
        () => second.runWithLock(() async => 'unreachable'),
        throwsA(isA<SyncLockBusyException>()),
      );

      await first.release();
      expect(await second.acquire(), isTrue);
      await second.release();
    });

    test('runWithLock releases lock even when action throws', () async {
      final lock = SyncLock(agentsDir: agentsDir);
      await expectLater(
        () => lock.runWithLock(() async {
          expect(Directory(lock.lockPath).existsSync(), isTrue);
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(Directory(lock.lockPath).existsSync(), isFalse);
      expect(lock.isHeldByThisInstance, isFalse);
    });

    test('evicts stale lock older than staleTimeout and acquires cleanly', () async {
      final lockDir = Directory(p.join(agentsDir, '.generated', 'sync.lock'))
        ..createSync(recursive: true);
      final stat = lockDir.statSync();

      // Advance simulated clock 301 seconds past lock mtime.
      final lock = SyncLock(
        agentsDir: agentsDir,
        maxAttempts: 2,
        retryDelay: const Duration(milliseconds: 10),
        staleTimeout: const Duration(seconds: 300),
        now: () => stat.modified.add(const Duration(seconds: 301)),
      );

      expect(await lock.acquire(), isTrue);
      expect(lockDir.existsSync(), isTrue);
      await lock.release();
      expect(lockDir.existsSync(), isFalse);
    });

    test('same-instance concurrent runWithLock waits cleanly without overlap', () async {
      final sharedLock = SyncLock(
        agentsDir: agentsDir,
        maxAttempts: 10,
        retryDelay: const Duration(milliseconds: 15),
      );

      var active = 0;
      var overlap = 0;
      final completed = <int>[];

      Future<void> runTask(int id) => sharedLock.runWithLock(() async {
            active++;
            if (active > 1) overlap++;
            await Future<void>.delayed(const Duration(milliseconds: 30));
            completed.add(id);
            active--;
          });

      await Future.wait(<Future<void>>[runTask(1), runTask(2)]);

      expect(overlap, 0);
      expect(completed, hasLength(2));
      expect(sharedLock.isHeldByThisInstance, isFalse);
      expect(Directory(sharedLock.lockPath).existsSync(), isFalse);
    });

    test('same-instance concurrent runWithLock throws SyncLockBusyException without premature release when busy', () async {
      final sharedLock = SyncLock(
        agentsDir: agentsDir,
        maxAttempts: 2,
        retryDelay: const Duration(milliseconds: 10),
      );

      var active = 0;
      var overlap = 0;
      var firstStillLockedBeforeExit = false;
      var secondThrewBusy = false;

      final firstFuture = sharedLock.runWithLock(() async {
        active++;
        if (active > 1) overlap++;
        await Future<void>.delayed(const Duration(milliseconds: 80));
        firstStillLockedBeforeExit =
            Directory(sharedLock.lockPath).existsSync() &&
                sharedLock.isHeldByThisInstance;
        active--;
      });

      final secondFuture = sharedLock.runWithLock(() async {
        active++;
        if (active > 1) overlap++;
        active--;
      }).catchError((Object err) {
        if (err is SyncLockBusyException) {
          secondThrewBusy = true;
          return;
        }
        throw err;
      });

      await Future.wait(<Future<void>>[firstFuture, secondFuture]);

      expect(overlap, 0);
      expect(secondThrewBusy, isTrue);
      expect(firstStillLockedBeforeExit, isTrue);
      expect(sharedLock.isHeldByThisInstance, isFalse);
      expect(Directory(sharedLock.lockPath).existsSync(), isFalse);
    });
  });
}
