import '../models/archive_models.dart';

/// Validate the original ZIP directory, before entries are keyed by name.
void validateArchiveDirectory(List<String> names, {required int maxEntries}) {
  if (names.length > maxEntries) {
    throw ArchiveSecurityException(
      'Archive entry count (${names.length}) exceeds limit ($maxEntries).',
    );
  }
  final seen = <String>{};
  for (final name in names) {
    if (!seen.add(name)) {
      throw ArchiveValidationException('Archive contains duplicate entry "$name".');
    }
  }
}
