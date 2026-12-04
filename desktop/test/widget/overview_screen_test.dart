import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'test_harness.dart';

void main() {
  group('OverviewScreen (01 & 08a)', () {
    for (final Size viewport in const <Size>[
      Size(980, 660),
      Size(840, 560),
    ]) {
      for (final ThemeMode themeMode in const <ThemeMode>[
        ThemeMode.light,
        ThemeMode.dark,
      ]) {
        testWidgets(
          'renders 5 agent cards, template card, CLI bar, diff & 3D budget without overflow at ${viewport.width.toInt()}x${viewport.height.toInt()} ($themeMode)',
          (WidgetTester tester) async {
            final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
            addTearDown(sandbox.dispose);

            // Put oversized consolidated file to ensure Overview ignores it
            // (`includeConsolidatedIfPresent: false`) so budget stays healthy.
            Directory(p.join(sandbox.defaultAgentsDir, '.generated'))
                .createSync(recursive: true);
            File(
              p.join(
                sandbox.defaultAgentsDir,
                '.generated',
                'AGENTS.consolidated.md',
              ),
            ).writeAsStringSync('line\n' * 300);

            await setViewportSize(tester, viewport);
            await tester.pumpWidget(sandbox.buildApp(themeMode: themeMode));
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            expect(find.text('多智能体配置总览'), findsOneWidget);
            expect(find.text('Antigravity (AGY)'), findsOneWidget);
            expect(find.text('Claude Code'), findsWidgets);
            expect(find.text('Codex'), findsWidgets);
            expect(find.text('Cursor'), findsOneWidget);
            expect(find.text('OpenCode'), findsWidgets);
            expect(find.text('模板与备份概览'), findsOneWidget);
            expect(find.text('一致性探测提醒'), findsOneWidget);
            expect(find.text('3D 指令预算健康度'), findsOneWidget);
            expect(find.text('行数上限'), findsOneWidget);
            expect(find.text('体积上限'), findsOneWidget);
            expect(find.text('单行长度'), findsOneWidget);
            expect(find.text('达标'), findsOneWidget);
          },
        );
      }
    }

    for (final restored in [false, true]) {
      testWidgets('OpenCode plugin warning opens current Hooks status (restored=$restored)',
          (tester) async {
        final sandbox = IsolatedWidgetSandbox.create();
        addTearDown(sandbox.dispose);
        await setViewportSize(tester, const Size(1200, 820));
        await tester.pumpWidget(sandbox.buildApp());
        await tester.pumpAndSettle();

        final plugin = File(p.join(sandbox.homeDir, '.config', 'opencode',
            'plugins', 'agents-md-guard.js'));
        if (restored) {
          plugin.parent.createSync(recursive: true);
          plugin.writeAsStringSync(AgentTargetParser.opencodeBridgeMarker);
        }
        await tester.tap(find.text('插件未挂载'));
        await tester.pumpAndSettle();
        expect(find.text(plugin.path), findsOneWidget);
        expect(find.text('tool.execute.before / tool.execute.after'),
            restored ? findsOneWidget : findsNothing);
        expect(sandbox.engine.syncCalls, 0);
      });
    }

    testWidgets(
      'opens DoctorReportDialog and shows anti-CLS syncing state without unmounting cards',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(sandbox.buildApp());
        await tester.pumpAndSettle();

        // Trigger Doctor
        await tester.tap(find.text('健康检查'));
        await tester.pumpAndSettle();
        expect(find.text('Doctor 环境健康检查报告'), findsOneWidget);
        expect(find.text('All 5 agents verified'), findsOneWidget);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();

        // Trigger anti-CLS sync
        sandbox.engine.pendingSyncCompleter = Completer<void>();
        await tester.tap(find.text('立即同步'));
        await tester.pump();

        expect(find.text('同步中'), findsWidgets);
        // Cards remain mounted during sync (no full-screen spinner swap)
        expect(find.text('Antigravity (AGY)'), findsOneWidget);
        expect(find.text('3D 指令预算健康度'), findsOneWidget);

        sandbox.engine.pendingSyncCompleter!.complete();
        await tester.pumpAndSettle();
        expect(sandbox.engine.syncCalls, 1);
      },
    );

    testWidgets(
      'CLI quick launcher runs detected CLI with cwd = activeProfile.path',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        final fakeBin = p.join(sandbox.tempRoot.path, 'bin', Platform.isWindows ? 'claude.cmd' : 'claude');
        Directory(p.dirname(fakeBin)).createSync(recursive: true);
        File(fakeBin).writeAsStringSync('#!/bin/sh\nexit 0\n');

        final launcher = AgentCliLauncher(
          env: sandbox.env,
          processRunner: sandbox.processRunner,
          probeStandardLocations: false,
          standardSearchDirsOverride: <String>[p.dirname(fakeBin)],
          hostEnvOverride: <String, String>{'PATH': p.dirname(fakeBin)},
          isExecutableOverride: (String path) => path == fakeBin,
        );

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(sandbox.buildApp(cliLauncher: launcher));
        await tester.pumpAndSettle();

        // Tap Claude Code pill inside CLI Quick Launcher Bar
        await tester.tap(find.text('Claude Code').first);
        await tester.pumpAndSettle();

        expect(sandbox.processRunner.calls, isNotEmpty);
        final last = sandbox.processRunner.calls.last;
        expect(
          last.args.any((String a) => a.contains(sandbox.defaultAgentsDir)) ||
              last.cwd == p.normalize(sandbox.defaultAgentsDir),
          isTrue,
        );
      },
    );

    testWidgets(
      'P3: corrupt profiles.json surfaces retry action and recovers without restarting app',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        Directory(sandbox.stateDir).createSync(recursive: true);
        final regFile = File(p.join(sandbox.stateDir, 'profiles.json'));
        regFile.writeAsStringSync('{corrupt');

        await setViewportSize(tester, const Size(840, 560));
        await tester.pumpWidget(sandbox.buildApp());
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.textContaining('profiles.json'), findsWidgets);
        expect(find.text('重新加载'), findsOneWidget);

        // Fix corrupt profiles.json and trigger retry directly from Overview.
        regFile.deleteSync();
        await tester.tap(find.text('重新加载'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('重新加载'), findsNothing);
        expect(find.text('Antigravity (AGY)'), findsOneWidget);
      },
    );
  });
}
