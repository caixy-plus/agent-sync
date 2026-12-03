import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';

/// Abstraction over native folder/archive selection dialogs so desktop widgets
/// remain testable without platform dialog plugins.
abstract interface class NativeFilePicker {
  Future<String?> pickDirectory({
    String? initialDirectory,
    String? prompt,
  });

  Future<String?> pickZipFile({
    String? initialDirectory,
    String? prompt,
  });

  Future<String?> pickSaveFile({
    String? initialDirectory,
    String? defaultFileName,
    String? prompt,
    List<String> allowedExtensions = const <String>[],
  });
}

class ProcessNativeFilePicker implements NativeFilePicker {
  const ProcessNativeFilePicker({
    required this.runner,
    bool? isMacOSOverride,
    bool? isWindowsOverride,
  })  : _isMacOS = isMacOSOverride,
        _isWindows = isWindowsOverride;

  final ProcessRunner runner;
  final bool? _isMacOS;
  final bool? _isWindows;

  bool get _isMac => _isMacOS ?? Platform.isMacOS;
  bool get _isWin => _isWindows ?? Platform.isWindows;

  @override
  Future<String?> pickDirectory({
    String? initialDirectory,
    String? prompt,
  }) async {
    final title = (prompt ?? '选择配置目录').replaceAll('"', '');
    if (_isMac) {
      final defaultLoc = initialDirectory != null &&
              Directory(initialDirectory).existsSync()
          ? ' default location POSIX file "${_escapeAppleScript(initialDirectory)}"'
          : '';
      final script =
          'POSIX path of (choose folder with prompt "${_escapeAppleScript(title)}"$defaultLoc)';
      final res = await runner.run(
        executable: 'osascript',
        arguments: <String>['-e', script],
        timeout: const Duration(minutes: 2),
      );
      if (!res.isSuccess) return null;
      final out = res.stdout.trim();
      if (out.isEmpty) return null;
      return out.length > 1 && out.endsWith('/')
          ? out.substring(0, out.length - 1)
          : out;
    }

    if (_isWin) {
      final initial = (initialDirectory ?? '').replaceAll("'", "''");
      final psScript = '''
Add-Type -AssemblyName System.Windows.Forms
\$dialog = New-Object System.Windows.Forms.FolderBrowserDialog
\$dialog.Description = '${title.replaceAll("'", "''")}'
if ('$initial' -ne '' -and (Test-Path '$initial')) { \$dialog.SelectedPath = '$initial' }
if (\$dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { Write-Output \$dialog.SelectedPath }
''';
      final res = await runner.run(
        executable: 'powershell.exe',
        arguments: <String>['-NoProfile', '-STA', '-Command', psScript],
        timeout: const Duration(minutes: 2),
      );
      if (!res.isSuccess) return null;
      final out = res.stdout.trim();
      return out.isEmpty ? null : out;
    }

    final args = <String>[
      '--file-selection',
      '--directory',
      '--title=$title',
      if (initialDirectory != null && initialDirectory.isNotEmpty)
        '--filename=$initialDirectory/',
    ];
    final res = await runner.run(
      executable: 'zenity',
      arguments: args,
      timeout: const Duration(minutes: 2),
    );
    if (!res.isSuccess) return null;
    final out = res.stdout.trim();
    return out.isEmpty ? null : out;
  }

  @override
  Future<String?> pickZipFile({
    String? initialDirectory,
    String? prompt,
  }) async {
    final title = (prompt ?? '选择 .zip 配置包').replaceAll('"', '');
    if (_isMac) {
      final defaultLoc = initialDirectory != null &&
              Directory(initialDirectory).existsSync()
          ? ' default location POSIX file "${_escapeAppleScript(initialDirectory)}"'
          : '';
      final script =
          'POSIX path of (choose file of type {"zip"} with prompt "${_escapeAppleScript(title)}"$defaultLoc)';
      final res = await runner.run(
        executable: 'osascript',
        arguments: <String>['-e', script],
        timeout: const Duration(minutes: 2),
      );
      if (!res.isSuccess) return null;
      final out = res.stdout.trim();
      return out.isEmpty ? null : out;
    }

    if (_isWin) {
      final initial = (initialDirectory ?? '').replaceAll("'", "''");
      final psScript = '''
Add-Type -AssemblyName System.Windows.Forms
\$dialog = New-Object System.Windows.Forms.OpenFileDialog
\$dialog.Title = '${title.replaceAll("'", "''")}'
\$dialog.Filter = 'ZIP Archives (*.zip)|*.zip'
if ('$initial' -ne '' -and (Test-Path '$initial')) { \$dialog.InitialDirectory = '$initial' }
if (\$dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { Write-Output \$dialog.FileName }
''';
      final res = await runner.run(
        executable: 'powershell.exe',
        arguments: <String>['-NoProfile', '-STA', '-Command', psScript],
        timeout: const Duration(minutes: 2),
      );
      if (!res.isSuccess) return null;
      final out = res.stdout.trim();
      return out.isEmpty ? null : out;
    }

    final args = <String>[
      '--file-selection',
      '--title=$title',
      '--file-filter=ZIP Archives | *.zip',
      if (initialDirectory != null && initialDirectory.isNotEmpty)
        '--filename=$initialDirectory/',
    ];
    final res = await runner.run(
      executable: 'zenity',
      arguments: args,
      timeout: const Duration(minutes: 2),
    );
    if (!res.isSuccess) return null;
    final out = res.stdout.trim();
    return out.isEmpty ? null : out;
  }

  @override
  Future<String?> pickSaveFile({
    String? initialDirectory,
    String? defaultFileName,
    String? prompt,
    List<String> allowedExtensions = const <String>[],
  }) async {
    final title = (prompt ?? '保存文件').replaceAll('"', '');
    final defaultName = (defaultFileName ?? '').replaceAll('"', '').trim();
    if (_isMac) {
      final defaultNameClause = defaultName.isNotEmpty
          ? ' default name "${_escapeAppleScript(defaultName)}"'
          : '';
      final defaultLoc = initialDirectory != null &&
              Directory(initialDirectory).existsSync()
          ? ' default location POSIX file "${_escapeAppleScript(initialDirectory)}"'
          : '';
      final script =
          'POSIX path of (choose file name with prompt "${_escapeAppleScript(title)}"$defaultNameClause$defaultLoc)';
      final res = await runner.run(
        executable: 'osascript',
        arguments: <String>['-e', script],
        timeout: const Duration(minutes: 2),
      );
      if (!res.isSuccess) return null;
      final out = res.stdout.trim();
      return out.isEmpty ? null : out;
    }

    if (_isWin) {
      final initial = (initialDirectory ?? '').replaceAll("'", "''");
      final fileNameEsc = defaultName.replaceAll("'", "''");
      final filter = allowedExtensions.isEmpty
          ? 'All files (*.*)|*.*'
          : allowedExtensions
              .map((String ext) {
                final clean = ext.replaceAll('.', '').trim();
                return '${clean.toUpperCase()} Files (*.$clean)|*.$clean';
              })
              .followedBy(<String>['All files (*.*)|*.*'])
              .join('|');
      final psScript = '''
Add-Type -AssemblyName System.Windows.Forms
\$dialog = New-Object System.Windows.Forms.SaveFileDialog
\$dialog.Title = '${title.replaceAll("'", "''")}'
\$dialog.Filter = '${filter.replaceAll("'", "''")}'
if ('$fileNameEsc' -ne '') { \$dialog.FileName = '$fileNameEsc' }
if ('$initial' -ne '' -and (Test-Path '$initial')) { \$dialog.InitialDirectory = '$initial' }
if (\$dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { Write-Output \$dialog.FileName }
''';
      final res = await runner.run(
        executable: 'powershell.exe',
        arguments: <String>['-NoProfile', '-STA', '-Command', psScript],
        timeout: const Duration(minutes: 2),
      );
      if (!res.isSuccess) return null;
      final out = res.stdout.trim();
      return out.isEmpty ? null : out;
    }

    final initialPath = (initialDirectory != null && initialDirectory.isNotEmpty)
        ? (defaultName.isNotEmpty
            ? '$initialDirectory/$defaultName'
            : '$initialDirectory/')
        : (defaultName.isNotEmpty ? defaultName : null);
    final args = <String>[
      '--file-selection',
      '--save',
      '--confirm-overwrite',
      '--title=$title',
      if (initialPath != null) '--filename=$initialPath',
    ];
    final res = await runner.run(
      executable: 'zenity',
      arguments: args,
      timeout: const Duration(minutes: 2),
    );
    if (!res.isSuccess) return null;
    final out = res.stdout.trim();
    return out.isEmpty ? null : out;
  }

  static String _escapeAppleScript(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
}
