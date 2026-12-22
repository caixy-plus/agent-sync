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
      final hasInitial = initialDirectory != null &&
          initialDirectory.isNotEmpty &&
          Directory(initialDirectory).existsSync();
      final script = hasInitial
          ? 'on run argv\n'
              '  POSIX path of (choose folder with prompt (item 1 of argv) default location (POSIX file (item 2 of argv)))\n'
              'end run'
          : 'on run argv\n'
              '  POSIX path of (choose folder with prompt (item 1 of argv))\n'
              'end run';
      final res = await runner.run(
        executable: 'osascript',
        arguments: <String>[
          '-e',
          script,
          '--',
          title,
          if (hasInitial) initialDirectory,
        ],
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
      const psScript = r'''
Add-Type -AssemblyName System.Windows.Forms
$dialog = New-Object System.Windows.Forms.FolderBrowserDialog
$dialog.Description = $env:AGENT_SYNC_PICKER_TITLE
if ($env:AGENT_SYNC_PICKER_INITIAL -and (Test-Path -LiteralPath $env:AGENT_SYNC_PICKER_INITIAL)) {
  $dialog.SelectedPath = $env:AGENT_SYNC_PICKER_INITIAL
}
if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { Write-Output $dialog.SelectedPath }
''';
      final res = await runner.run(
        executable: 'powershell.exe',
        arguments: <String>['-NoProfile', '-STA', '-Command', psScript],
        environment: <String, String>{
          'AGENT_SYNC_PICKER_TITLE': title,
          'AGENT_SYNC_PICKER_INITIAL': initialDirectory ?? '',
        },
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
      final hasInitial = initialDirectory != null &&
          initialDirectory.isNotEmpty &&
          Directory(initialDirectory).existsSync();
      final script = hasInitial
          ? 'on run argv\n'
              '  POSIX path of (choose file of type {"zip"} with prompt (item 1 of argv) default location (POSIX file (item 2 of argv)))\n'
              'end run'
          : 'on run argv\n'
              '  POSIX path of (choose file of type {"zip"} with prompt (item 1 of argv))\n'
              'end run';
      final res = await runner.run(
        executable: 'osascript',
        arguments: <String>[
          '-e',
          script,
          '--',
          title,
          if (hasInitial) initialDirectory,
        ],
        timeout: const Duration(minutes: 2),
      );
      if (!res.isSuccess) return null;
      final out = res.stdout.trim();
      return out.isEmpty ? null : out;
    }

    if (_isWin) {
      const psScript = r'''
Add-Type -AssemblyName System.Windows.Forms
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Title = $env:AGENT_SYNC_PICKER_TITLE
$dialog.Filter = 'ZIP Archives (*.zip)|*.zip'
if ($env:AGENT_SYNC_PICKER_INITIAL -and (Test-Path -LiteralPath $env:AGENT_SYNC_PICKER_INITIAL)) {
  $dialog.InitialDirectory = $env:AGENT_SYNC_PICKER_INITIAL
}
if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { Write-Output $dialog.FileName }
''';
      final res = await runner.run(
        executable: 'powershell.exe',
        arguments: <String>['-NoProfile', '-STA', '-Command', psScript],
        environment: <String, String>{
          'AGENT_SYNC_PICKER_TITLE': title,
          'AGENT_SYNC_PICKER_INITIAL': initialDirectory ?? '',
        },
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
      final hasInitial = initialDirectory != null &&
          initialDirectory.isNotEmpty &&
          Directory(initialDirectory).existsSync();
      final args = <String>['-e'];
      if (defaultName.isNotEmpty && hasInitial) {
        args.addAll(<String>[
          'on run argv\n'
              '  POSIX path of (choose file name with prompt (item 1 of argv) default name (item 2 of argv) default location (POSIX file (item 3 of argv)))\n'
              'end run',
          '--',
          title,
          defaultName,
          initialDirectory,
        ]);
      } else if (defaultName.isNotEmpty) {
        args.addAll(<String>[
          'on run argv\n'
              '  POSIX path of (choose file name with prompt (item 1 of argv) default name (item 2 of argv))\n'
              'end run',
          '--',
          title,
          defaultName,
        ]);
      } else if (hasInitial) {
        args.addAll(<String>[
          'on run argv\n'
              '  POSIX path of (choose file name with prompt (item 1 of argv) default location (POSIX file (item 2 of argv)))\n'
              'end run',
          '--',
          title,
          initialDirectory,
        ]);
      } else {
        args.addAll(<String>[
          'on run argv\n'
              '  POSIX path of (choose file name with prompt (item 1 of argv))\n'
              'end run',
          '--',
          title,
        ]);
      }
      final res = await runner.run(
        executable: 'osascript',
        arguments: args,
        timeout: const Duration(minutes: 2),
      );
      if (!res.isSuccess) return null;
      final out = res.stdout.trim();
      return out.isEmpty ? null : out;
    }

    if (_isWin) {
      final filter = allowedExtensions.isEmpty
          ? 'All files (*.*)|*.*'
          : allowedExtensions
              .map((String ext) {
                final clean = ext.replaceAll('.', '').trim();
                return '${clean.toUpperCase()} Files (*.$clean)|*.$clean';
              })
              .followedBy(<String>['All files (*.*)|*.*'])
              .join('|');
      const psScript = r'''
Add-Type -AssemblyName System.Windows.Forms
$dialog = New-Object System.Windows.Forms.SaveFileDialog
$dialog.Title = $env:AGENT_SYNC_PICKER_TITLE
$dialog.Filter = $env:AGENT_SYNC_PICKER_FILTER
if ($env:AGENT_SYNC_PICKER_FILE) { $dialog.FileName = $env:AGENT_SYNC_PICKER_FILE }
if ($env:AGENT_SYNC_PICKER_INITIAL -and (Test-Path -LiteralPath $env:AGENT_SYNC_PICKER_INITIAL)) {
  $dialog.InitialDirectory = $env:AGENT_SYNC_PICKER_INITIAL
}
if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { Write-Output $dialog.FileName }
''';
      final res = await runner.run(
        executable: 'powershell.exe',
        arguments: <String>['-NoProfile', '-STA', '-Command', psScript],
        environment: <String, String>{
          'AGENT_SYNC_PICKER_TITLE': title,
          'AGENT_SYNC_PICKER_FILTER': filter,
          'AGENT_SYNC_PICKER_FILE': defaultName,
          'AGENT_SYNC_PICKER_INITIAL': initialDirectory ?? '',
        },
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
}
