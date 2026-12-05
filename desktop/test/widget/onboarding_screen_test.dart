import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'test_harness.dart';

void main() {
  group('OnboardingScreen (08b)', () {
    for (final Size viewport in const <Size>[
      Size(980, 660),
      Size(840, 560),
    ]) {
      for (final ThemeMode themeMode in const <ThemeMode>[
        ThemeMode.light,
        ThemeMode.dark,
      ]) {
        testWidgets(
          'renders cleanly without overflow at ${viewport.width.toInt()}x${viewport.height.toInt()} ($themeMode)',
          (WidgetTester tester) async {
            final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: false);
            addTearDown(sandbox.dispose);

            await setViewportSize(tester, viewport);
            await tester.pumpWidget(sandbox.buildApp(themeMode: themeMode));
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            expect(find.text('欢迎使用 agent-sync'), findsOneWidget);
            expect(find.text('standard（标准工程模板）'), findsOneWidget);
            expect(find.text('minimal（极简模板）'), findsOneWidget);
            expect(find.text('初始化并一键同步 5 个智能体'), findsOneWidget);
          },
        );
      }
    }

    testWidgets('initializes a pre-created empty default directory', (tester) async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: false);
      addTearDown(sandbox.dispose);
      Directory(sandbox.defaultAgentsDir).createSync();

      await setViewportSize(tester, const Size(980, 660));
      await tester.pumpWidget(sandbox.buildApp());
      await tester.pumpAndSettle();

      final initialize = find.text('初始化并一键同步 5 个智能体');
      expect(initialize, findsOneWidget);
      await tester.tap(initialize);
      await tester.pumpAndSettle();

      expect(sandbox.engine.initCalls, 1);
      expect(sandbox.engine.syncCalls, 1);
      expect(find.text('多智能体配置总览'), findsOneWidget);
    });

    testWidgets(
      'picks minimal template, changes dir via picker, toggles Git, and transitions to Overview',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: false);
        addTearDown(sandbox.dispose);
        final customDir = p.join(sandbox.tempRoot.path, 'custom-config');
        sandbox.picker.nextDirectory = customDir;

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(sandbox.buildApp());
        await tester.pumpAndSettle();

        await tester.tap(find.text('minimal（极简模板）'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('更改目录...'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(TextField, customDir), findsOneWidget);

        // Toggle Git init switch
        await tester.tap(find.bySemanticsLabel('同时初始化本地 Git'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('初始化并一键同步 5 个智能体'));
        await tester.pumpAndSettle();

        expect(sandbox.engine.initCalls, 1);
        expect(sandbox.engine.lastInitTemplate, TemplateKind.minimal);
        expect(sandbox.engine.lastInitGit, isTrue);
        expect(sandbox.engine.syncCalls, 1);
        expect(sandbox.engine.doctorCalls, 1);
        expect(find.text('多智能体配置总览'), findsOneWidget);
      },
    );

    testWidgets(
      'imports .zip archive, registers profile, and transitions to Overview',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: false);
        addTearDown(sandbox.dispose);

        final srcDir = p.join(sandbox.tempRoot.path, 'zip-src');
        seedCanonicalDir(srcDir);
        final zipPath = p.join(sandbox.tempRoot.path, 'backup.zip');
        await LocalArchiveExporter(env: sandbox.env).exportProfile(
          profile: AgentProfile(
            id: 'zip-src',
            name: 'zip-src',
            path: srcDir,
            createdAt: DateTime.utc(2026, 1, 1),
          ),
          outputZipPath: zipPath,
        );

        sandbox.picker.nextZipFile = zipPath;

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(sandbox.buildApp());
        await tester.pumpAndSettle();

        await tester.tap(find.text('或从已有 .zip 配置包导入...'));
        await tester.pumpAndSettle();

        expect(find.text('导入 .zip 配置包'), findsOneWidget);
        await tester.tap(find.text('导入并同步'));
        await tester.pumpAndSettle();

        expect(
          File(p.join(sandbox.defaultAgentsDir, 'global', 'instructions.md'))
              .existsSync(),
          isTrue,
        );
        expect(sandbox.engine.syncCalls, 1);
        expect(find.text('多智能体配置总览'), findsOneWidget);
      },
    );

    testWidgets(
      'displays ErrorBanner with remediation command when CLI runtime is unavailable',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: false);
        addTearDown(sandbox.dispose);
        sandbox.engine.runtimeStatusOverride = const CliRuntimeStatus(
          isAvailable: false,
          missingReason: 'Git Bash was not found.',
          remediationCommand: 'winget install --id Git.Git -e',
        );

        await setViewportSize(tester, const Size(840, 560));
        await tester.pumpWidget(sandbox.buildApp());
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('CLI 运行时不可用'), findsOneWidget);
        expect(
          find.text('winget install --id Git.Git -e'),
          findsOneWidget,
        );
      },
    );
  });
}
