import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/archive_models.dart';
import '../models/profile_models.dart';
import '../profiles/canonical_file_copier.dart';
import 'archive_directory_validation.dart';

/// Pure-Dart `.zip` exporter and security-validated importer for profiles.
class LocalArchiveExporter {
  LocalArchiveExporter({
    required this.env,
    bool? isWindowsOverride,
    DateTime Function()? now,
    this.maxEntries = 10000,
    this.maxUncompressedBytes = 256 * 1024 * 1024,
  })  : _isWindows = isWindowsOverride ?? Platform.isWindows,
        _now = now ?? DateTime.now;

  final EnvContext env;
  final bool _isWindows;
  final DateTime Function() _now;
  final int maxEntries;
  final int maxUncompressedBytes;

  // Real filesystem I/O must use the host path context so cross-platform tests
  // setting `isWindowsOverride: true` on POSIX hosts still resolve local paths.
  p.Context get _pathCtx => p.context;

  /// Exports a single [profile] to [outputZipPath].
  Future<ArchiveExportResult> exportProfile({
    required AgentProfile profile,
    required String outputZipPath,
    ArchiveExportOptions options = const ArchiveExportOptions(),
  }) async {
    final sourceDir = _pathCtx.normalize(profile.path);
    final normalizedZip = _pathCtx.normalize(outputZipPath);
    if (!Directory(sourceDir).existsSync()) {
      throw ArchiveExportException(
        'Profile directory does not exist: $sourceDir',
      );
    }
    _ensureOutputOutsideSource(normalizedZip, <String>[sourceDir]);

    final archive = Archive();
    final counts = _appendDirectoryToArchive(
      archive: archive,
      sourceRoot: sourceDir,
      archivePrefixSegments: const <String>[],
      includeGit: options.includeGit,
    );

    _writeArchiveAtomic(archive, normalizedZip);
    return ArchiveExportResult(
      outputZipPath: normalizedZip,
      fileCount: counts.fileCount,
      directoryCount: counts.directoryCount,
      totalBytes: counts.totalBytes,
      profileCount: 1,
      includedGit: options.includeGit,
    );
  }

  /// Exports all [profiles] into a multi-profile `.zip` bundle containing
  /// `agent-sync-bundle.json` and `profiles/<slug>/...`.
  Future<ArchiveExportResult> exportAllProfiles({
    required List<AgentProfile> profiles,
    required String outputZipPath,
    String? activeProfileId,
    ArchiveExportOptions options = const ArchiveExportOptions(),
  }) async {
    if (profiles.isEmpty) {
      throw const ArchiveExportException('No profiles to export.');
    }
    final normalizedZip = _pathCtx.normalize(outputZipPath);
    final sourcePaths =
        profiles.map((pr) => _pathCtx.normalize(pr.path)).toList();
    _ensureOutputOutsideSource(normalizedZip, sourcePaths);

    final archive = Archive();
    final bundleEntries = <ArchiveBundleProfileEntry>[];
    final usedSlugs = <String>{};

    var totalFiles = 0;
    var totalDirs = 0;
    var totalBytes = 0;

    for (final profile in profiles) {
      final srcDir = _pathCtx.normalize(profile.path);
      if (!Directory(srcDir).existsSync()) {
        throw ArchiveExportException(
          'Profile directory does not exist: $srcDir',
        );
      }

      var slug = _slugify(profile.name);
      var suffix = 2;
      while (usedSlugs.contains(slug)) {
        slug = '${_slugify(profile.name)}-$suffix';
        suffix++;
      }
      usedSlugs.add(slug);

      bundleEntries.add(
        ArchiveBundleProfileEntry(
          id: profile.id,
          name: profile.name,
          slug: slug,
          isDefault: profile.isDefault,
        ),
      );

      final counts = _appendDirectoryToArchive(
        archive: archive,
        sourceRoot: srcDir,
        archivePrefixSegments: <String>['profiles', slug],
        includeGit: options.includeGit,
      );
      totalFiles += counts.fileCount;
      totalDirs += counts.directoryCount;
      totalBytes += counts.totalBytes;
    }

    final manifest = <String, dynamic>{
      'schemaVersion': 1,
      'kind': 'multi-profile',
      'exportedAt': _now().toUtc().toIso8601String(),
      'activeProfileId': activeProfileId,
      'profiles': bundleEntries.map((e) => e.toJson()).toList(),
    };
    final manifestBytes = utf8.encode(
      '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
    );
    final manifestEntry = ArchiveFile.bytes(
      'agent-sync-bundle.json',
      manifestBytes,
    )
      ..mode = 0x81a4
      ..lastModTime = _now().millisecondsSinceEpoch ~/ 1000;
    archive.addFile(manifestEntry);
    totalFiles++;
    totalBytes += manifestBytes.length;

    _writeArchiveAtomic(archive, normalizedZip);
    return ArchiveExportResult(
      outputZipPath: normalizedZip,
      fileCount: totalFiles,
      directoryCount: totalDirs,
      totalBytes: totalBytes,
      profileCount: profiles.length,
      includedGit: options.includeGit,
    );
  }

  /// Inspects [zipPath] safely in memory without writing to disk.
  Future<ArchiveInspectionResult> inspectArchive(String zipPath) async =>
      _withZipEntries(zipPath, _inspectEntries);

  ArchiveInspectionResult _inspectEntries(List<_ValidatedEntry> decoded) {
    _validateNoEntryCollisions(decoded);
    var totalBytes = 0;
    var hasGlobalInstructions = false;
    ArchiveFile? bundleFile;

    for (final item in decoded) {
      if (!item.isDirectory) {
        totalBytes += item.file.size;
      }
      final joined = item.segments.join('/');
      if (joined == 'agent-sync-bundle.json' && !item.isDirectory) {
        bundleFile = item.file;
      }
      if (joined == 'global/instructions.md' && !item.isDirectory) {
        hasGlobalInstructions = true;
      }
    }

    if (bundleFile != null) {
      final bytes = _readEntryBytes(bundleFile);
      final Object? jsonObj;
      try {
        jsonObj = jsonDecode(utf8.decode(bytes));
      } on FormatException catch (e) {
        throw ArchiveValidationException(
          'Invalid JSON in agent-sync-bundle.json: ${e.message}',
        );
      }
      if (jsonObj is! Map<String, dynamic> ||
          jsonObj['profiles'] is! List<dynamic>) {
        throw const ArchiveValidationException(
          'Invalid schema in agent-sync-bundle.json.',
        );
      }
      final profiles = <ArchiveBundleProfileEntry>[];
      for (final raw in jsonObj['profiles'] as List<dynamic>) {
        if (raw is! Map<String, dynamic>) {
          throw const ArchiveValidationException(
            'Invalid profile entry in agent-sync-bundle.json.',
          );
        }
        profiles.add(ArchiveBundleProfileEntry.fromJson(raw));
      }
      return ArchiveInspectionResult(
        isMultiProfile: true,
        entryCount: decoded.length,
        totalUncompressedBytes: totalBytes,
        hasGlobalInstructions: hasGlobalInstructions,
        profiles: List<ArchiveBundleProfileEntry>.unmodifiable(profiles),
        activeProfileId: jsonObj['activeProfileId'] as String?,
      );
    }

    // Check optional single top-level wrapper directory.
    if (!hasGlobalInstructions) {
      final unwrapped = _tryUnwrapTopLevel(decoded);
      if (unwrapped != null) {
        for (final item in unwrapped) {
          if (!item.isDirectory &&
              item.segments.join('/') == 'global/instructions.md') {
            hasGlobalInstructions = true;
            break;
          }
        }
      }
    }

    return ArchiveInspectionResult(
      isMultiProfile: false,
      entryCount: decoded.length,
      totalUncompressedBytes: totalBytes,
      hasGlobalInstructions: hasGlobalInstructions,
    );
  }

  /// Validates and extracts a single-profile `.zip` archive into [targetDir].
  ///
  /// Uses a sibling staging directory and atomic rename so any security,
  /// schema, or I/O error leaves zero partial files in [targetDir] and cleans
  /// up all temporary staging directories.
  Future<ArchiveImportResult> importProfile({
    required String zipPath,
    required String targetDir,
    String? bundleProfileSlug,
  }) async {
    final normalizedTarget = _pathCtx.normalize(targetDir);
    if (FileSystemEntity.typeSync(normalizedTarget, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw ArchiveValidationException(
        'Target directory already exists: $normalizedTarget',
      );
    }

    return _withZipEntries(
      zipPath,
      (entries) => _extractEntries(entries, normalizedTarget, bundleProfileSlug),
    );
  }

  ArchiveImportResult _extractEntries(
    List<_ValidatedEntry> validated,
    String normalizedTarget,
    String? bundleProfileSlug,
  ) {
    _validateNoEntryCollisions(validated);
    final isBundle = validated.any(
      (e) => !e.isDirectory && e.segments.join('/') == 'agent-sync-bundle.json',
    );

    final List<_ValidatedEntry> entriesToExtract;
    if (isBundle) {
      if (bundleProfileSlug == null || bundleProfileSlug.trim().isEmpty) {
        throw const ArchiveValidationException(
          'Archive is a multi-profile bundle; specify bundleProfileSlug to import a single profile.',
        );
      }
      final prefix = 'profiles/${bundleProfileSlug.trim()}';
      final filtered = <_ValidatedEntry>[];
      for (final item in validated) {
        if (item.segments.length >= 2 &&
            item.segments[0] == 'profiles' &&
            item.segments[1] == bundleProfileSlug.trim()) {
          final rel = item.segments.sublist(2);
          if (rel.isNotEmpty) {
            filtered.add(
              _ValidatedEntry(
                file: item.file,
                segments: rel,
                isDirectory: item.isDirectory,
              ),
            );
          }
        }
      }
      if (filtered.isEmpty) {
        throw ArchiveValidationException(
          'Profile "$bundleProfileSlug" ($prefix) not found in bundle.',
        );
      }
      entriesToExtract = filtered;
    } else {
      final hasRootGlobal = validated.any(
        (e) => !e.isDirectory && e.segments.join('/') == 'global/instructions.md',
      );
      if (hasRootGlobal) {
        entriesToExtract = validated;
      } else {
        final unwrapped = _tryUnwrapTopLevel(validated);
        if (unwrapped == null) {
          throw const ArchiveValidationException(
            'Archive is missing required global/instructions.md.',
          );
        }
        entriesToExtract = unwrapped;
      }
    }

    final hasInstructions = entriesToExtract.any(
      (e) => !e.isDirectory && e.segments.join('/') == 'global/instructions.md',
    );
    if (!hasInstructions) {
      throw const ArchiveValidationException(
        'Archive is missing required global/instructions.md.',
      );
    }

    final parentDir = _pathCtx.dirname(normalizedTarget);
    Directory(parentDir).createSync(recursive: true);

    final slug = _slugify(_pathCtx.basename(normalizedTarget));
    final stagingDir = _pathCtx.join(
      parentDir,
      '.importing-$slug-$pid-${DateTime.now().microsecondsSinceEpoch}',
    );

    var extractedFiles = 0;
    var extractedDirs = 0;
    var restoredExecs = 0;
    var actualTotalBytes = 0;
    final warnings = <String>[];

    try {
      Directory(stagingDir).createSync(recursive: true);

      for (final item in entriesToExtract) {
        if (item.segments.isEmpty) continue;
        final destPath = _pathCtx.normalize(
          _pathCtx.joinAll(<String>[stagingDir, ...item.segments]),
        );
        if (!_pathCtx.isWithin(stagingDir, destPath)) {
          throw ArchiveSecurityException(
            'Path escapes staging directory: ${item.file.name}',
          );
        }

        if (item.isDirectory) {
          Directory(destPath).createSync(recursive: true);
          extractedDirs++;
          continue;
        }

        final bytes = _readEntryBytes(item.file);
        actualTotalBytes += bytes.length;
        if (actualTotalBytes > maxUncompressedBytes) {
          throw ArchiveSecurityException(
            'Uncompressed archive size exceeds limit ($maxUncompressedBytes bytes).',
          );
        }

        final outFile = File(destPath);
        outFile.parent.createSync(recursive: true);
        outFile.writeAsBytesSync(bytes, flush: true);
        extractedFiles++;

        if (!_isWindows && (item.file.mode & 0x49) != 0) {
          final permBits = item.file.mode & 0x1ff;
          final octal = (permBits == 0 ? 0x1ed : permBits).toRadixString(8);
          final chmodRes = Process.runSync('chmod', <String>[octal, destPath]);
          if (chmodRes.exitCode != 0) {
            final fallback =
                Process.runSync('chmod', <String>['+x', destPath]);
            if (fallback.exitCode != 0) {
              warnings.add('Failed to restore +x permission on $destPath');
            } else {
              restoredExecs++;
            }
          } else {
            restoredExecs++;
          }
        }
      }

      final stagedInstructions = File(
        _pathCtx.join(stagingDir, 'global', 'instructions.md'),
      );
      if (!stagedInstructions.existsSync()) {
        throw const ArchiveValidationException(
          'Extracted archive is missing global/instructions.md.',
        );
      }

      Directory(stagingDir).renameSync(normalizedTarget);
    } on FileSystemException catch (e) {
      throw ArchiveValidationException(
        'Archive contains conflicting or invalid filesystem paths: ${e.message}',
      );
    } finally {
      final leftover = Directory(stagingDir);
      if (leftover.existsSync()) {
        try {
          leftover.deleteSync(recursive: true);
        } on FileSystemException {
          // Best-effort staging cleanup.
        }
      }
    }

    return ArchiveImportResult(
      targetDir: normalizedTarget,
      extractedFiles: extractedFiles,
      extractedDirectories: extractedDirs,
      restoredExecutableCount: restoredExecs,
      warnings: List<String>.unmodifiable(warnings),
    );
  }

  _ExportCounts _appendDirectoryToArchive({
    required Archive archive,
    required String sourceRoot,
    required List<String> archivePrefixSegments,
    required bool includeGit,
  }) {
    var fileCount = 0;
    var dirCount = 0;
    var totalBytes = 0;

    void walk(Directory currentDir, List<String> relSegments) {
      final entries = currentDir.listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));

      for (final entity in entries) {
        final name = _pathCtx.basename(entity.path);
        final nextRel = <String>[...relSegments, name];
        if (CanonicalFileCopier.isExcludedSegments(
          nextRel,
          includeGit: includeGit,
        )) {
          continue;
        }

        final type = FileSystemEntity.typeSync(
          entity.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.link ||
            type == FileSystemEntityType.notFound) {
          continue;
        }

        final archivePath = <String>[...archivePrefixSegments, ...nextRel]
            .join('/');

        if (type == FileSystemEntityType.directory) {
          final dirEntry = ArchiveFile.directory('$archivePath/')
            ..mode = 0x1ed
            ..lastModTime =
                Directory(entity.path).statSync().modified.millisecondsSinceEpoch ~/
                    1000;
          archive.addFile(dirEntry);
          dirCount++;
          walk(Directory(entity.path), nextRel);
          continue;
        }

        if (type == FileSystemEntityType.file) {
          if (nextRel.length == 1 && nextRel.first.toLowerCase() == '.git') {
            continue;
          }
          final file = File(entity.path);
          final stat = file.statSync();
          final bytes = file.readAsBytesSync();
          final entry = ArchiveFile.bytes(archivePath, bytes)
            ..lastModTime = stat.modified.millisecondsSinceEpoch ~/ 1000
            ..mode = _computeExportMode(nextRel, stat.mode);
          archive.addFile(entry);
          fileCount++;
          totalBytes += bytes.length;
        }
      }
    }

    walk(Directory(sourceRoot), const <String>[]);
    return _ExportCounts(
      fileCount: fileCount,
      directoryCount: dirCount,
      totalBytes: totalBytes,
    );
  }

  int _computeExportMode(List<String> relSegments, int statMode) {
    if (!_isWindows) {
      return 0x8000 | (statMode & 0x1ff);
    }
    final isScript = (relSegments.length >= 4 &&
            relSegments[0] == 'skills' &&
            relSegments[2] == 'scripts') ||
        relSegments.last.endsWith('.sh');
    return isScript ? 0x81ed : 0x81a4;
  }

  void _writeArchiveAtomic(Archive archive, String outputZipPath) {
    final parent = Directory(_pathCtx.dirname(outputZipPath));
    if (!parent.existsSync()) {
      parent.createSync(recursive: true);
    }
    final bytes = ZipEncoder().encodeBytes(archive);
    final tmpPath =
        '$outputZipPath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}';
    final tmpFile = File(tmpPath);
    try {
      tmpFile.writeAsBytesSync(bytes, flush: true);
      try {
        tmpFile.renameSync(outputZipPath);
      } on FileSystemException {
        if (_isWindows && File(outputZipPath).existsSync()) {
          File(outputZipPath).writeAsBytesSync(bytes, flush: true);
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

  T _withZipEntries<T>(
    String zipPath,
    T Function(List<_ValidatedEntry>) useEntries,
  ) {
    final zipFile = File(_pathCtx.normalize(zipPath));
    if (!zipFile.existsSync()) {
      throw ArchiveImportException('Archive file does not exist: $zipPath');
    }

    final input = InputFileStream(zipFile.path);
    try {
      // ZIP entries decompress lazily from the shared file stream.
      return useEntries(_decodeAndValidateEntries(input));
    } finally {
      input.closeSync();
    }
  }

  static final RegExp _windowsReservedDevice = RegExp(
    r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$',
    caseSensitive: false,
  );
  static final RegExp _windowsForbiddenChars = RegExp(r'[<>:"|?*\x00-\x1f]');

  List<_ValidatedEntry> _decodeAndValidateEntries(InputFileStream input) {
    // Pre-scan central directory headers before ZipDecoder can decompress
    // Unix S_IFLNK symlink payloads or allocate millions of entries.
    final headerNames = <String>[];
    var headerTotalBytes = 0;
    try {
      for (final header in ZipDirectory().headers(
        input,
        verify: true,
        files: false,
      )) {
        headerNames.add(header.filename);
        if (headerNames.length > maxEntries) {
          throw ArchiveSecurityException(
            'Archive entry count exceeds limit ($maxEntries).',
          );
        }
        final hostOs = header.versionMadeBy >> 8;
        final isUnixSymlink = (hostOs == 3 || hostOs == 19) &&
            ((header.externalFileAttributes >> 16) & 0xf000) == 0xa000;
        if (isUnixSymlink) {
          throw ArchiveSecurityException(
            'Symbolic links are forbidden in archives: ${header.filename}',
          );
        }
        final isHeaderDir = header.filename.endsWith('/') ||
            header.filename.endsWith('\\') ||
            ((header.externalFileAttributes >> 16) & 0xf000) == 0x4000;
        if (!isHeaderDir) {
          if (header.uncompressedSize < 0) {
            throw ArchiveSecurityException(
              'Negative entry size in archive: ${header.filename}',
            );
          }
          if (header.uncompressedSize > maxUncompressedBytes - headerTotalBytes) {
            throw ArchiveSecurityException(
              'Archive declared uncompressed size exceeds limit ($maxUncompressedBytes bytes).',
            );
          }
          headerTotalBytes += header.uncompressedSize;
        }
      }
    } on ArchiveSecurityException {
      rethrow;
    } on ArchiveException catch (e) {
      throw ArchiveImportException('Corrupt or invalid zip archive: $e');
    } on FormatException catch (e) {
      throw ArchiveImportException('Invalid zip format: ${e.message}');
    } on RangeError catch (e) {
      throw ArchiveImportException('Truncated zip archive: $e');
    } catch (e) {
      throw ArchiveImportException('Failed to read zip central directory: $e');
    }

    validateArchiveDirectory(headerNames, maxEntries: maxEntries);

    final Archive archive;
    final entryNames = <String>[];
    try {
      archive = ZipDecoder().decodeStream(
        input,
        verify: true,
        throwOnError: true,
        callback: (entry) => entryNames.add(entry.name),
      );
    } on ArchiveException catch (e) {
      throw ArchiveImportException('Corrupt or invalid zip archive: $e');
    } on FormatException catch (e) {
      throw ArchiveImportException('Invalid zip format: ${e.message}');
    } on RangeError catch (e) {
      throw ArchiveImportException('Truncated zip archive: $e');
    } catch (e) {
      throw ArchiveImportException('Failed to read zip archive: $e');
    }

    validateArchiveDirectory(entryNames, maxEntries: maxEntries);
    if (archive.files.isEmpty) {
      throw const ArchiveValidationException('Archive contains no entries.');
    }

    final validated = <_ValidatedEntry>[];
    var declaredTotalBytes = 0;

    for (final entry in archive.files) {
      final rawName = entry.name;
      if (rawName.isEmpty || rawName.contains('\x00')) {
        throw ArchiveSecurityException(
          'Invalid or NUL-containing archive entry name.',
        );
      }

      // Reject ALL symlinks (both versionMadeBy==3 and crafted POSIX S_IFLNK mode).
      if (entry.isSymbolicLink || (entry.mode & 0xf000) == 0xa000) {
        throw ArchiveSecurityException(
          'Symbolic links are forbidden in archives: $rawName',
        );
      }

      final posixName = rawName.replaceAll('\\', '/');
      if (posixName.startsWith('/') ||
          posixName.startsWith('//') ||
          RegExp(r'^[A-Za-z]:').hasMatch(posixName)) {
        throw ArchiveSecurityException(
          'Absolute or drive-qualified path forbidden in archive: $rawName',
        );
      }

      final isDir = entry.isDirectory ||
          posixName.endsWith('/') ||
          (entry.mode & 0xf000) == 0x4000;

      final segments = posixName.split('/');
      final cleanedSegments = <String>[];
      for (var i = 0; i < segments.length; i++) {
        final seg = segments[i];
        if (seg.isEmpty) {
          if (i == segments.length - 1 && isDir) continue;
          throw ArchiveSecurityException(
            'Empty path segment in archive entry: $rawName',
          );
        }
        if (seg == '..' || seg == '.') {
          throw ArchiveSecurityException(
            'Relative traversal segment "$seg" forbidden in archive: $rawName',
          );
        }
        if (_windowsForbiddenChars.hasMatch(seg) ||
            seg.endsWith('.') ||
            seg.endsWith(' ') ||
            _windowsReservedDevice.hasMatch(seg)) {
          throw ArchiveSecurityException(
            'Unsafe path segment "$seg" forbidden in archive: $rawName',
          );
        }
        cleanedSegments.add(seg);
      }

      if (cleanedSegments.isEmpty) {
        continue;
      }

      if (!isDir && cleanedSegments.last.toLowerCase() == '.git') {
        throw ArchiveSecurityException(
          'Regular-file .git pointer is forbidden in archive: $rawName',
        );
      }

      if (!isDir) {
        if (entry.size < 0) {
          throw ArchiveSecurityException(
            'Negative entry size in archive: $rawName',
          );
        }
        if (entry.size > maxUncompressedBytes - declaredTotalBytes) {
          throw ArchiveSecurityException(
            'Archive declared uncompressed size exceeds limit ($maxUncompressedBytes bytes).',
          );
        }
        declaredTotalBytes += entry.size;
      }

      validated.add(
        _ValidatedEntry(
          file: entry,
          segments: List<String>.unmodifiable(cleanedSegments),
          isDirectory: isDir,
        ),
      );
    }

    if (validated.isEmpty) {
      throw const ArchiveValidationException(
        'Archive contains no extractable entries.',
      );
    }

    return validated;
  }

  static List<int> _readEntryBytes(ArchiveFile entry) {
    try {
      final bytes = entry.readBytes();
      if (bytes != null) return bytes;
      final dynamic raw = entry.content;
      if (raw is List<int>) return raw;
      throw ArchiveImportException(
        'Unable to read bytes for entry: ${entry.name}',
      );
    } on ArchiveException catch (e) {
      throw ArchiveImportException(
        'Corrupt compressed data in entry "${entry.name}": $e',
      );
    }
  }

  static List<_ValidatedEntry>? _tryUnwrapTopLevel(
    List<_ValidatedEntry> entries,
  ) {
    final topFolders = <String>{};
    for (final e in entries) {
      if (e.segments.isEmpty) continue;
      if (e.segments.length == 1 && !e.isDirectory) {
        return null;
      }
      topFolders.add(e.segments.first);
    }
    if (topFolders.length != 1) return null;
    final top = topFolders.first;
    if (top == 'profiles') return null;

    final unwrapped = <_ValidatedEntry>[];
    var foundGlobal = false;
    for (final e in entries) {
      if (e.segments.length <= 1) continue;
      final rest = e.segments.sublist(1);
      if (!e.isDirectory && rest.join('/') == 'global/instructions.md') {
        foundGlobal = true;
      }
      unwrapped.add(
        _ValidatedEntry(
          file: e.file,
          segments: List<String>.unmodifiable(rest),
          isDirectory: e.isDirectory,
        ),
      );
    }
    return foundGlobal ? unwrapped : null;
  }

  void _validateNoEntryCollisions(List<_ValidatedEntry> entries) {
    final seenFiles = <String>{};
    final seenDirs = <String>{};

    String normKey(List<String> segments) {
      return segments.join('/').toLowerCase();
    }

    for (final item in entries) {
      if (item.segments.isEmpty) continue;
      final fullKey = normKey(item.segments);

      for (var i = 1; i < item.segments.length; i++) {
        final ancestorKey = normKey(item.segments.sublist(0, i));
        if (seenFiles.contains(ancestorKey)) {
          throw ArchiveValidationException(
            'Archive path "${item.segments.join('/')}" collides with file "${item.segments.sublist(0, i).join('/')}".',
          );
        }
        seenDirs.add(ancestorKey);
      }

      if (item.isDirectory) {
        if (seenFiles.contains(fullKey)) {
          throw ArchiveValidationException(
            'Archive directory "${item.segments.join('/')}" collides with an existing file entry.',
          );
        }
        seenDirs.add(fullKey);
      } else {
        if (seenFiles.contains(fullKey)) {
          throw ArchiveValidationException(
            'Archive contains duplicate file entry "${item.segments.join('/')}".',
          );
        }
        if (seenDirs.contains(fullKey)) {
          throw ArchiveValidationException(
            'Archive file "${item.segments.join('/')}" collides with a directory path.',
          );
        }
        seenFiles.add(fullKey);
      }
    }
  }

  void _ensureOutputOutsideSource(
    String normalizedZip,
    List<String> sourceDirs,
  ) {
    final resolvedZip = _resolveExistingAncestors(normalizedZip);
    final cmpZip = _isWindows ? resolvedZip.toLowerCase() : resolvedZip;
    for (final dir in sourceDirs) {
      final resolvedDir = _resolveExistingAncestors(dir);
      final cmpDir = _isWindows ? resolvedDir.toLowerCase() : resolvedDir;
      if (cmpZip == cmpDir || _pathCtx.isWithin(cmpDir, cmpZip)) {
        throw ArchiveExportException(
          'Output zip path "$normalizedZip" must not be inside source profile "$dir".',
        );
      }
    }
  }

  String _resolveExistingAncestors(String rawPath) {
    var current = _pathCtx.normalize(rawPath);
    final trailing = <String>[];

    while (true) {
      final type = FileSystemEntity.typeSync(current, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        try {
          final resolvedBase = type == FileSystemEntityType.directory
              ? Directory(current).resolveSymbolicLinksSync()
              : File(current).resolveSymbolicLinksSync();
          if (trailing.isEmpty) {
            return _pathCtx.normalize(resolvedBase);
          }
          return _pathCtx.normalize(
            _pathCtx.joinAll(<String>[resolvedBase, ...trailing.reversed]),
          );
        } on FileSystemException {
          // If dangling symlink or unresolvable, fall through to parent walk.
        }
      }

      final parent = _pathCtx.dirname(current);
      if (parent == current) {
        return _pathCtx.normalize(rawPath);
      }
      trailing.add(_pathCtx.basename(current));
      current = parent;
    }
  }

  static String _slugify(String raw) {
    final lower = raw.trim().toLowerCase();
    final replaced = lower.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final trimmed = replaced.replaceAll(RegExp(r'^-+|-+$'), '');
    return trimmed.isEmpty ? 'profile' : trimmed;
  }
}

class _ValidatedEntry {
  const _ValidatedEntry({
    required this.file,
    required this.segments,
    required this.isDirectory,
  });

  final ArchiveFile file;
  final List<String> segments;
  final bool isDirectory;
}

class _ExportCounts {
  const _ExportCounts({
    required this.fileCount,
    required this.directoryCount,
    required this.totalBytes,
  });

  final int fileCount;
  final int directoryCount;
  final int totalBytes;
}
