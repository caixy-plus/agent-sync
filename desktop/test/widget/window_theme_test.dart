import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_harness.dart';

void main() {
  testWidgets(
    'native title bar tracks the canvas in light, dark and system modes',
    (tester) async {
      const channel = MethodChannel('agent_sync/window_theme');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final dispatcher = tester.platformDispatcher;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: false);
      addTearDown(sandbox.dispose);
      await setViewportSize(tester, const Size(980, 660));

      Future<void> check(
        ThemeMode mode,
        Brightness system,
        Brightness expected,
      ) async {
        dispatcher.platformBrightnessTestValue = system;
        await tester.pumpWidget(sandbox.buildApp(themeMode: mode));
        await tester.pumpAndSettle();
        final theme = Theme.of(tester.element(find.byType(Scaffold).first));
        expect(theme.brightness, expected);
        expect(calls, isNotEmpty);
        expect(calls.last.method, 'apply');
        expect(calls.last.arguments['dark'], expected == Brightness.dark);
        expect(
          calls.last.arguments['background'],
          theme.scaffoldBackgroundColor.toARGB32() & 0xffffff,
        );
      }

      await check(ThemeMode.dark, Brightness.light, Brightness.dark);
      await check(ThemeMode.light, Brightness.dark, Brightness.light);
      await check(ThemeMode.system, Brightness.dark, Brightness.dark);
      dispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(calls.last.arguments['dark'], false);
      expect(calls.last.arguments['background'], 0xf7f8fa);
    },
  );
}
