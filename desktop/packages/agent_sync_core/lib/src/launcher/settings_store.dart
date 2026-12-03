import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/launcher_models.dart';

/// Atomic JSON persistence for `<env.appDataDir>/settings.json`.
///
/// Strictly avoids OS preference stores (`shared_preferences` / `NSUserDefaults`).
class SettingsStore {
  SettingsStore({
    required this.env,
    bool? isWindowsOverride,
  }) : _isWindows = isWindowsOverride ?? Platform.isWindows;

  final EnvContext env;
  final bool _isWindows;

  String get settingsPath => p.join(env.appDataDir, 'settings.json');

  DesktopSettings loadSync() {
    final file = File(settingsPath);
    if (!file.existsSync()) {
      return const DesktopSettings();
    }

    final String raw;
    try {
      raw = file.readAsStringSync();
    } on FileSystemException catch (e) {
      throw SettingsStoreException(
        'Failed to read $settingsPath: ${e.message}',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (e) {
      throw SettingsStoreException(
        'Corrupt JSON in $settingsPath: ${e.message}',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw SettingsStoreException(
        'Invalid JSON root in $settingsPath: expected object.',
      );
    }
    try {
      return DesktopSettings.fromJson(decoded);
    } on TypeError catch (e) {
      throw SettingsStoreException(
        'Invalid field types in $settingsPath: $e',
      );
    }
  }

  Future<DesktopSettings> load() async => loadSync();

  void saveSync(DesktopSettings settings) {
    final parent = Directory(p.dirname(settingsPath));
    if (!parent.existsSync()) {
      parent.createSync(recursive: true);
    }

    final encoded =
        '${const JsonEncoder.withIndent('  ').convert(settings.toJson())}\n';
    final tmpPath =
        '$settingsPath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}';
    final tmpFile = File(tmpPath);
    try {
      tmpFile.writeAsStringSync(encoded, flush: true);
      try {
        tmpFile.renameSync(settingsPath);
      } on FileSystemException {
        if (_isWindows && File(settingsPath).existsSync()) {
          File(settingsPath).writeAsStringSync(encoded, flush: true);
        } else {
          rethrow;
        }
      }
    } finally {
      if (tmpFile.existsSync()) {
        try {
          tmpFile.deleteSync();
        } on FileSystemException {
          // Best-effort cleanup.
        }
      }
    }
  }

  Future<void> save(DesktopSettings settings) async => saveSync(settings);
}
