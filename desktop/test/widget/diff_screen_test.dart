import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/skill_change_providers.dart';
import 'package:agent_sync_desktop/core/watcher/directory_watcher_service.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/features/diff/widgets/git_divergence_card.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import 'test_harness.dart';

void main() {
  group('DiffScreen (04 / 04b)', () {
    testWidgets(
      'keeps skill changes in the app when system notifications are disabled',
      (tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);
        final target = p.join(sandbox.homeDir, '.claude', 'skills');
        Directory(target).createSync(recursive: true);
        final events = StreamController<WatchEvent>.broadcast();
        addTearDown(events.close);
        final quietEvents = StreamController<WatchEvent>.broadcast();
        addTearDown(quietEvents.close);
        final watcher = DirectoryWatcherService(
          env: sandbox.env,
          engine: sandbox.engine,
          watcherFactory: (path) =>
              path == target ? events.stream : quietEvents.stream,
          debounceDuration: const Duration(milliseconds: 30),
        );
        addTearDown(watcher.dispose);
        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(initialTab: AppTab.diff, watcherOverride: watcher),
        );
        await tester.pumpAndSettle();
        await watcher.start(agentsDir: sandbox.defaultAgentsDir);

        sandbox.addUnmanagedSkillToHome('recent-skill');
        events.add(
          WatchEvent(
            ChangeType.ADD,
            p.join(target, 'recent-skill', 'SKILL.md'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        await tester.runAsync(watcher.stop);
        await tester.pumpAndSettle();

        expect(find.text('recent-skill'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.diff));
        await tester.pumpAndSettle();
        expect(find.text('recent-skill'), findsOneWidget);
        final change = find.text('recent-skill');
        final container = ProviderScope.containerOf(tester.element(change));
        final view = find.descendant(
          of: find.byType(DiffScreen),
          matching: find.byType(Scrollable),
        ).first;
        final position = tester.state<ScrollableState>(view).position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        final inbox = container.read(skillChangeInboxProvider.notifier);
        inbox.focus(p.join(target, 'recent-skill'));
        await tester.pumpAndSettle();
        expect(position.pixels, 0);
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        inbox.focus(p.join(target, 'recent-skill'));
        await tester.pumpAndSettle();
        expect(position.pixels, 0);
        await tester.tap(find.byTooltip('标为已处理'));
        await tester.pumpAndSettle();
        expect(find.text('recent-skill'), findsNothing);
        expect(
          File(p.join(target, 'recent-skill', 'SKILL.md')).existsSync(),
          isTrue,
        );
        expect(sandbox.engine.syncCalls, 0);
      },
    );

    for (final Size viewport in const <Size>[
      Size(980, 660),
      Size(840, 560),
    ]) {
      for (final ThemeMode themeMode in const <ThemeMode>[
        ThemeMode.light,
        ThemeMode.dark,
      ]) {
        for (final double scale in const <double>[1.0, 1.5]) {
          testWidgets(
            'renders populated Diff Center without overflow at ${viewport.width.toInt()}x${viewport.height.toInt()} ($themeMode, ${scale}x)',
            (WidgetTester tester) async {
              final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
              addTearDown(sandbox.dispose);

              // Seed unmanaged skill with scripts + conflict with canonical
              final conflictSkillDir =
                  p.join(sandbox.homeDir, '.claude', 'skills', 'code-review');
              Directory(p.join(conflictSkillDir, 'scripts'))
                  .createSync(recursive: true);
              File(p.join(conflictSkillDir, 'SKILL.md')).writeAsStringSync(
                '---\nname: code-review\ndescription: Local conflicting copy\n---\nBody\n',
              );
              File(p.join(conflictSkillDir, 'scripts', 'run.sh'))
                  .writeAsStringSync('#!/bin/sh\necho hi\n');

              // Seed content drift on Cursor global/rule
              final cursorRulesDir = p.join(sandbox.homeDir, '.cursor', 'rules');
              Directory(cursorRulesDir).createSync(recursive: true);
              File(p.join(cursorRulesDir, 'tool-guidance.mdc'))
                  .writeAsStringSync(
                '---\ndescription: Modified locally\nalwaysApply: false\n---\n# Changed locally\n',
              );

              await setViewportSize(tester, viewport);
              await tester.pumpWidget(
                MediaQuery(
                  data: MediaQueryData(
                    size: viewport,
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: sandbox.buildApp(
                    themeMode: themeMode,
                    initialTab: AppTab.diff,
                  ),
                ),
              );
              await tester.pumpAndSettle();

              expect(tester.takeException(), isNull);
              expect(find.text('技能探测与跨智能体 Diff 检查'), findsOneWidget);
              expect(find.text('code-review'), findsOneWidget);
              expect(find.text('SSOT 同名冲突'), findsOneWidget);
              expect(find.text('含脚本'), findsOneWidget);
              expect(find.text('只读对比 · 不自动修改'), findsOneWidget);
              // Read-only invariant: zero adopt button
              expect(find.textContaining('立即纳管'), findsNothing);
              expect(find.textContaining('自动纳管'), findsNothing);
              expect(find.textContaining('--adopt'), findsNothing);
            },
          );
        }
      }
    }

    testWidgets(
      'renders 04b clean EmptyStateView when synced while keeping AiHandoffCard interactive, and opens dir read-only',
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
        sandbox.addUnmanagedSkillToHome('local-helper');

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(initialTab: AppTab.diff),
        );
        await tester.pumpAndSettle();

        expect(find.text('6 个智能体配置完全一致'), findsOneWidget);
        expect(find.text('local-helper'), findsNothing);
        await tester.tap(find.text('查看本机技能与规则'));
        await tester.pumpAndSettle();
        expect(find.text('local-helper'), findsOneWidget);

        // Read-only open directory button
        await tester.tap(find.text('打开目录'));
        await tester.pumpAndSettle();
        expect(
          sandbox.opener.openedDirs,
          contains(p.join(sandbox.homeDir, '.claude', 'skills', 'local-helper')),
        );
        expect(sandbox.engine.syncCalls, 0);

        // Switch preset task chip to 3D budget trimming
        await tester.tap(find.text('精简 3D 预算'));
        await tester.pumpAndSettle();
        expect(find.textContaining('3D instruction budget'), findsOneWidget);

        // Missing CLI button navigates to Settings after snackbar CTA or shows snackbar
        await tester.tap(find.text('Claude Code'));
        await tester.pumpAndSettle();
        expect(find.textContaining('未检测到 claude CLI'), findsOneWidget);
      },
    );

    testWidgets(
      'UnifiedDiffPanel clears visible search input when active profile switches',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        final secondDir = p.join(sandbox.homeDir, 'profile-two');
        seedCanonicalDir(secondDir);
        final manager = ProfileManager(
          env: sandbox.env,
          engine: sandbox.engine,
        );
        await manager.loadRegistry(autoDiscoverDefault: true);
        final second = await manager.registerExistingProfile(
          name: 'profile-two',
          path: secondDir,
          setActive: false,
        );
        await manager.dispose();

        // Seed 3 drift files so the search bar (>2 drifts) is rendered.
        final cursorRules = p.join(sandbox.homeDir, '.cursor', 'rules');
        Directory(cursorRules).createSync(recursive: true);
        for (final name in <String>['tool-guidance.mdc', 'frontend-ui.mdc', 'extra-a.mdc']) {
          File(p.join(cursorRules, name)).writeAsStringSync('drifted $name\n');
        }

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.diff));
        await tester.pumpAndSettle();

        final searchField = find.widgetWithText(TextFormField, '筛选 Agent 或文件...');
        expect(searchField, findsOneWidget);
        await tester.enterText(searchField, 'frontend');
        await tester.pumpAndSettle();
        expect(find.text('frontend'), findsOneWidget);

        final container = ProviderScope.containerOf(
          tester.element(find.text('技能探测与跨智能体 Diff 检查')),
        );
        await container.read(workspaceControllerProvider.notifier).switchProfile(second.id);
        await tester.pumpAndSettle();

        expect(find.text('frontend'), findsNothing);
      },
    );

    for (final ThemeMode themeMode in const <ThemeMode>[
      ThemeMode.light,
      ThemeMode.dark,
    ]) {
      testWidgets(
        'surfaces Git divergence from Overview to Diff Center with auto-selected resolveGitConflict prompt without overflow ($themeMode, 840x560, 1.5x)',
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

            final bareRemote =
                Directory(p.join(sandbox.tempRoot.path, 'origin.git'))
                  ..createSync(recursive: true);
            final cloneDir = p.join(sandbox.tempRoot.path, 'clone');
            Process.runSync('git', <String>['init', '--bare', bareRemote.path]);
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
              <String>['-C', sandbox.defaultAgentsDir, 'remote', 'add', 'origin', bareRemote.path],
            );
            Process.runSync(
              'git',
              <String>['-C', sandbox.defaultAgentsDir, 'add', '-A'],
            );
            Process.runSync(
              'git',
              <String>['-C', sandbox.defaultAgentsDir, 'commit', '-m', 'base'],
            );
            Process.runSync(
              'git',
              <String>['-C', sandbox.defaultAgentsDir, 'push', '-u', 'origin', 'main'],
            );

            Process.runSync(
              'git',
              <String>['clone', '--branch', 'main', bareRemote.path, cloneDir],
            );
            Process.runSync(
              'git',
              <String>['-C', cloneDir, 'config', 'user.email', 'other@example.com'],
            );
            Process.runSync(
              'git',
              <String>['-C', cloneDir, 'config', 'user.name', 'Other'],
            );
            File(p.join(cloneDir, 'README.md'))
                .writeAsStringSync('# Remote divergence\n');
            Process.runSync('git', <String>['-C', cloneDir, 'add', '-A']);
            Process.runSync(
              'git',
              <String>['-C', cloneDir, 'commit', '-m', 'remote commit'],
            );
            Process.runSync(
              'git',
              <String>['-C', cloneDir, 'push', 'origin', 'main'],
            );

            File(p.join(sandbox.defaultAgentsDir, 'README.md'))
                .writeAsStringSync('# Local divergence\n');
            Process.runSync(
              'git',
              <String>['-C', sandbox.defaultAgentsDir, 'add', '-A'],
            );
            Process.runSync(
              'git',
              <String>['-C', sandbox.defaultAgentsDir, 'commit', '-m', 'local commit'],
            );
            Process.runSync(
              'git',
              <String>['-C', sandbox.defaultAgentsDir, 'fetch', 'origin', 'main'],
            );
          });

          const viewport = Size(840, 560);
          await setViewportSize(tester, viewport);
          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(
                size: viewport,
                textScaler: TextScaler.linear(1.5),
              ),
              child: sandbox.buildApp(
                themeMode: themeMode,
                initialTab: AppTab.overview,
                processRunnerOverride: _SyncGitRunner(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byType(OverviewScreen), findsOneWidget);
          expect(find.text('远端已分叉'), findsOneWidget);
          expect(find.textContaining('转交智能体合并冲突'), findsWidgets);
          expect(find.text('定时备份: 远端已分叉 (待合并)'), findsOneWidget);

          final handoffBtn = find.text('转交智能体合并冲突').first;
          await tester.ensureVisible(handoffBtn);
          await tester.tap(handoffBtn);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byType(DiffScreen), findsOneWidget);
          expect(find.byType(GitDivergenceCard), findsOneWidget);
          expect(find.text('配置套 Git 远端分支已分叉（云端版本差异）'), findsOneWidget);
          expect(find.text('领先 1 · 落后 1'), findsOneWidget);
          expect(find.textContaining('local commit'), findsWidgets);
          expect(find.textContaining('remote commit'), findsWidgets);
          expect(find.text('解决 Git 分叉与冲突'), findsOneWidget);
          expect(find.textContaining('Git Branch Divergence & Conflict:'), findsOneWidget);
          expect(find.textContaining('Status: Healthy'), findsNothing);
        },
      );
    }
  });
}

class _SyncGitRunner implements ProcessRunner {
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
