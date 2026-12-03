/// Options controlling `.zip` export behavior in `LocalArchiveExporter`.
class ArchiveExportOptions {
  const ArchiveExportOptions({
    this.includeGit = true,
  });

  final bool includeGit;
}

/// Summary returned after exporting a single profile or multi-profile bundle.
class ArchiveExportResult {
  const ArchiveExportResult({
    required this.outputZipPath,
    required this.fileCount,
    required this.directoryCount,
    required this.totalBytes,
    required this.profileCount,
    required this.includedGit,
  });

  final String outputZipPath;
  final int fileCount;
  final int directoryCount;
  final int totalBytes;
  final int profileCount;
  final bool includedGit;
}

/// Entry inside `agent-sync-bundle.json` for multi-profile `.zip` archives.
class ArchiveBundleProfileEntry {
  const ArchiveBundleProfileEntry({
    required this.id,
    required this.name,
    required this.slug,
    required this.isDefault,
  });

  final String id;
  final String name;
  final String slug;
  final bool isDefault;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'slug': slug,
        'isDefault': isDefault,
      };

  static ArchiveBundleProfileEntry fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final slug = json['slug'];
    final isDefault = json['isDefault'];
    if (id is! String || name is! String || slug is! String) {
      throw const ArchiveValidationException(
        'Invalid profile entry in agent-sync-bundle.json.',
      );
    }
    return ArchiveBundleProfileEntry(
      id: id,
      name: name,
      slug: slug,
      isDefault: isDefault is bool ? isDefault : false,
    );
  }
}

/// Read-only inspection result for a `.zip` archive before importing.
class ArchiveInspectionResult {
  const ArchiveInspectionResult({
    required this.isMultiProfile,
    required this.entryCount,
    required this.totalUncompressedBytes,
    required this.hasGlobalInstructions,
    this.profiles = const <ArchiveBundleProfileEntry>[],
    this.activeProfileId,
  });

  final bool isMultiProfile;
  final int entryCount;
  final int totalUncompressedBytes;
  final bool hasGlobalInstructions;
  final List<ArchiveBundleProfileEntry> profiles;
  final String? activeProfileId;
}

/// Summary returned after validated `.zip` import into `targetDir`.
class ArchiveImportResult {
  const ArchiveImportResult({
    required this.targetDir,
    required this.extractedFiles,
    required this.extractedDirectories,
    required this.restoredExecutableCount,
    this.warnings = const <String>[],
  });

  final String targetDir;
  final int extractedFiles;
  final int extractedDirectories;
  final int restoredExecutableCount;
  final List<String> warnings;
}

class ArchiveSecurityException implements Exception {
  const ArchiveSecurityException(this.message);

  final String message;

  @override
  String toString() => 'ArchiveSecurityException: $message';
}

class ArchiveValidationException implements Exception {
  const ArchiveValidationException(this.message);

  final String message;

  @override
  String toString() => 'ArchiveValidationException: $message';
}

class ArchiveImportException implements Exception {
  const ArchiveImportException(this.message);

  final String message;

  @override
  String toString() => 'ArchiveImportException: $message';
}

class ArchiveExportException implements Exception {
  const ArchiveExportException(this.message);

  final String message;

  @override
  String toString() => 'ArchiveExportException: $message';
}
