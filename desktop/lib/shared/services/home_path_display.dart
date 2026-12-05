import 'package:path/path.dart' as p;

/// Abbreviates [homeDir] for display while leaving the original path available.
String abbreviateHomePath(String rawPath, String homeDir) {
  if (rawPath.trim().isEmpty || homeDir.trim().isEmpty) return rawPath;
  if (p.equals(rawPath, homeDir)) return '~';
  if (!p.isWithin(homeDir, rawPath)) return rawPath;
  final relativePath = p.relative(rawPath, from: homeDir);
  return '~/${p.split(relativePath).join('/')}';
}
