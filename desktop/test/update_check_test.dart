import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_desktop/features/settings/update_check.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late Uri endpoint;
  late String responseBody;
  late int statusCode;
  late bool stallResponse;
  late List<({String method, String path, String? accept})> requests;

  setUp(() async {
    requests = [];
    responseBody = jsonEncode({
      'tag_name': 'v0.1.10',
      'draft': false,
      'prerelease': false,
      'html_url': 'https://example.invalid/download',
    });
    statusCode = HttpStatus.ok;
    stallResponse = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    endpoint = Uri.http('127.0.0.1:${server.port}', '/releases/latest');
    server.listen((request) {
      requests.add((
        method: request.method,
        path: request.uri.path,
        accept: request.headers.value(HttpHeaders.acceptHeader),
      ));
      if (stallResponse) return;
      request.response
        ..statusCode = statusCode
        ..write(responseBody);
      unawaited(request.response.close());
    });
  });

  tearDown(() => server.close(force: true));

  test('compares version components numerically and links to GitHub', () async {
    final result = await UpdateChecker(endpoint: endpoint).check('0.1.9');

    expect(requests, [
      (
        method: 'GET',
        path: '/releases/latest',
        accept: 'application/vnd.github+json',
      ),
    ]);
    expect(result.currentVersion, '0.1.9');
    expect(result.latestVersion, '0.1.10');
    expect(
      result.releasePage,
      Uri.parse(
        'https://github.com/caixy-plus/agent-sync/releases/tag/v0.1.10',
      ),
    );
  });

  test('ignores build metadata when selecting an update', () async {
    final result = await UpdateChecker(endpoint: endpoint).check('0.1.10+42');

    expect(result.currentVersion, '0.1.10');
    expect(result.latestVersion, '0.1.10');
    expect(result.releasePage, isNull);
  });

  test('does not offer to downgrade a newer installed version', () async {
    final result = await UpdateChecker(endpoint: endpoint).check('0.2.0');

    expect(result.releasePage, isNull);
  });

  test('reports an unsuccessful HTTP response as a check failure', () async {
    statusCode = HttpStatus.forbidden;

    await expectLater(
      UpdateChecker(endpoint: endpoint).check('0.1.1'),
      throwsA(isA<HttpException>()),
    );
  });

  test('times out a server that leaves its response open', () async {
    stallResponse = true;

    await expectLater(
      UpdateChecker(
        endpoint: endpoint,
        timeout: const Duration(milliseconds: 80),
      ).check('0.1.1'),
      throwsA(isA<TimeoutException>()),
    );
  });

  for (final (description, payload) in [
    (
      'an invalid tag',
      {'tag_name': 'latest', 'draft': false, 'prerelease': false},
    ),
    ('a draft', {'tag_name': 'v0.1.10', 'draft': true, 'prerelease': false}),
    (
      'a prerelease',
      {'tag_name': 'v0.1.10-rc.1', 'draft': false, 'prerelease': true},
    ),
  ]) {
    test('reports $description as a check failure', () async {
      responseBody = jsonEncode(payload);

      await expectLater(
        UpdateChecker(endpoint: endpoint).check('0.1.1'),
        throwsFormatException,
      );
    });
  }
}
