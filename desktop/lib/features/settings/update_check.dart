import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:pub_semver/pub_semver.dart';

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    required this.latestVersion,
    this.releasePage,
  });

  final String currentVersion;
  final String latestVersion;
  final Uri? releasePage;
}

/// Checks the project's public GitHub releases.
class UpdateChecker {
  UpdateChecker({Uri? endpoint, Duration timeout = const Duration(seconds: 10)})
    : _endpoint =
          endpoint ??
          Uri.https('api.github.com', '/repos/$_repo/releases/latest'),
      _timeout = timeout;

  static const _repo = 'caixy-plus/agent-sync';
  static final _stableTag = RegExp(
    r'^v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)$',
  );

  final Uri _endpoint;
  final Duration _timeout;

  Future<UpdateCheckResult> check(String installedVersion) async {
    final installed = Version.parse(installedVersion);
    // Pub's comparator orders build metadata. Updates compare release precedence.
    final current = Version.parse(installed.toString().split('+').first);
    final client = http.Client();
    try {
      final response = await client
          .get(
            _endpoint,
            headers: const {
              HttpHeaders.acceptHeader: 'application/vnd.github+json',
              HttpHeaders.userAgentHeader: 'Agent-Sync',
            },
          )
          .timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'GitHub returned HTTP ${response.statusCode}',
          uri: _endpoint,
        );
      }
      final Object? release = jsonDecode(utf8.decode(response.bodyBytes));
      if (release case {
        'tag_name': final String tag,
        'draft': false,
        'prerelease': false,
      } when _stableTag.hasMatch(tag)) {
        final latest = Version.parse(tag.substring(1));
        return UpdateCheckResult(
          currentVersion: current.toString(),
          latestVersion: latest.toString(),
          releasePage: latest > current
              ? Uri.https('github.com', '/$_repo/releases/tag/$tag')
              : null,
        );
      }
      throw const FormatException('Missing or invalid stable release tag');
    } finally {
      client.close();
    }
  }
}
