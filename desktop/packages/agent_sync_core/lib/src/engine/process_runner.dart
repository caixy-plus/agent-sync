import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/engine_models.dart';

/// Cooperative cancellation signal passed into [ProcessRunner.run] and
/// [AgentSyncEngine] operations.
class CancellationToken {
  final Completer<void> _completer = Completer<void>();

  bool get isCancelled => _completer.isCompleted;
  Future<void> get onCancelled => _completer.future;

  void cancel() {
    if (!_completer.isCompleted) {
      _completer.complete();
    }
  }
}

/// Abstracts subprocess execution so [CliEngineAdapter] can be tested with
/// deterministic mocks on all platforms as well as real `dart:io` processes.
abstract interface class ProcessRunner {
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  });
}

/// Production [ProcessRunner] backed by `dart:io` [Process.start].
///
/// Drains `stdout` and `stderr` concurrently with waiting for `exitCode` via
/// [Future.wait] to prevent OS pipe buffer deadlocks on large outputs, and kills
/// the process cleanly on timeout or [CancellationToken] trigger.
class DartIoProcessRunner implements ProcessRunner {
  const DartIoProcessRunner();

  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  }) async {
    final stopwatch = Stopwatch()..start();

    if (cancelToken != null && cancelToken.isCancelled) {
      stopwatch.stop();
      return EngineResult(
        exitCode: -1,
        stdout: '',
        stderr: 'Cancelled before process start.',
        duration: stopwatch.elapsed,
        executable: executable,
        arguments: List<String>.unmodifiable(arguments),
        cancelled: true,
      );
    }

    final process = await Process.start(
      executable,
      arguments,
      environment: environment,
      workingDirectory: workingDirectory,
      includeParentEnvironment: true,
    );

    // Non-interactive subprocesses must not block waiting on an open stdin pipe.
    unawaited(process.stdin.close().catchError((_) {}));

    var timedOut = false;
    var cancelled = false;
    var finished = false;
    Timer? escalationTimer;

    void killProcessTree() {
      if (finished) return;
      if (Platform.isWindows) {
        // Walk and terminate the child tree before falling back to killing the
        // parent PID directly, otherwise taskkill /T loses the descendant links.
        unawaited(
          Process.run(
            'taskkill',
            <String>['/T', '/F', '/PID', '${process.pid}'],
          ).then((res) {
            if (!finished && res.exitCode != 0) {
              process.kill();
            }
          }).catchError((_) {
            if (!finished) {
              process.kill();
            }
          }),
        );
      } else {
        process.kill(ProcessSignal.sigterm);
        escalationTimer ??= Timer(const Duration(seconds: 2), () {
          if (!finished) {
            process.kill(ProcessSignal.sigkill);
          }
        });
      }
    }

    final timer = Timer(timeout, () {
      if (!finished) {
        timedOut = true;
        killProcessTree();
      }
    });

    if (cancelToken != null) {
      unawaited(
        cancelToken.onCancelled.then((_) {
          if (!finished) {
            cancelled = true;
            killProcessTree();
          }
        }),
      );
    }

    final stdoutBuf = StringBuffer();
    final stderrBuf = StringBuffer();
    final stdoutDone = Completer<void>();
    final stderrDone = Completer<void>();
    final stdoutSub = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(
          stdoutBuf.write,
          onError: (_) {
            if (!stdoutDone.isCompleted) stdoutDone.complete();
          },
          onDone: () {
            if (!stdoutDone.isCompleted) stdoutDone.complete();
          },
        );
    final stderrSub = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(
          stderrBuf.write,
          onError: (_) {
            if (!stderrDone.isCompleted) stderrDone.complete();
          },
          onDone: () {
            if (!stderrDone.isCompleted) stderrDone.complete();
          },
        );

    try {
      final exitCode = await process.exitCode;
      if (timedOut || cancelled) {
        // Bound EOF wait so orphaned grandchild pipe handles cannot hang run().
        await Future.any<void>(<Future<void>>[
          Future.wait<void>(<Future<void>>[stdoutDone.future, stderrDone.future]),
          Future<void>.delayed(const Duration(milliseconds: 500)),
        ]);
      } else {
        await Future.wait<void>(<Future<void>>[
          stdoutDone.future,
          stderrDone.future,
        ]);
      }
      finished = true;
      stopwatch.stop();

      return EngineResult(
        exitCode: exitCode,
        stdout: stdoutBuf.toString(),
        stderr: stderrBuf.toString(),
        duration: stopwatch.elapsed,
        executable: executable,
        arguments: List<String>.unmodifiable(arguments),
        timedOut: timedOut,
        cancelled: cancelled,
      );
    } finally {
      finished = true;
      timer.cancel();
      escalationTimer?.cancel();
      unawaited(stdoutSub.cancel().catchError((_) {}));
      unawaited(stderrSub.cancel().catchError((_) {}));
    }
  }
}
