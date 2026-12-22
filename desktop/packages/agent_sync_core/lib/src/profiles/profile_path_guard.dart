import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/profile_models.dart';

/// Internal symlink-aware path comparison and protected-directory deletion guard
/// for profile directories.
class ProfilePathGuard {
  ProfilePathGuard({
    required this.env,
    bool? isWindowsOverride,
  }) : _isWindows = isWindowsOverride ?? Platform.isWindows;

  final EnvContext env;
  final bool _isWindows;

  // Real filesystem I/O must use the host path context so cross-platform tests
  // setting `isWindowsOverride: true` on POSIX hosts still resolve local paths.
  p.Context get _pathCtx => p.context;

  String comparablePath(String path) {
    final norm = _pathCtx.normalize(path);
    return _isWindows ? norm.toLowerCase() : norm;
  }

  String canonicalComparablePath(String rawPath) {
    final ctx = _pathCtx;
    var current = ctx.normalize(rawPath);
    final trailingSegments = <String>[];

    while (true) {
      final entityType =
          FileSystemEntity.typeSync(current, followLinks: false);
      if (entityType != FileSystemEntityType.notFound) {
        try {
          final FileSystemEntity entity = switch (entityType) {
            FileSystemEntityType.directory => Directory(current),
            FileSystemEntityType.link => Link(current),
            _ => File(current),
          };
          final resolved = entity.resolveSymbolicLinksSync();
          final joined = trailingSegments.isEmpty
              ? resolved
              : ctx.joinAll(<String>[resolved, ...trailingSegments.reversed]);
          return comparablePath(joined);
        } on FileSystemException {
          // Broken symlink or unreadable segment: walk up to parent.
        }
      }
      final parent = ctx.dirname(current);
      if (parent == current) {
        break;
      }
      final base = ctx.basename(current);
      if (base.isNotEmpty && base != '.') {
        trailingSegments.add(base);
      }
      current = parent;
    }

    return comparablePath(rawPath);
  }

  void assertSafeToDeleteDirectory(
    String targetPath, {
    Iterable<String> extraProtectedPaths = const <String>[],
  }) {
    final normalized = _pathCtx.normalize(targetPath);
    final targetCandidates = <String>{
      comparablePath(normalized),
      canonicalComparablePath(normalized),
    };
    if (FileSystemEntity.typeSync(normalized, followLinks: false) ==
        FileSystemEntityType.link) {
      try {
        final linkTargetRaw = Link(normalized).targetSync();
        final linkTargetAbs = _pathCtx.isAbsolute(linkTargetRaw)
            ? linkTargetRaw
            : _pathCtx.join(_pathCtx.dirname(normalized), linkTargetRaw);
        targetCandidates.add(comparablePath(linkTargetAbs));
        targetCandidates.add(canonicalComparablePath(linkTargetAbs));
      } on FileSystemException {
        // Ignore unreadable symlink target; lexical/canonical checks remain.
      }
    }

    final protected = <String>[
      env.defaultAgentsDir,
      env.homeDir,
      env.toolDir,
      env.appDataDir,
      ...extraProtectedPaths,
    ];
    for (final pPath in protected) {
      final protectedCandidates = <String>{
        comparablePath(pPath),
        canonicalComparablePath(pPath),
      };
      for (final targetCmp in targetCandidates) {
        for (final pCmp in protectedCandidates) {
          if (pCmp == targetCmp || _pathCtx.isWithin(targetCmp, pCmp)) {
            throw ProfileConflictException(
              'Refusing to delete protected directory: $targetPath',
            );
          }
        }
      }
    }
    for (final candidate in targetCandidates) {
      if (_pathCtx.dirname(candidate) == candidate) {
        throw ProfileConflictException(
          'Refusing to delete root directory: $targetPath',
        );
      }
    }
  }

  void deleteDirectoryOrSymlink(String targetPath) {
    final entityType =
        FileSystemEntity.typeSync(targetPath, followLinks: false);
    if (entityType == FileSystemEntityType.link) {
      Link(targetPath).deleteSync();
    } else {
      final dir = Directory(targetPath);
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    }
  }
}
