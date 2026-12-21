import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/diff_resolution_providers.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/features/diff/widgets/diff_resolution_history_card.dart';
import 'package:agent_sync_desktop/features/diff/widgets/handoff_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'test_harness.dart';

void main() {
  group('DiffResolutionHistoryCard on DiffScreen', () {
    testWidgets(
      'records handoff baseline, ingests AI JSON report on rescan, and expands file diff without overflow at 840x560 (1.5x)',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: false);
        addTearDown(sandbox.dispose);

        await tester.runAsync(() async {
          final realEngine = CliEngineAdapter(env: sandbox.env);
          await realEngine.initConfig(
            targetDir: sandbox.defaultAgentsDir,
            template: TemplateKind.minimal,
          );
          await realEngine.sync(agentsDir: sandbox.defaultAgentsDir);
        });

        // Create a local drift on Cursor rule so AiHandoff tracks the resolution.
        final cursorRulesDir = p.join(sandbox.homeDir, '.cursor', 'rules');
        Directory(cursorRulesDir).createSync(recursive: true);
        final driftedMdc = p.join(cursorRulesDir, 'tool-guidance.mdc');
        File(driftedMdc).writeAsStringSync(
          '---\ndescription: Local edit\nalwaysApply: false\n---\n# Drifted\n',
        );

        final fakeBin = Directory(p.join(sandbox.tempRoot.path, 'bin'))
          ..createSync(recursive: true);
        final fakeAgy = File(
          p.join(fakeBin.path, Platform.isWindows ? 'agy.cmd' : 'agy'),
        )..writeAsStringSync('#!/bin/sh\nexit 0\n');
        if (!Platform.isWindows) {
          Process.runSync('chmod', <String>['+x', fakeAgy.path]);
        }

        final launcher = AgentCliLauncher(
          env: sandbox.env,
          processRunner: sandbox.processRunner,
          probeStandardLocations: true,
          standardSearchDirsOverride: <String>[fakeBin.path],
          hostEnvOverride: <String, String>{'PATH': fakeBin.path},
          isExecutableOverride: (String path) => path == fakeAgy.path,
        );

        const viewport = Size(840, 560);
        await setViewportSize(tester, viewport);
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: viewport,
              textScaler: TextScaler.linear(1.5),
            ),
            child: sandbox.buildApp(
              initialTab: AppTab.diff,
              cliLauncher: launcher,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(DiffScreen), findsOneWidget);

        // Launch handoff to AGY.
        final agyBtn = find.descendant(
          of: find.byType(AiHandoffCard),
          matching: find.text('AGY'),
        );
        await tester.ensureVisible(agyBtn);
        await tester.tap(agyBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(DiffResolutionHistoryCard), findsOneWidget);
        expect(find.text('等待修复完成'), findsOneWidget);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(DiffScreen)),
        );
        final pending = container.read(diffResolutionControllerProvider).first;
        expect(pending.reportFilePath, isNotNull);

        // Simulate agent updating canonical file, syncing target, and writing rationale JSON.
        final instrFile =
            File(p.join(sandbox.defaultAgentsDir, 'global', 'instructions.md'));
        instrFile.writeAsStringSync(
          '${instrFile.readAsStringSync()}\nMerged cross-platform note.\n',
        );
        await tester.runAsync(() async {
          final realEngine = CliEngineAdapter(env: sandbox.env);
          await realEngine.sync(agentsDir: sandbox.defaultAgentsDir);
        });
        File(pending.reportFilePath!).writeAsStringSync(
          jsonEncode(<String, dynamic>{
            'summary': '归并跨平台规则并同步 Cursor 目标文件',
            'why': '保留本地兼容性说明并消除规则漂移。',
            'changes': <String>['global/instructions.md：补充跨平台备注'],
          }),
        );

        final rescanBtn = find.text('重新扫描');
        await tester.ensureVisible(rescanBtn);
        await tester.tap(rescanBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('已修复'), findsOneWidget);
        expect(find.text('智能体修复说明'), findsOneWidget);
        expect(find.text('归并跨平台规则并同步 Cursor 目标文件'), findsOneWidget);
        expect(find.text('保留本地兼容性说明并消除规则漂移。'), findsOneWidget);
        expect(find.text('global/instructions.md'), findsOneWidget);

        // Expand inline unified diff viewer for changed file.
        final fileRow = find.text('global/instructions.md');
        await tester.ensureVisible(fileRow);
        await tester.tap(fileRow);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.textContaining('+Merged cross-platform note.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'toggle loads and displays recent Git commit diffs lazily on DiffScreen',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: false);
        addTearDown(sandbox.dispose);

        await tester.runAsync(() async {
          final realEngine = CliEngineAdapter(env: sandbox.env);
          await realEngine.initConfig(
            targetDir: sandbox.defaultAgentsDir,
            template: TemplateKind.minimal,
          );
          await realEngine.sync(agentsDir: sandbox.defaultAgentsDir);

          Process.runSync(
            'git',
            <String>['-C', sandbox.defaultAgentsDir, 'init', '-b', 'main'],
          );
          Process.runSync(
            'git',
            <String>['-C', sandbox.defaultAgentsDir, 'config', 'user.email', 'test@example.com'],
          );
          Process.runSync(
            'git',
            <String>['-C', sandbox.defaultAgentsDir, 'config', 'user.name', 'Test'],
          );
          Process.runSync(
            'git',
            <String>['-C', sandbox.defaultAgentsDir, 'add', '-A'],
          );
          Process.runSync(
            'git',
            <String>['-C', sandbox.defaultAgentsDir, 'commit', '-m', 'chore: initial'],
          );

          File(p.join(sandbox.defaultAgentsDir, 'README.md')).writeAsStringSync(
            '# Profile Readme\nRebased remote notes.\n',
          );
          Process.runSync(
            'git',
            <String>['-C', sandbox.defaultAgentsDir, 'add', '-A'],
          );
          Process.runSync(
            'git',
            <String>['-C', sandbox.defaultAgentsDir, 'commit', '-m', 'fix: rebase agent config'],
          );
        });

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(
            initialTab: AppTab.diff,
            processRunnerOverride: _SyncGitProcessRunner(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('配置套最近 Git 提交变更'), findsNothing);
        await tester.tap(find.text('查看修复与提交记录'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(DiffResolutionHistoryCard), findsOneWidget);
        expect(find.text('配置套最近 Git 提交变更'), findsOneWidget);
        expect(find.text('fix: rebase agent config'), findsOneWidget);

        await tester.tap(find.text('fix: rebase agent config'));
        await tester.pumpAndSettle();
        expect(find.text('README.md'), findsOneWidget);

        await tester.tap(find.text('README.md'));
        await tester.pumpAndSettle();
        expect(find.textContaining('+Rebased remote notes.'), findsOneWidget);
      },
    );
  });
}

class _SyncGitProcessRunner implements ProcessRunner {
  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  }) async {
    final res = Process.runSync(
      executable,
      arguments,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    return EngineResult(
      exitCode: res.exitCode,
      stdout: res.stdout.toString(),
      stderr: res.stderr.toString(),
      duration: Duration.zero,
      executable: executable,
      arguments: arguments,
    );
  }
}
