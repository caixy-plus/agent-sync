import 'dart:async';
import 'dart:io';

import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/features/settings/update_check.dart';
import 'package:agent_sync_desktop/features/settings/widgets/update_check_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'reopening while a check is in flight shares one release request',
    () async {
      final firstResponse = Completer<http.Response>();
      final firstRequestStarted = Completer<void>();
      var requests = 0;
      final container = ProviderContainer.test(
        overrides: [installedAppVersionProvider.overrideWith((ref) => '0.1.1')],
      );

      await http.runWithClient(
        () async {
          final firstCheck = container.read(checkForUpdateProvider)();
          await firstRequestStarted.future;
          final reopenedCheck = container.read(checkForUpdateProvider)();
          firstResponse.complete(_stableRelease());
          final results = await Future.wait([firstCheck, reopenedCheck]);

          expect(requests, 1);
          expect(results.map((result) => result.latestVersion), [
            '0.1.2',
            '0.1.2',
          ]);

          await container.read(checkForUpdateProvider)();
          expect(requests, 2);
        },
        () => MockClient((request) async {
          if (++requests > 1) return _stableRelease();
          firstRequestStarted.complete();
          return firstResponse.future;
        }),
      );
    },
  );

  test('retries a cached package version failure on the next check', () async {
    var packageReads = 0;
    var requests = 0;
    final container = ProviderContainer.test(
      overrides: [
        installedAppVersionProvider.overrideWith((ref) async {
          if (++packageReads == 1) throw StateError('Package data unavailable');
          return '0.1.1';
        }),
      ],
    );

    await http.runWithClient(
      () async {
        await expectLater(
          container.read(checkForUpdateProvider)(),
          throwsStateError,
        );
        expect(requests, 0);

        final result = await container.read(checkForUpdateProvider)();
        expect(result.currentVersion, '0.1.1');
        expect(result.latestVersion, '0.1.2');
        expect(packageReads, 2);
        expect(requests, 1);
      },
      () => MockClient((request) async {
        requests++;
        return _stableRelease();
      }),
    );
  });

  test(
    'retries a failed release request using the cached package version',
    () async {
      var packageReads = 0;
      var requests = 0;
      final container = ProviderContainer.test(
        overrides: [
          installedAppVersionProvider.overrideWith((ref) {
            packageReads++;
            return '0.1.1';
          }),
        ],
      );

      await http.runWithClient(
        () async {
          await expectLater(
            container.read(checkForUpdateProvider)(),
            throwsA(isA<HttpException>()),
          );
          final result = await container.read(checkForUpdateProvider)();
          expect(result.latestVersion, '0.1.2');
          expect(requests, 2);
          expect(packageReads, 1);
        },
        () => MockClient((request) async {
          if (++requests == 1) return http.Response('', HttpStatus.badGateway);
          return _stableRelease();
        }),
      );
    },
  );

  testWidgets('offers a copyable release link when the default browser fails', (
    tester,
  ) async {
    const url = 'https://github.com/caixy-plus/agent-sync/releases/tag/v0.1.2';
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      throw PlatformException(code: 'OPEN_FAILED');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          checkForUpdateProvider.overrideWithValue(
            () async => UpdateCheckResult(
              currentVersion: '0.1.1',
              latestVersion: '0.1.2',
              releasePage: Uri.parse(url),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const UpdateCheckDialog(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开发布页'));
    await tester.pumpAndSettle();

    expect(calls.single.method, 'launch');
    expect(calls.single.arguments['url'], url);
    expect(calls.single.arguments['useWebView'], isFalse);
    final fallback = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(fallback.data, url);
    expect(tester.takeException(), isNull);
  });
}

http.Response _stableRelease() => http.Response(
  '{"tag_name":"v0.1.2","draft":false,"prerelease":false}',
  HttpStatus.ok,
);
