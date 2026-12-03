import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/shared/services/desktop_opener.dart';
import 'package:agent_sync_desktop/shared/services/native_file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'isolated_sandbox.dart';

/// Registers an in-memory mock handler for [SystemChannels.platform] clipboard
/// calls in widget tests so `Clipboard.setData` / `Clipboard.getData` roundtrip
/// deterministically without touching the host OS pasteboard.
void installMockClipboard() {
  String? storedText;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (
    MethodCall call,
  ) async {
    if (call.method == 'Clipboard.setData') {
      final args = call.arguments as Map<dynamic, dynamic>?;
      storedText = args?['text'] as String?;
      return null;
    }
    if (call.method == 'Clipboard.getData') {
      return storedText == null
          ? null
          : <String, Object?>{'text': storedText};
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

/// Sandbox-safe [NativeFilePicker] double avoiding native OS file dialogs.
class E2EStubNativeFilePicker implements NativeFilePicker {
  String? nextDirectory;
  String? nextZipFile;
  String? nextSaveFile;
  final List<String> calls = <String>[];

  @override
  Future<String?> pickDirectory({
    String? initialDirectory,
    String? prompt,
  }) async {
    calls.add('pickDirectory');
    return nextDirectory;
  }

  @override
  Future<String?> pickZipFile({
    String? initialDirectory,
    String? prompt,
  }) async {
    calls.add('pickZipFile');
    return nextZipFile;
  }

  @override
  Future<String?> pickSaveFile({
    String? initialDirectory,
    String? defaultFileName,
    String? prompt,
    List<String> allowedExtensions = const <String>[],
  }) async {
    calls.add('pickSaveFile');
    return nextSaveFile;
  }
}

/// Sandbox-safe [DesktopOpener] double recording open requests without launching
/// Finder or Explorer during automated E2E runs.
class E2EStubDesktopOpener implements DesktopOpener {
  final List<String> openedDirs = <String>[];
  final List<String> openedFiles = <String>[];

  @override
  Future<EngineResult> openDirectory(String dirPath) async {
    openedDirs.add(dirPath);
    return EngineResult(
      exitCode: 0,
      stdout: '',
      stderr: '',
      duration: Duration.zero,
      executable: 'open',
      arguments: <String>[dirPath],
    );
  }

  @override
  Future<EngineResult> openFile(String filePath) async {
    openedFiles.add(filePath);
    return EngineResult(
      exitCode: 0,
      stdout: '',
      stderr: '',
      duration: Duration.zero,
      executable: 'open',
      arguments: <String>[filePath],
    );
  }
}

/// Synchronous [ProcessRunner] backed by [Process.runSync] so real CLI (`bin/agent-sync`),
/// `git`, and fake sandbox CLI invocations complete deterministically inside
/// `flutter_test` `FakeAsync` without stalling `pumpAndSettle`.
class E2ESyncProcessRunner implements ProcessRunner {
  E2ESyncProcessRunner({
    this.recordCalls = true,
    this.interceptTerminalCommands = false,
  });

  final bool recordCalls;
  final bool interceptTerminalCommands;
  final List<
      ({
        String exe,
        List<String> args,
        String? cwd,
        Map<String, String>? env,
      })> calls = <({
    String exe,
    List<String> args,
    String? cwd,
    Map<String, String>? env,
  })>[];

  static bool isTerminalWrapper(String executable, List<String> arguments) {
    final base = p.basename(executable).toLowerCase();
    if (executable == '/bin/sh' && arguments.length >= 3) {
      return arguments[0] == '-c' && arguments[2] == 'agent-sync';
    }
    if (base == 'osascript' || base == 'wt.exe' || base == 'cmd.exe') {
      return true;
    }
    if (base == 'open') {
      return arguments.contains('-a') &&
          (arguments.contains('Warp') || arguments.contains('Ghostty'));
    }
    return base == 'powershell.exe' && arguments.contains('-NoExit');
  }

  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  }) async {
    if (recordCalls) {
      calls.add((
        exe: executable,
        args: List<String>.unmodifiable(arguments),
        cwd: workingDirectory,
        env: environment == null
            ? null
            : Map<String, String>.unmodifiable(environment),
      ));
    }
    if (interceptTerminalCommands &&
        isTerminalWrapper(executable, arguments)) {
      return EngineResult(
        exitCode: 0,
        stdout: '',
        stderr: '',
        duration: Duration.zero,
        executable: executable,
        arguments: List<String>.unmodifiable(arguments),
      );
    }
    final sw = Stopwatch()..start();
    final res = Process.runSync(
      executable,
      arguments,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    sw.stop();
    return EngineResult(
      exitCode: res.exitCode,
      stdout: res.stdout.toString(),
      stderr: res.stderr.toString(),
      duration: sw.elapsed,
      executable: executable,
      arguments: List<String>.unmodifiable(arguments),
    );
  }
}

/// Creates an [AgentCliLauncher] strictly scoped to [sandbox.binDir] (never
/// probing host `/opt/homebrew/bin`, `/usr/local/bin`, or `/Applications`).
AgentCliLauncher createSandboxCliLauncher(
  IsolatedSandbox sandbox, {
  ProcessRunner? processRunner,
  SettingsStore? settingsStore,
  bool probeStandardLocations = false,
  List<String>? standardSearchDirsOverride,
  bool Function(String path)? isExecutableOverride,
  bool? isWindowsOverride,
  bool? isMacOSOverride,
}) {
  return AgentCliLauncher(
    env: sandbox.envContext,
    processRunner: processRunner ?? E2ESyncProcessRunner(),
    settingsStore: settingsStore ?? SettingsStore(env: sandbox.envContext),
    hostEnvOverride: <String, String>{'PATH': sandbox.binDir},
    probeStandardLocations: probeStandardLocations,
    standardSearchDirsOverride: standardSearchDirsOverride,
    isExecutableOverride: isExecutableOverride,
    isWindowsOverride: isWindowsOverride,
    isMacOSOverride: isMacOSOverride,
  );
}
