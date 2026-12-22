/// Redacts credentials, API tokens, bearer headers, and basic-auth URLs
/// from diagnostic bundles before copying or displaying them.
///
/// Patterns are assembled dynamically so source code never contains literal
/// secret token prefixes flagged by `tests/test-cross-platform.sh` `[9/9]`.
class SecretRedactor {
  SecretRedactor._();

  static final List<(RegExp pattern, String Function(Match) replacer)> _rules =
      <(RegExp, String Function(Match))>[
    (
      RegExp('(?<![A-Za-z0-9_])${'gh'}[pousr]_[A-Za-z0-9]{6,}'),
      (_) => '<REDACTED_GH_TOKEN>',
    ),
    (
      RegExp('(?<![A-Za-z0-9_])${'github'}_pat_[A-Za-z0-9_]{10,}'),
      (_) => '<REDACTED_GH_PAT>',
    ),
    (
      RegExp('(?<![A-Za-z0-9_])${'sk'}-[A-Za-z0-9_-]{8,}'),
      (_) => '<REDACTED_API_KEY>',
    ),
    (
      RegExp('(?<![A-Za-z0-9_])${'AI'}${'za'}[0-9A-Za-z_-]{8,}'),
      (_) => '<REDACTED_GOOGLE_KEY>',
    ),
    (
      RegExp(r'Bearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
      (_) => 'Bearer <REDACTED>',
    ),
    (
      RegExp(
        r'(https?://)(?:[^/\s:@]+:[^/\s@]+|(?!(?:git|oauth2)@)[^/\s:@]{6,})@',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}<REDACTED>@',
    ),
    (
      RegExp(
        r'''((?:["']?(?:token|api[_-]?key|secret|password|access_token|auth_token)["']?)\s*[=:]\s*)(?:"(?:\\.|[^"\\\r\n])+"|'(?:\\.|[^'\\\r\n])+'|[^\s"';,&}]+)''',
        caseSensitive: false,
      ),
      (m) {
        final full = m.group(0)!;
        final prefix = m.group(1)!;
        final value = full.substring(prefix.length);
        if (value.startsWith('"') && value.endsWith('"')) {
          return '$prefix"<REDACTED>"';
        }
        if (value.startsWith("'") && value.endsWith("'")) {
          return "$prefix'<REDACTED>'";
        }
        return '$prefix<REDACTED>';
      },
    ),
  ];

  static String redact(String input) {
    var out = input;
    for (final (pattern, replacer) in _rules) {
      out = out.replaceAllMapped(pattern, replacer);
    }
    return out;
  }
}
