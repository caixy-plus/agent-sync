import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:path/path.dart' as p;

typedef SkillFileStamps = Map<String, (DateTime, int)>;

enum SkillChangeKind {
  added('新增'),
  updated('更新'),
  removed('移除');

  const SkillChangeKind(this.label);
  final String label;
}

class SkillDirectoryChange {
  const SkillDirectoryChange({
    required this.path,
    required this.kind,
    required this.hasSameName,
  });

  final String path;
  final SkillChangeKind kind;
  final bool hasSameName;

  String get name => p.basename(path);
  String get label => hasSameName ? '${kind.label} · 同名待核对' : kind.label;
}

/// Tracks real, locally installed skills for read-only change detection.
class SkillDirectoryInventory {
  SkillDirectoryInventory(this.roots, this.profilePath);

  final Set<String> roots;
  final String profilePath;
  final Map<String, (DateTime, int)> _known = {};

  static bool isRealDirectory(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) ==
      FileSystemEntityType.directory;

  static bool _isSkill(String path) =>
      isRealDirectory(p.dirname(path)) &&
      isRealDirectory(path) &&
      _fileStamp(path) != null;

  static (DateTime, int)? _fileStamp(String path) {
    final stat = FileStat.statSync(p.join(path, 'SKILL.md'));
    return stat.type == FileSystemEntityType.file
        ? (stat.modified, stat.size)
        : null;
  }

  Set<String> poll(String root, {required bool exists, required bool initial}) {
    final current = <String, (DateTime, int)>{};
    if (exists) {
      final entries = Directory(
        root,
      ).listSync(followLinks: false).whereType<Directory>();
      for (final entry in entries) {
        final name = p.basename(entry.path);
        if (name.startsWith('.') ||
            name.contains('.bak-') ||
            name.contains('.conflict-')) {
          continue;
        }
        final stamp = _fileStamp(entry.path);
        if (stamp != null) current[entry.path] = stamp;
      }
    }
    if (initial) {
      _known.addAll(current);
      return {};
    }
    return {
      for (final entry in current.entries)
        if (_known[entry.key] != entry.value) entry.key,
      for (final path in _known.keys)
        if (p.dirname(path) == root && !current.containsKey(path)) path,
    };
  }

  Map<String, SkillFileStamps> snapshotFiles(
    String root,
    bool Function(String) shouldIgnore,
  ) {
    if (!isRealDirectory(root)) return {};
    final snapshot = <String, SkillFileStamps>{};
    for (final skill in Directory(
      root,
    ).listSync(followLinks: false).whereType<Directory>()) {
      if (p.basename(skill.path).startsWith('.') ||
          shouldIgnore(skill.path) ||
          !_isSkill(skill.path)) {
        continue;
      }
      final files = <String, (DateTime, int)>{};
      final directories = [skill];
      while (directories.isNotEmpty) {
        for (final entry in directories.removeLast().listSync(
          followLinks: false,
        )) {
          if (shouldIgnore(entry.path)) continue;
          if (entry is Directory) {
            directories.add(entry);
          } else if (entry is File) {
            final stamp = entry.statSync();
            files[entry.path] = (stamp.modified, stamp.size);
          }
        }
      }
      snapshot[skill.path] = files;
    }
    return snapshot;
  }

  Set<String> changesSince(
    String root,
    Map<String, SkillFileStamps> before,
    bool Function(String) shouldIgnore,
  ) {
    final after = snapshotFiles(root, shouldIgnore);
    return {
      for (final path in {...before.keys, ...after.keys})
        if (!mapEquals(before[path], after[path])) path,
    };
  }

  List<SkillDirectoryChange> reconcile(Set<String> candidates) {
    final changes = <SkillDirectoryChange>[];
    for (final path in candidates) {
      final wasPresent = _known.containsKey(path);
      final root = p.dirname(path);
      final stamp = isRealDirectory(root) && isRealDirectory(path)
          ? _fileStamp(path)
          : null;
      if (!wasPresent && stamp == null) continue;
      if (stamp != null) {
        _known[path] = stamp;
      } else {
        _known.remove(path);
      }
      final name = p.basename(path);
      changes.add(
        SkillDirectoryChange(
          path: path,
          kind: stamp == null
              ? SkillChangeKind.removed
              : wasPresent
              ? SkillChangeKind.updated
              : SkillChangeKind.added,
          hasSameName:
              stamp != null &&
              (FileSystemEntity.typeSync(
                        p.join(profilePath, 'skills', name),
                        followLinks: false,
                      ) !=
                      FileSystemEntityType.notFound ||
                  roots.any(
                    (other) => other != root && _isSkill(p.join(other, name)),
                  )),
        ),
      );
    }
    return changes;
  }
}
