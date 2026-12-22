import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/enums.dart';

/// Result of copying or merging canonical files between directories.
class CanonicalCopyStats {
  const CanonicalCopyStats({
    required this.createdCount,
    required this.overwrittenCount,
    required this.skippedCount,
  });

  final int createdCount;
  final int overwrittenCount;
  final int skippedCount;
}

/// Shared canonical file filtering and safe recursive directory copy utility.
///
/// Excludes `.generated/`, `sync.lock`, `.DS_Store`, `*.bak-*`, `*.conflict-*`,
/// symlinks, and optionally `.git/` (or `.git/*.lock` when `includeGit` is true).
/// Preserves dotfiles, empty directories, and POSIX executable (`+x`) bits.
class CanonicalFileCopier {
  CanonicalFileCopier({bool? isWindowsOverride})
      : _isWindows = isWindowsOverride ?? Platform.isWindows;

  final bool _isWindows;

  /// Returns `true` if [relativePosixSegments] should be excluded from canonical
  /// clones, templates, or archives.
  static bool isExcludedSegments(
    List<String> relativePosixSegments, {
    bool includeGit = false,
  }) {
    if (relativePosixSegments.isEmpty) return false;
    for (var i = 0; i < relativePosixSegments.length; i++) {
      final seg = relativePosixSegments[i];
      if (seg.isEmpty) continue;
      if (seg == '.generated' || seg == 'sync.lock' || seg == '.DS_Store') {
        return true;
      }
      if (seg.contains('.bak-') || seg.contains('.conflict-')) {
        return true;
      }
      if (seg == '.git') {
        if (!includeGit) return true;
        // When including `.git`, still exclude transient git lock files.
        final last = relativePosixSegments.last;
        if (relativePosixSegments.length > i + 1 && last.endsWith('.lock')) {
          return true;
        }
      }
    }
    return false;
  }

  /// Recursively copies canonical files from [sourceDir] into [destDir].
  CanonicalCopyStats copyDirectory({
    required String sourceDir,
    required String destDir,
    TemplateApplyMode mode = TemplateApplyMode.overwriteCanonical,
    bool includeGit = false,
  }) {
    final srcRoot = Directory(p.normalize(sourceDir));
    if (!srcRoot.existsSync()) {
      throw FileSystemException('Source directory does not exist', sourceDir);
    }
    final normalizedDest = p.normalize(destDir);
    if (FileSystemEntity.typeSync(normalizedDest, followLinks: false) ==
        FileSystemEntityType.link) {
      throw FileSystemException(
        'Refusing to copy into symlinked destination directory',
        destDir,
      );
    }
    final dstRoot = Directory(normalizedDest);
    if (!dstRoot.existsSync()) {
      dstRoot.createSync(recursive: true);
    }

    var created = 0;
    var overwritten = 0;
    var skipped = 0;

    void walk(Directory currentSrc, List<String> relSegments) {
      final entries = currentSrc.listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));

      for (final entity in entries) {
        final name = p.basename(entity.path);
        final nextSegments = <String>[...relSegments, name];
        if (isExcludedSegments(nextSegments, includeGit: includeGit)) {
          continue;
        }

        final type = FileSystemEntity.typeSync(
          entity.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.link ||
            type == FileSystemEntityType.notFound) {
          // Never traverse or copy symlinks to prevent symlink escapes.
          continue;
        }

        final dstPath = p.joinAll(<String>[dstRoot.path, ...nextSegments]);
        final dstType =
            FileSystemEntity.typeSync(dstPath, followLinks: false);
        if (type == FileSystemEntityType.directory) {
          if (dstType == FileSystemEntityType.link) {
            if (mode == TemplateApplyMode.addMissingOnly) {
              skipped++;
              continue;
            }
            Link(dstPath).deleteSync();
          }
          final targetSubdir = Directory(dstPath);
          if (!targetSubdir.existsSync()) {
            targetSubdir.createSync(recursive: true);
          }
          walk(Directory(entity.path), nextSegments);
          continue;
        }

        if (type == FileSystemEntityType.file) {
          final srcFile = File(entity.path);
          final dstFile = File(dstPath);
          final exists = dstType != FileSystemEntityType.notFound;
          if (exists && mode == TemplateApplyMode.addMissingOnly) {
            skipped++;
            continue;
          }

          if (dstType == FileSystemEntityType.link) {
            Link(dstPath).deleteSync();
          }
          final parent = dstFile.parent;
          if (!parent.existsSync()) {
            parent.createSync(recursive: true);
          }
          final bytes = srcFile.readAsBytesSync();
          dstFile.writeAsBytesSync(bytes, flush: true);

          if (!_isWindows) {
            final modeBits = srcFile.statSync().mode;
            if ((modeBits & 0x49) != 0) {
              final octal = (modeBits & 0x1ff).toRadixString(8);
              final chmodRes = Process.runSync('chmod', <String>[octal, dstPath]);
              if (chmodRes.exitCode != 0) {
                Process.runSync('chmod', <String>['+x', dstPath]);
              }
            }
          }

          if (exists) {
            overwritten++;
          } else {
            created++;
          }
        }
      }
    }

    walk(srcRoot, const <String>[]);
    return CanonicalCopyStats(
      createdCount: created,
      overwrittenCount: overwritten,
      skippedCount: skipped,
    );
  }
}
