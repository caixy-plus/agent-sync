import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';

/// Abstraction for opening directories and files in the host OS shell.
abstract interface class DesktopOpener {
  Future<EngineResult> openDirectory(String dirPath);
  Future<EngineResult> openFile(String filePath);
}

class ProcessDesktopOpener implements DesktopOpener {
  const ProcessDesktopOpener({
    required this.launcher,
    required this.runner,
    required this.env,
    bool? isMacOSOverride,
    bool? isWindowsOverride,
  })  : _isMacOS = isMacOSOverride,
        _isWindows = isWindowsOverride;

  final AgentCliLauncher launcher;
  final ProcessRunner runner;
  final EnvContext env;
  final bool? _isMacOS;
  final bool? _isWindows;

  bool get _isMac => _isMacOS ?? Platform.isMacOS;
  bool get _isWin => _isWindows ?? Platform.isWindows;

  @override
  Future<EngineResult> openDirectory(String dirPath) {
    return launcher.openDirectory(dirPath);
  }

  @override
  Future<EngineResult> openFile(String filePath) async {
    final file = File(filePath);
    if (!file.existsSync()) {
      return EngineResult(
        exitCode: 1,
        stdout: '',
        stderr: '文件不存在: $filePath',
        duration: Duration.zero,
        executable: 'open',
        arguments: <String>[filePath],
      );
    }

    final executable = _isWin
        ? 'explorer.exe'
        : (_isMac ? 'open' : 'xdg-open');
    final result = await runner.run(
      executable: executable,
      arguments: <String>[filePath],
      environment: env.childEnv(
        agentsDir: env.defaultAgentsDir,
        isWindowsOverride: _isWin,
      ),
      timeout: const Duration(seconds: 10),
    );
    if (_isWin &&
        result.exitCode == 1 &&
        !result.timedOut &&
        !result.cancelled) {
      return EngineResult(
        exitCode: 0,
        stdout: result.stdout,
        stderr: result.stderr,
        duration: result.duration,
        executable: result.executable,
        arguments: result.arguments,
      );
    }
    return result;
  }
}
