import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/diff_models.dart';
import '../models/enums.dart';
import '../parser/frontmatter_parser.dart';
import '../parser/skills_exclude_parser.dart';

/// Read-only discovery scanner for unmanaged `SKILL.md` directories across all
/// 8 agent skill target locations (`lib/sync.sh:238-248` parity).
class UnmanagedSkillScanner {
  const UnmanagedSkillScanner();

  static List<(String, String)> _targetSpecs(EnvContext env) => <(String, String)>[
    ('public', p.join(env.homeDir, '.agents', 'skills')),
    ('claude', p.join(env.homeDir, '.claude', 'skills')),
    ('agy', p.join(env.homeDir, '.gemini', 'config', 'skills')),
    ('codex', p.join(env.homeDir, '.codex', 'skills')),
    ('cursor', p.join(env.homeDir, '.cursor', 'skills')),
    ('opencode', p.join(env.homeDir, '.config', 'opencode', 'skills')),
    ('agy-cli', p.join(env.homeDir, '.gemini', 'antigravity-cli', 'skills')),
    ('mcode', p.join(env.mcodeDataDir, 'skills')),
  ];

  List<UnmanagedSkill> scan({
    required EnvContext env,
    required String agentsDir,
    bool managedOnly = false,
    FrontmatterParser frontmatterParser = const FrontmatterParser(),
    List<DiffAgentError>? errorsOut,
  }) {
    final results = <UnmanagedSkill>[];
    final exclusions = managedOnly
        ? const SkillsExcludeParser().parseFile(
            p.join(agentsDir, 'skills', 'skills-exclude.md'),
          )
        : null;
    for (final (agentLabel, targetDir) in _targetSpecs(env)) {
      final target = ExclusionTarget.tryParse(agentLabel);
      if (managedOnly && (target == null || target == ExclusionTarget.codex)) {
        continue;
      }
      final excluded = target == null
          ? null
          : exclusions?.excludedSkillsFor(target);
      // Strictly skip missing paths, files, symlinks, and Windows junctions.
      final parentType = FileSystemEntity.typeSync(
        targetDir,
        followLinks: false,
      );
      if (parentType != FileSystemEntityType.directory) {
        continue;
      }

      final List<FileSystemEntity> children;
      try {
        children = Directory(targetDir).listSync(followLinks: false)
          ..sort((a, b) => a.path.compareTo(b.path));
      } on FileSystemException catch (e) {
        errorsOut?.add(
          DiffAgentError(
            scope: 'skills:$agentLabel',
            path: targetDir,
            message: e.message,
            osErrorCode: e.osError?.errorCode,
          ),
        );
        continue;
      }

      for (final child in children) {
        final childType = FileSystemEntity.typeSync(
          child.path,
          followLinks: false,
        );
        if (childType != FileSystemEntityType.directory) {
          continue;
        }

        final dirName = p.basename(child.path);
        if (dirName.startsWith('.') ||
            dirName.contains('.bak-') ||
            dirName.contains('.conflict-')) {
          continue;
        }

        final conflictsWithCanonical =
            FileSystemEntity.typeSync(
              p.join(agentsDir, 'skills', dirName),
              followLinks: false,
            ) !=
            FileSystemEntityType.notFound;
        if (managedOnly &&
            (!conflictsWithCanonical || excluded?.contains(dirName) == true)) {
          continue;
        }

        final skillMdPath = p.join(child.path, 'SKILL.md');
        final FileSystemEntityType skillMdType;
        try {
          skillMdType = FileSystemEntity.typeSync(skillMdPath);
        } on FileSystemException catch (e) {
          errorsOut?.add(
            DiffAgentError(
              scope: 'skills:$agentLabel:$dirName',
              path: skillMdPath,
              message: e.message,
              osErrorCode: e.osError?.errorCode,
            ),
          );
          continue;
        }
        if (skillMdType != FileSystemEntityType.file) {
          continue;
        }

        final stats = _measureSkillDirectory(
          child.path,
          scope: 'skills:$agentLabel:$dirName',
          errorsOut: errorsOut,
        );

        try {
          final skillMdContent = File(skillMdPath).readAsStringSync();
          final parsed = frontmatterParser.parseSkill(
            skillMdContent,
            dirPath: child.path,
            skillMdPath: skillMdPath,
            scriptFiles: stats.scriptFiles,
          );
          results.add(
            UnmanagedSkill(
              name: parsed.name,
              dirName: dirName,
              description: parsed.description,
              targetDir: targetDir,
              agentLabel: agentLabel,
              path: child.path,
              fileCount: stats.fileCount,
              totalBytes: stats.totalBytes,
              modifiedAt: stats.modifiedAt,
              hasScripts: stats.hasScripts,
              frontmatterValid: parsed.frontmatterValid,
              validationErrors: parsed.validationErrors,
              conflictsWithCanonical: conflictsWithCanonical,
            ),
          );
        } on FileSystemException catch (e) {
          errorsOut?.add(
            DiffAgentError(
              scope: 'skills:$agentLabel:$dirName',
              path: skillMdPath,
              message: e.message,
              osErrorCode: e.osError?.errorCode,
            ),
          );
          results.add(
            UnmanagedSkill(
              name: dirName,
              dirName: dirName,
              description: '',
              targetDir: targetDir,
              agentLabel: agentLabel,
              path: child.path,
              fileCount: stats.fileCount,
              totalBytes: stats.totalBytes,
              modifiedAt: stats.modifiedAt,
              hasScripts: stats.hasScripts,
              frontmatterValid: false,
              validationErrors: <String>['Unreadable SKILL.md: ${e.message}'],
              conflictsWithCanonical: conflictsWithCanonical,
            ),
          );
        }
      }
    }

    return results;
  }

  _SkillDirStats _measureSkillDirectory(
    String skillDirPath, {
    required String scope,
    required List<DiffAgentError>? errorsOut,
  }) {
    var fileCount = 0;
    var totalBytes = 0;
    var latestModified = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final scriptFiles = <String>[];

    try {
      final dirStat = Directory(skillDirPath).statSync();
      latestModified = dirStat.modified.toUtc();
    } on FileSystemException {
      // Best-effort root mtime.
    }

    void walk(Directory dir, {required bool inScripts}) {
      final List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: false)
          ..sort((a, b) => a.path.compareTo(b.path));
      } on FileSystemException catch (e) {
        errorsOut?.add(
          DiffAgentError(
            scope: scope,
            path: dir.path,
            message: e.message,
            osErrorCode: e.osError?.errorCode,
          ),
        );
        return;
      }

      for (final entity in entries) {
        final name = p.basename(entity.path);
        if (name.startsWith('.') ||
            name.contains('.bak-') ||
            name.contains('.conflict-')) {
          continue;
        }
        final type = FileSystemEntity.typeSync(entity.path, followLinks: false);
        if (type == FileSystemEntityType.directory) {
          walk(
            Directory(entity.path),
            inScripts:
                inScripts || (dir.path == skillDirPath && name == 'scripts'),
          );
        } else if (type == FileSystemEntityType.file) {
          fileCount++;
          if (inScripts) {
            scriptFiles.add(entity.path);
          }
          try {
            final stat = File(entity.path).statSync();
            totalBytes += stat.size;
            final modUtc = stat.modified.toUtc();
            if (modUtc.isAfter(latestModified)) {
              latestModified = modUtc;
            }
          } on FileSystemException catch (e) {
            errorsOut?.add(
              DiffAgentError(
                scope: scope,
                path: entity.path,
                message: e.message,
                osErrorCode: e.osError?.errorCode,
              ),
            );
          }
        }
      }
    }

    walk(Directory(skillDirPath), inScripts: false);

    return _SkillDirStats(
      fileCount: fileCount,
      totalBytes: totalBytes,
      modifiedAt: latestModified,
      hasScripts: scriptFiles.isNotEmpty,
      scriptFiles: scriptFiles,
    );
  }
}

class _SkillDirStats {
  const _SkillDirStats({
    required this.fileCount,
    required this.totalBytes,
    required this.modifiedAt,
    required this.hasScripts,
    required this.scriptFiles,
  });

  final int fileCount;
  final int totalBytes;
  final DateTime modifiedAt;
  final bool hasScripts;
  final List<String> scriptFiles;
}
