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

    var timedOut = false;
    var cancelled = false;
    var finished = false;

    final timer = Timer(timeout, () {
      if (!finished) {
        timedOut = true;
        process.kill(ProcessSignal.sigterm);
      }
    });

    if (cancelToken != null) {
      unawaited(
        cancelToken.onCancelled.then((_) {
          if (!finished) {
            cancelled = true;
            process.kill(ProcessSignal.sigterm);
          }
        }),
      );
    }

    try {
      final stdoutFuture = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final stderrFuture = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();

      final results = await Future.wait<Object>(<Future<Object>>[
        stdoutFuture,
        stderrFuture,
        process.exitCode,
      ]);
      finished = true;
      stopwatch.stop();

      return EngineResult(
        exitCode: results[2] as int,
        stdout: results[0] as String,
        stderr: results[1] as String,
        duration: stopwatch.elapsed,
        executable: executable,
        arguments: List<String>.unmodifiable(arguments),
        timedOut: timedOut,
        cancelled: cancelled,
      );
    } finally {
      finished = true;
      timer.cancel();
    }
  }
}
