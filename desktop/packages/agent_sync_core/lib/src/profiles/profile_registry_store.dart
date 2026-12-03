import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/profile_models.dart';
import 'profile_path_guard.dart';

/// Atomic JSON persistence, in-process async mutex, default-profile
/// auto-discovery, change stream, and registry uniqueness/validation invariants
/// for `<appDataDir>/profiles.json`.
class ProfileRegistryStore {
  ProfileRegistryStore({
    required this.env,
    bool? isWindowsOverride,
    DateTime Function()? now,
  })  : _isWindows = isWindowsOverride ?? Platform.isWindows,
        _now = now ?? DateTime.now,
        _pathGuard = ProfilePathGuard(
          env: env,
          isWindowsOverride: isWindowsOverride,
        );

  final EnvContext env;
  final bool _isWindows;
  final DateTime Function() _now;
  final ProfilePathGuard _pathGuard;

  Future<void> _queue = Future<void>.value();

  final StreamController<ProfileRegistry> _changesController =
      StreamController<ProfileRegistry>.broadcast();

  Stream<ProfileRegistry> get changes => _changesController.stream;

  String get registryPath => p.join(env.appDataDir, 'profiles.json');

  bool existsSync() => File(registryPath).existsSync();

  /// Serializes read-modify-write operations in the current isolate.
  Future<T> synchronized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Loads `<appDataDir>/profiles.json` under the registry mutex,
  /// auto-discovering `env.defaultAgentsDir` on first load if requested.
  Future<ProfileRegistry> loadOrDiscover({bool autoDiscoverDefault = true}) {
    return synchronized(() async {
      return loadOrDiscoverSync(autoDiscoverDefault: autoDiscoverDefault);
    });
  }

  /// Synchronous variant of [loadOrDiscover] for callers already executing
  /// inside [synchronized].
  ProfileRegistry loadOrDiscoverSync({bool autoDiscoverDefault = true}) {
    final existing = readSync();
    if (existing != null) {
      return existing;
    }

    if (!autoDiscoverDefault) {
      return const ProfileRegistry();
    }

    final defaultPath = normalizeProfilePath(env.defaultAgentsDir);
    if (!Directory(defaultPath).existsSync()) {
      return const ProfileRegistry();
    }

    final defaultProfile = AgentProfile(
      id: 'default',
      name: 'default',
      path: defaultPath,
      createdAt: _now().toUtc(),
      isDefault: true,
    );
    final discovered = ProfileRegistry(
      schemaVersion: 1,
      activeProfileId: defaultProfile.id,
      profiles: List<AgentProfile>.unmodifiable(<AgentProfile>[defaultProfile]),
    );
    persistAndEmit(discovered);
    return discovered;
  }

  /// Atomically writes [registry] to `<appDataDir>/profiles.json` and emits
  /// an event on [changes] if not disposed.
  void persistAndEmit(ProfileRegistry registry) {
    writeSync(registry);
    if (!_changesController.isClosed) {
      _changesController.add(registry);
    }
  }

  /// Reads `<appDataDir>/profiles.json`. Returns `null` if the file does not
  /// exist. Throws [ProfileRegistryException] on corrupt JSON without modifying disk.
  ProfileRegistry? readSync() {
    final file = File(registryPath);
    if (!file.existsSync()) return null;

    final String raw;
    try {
      raw = file.readAsStringSync();
    } on FileSystemException catch (e) {
      throw ProfileRegistryException(
        'Failed to read $registryPath: ${e.message}',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (e) {
      throw ProfileRegistryException(
        'Corrupt JSON in $registryPath: ${e.message}',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw ProfileRegistryException(
        'Invalid registry root in $registryPath: expected JSON object.',
      );
    }
    try {
      return ProfileRegistry.fromJson(decoded);
    } on TypeError catch (e) {
      throw ProfileRegistryException(
        'Invalid field types in $registryPath: $e',
      );
    }
  }

  /// Atomically writes [registry] to `<appDataDir>/profiles.json`.
  void writeSync(ProfileRegistry registry) {
    writeJsonAtomicSync(registryPath, registry.toJson());
  }

  /// Atomically writes arbitrary JSON object to [targetPath] via temp + rename.
  void writeJsonAtomicSync(String targetPath, Map<String, dynamic> payload) {
    final parentDir = Directory(p.dirname(targetPath));
    if (!parentDir.existsSync()) {
      parentDir.createSync(recursive: true);
    }

    final encoded = '${const JsonEncoder.withIndent('  ').convert(payload)}\n';
    final tmpPath =
        '$targetPath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}';
    final tmpFile = File(tmpPath);
    try {
      tmpFile.writeAsStringSync(encoded, flush: true);
      try {
        tmpFile.renameSync(targetPath);
      } on FileSystemException {
        if (_isWindows && File(targetPath).existsSync()) {
          File(targetPath).writeAsStringSync(encoded, flush: true);
        } else {
          rethrow;
        }
      }
    } finally {
      if (tmpFile.existsSync()) {
        try {
          tmpFile.deleteSync();
        } on FileSystemException {
          // Best-effort temp cleanup.
        }
      }
    }
  }

  String validateProfileName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const ProfileValidationException('Name must not be empty.');
    }
    return trimmed;
  }

  String? normalizeOptional(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  String normalizeProfilePath(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) {
      throw const ProfileValidationException('Profile path must not be empty.');
    }
    return p.normalize(trimmed);
  }

  void ensureUniqueName(
    ProfileRegistry registry,
    String name, {
    String? excludingId,
  }) {
    final lower = name.toLowerCase();
    for (final profile in registry.profiles) {
      if (excludingId != null && profile.id == excludingId) continue;
      if (profile.name.trim().toLowerCase() == lower) {
        throw ProfileConflictException(
          'A profile named "$name" already exists.',
        );
      }
    }
  }

  void ensureUniquePath(ProfileRegistry registry, String normalizedPath) {
    final comparable = _pathGuard.comparablePath(normalizedPath);
    for (final profile in registry.profiles) {
      if (_pathGuard.comparablePath(profile.path) == comparable) {
        throw ProfileConflictException(
          'Profile "${profile.name}" already uses path "$normalizedPath".',
        );
      }
    }
  }

  String allocateUniqueId(ProfileRegistry registry, String baseSlug) {
    var candidate = baseSlug;
    var index = 2;
    while (registry.findById(candidate) != null) {
      candidate = '$baseSlug-$index';
      index++;
    }
    return candidate;
  }

  static String slugify(String raw) {
    final lower = raw.trim().toLowerCase();
    final replaced = lower.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final trimmed = replaced.replaceAll(RegExp(r'^-+|-+$'), '');
    return trimmed.isEmpty ? 'profile' : trimmed;
  }

  Future<void> dispose() async {
    await _changesController.close();
  }
}
