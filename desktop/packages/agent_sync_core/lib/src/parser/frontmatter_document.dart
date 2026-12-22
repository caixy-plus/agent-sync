import 'package:yaml/yaml.dart';

/// Result of splitting an optional `--- ... ---` YAML frontmatter block from a
/// markdown document.
class FrontmatterSplit {
  const FrontmatterSplit({
    required this.hasFrontmatter,
    required this.frontmatter,
    required this.frontmatterLines,
    required this.body,
  });

  final bool hasFrontmatter;
  final String frontmatter;
  final List<String> frontmatterLines;
  final String body;
}

/// Result of parsing raw YAML frontmatter into a string-keyed map.
class YamlParseResult {
  const YamlParseResult({required this.map, this.error});

  final Map<String, dynamic> map;
  final String? error;
}

/// Internal helpers for YAML/frontmatter syntax mechanics, line normalization,
/// quoting, and ignored-markdown filtering shared by `parser/` and `diff/`.
abstract final class FrontmatterDocument {
  static final RegExp _unquotedGlobLinePattern =
      RegExp(r'^(\s*(?:paths|globs|glob)\s*:\s*)(.+)$');

  /// Plain (unquoted) YAML scalars limited to `A-Za-z0-9._-`.
  static final RegExp _plainYamlScalar = RegExp(r'^[A-Za-z0-9._-]+$');

  static String normalizeLineEndings(String raw) =>
      raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

  static String trimBlankEdgeLines(String raw) {
    final normalized = normalizeLineEndings(raw);
    final lines = normalized.split('\n');
    var start = 0;
    var end = lines.length - 1;
    while (start <= end && lines[start].trim().isEmpty) {
      start++;
    }
    while (end >= start && lines[end].trim().isEmpty) {
      end--;
    }
    if (start > end) return '';
    return '${lines.sublist(start, end + 1).join('\n')}\n';
  }

  static FrontmatterSplit split(String normalized) {
    final lines = normalized.split('\n');
    if (lines.length >= 2 && lines[0] == '---') {
      var endIdx = -1;
      for (var i = 1; i < lines.length; i++) {
        if (lines[i] == '---') {
          endIdx = i;
          break;
        }
      }
      if (endIdx > 0) {
        final fmLines = lines.sublist(1, endIdx);
        var bStart = endIdx + 1;
        var bEnd = lines.length - 1;
        while (bStart <= bEnd && lines[bStart].isEmpty) {
          bStart++;
        }
        while (bEnd >= bStart && lines[bEnd].isEmpty) {
          bEnd--;
        }
        final body = bStart <= bEnd
            ? '${lines.sublist(bStart, bEnd + 1).join('\n')}\n'
            : '';
        return FrontmatterSplit(
          hasFrontmatter: true,
          frontmatter: fmLines.join('\n'),
          frontmatterLines: fmLines,
          body: body,
        );
      }
    }
    return FrontmatterSplit(
      hasFrontmatter: false,
      frontmatter: '',
      frontmatterLines: const <String>[],
      body: normalized,
    );
  }

  static YamlParseResult tryParseYamlMap(String rawYaml) {
    if (rawYaml.trim().isEmpty) {
      return const YamlParseResult(map: <String, dynamic>{});
    }
    try {
      final doc = loadYaml(rawYaml);
      if (doc == null) {
        return const YamlParseResult(map: <String, dynamic>{});
      }
      if (doc is! YamlMap) {
        return const YamlParseResult(
          map: <String, dynamic>{},
          error: 'frontmatter must be a YAML mapping',
        );
      }
      final out = <String, dynamic>{};
      for (final entry in doc.entries) {
        out[entry.key.toString()] = entry.value;
      }
      return YamlParseResult(map: out);
    } on YamlException catch (e) {
      // Retry once after quoting unquoted glob wildcards on `paths`/`globs`/`glob`
      // lines (which `lib/sync.sh` accepts as raw CSV scalars).
      final sanitized = _quoteUnquotedGlobLines(rawYaml);
      if (sanitized != rawYaml) {
        try {
          final retryDoc = loadYaml(sanitized);
          if (retryDoc is YamlMap) {
            final out = <String, dynamic>{};
            for (final entry in retryDoc.entries) {
              out[entry.key.toString()] = entry.value;
            }
            return YamlParseResult(map: out);
          }
        } on YamlException {
          // Fall through to report the original YAML error.
        }
      }
      return YamlParseResult(
        map: const <String, dynamic>{},
        error: e.message,
      );
    }
  }

  static String _quoteUnquotedGlobLines(String rawYaml) {
    final lines = rawYaml.split('\n');
    var changed = false;
    final out = <String>[];
    for (final line in lines) {
      final match = _unquotedGlobLinePattern.firstMatch(line);
      if (match != null) {
        final prefix = match.group(1)!;
        final val = match.group(2)!.trim();
        if (val.isNotEmpty && !val.startsWith('"') && !val.startsWith("'")) {
          if (val.startsWith('[') && val.endsWith(']')) {
            final inner = val.substring(1, val.length - 1);
            final quotedItems = inner
                .split(',')
                .map(unquote)
                .where((item) => item.isNotEmpty)
                .map(yamlQuote)
                .join(', ');
            final replacement = '$prefix[$quotedItems]';
            if (replacement != line) {
              out.add(replacement);
              changed = true;
              continue;
            }
          } else if (val.contains('*') ||
              (val.startsWith('[') && val.contains(']'))) {
            out.add('$prefix${yamlQuote(val)}');
            changed = true;
            continue;
          }
        }
      }
      out.add(line);
    }
    return changed ? out.join('\n') : rawYaml;
  }

  static Map<String, String> parseFrontmatterLines(
    List<String> fmLines, {
    Set<String> foldMultilineKeys = const <String>{},
  }) {
    final result = <String, String>{};
    String? multilineKey;
    for (final ln in fmLines) {
      final st = ln.trim();
      if (st.isEmpty || st.startsWith('#')) continue;
      if (multilineKey != null && RegExp(r'^\s+\S').hasMatch(ln)) {
        final prev = result[multilineKey] ?? '';
        result[multilineKey] = prev.isEmpty ? st : '$prev $st';
        continue;
      }
      multilineKey = null;
      final colon = ln.indexOf(':');
      if (colon <= 0) continue;
      final key = ln.substring(0, colon).trim();
      final val = ln.substring(colon + 1).trim();
      if (foldMultilineKeys.contains(key) &&
          (val == '>' || val == '>-' || val == '|' || val == '|-')) {
        multilineKey = key;
        result[key] = '';
      } else {
        result[key] = unquote(val);
      }
    }
    return result;
  }

  static List<String> extractLineList(
    List<String> fmLines,
    List<String> keys,
  ) {
    final items = <String>[];
    var inList = false;
    for (final ln in fmLines) {
      final st = ln.trim();
      if (st.isEmpty || st.startsWith('#')) continue;
      if (inList && RegExp(r'^\s*-\s+').hasMatch(ln)) {
        final rawItem = ln.replaceFirst(RegExp(r'^\s*-\s+'), '');
        final cleaned = unquote(rawItem);
        if (cleaned.isNotEmpty) items.add(cleaned);
        continue;
      }
      inList = false;
      final colon = ln.indexOf(':');
      if (colon <= 0) continue;
      final key = ln.substring(0, colon).trim();
      final val = ln.substring(colon + 1).trim();
      if (keys.contains(key)) {
        if (val.isEmpty) {
          inList = true;
        } else {
          var raw = val;
          if (raw.startsWith('[') && raw.endsWith(']')) {
            raw = raw.substring(1, raw.length - 1);
          } else {
            raw = unquote(raw);
          }
          for (final part in raw.split(',')) {
            final cleaned = unquote(part);
            if (cleaned.isNotEmpty) items.add(cleaned);
          }
        }
      }
    }
    return items;
  }

  static String? readScalar(Map<String, dynamic> map, String key) {
    if (!map.containsKey(key) || map[key] == null) return null;
    final v = map[key];
    if (v is YamlList || v is YamlMap) return null;
    return v.toString();
  }

  static List<String>? readStringList(dynamic value) {
    if (value == null) return null;
    if (value is YamlList) {
      return value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (value is List<dynamic>) {
      return value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (value is String) {
      return value
          .split(',')
          .map((e) => unquote(e.trim()))
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return null;
  }

  static String unquote(String raw) {
    final s = raw.trim();
    if (s.length >= 2) {
      if (s.startsWith('"') && s.endsWith('"')) {
        return s
            .substring(1, s.length - 1)
            .replaceAll(r'\"', '"')
            .replaceAll(r'\\', r'\');
      }
      if (s.startsWith("'") && s.endsWith("'")) {
        return s.substring(1, s.length - 1);
      }
    }
    return s;
  }

  static String yamlQuote(String value) {
    final normalized = value
        .replaceAll('\r\n', ' ')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ');
    final escaped = normalized.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return '"$escaped"';
  }

  /// Renders a YAML scalar: plain when the value only contains safe
  /// characters, otherwise double-quoted.
  ///
  /// Mirrors `yaml_scalar()` in `lib/sync.sh`.
  static String yamlScalar(String value) {
    if (value.isEmpty) return yamlQuote(value);
    if (_plainYamlScalar.hasMatch(value)) return value;
    return yamlQuote(value);
  }

  static String collapseWhitespace(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();

  static bool isIgnoredMarkdownName(String baseName, String ext) {
    if (baseName == 'README.md') return true;
    if (baseName.startsWith('.')) return true;
    if (baseName.contains('.bak-') || baseName.contains('.conflict-')) {
      return true;
    }
    return !baseName.endsWith(ext);
  }
}
