import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/core_providers.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/features/skills/widgets/skills_exclusion_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'test_harness.dart';

void main() {
  group('SkillsScreen (03, 03b, 03c)', () {
    testWidgets('opens skill conversations in a terminal and confirms removal',
        (WidgetTester tester) async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);
      final invalidSkill = File(p.join(
        sandbox.env.defaultAgentsDir, 'skills', 'heavy-skill', 'SKILL.md',
      ));
      invalidSkill.writeAsStringSync(
        invalidSkill.readAsStringSync().replaceFirst(
          'name: heavy-skill', 'name: code-review',
        ),
      );
      File(p.join(sandbox.defaultAgentsDir, 'skills', 'skills-exclude.md'))
          .writeAsStringSync('- `rule-only`\n', mode: FileMode.append);
      final bin = p.join(sandbox.env.homeDir, 'bin');
      final launcher = AgentCliLauncher(
        env: sandbox.env,
        processRunner: sandbox.processRunner,
        isMacOSOverride: true,
        isWindowsOverride: false,
        standardSearchDirsOverride: <String>[bin],
        hostEnvOverride: const <String, String>{},
        isExecutableOverride: (path) => path == p.join(bin, 'codex'),
      );

      await setViewportSize(tester, const Size(980, 660));
      await tester.pumpWidget(
        sandbox.buildApp(initialTab: AppTab.skills, cliLauncher: launcher),
      );
      await tester.pumpAndSettle();
      expect(find.text('rule-only'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SkillsExclusionTab),
          matching: find.byType(PopupMenuButton<bool>),
        ),
        findsNothing,
      );

      Future<void> openManagement() async {
        await tester.tap(find.text('管理技能'));
        await tester.pumpAndSettle();
      }

      Finder inDialog(Finder finder) => find.descendant(
        of: find.byType(Dialog),
        matching: finder,
      );

      Future<void> selectSkillAction(String label) async {
        await openManagement();
        await tester.enterText(inDialog(find.byType(TextField)), 'code-review');
        await tester.pumpAndSettle();
        expect(inDialog(find.text('heavy-skill')), findsNothing);
        await tester.tap(inDialog(find.text(label)));
        await tester.pumpAndSettle();
      }

      await openManagement();
      expect(inDialog(find.text('heavy-skill')), findsOneWidget);
      expect(inDialog(find.text('rule-only')), findsNothing);
      await tester.tap(find.text('新增技能'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Codex').last);
      await tester.pumpAndSettle();
      final launches = sandbox.processRunner.calls
          .where((call) => call.exe == 'osascript');
      expect(launches.single.args.join(' '), contains('skills/<name>/SKILL.md'));

      await selectSkillAction('用智能体修改');
      await tester.tap(find.text('Codex').last);
      await tester.pumpAndSettle();
      expect(launches.length, 2);
      expect(launches.last.args.join(' '), contains('skills/code-review'));

      await selectSkillAction('删除技能');
      expect(
        find.text('同步后，此共享技能会从所有已同步的智能体中移除。请谨慎操作。'),
        findsOneWidget,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      final removals = sandbox.processRunner.calls.where(
        (call) => call.args.contains('skill') && call.args.contains('remove'),
      );
      expect(removals, isEmpty);

      await selectSkillAction('删除技能');
      await tester.tap(find.text('删除并保留备份'));
      await tester.pumpAndSettle();
      expect(
        removals.single.args,
        containsAllInOrder(<String>[
          'skill',
          'remove',
          '--agents-dir',
          sandbox.env.defaultAgentsDir,
          '--home',
          sandbox.env.homeDir,
          '--',
          'code-review',
        ]),
      );
      expect(sandbox.engine.syncCalls, 1);
    });

    testWidgets('keeps management search and confirmation at 840x560 with 2x text',
        (WidgetTester tester) async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await setViewportSize(tester, const Size(840, 560));
      await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.skills));
      await tester.pumpAndSettle();
      await tester.tap(find.text('管理技能'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final dialog = find.byType(Dialog);
      await tester.enterText(
        find.descendant(of: dialog, matching: find.byType(TextField)),
        'code-review',
      );
      await tester.pumpAndSettle();
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<EditableText>(
          find.descendant(of: dialog, matching: find.byType(EditableText)),
        ).controller.text,
        'code-review',
      );
      final remove = find.descendant(of: dialog, matching: find.text('删除技能'));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('删除并保留备份'), findsOneWidget);
    });

    testWidgets('invalidates an open skill list after switching profiles',
        (WidgetTester tester) async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);
      final secondDir = p.join(sandbox.homeDir, 'profile-two');
      seedCanonicalDir(secondDir);

      await setViewportSize(tester, const Size(980, 660));
      await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.skills));
      await tester.pumpAndSettle();
      final management = find.text('管理技能');
      final container = ProviderScope.containerOf(tester.element(management));
      final second = await container.read(profileManagerProvider)
          .registerExistingProfile(name: 'profile-two', path: secondDir);
      await tester.pumpAndSettle();

      await tester.tap(management);
      await tester.pumpAndSettle();
      expect(find.text('删除技能'), findsWidgets);

      final switched = await container.read(workspaceControllerProvider.notifier)
          .switchProfile(second.id);
      expect(switched.success, isTrue);
      await tester.pumpAndSettle();

      expect(find.text('当前配置已切换，请重新打开「管理技能」。'), findsOneWidget);
      expect(find.text('删除技能'), findsNothing);
      expect(find.text('用智能体修改'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(management);
      await tester.pumpAndSettle();
      expect(find.text('当前配置  profile-two'), findsOneWidget);
      expect(find.text('删除技能'), findsWidgets);
      expect(sandbox.processRunner.calls.where(
        (call) => call.args.contains('skill') && call.args.contains('remove'),
      ), isEmpty);
    });

    testWidgets('refuses to launch when the selected shared skill is replaced',
        (WidgetTester tester) async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);
      final bin = p.join(sandbox.env.homeDir, 'bin');
      final launcher = AgentCliLauncher(
        env: sandbox.env,
        processRunner: sandbox.processRunner,
        isMacOSOverride: true,
        isWindowsOverride: false,
        standardSearchDirsOverride: <String>[bin],
        hostEnvOverride: const <String, String>{},
        isExecutableOverride: (path) => path == p.join(bin, 'codex'),
      );

      await setViewportSize(tester, const Size(980, 660));
      await tester.pumpWidget(
        sandbox.buildApp(initialTab: AppTab.skills, cliLauncher: launcher),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('管理技能'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('用智能体修改 code-review'));
      await tester.pumpAndSettle();
      expect(find.text('修改 code-review'), findsOneWidget);

      final sharedPath = p.join(sandbox.defaultAgentsDir, 'skills', 'code-review');
      final moved = Directory(sharedPath).renameSync(
        p.join(sandbox.tempRoot.path, 'moved-skill'),
      );
      // Windows environments may not have permission to create symlinks.
      if (!Platform.isWindows) Link(sharedPath).createSync(moved.path);
      await tester.tap(find.text('Codex').last);
      await tester.pumpAndSettle();

      expect(
        sandbox.processRunner.calls.where((call) => call.exe == 'osascript'),
        isEmpty,
      );
      expect(find.textContaining('共享技能 code-review 已不存在或目录已更改'), findsOneWidget);
    });

    testWidgets('refuses to remove a skill while the profile is switching',
        (WidgetTester tester) async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);
      final secondDir = p.join(sandbox.homeDir, 'profile-two');
      seedCanonicalDir(secondDir);

      await setViewportSize(tester, const Size(980, 660));
      await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.skills));
      await tester.pumpAndSettle();
      final management = find.text('管理技能');
      final container = ProviderScope.containerOf(tester.element(management));
      final second = await container.read(profileManagerProvider)
          .registerExistingProfile(name: 'profile-two', path: secondDir);
      await tester.pumpAndSettle();

      await tester.tap(management);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('删除技能 code-review'));
      await tester.pumpAndSettle();
      final confirm = find.text('删除并保留备份');
      expect(confirm, findsOneWidget);
      final syncGate = Completer<void>();
      sandbox.engine.pendingSyncCompleter = syncGate;
      final switching = container.read(workspaceControllerProvider.notifier)
          .switchProfile(second.id);
      try {
        await tester.pump();
        final snapshot = container.read(workspaceControllerProvider);
        expect(snapshot.switchingProfileId, second.id);
        expect(snapshot.activeProfile?.path, sandbox.defaultAgentsDir);

        await tester.tap(confirm);
        await tester.pump(const Duration(milliseconds: 300));
        expect(sandbox.processRunner.calls.where(
          (call) => call.args.contains('skill') && call.args.contains('remove'),
        ), isEmpty);
        expect(find.textContaining('正在切换配置'), findsWidgets);
      } finally {
        syncGate.complete();
        expect((await switching).success, isTrue);
        await tester.pumpAndSettle();
      }
    });

    for (final (action, confirmLabel) in const [
      ('用智能体修改', 'Codex'),
      ('删除技能', '删除并保留备份'),
    ]) {
      testWidgets(
        'requires reselection for $action after switching away and back',
        (WidgetTester tester) async {
          final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
          addTearDown(sandbox.dispose);
          final secondDir = p.join(sandbox.homeDir, 'profile-two');
          seedCanonicalDir(secondDir);
          final bin = p.join(sandbox.env.homeDir, 'bin');
          final launcher = AgentCliLauncher(
            env: sandbox.env,
            processRunner: sandbox.processRunner,
            isMacOSOverride: true,
            isWindowsOverride: false,
            standardSearchDirsOverride: <String>[bin],
            hostEnvOverride: const <String, String>{},
            isExecutableOverride: (path) => path == p.join(bin, 'codex'),
          );

          await setViewportSize(tester, const Size(980, 660));
          await tester.pumpWidget(
            sandbox.buildApp(initialTab: AppTab.skills, cliLauncher: launcher),
          );
          await tester.pumpAndSettle();
          final management = find.text('管理技能');
          final container = ProviderScope.containerOf(tester.element(management));
          final second = await container
              .read(profileManagerProvider)
              .registerExistingProfile(name: 'profile-two', path: secondDir);
          final original = container
              .read(workspaceControllerProvider)
              .activeProfile!;
          final workspace = container.read(workspaceControllerProvider.notifier);

          await tester.tap(management);
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('$action code-review'));
          await tester.pumpAndSettle();
          final confirm = find.descendant(
            of: find.byType(Dialog),
            matching: find.text(confirmLabel),
          );
          expect(confirm, findsOneWidget);

          expect((await workspace.switchProfile(second.id)).success, isTrue);
          await tester.pumpAndSettle();
          expect(
            container.read(workspaceControllerProvider).activeProfile?.id,
            second.id,
          );
          expect((await workspace.switchProfile(original.id)).success, isTrue);
          await tester.pumpAndSettle();
          expect(
            container.read(workspaceControllerProvider).activeProfile?.id,
            original.id,
          );

          await tester.tap(confirm);
          await tester.pumpAndSettle();

          expect(
            sandbox.processRunner.calls.where(
              (call) => call.exe == 'osascript' ||
                  (call.args.contains('skill') && call.args.contains('remove')),
            ),
            isEmpty,
          );
          expect(find.textContaining('请重新打开「管理技能」'), findsOneWidget);
        },
      );
    }

    for (final Size viewport in const <Size>[
      Size(980, 660),
      Size(840, 560),
    ]) {
      for (final ThemeMode themeMode in const <ThemeMode>[
        ThemeMode.light,
        ThemeMode.dark,
      ]) {
        testWidgets(
          'renders all 3 tabs cleanly without overflow at ${viewport.width.toInt()}x${viewport.height.toInt()} ($themeMode)',
          (WidgetTester tester) async {
            final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
            addTearDown(sandbox.dispose);

            await setViewportSize(tester, viewport);
            await tester.pumpWidget(
              sandbox.buildApp(
                themeMode: themeMode,
                initialTab: AppTab.skills,
              ),
            );
            await tester.pumpAndSettle();

            // Tab 0: Skills Exclusion Matrix
            expect(tester.takeException(), isNull);
            expect(find.text('Skills 排除规则与内容校验'), findsOneWidget);
            expect(find.text('code-review'), findsOneWidget);
            expect(find.text('heavy-skill'), findsOneWidget);

            // Tab 1: Global Instructions & Rules
            final rulesTab = find.text('全局指令 & Rules (3D 预算)');
            await tester.ensureVisible(rulesTab);
            await tester.tap(rulesTab);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.text('Rules 总体积'), findsOneWidget);
            expect(find.text('tool-guidance.md'), findsOneWidget);
            expect(find.text('frontend-ui.md'), findsOneWidget);

            // Tab 2: Subagents (AGY & Claude Code only — D2)
            final subagentsTab = find.text('Subagents (1)');
            await tester.ensureVisible(subagentsTab);
            await tester.tap(subagentsTab);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.text('diff-auditor.md'), findsOneWidget);
            expect(find.text('分发目标: AGY · Claude · MCode（仅创建）'), findsOneWidget);
            expect(find.textContaining('AGY、Claude Code 与 Cursor'), findsNothing);

          },
        );
      }
    }

    testWidgets(
      'supports search, filter chips, inline reason editing',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(initialTab: AppTab.skills),
        );
        await tester.pumpAndSettle();

        // Filter to excluded only -> hides code-review
        await tester.tap(find.text('含排除项 (1)'));
        await tester.pumpAndSettle();
        expect(find.text('heavy-skill'), findsOneWidget);
        expect(find.text('code-review'), findsNothing);

        // Filter to enabled only -> shows code-review
        await tester.tap(find.text('全平台启用 (1)'));
        await tester.pumpAndSettle();
        expect(find.text('code-review'), findsOneWidget);
        expect(find.text('heavy-skill'), findsNothing);

        // Back to all & search
        await tester.tap(find.text('全部 (2)'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, '搜索技能名称或排除原因...'),
          'heavy',
        );
        await tester.pumpAndSettle();
        expect(find.text('heavy-skill'), findsOneWidget);
        expect(find.text('code-review'), findsNothing);

        // Edit inline exclusion reason on heavy-skill and verify dirty save bar
        await tester.tap(find.text('only needed manually'));
        await tester.pumpAndSettle();
        final reasonField = find.widgetWithText(TextField, 'only needed manually');
        expect(reasonField, findsOneWidget);
        await tester.enterText(reasonField, 'custom team reason');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text('custom team reason'), findsOneWidget);
        expect(find.text('保存并立即同步'), findsOneWidget);

        final rulesTab = find.text('全局指令 & Rules (3D 预算)');
        await tester.ensureVisible(rulesTab);
        await tester.tap(rulesTab);
        await tester.pumpAndSettle();

        // BUG-1: Returning to Tab 0 preserves dirty inline reason edit & dirty bar
        final matrixTab = find.text('Skills 排除矩阵 (2)');
        await tester.ensureVisible(matrixTab);
        await tester.tap(matrixTab);
        await tester.pumpAndSettle();
        expect(find.text('custom team reason'), findsOneWidget);
        expect(find.text('保存并立即同步'), findsOneWidget);
      },
    );

    testWidgets(
      'BUG-2 & BUG-3: 840x560 with ErrorBanner and dirty save bar keeps non-zero ListView height, 0 overflows, and surfaces errorCommand',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        await setViewportSize(tester, const Size(840, 560));
        await tester.pumpWidget(
          sandbox.buildApp(initialTab: AppTab.skills),
        );
        await tester.pumpAndSettle();

        // Dirty Tab 0 by toggling Codex exclusion on code-review
        await tester.tap(find.byTooltip('Codex').first);
        await tester.pumpAndSettle();
        expect(find.text('保存并立即同步'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Fail syncNow with SyncLockBusyException
        final excludeFile = File(
          p.join(sandbox.defaultAgentsDir, 'skills', 'skills-exclude.md'),
        );
        final excludeBefore = excludeFile.readAsStringSync();
        sandbox.engine.throwLockBusyOnSync = true;
        await tester.tap(find.text('保存并立即同步'));
        await tester.pumpAndSettle();

        // BUG-2: Zero RenderFlex overflow and usable non-zero ListView height
        expect(tester.takeException(), isNull);
        final listViewFinder = find.byType(ListView);
        expect(listViewFinder, findsWidgets);
        final listSize = tester.getSize(listViewFinder.first);
        expect(listSize.height, greaterThan(0));

        // BUG-3 & atomic rollback: ErrorBanner preserves errorCommand, disk stays unmutated, and dirty bar stays visible
        expect(excludeFile.readAsStringSync(), equals(excludeBefore));
        expect(find.textContaining('rmdir'), findsOneWidget);
        expect(find.textContaining('sync.lock'), findsWidgets);
        expect(find.text('保存并立即同步'), findsOneWidget);
      },
    );

    testWidgets(
      'SkillsExclusionTab preserves visible search text across sidebar tab round-trips and clears on profile switch',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        final workDir = p.join(sandbox.homeDir, 'work-profile');
        seedCanonicalDir(workDir);
        final manager = ProfileManager(
          env: sandbox.env,
          engine: sandbox.engine,
        );
        await manager.loadRegistry(autoDiscoverDefault: true);
        final workProfile = await manager.registerExistingProfile(
          name: 'work',
          path: workDir,
          setActive: false,
        );
        await manager.dispose();

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(initialTab: AppTab.skills),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextField, '搜索技能名称或排除原因...'),
          'heavy',
        );
        await tester.pumpAndSettle();
        expect(find.text('heavy-skill'), findsOneWidget);
        expect(find.text('code-review'), findsNothing);

        // Navigate away to Overview and back to Skills -> search field keeps 'heavy'.
        await tester.tap(find.text(AppTab.overview.label));
        await tester.pumpAndSettle();
        expect(find.text('多智能体配置总览'), findsOneWidget);

        await tester.tap(find.text(AppTab.skills.label));
        await tester.pumpAndSettle();

        final restoredEditable = tester.widget<EditableText>(
          find.descendant(
            of: find.widgetWithText(TextField, '搜索技能名称或排除原因...'),
            matching: find.byType(EditableText),
          ),
        );
        expect(restoredEditable.controller.text, 'heavy');
        expect(find.text('heavy-skill'), findsOneWidget);
        expect(find.text('code-review'), findsNothing);

        // Switching profile via AppShell clears both searchQuery and visible text.
        await tester.tap(find.byTooltip('切换配置套或管理分支'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(workProfile.name).last);
        await tester.pumpAndSettle();

        final switchedEditable = tester.widget<EditableText>(
          find.descendant(
            of: find.widgetWithText(TextField, '搜索技能名称或排除原因...'),
            matching: find.byType(EditableText),
          ),
        );
        expect(switchedEditable.controller.text, isEmpty);
        expect(find.text('heavy-skill'), findsOneWidget);
        expect(find.text('code-review'), findsOneWidget);
      },
    );

    testWidgets(
      'BUG-4 & P3: RulesBudgetTab secondary consolidated chip fits 840x560 at 1.5x text scale without overflow, and inline reason cancel resets text',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        Directory(p.join(sandbox.defaultAgentsDir, '.generated'))
            .createSync(recursive: true);
        File(
          p.join(
            sandbox.defaultAgentsDir,
            '.generated',
            'AGENTS.consolidated.md',
          ),
        ).writeAsStringSync('line\n' * 12);

        await setViewportSize(tester, const Size(840, 560));
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(840, 560),
              textScaler: TextScaler.linear(1.5),
            ),
            child: sandbox.buildApp(initialTab: AppTab.skills),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Reviewer P3: cancel inline reason edit restores prior text
        await tester.tap(find.text('only needed manually'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'only needed manually'),
          'discarded draft note',
        );
        await tester.tap(find.byIcon(Icons.close).first);
        await tester.pumpAndSettle();
        expect(find.text('only needed manually'), findsOneWidget);
        expect(find.text('discarded draft note'), findsNothing);

        // BUG-4: Switch to Rules tab at 840x560 @ 1.5x text scale
        final rulesTab = find.text('全局指令 & Rules (3D 预算)');
        await tester.ensureVisible(rulesTab);
        await tester.tap(rulesTab);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.textContaining('.generated/AGENTS.consolidated.md'),
          findsWidgets,
        );
      },
    );

    testWidgets(
      'PROBE-1-LOCK: 980x660 with SyncLockBusy ErrorBanner keeps dirtyBar pinned on-screen, tappable without scrolling, and 0 RenderFlex overflows',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(initialTab: AppTab.skills),
        );
        await tester.pumpAndSettle();

        // Dirty Tab 0 by toggling Codex exclusion on code-review.
        await tester.tap(find.byTooltip('Codex').first);
        await tester.pumpAndSettle();
        expect(find.text('保存并立即同步'), findsOneWidget);
        expect(find.text('放弃修改'), findsOneWidget);

        // Trigger SyncLockBusyException so the tall ErrorBanner renders
        // (title + message + rmdir commandSnippet + '重试同步').
        final excludeFile = File(
          p.join(sandbox.defaultAgentsDir, 'skills', 'skills-exclude.md'),
        );
        final excludeBefore = excludeFile.readAsStringSync();
        sandbox.engine.throwLockBusyOnSync = true;
        await tester.tap(find.text('保存并立即同步'), warnIfMissed: true);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(excludeFile.readAsStringSync(), equals(excludeBefore));
        expect(find.text('同步锁被占用 (sync.lock)'), findsOneWidget);
        expect(find.textContaining('rmdir'), findsOneWidget);
        expect(find.text('重试同步'), findsOneWidget);

        // matrixCard ListView stays non-zero in height.
        final listViewFinder = find.byType(ListView);
        expect(listViewFinder, findsWidgets);
        expect(tester.getSize(listViewFinder.first).height, greaterThan(0));

        // dirtyBar remains pinned within the 980x660 viewport.
        final saveRect = tester.getRect(find.text('保存并立即同步'));
        final discardRect = tester.getRect(find.text('放弃修改'));
        expect(saveRect.bottom, lessThanOrEqualTo(660.0));
        expect(discardRect.bottom, lessThanOrEqualTo(660.0));

        // Direct tap without ensureVisible succeeds and completes save + sync
        // once the lock clears.
        sandbox.engine.throwLockBusyOnSync = false;
        await tester.tap(find.text('保存并立即同步'), warnIfMissed: true);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(sandbox.engine.syncCalls, 2);
        expect(excludeFile.readAsStringSync(), isNot(equals(excludeBefore)));
      },
    );

    testWidgets(
      'SkillsExclusionTab keeps matrixCard non-zero and dirtyBar pinned without overflow at tight bounded heights (225..240)',
      (WidgetTester tester) async {
        for (final Size boxSize in const <Size>[
          Size(620, 225),
          Size(716, 240),
        ]) {
          final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
          addTearDown(sandbox.dispose);

          await _pumpSkillsExclusionTabBox(tester, sandbox, boxSize);

          await tester.tap(find.byTooltip('Codex').first);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            tester.getSize(find.byType(ListView).first).height,
            greaterThan(0),
          );
          final dirtySaveRect = tester.getRect(find.text('保存并立即同步'));
          expect(dirtySaveRect.bottom, lessThanOrEqualTo(boxSize.height));

          // Trigger pendingSyncAfterSave == true with dirtyCount == 0.
          sandbox.engine.failNextSync = true;
          await tester.tap(find.text('保存并立即同步'), warnIfMissed: true);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('忽略未同步提示'), findsOneWidget);
          expect(
            tester.getSize(find.byType(ListView).first).height,
            greaterThan(0),
          );
          final pendingSaveRect = tester.getRect(find.text('保存并立即同步'));
          expect(pendingSaveRect.bottom, lessThanOrEqualTo(boxSize.height));

          await tester.tap(find.text('保存并立即同步'), warnIfMissed: true);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(sandbox.engine.syncCalls, 2);
        }
      },
    );

    testWidgets(
      'PROBE-215-THRESHOLD: SkillsExclusionTab falls back to SingleChildScrollView across 215..220px with 0 RenderFlex overflows and non-zero ListView height',
      (WidgetTester tester) async {
        for (final Size boxSize in const <Size>[
          Size(620, 215),
          Size(716, 215),
          Size(716, 220),
        ]) {
          final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
          addTearDown(sandbox.dispose);

          await _pumpSkillsExclusionTabBox(tester, sandbox, boxSize);

          // State 1: dirtyCount > 0
          await tester.tap(find.byTooltip('Codex').first);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            tester.getSize(find.byType(ListView).first).height,
            greaterThan(0),
          );

          // State 2: dirtyCount == 0 && pendingSyncAfterSave == true
          sandbox.engine.failNextSync = true;
          final saveButton = find.text('保存并立即同步');
          await tester.ensureVisible(saveButton);
          await tester.pumpAndSettle();
          await tester.tap(saveButton, warnIfMissed: true);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('忽略未同步提示'), findsOneWidget);
          expect(
            tester.getSize(find.byType(ListView).first).height,
            greaterThan(0),
          );

          // Retry sync succeeds cleanly
          await tester.ensureVisible(saveButton);
          await tester.pumpAndSettle();
          await tester.tap(saveButton, warnIfMissed: true);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(sandbox.engine.syncCalls, 2);
        }
      },
    );

    testWidgets(
      'SkillsExclusionTab renders cleanly at 840x560 with 2.0x textScale in Light and Dark themes without overflow',
      (WidgetTester tester) async {
        for (final ThemeMode themeMode in const <ThemeMode>[
          ThemeMode.light,
          ThemeMode.dark,
        ]) {
          final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
          addTearDown(sandbox.dispose);

          final launcher = AgentCliLauncher(
            env: sandbox.env,
            processRunner: sandbox.processRunner,
            probeStandardLocations: false,
            standardSearchDirsOverride: const <String>[],
            hostEnvOverride: const <String, String>{},
            isExecutableOverride: (_) => false,
          );

          await setViewportSize(tester, const Size(840, 560));
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey<ThemeMode>(themeMode),
              overrides: [
                envContextProvider.overrideWithValue(sandbox.env),
                agentSyncEngineProvider.overrideWithValue(sandbox.engine),
                nativeFilePickerProvider.overrideWithValue(sandbox.picker),
                desktopOpenerProvider.overrideWithValue(sandbox.opener),
                processRunnerProvider.overrideWithValue(sandbox.processRunner),
                agentCliLauncherProvider.overrideWithValue(launcher),
              ],
              child: MaterialApp(
                theme: AppTheme.light(),
                darkTheme: AppTheme.dark(),
                themeMode: themeMode,
                builder: (BuildContext context, Widget? child) {
                  return MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: const TextScaler.linear(2.0),
                    ),
                    child: child!,
                  );
                },
                home: const Scaffold(
                  body: Padding(
                    padding: EdgeInsets.all(24),
                    child: SkillsExclusionTab(),
                  ),
                ),
              ),
            ),
          );

          final container = ProviderScope.containerOf(
            tester.element(find.byType(SkillsExclusionTab)),
          );
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (container.read(workspaceControllerProvider).isInitialLoading &&
                DateTime.now().isBefore(deadline)) {
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
          });
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Trigger dirty bar too under 2.0x textScale.
          await tester.tap(find.byTooltip('Codex').first);
          await tester.pumpAndSettle();
          expect(find.text('保存并立即同步'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}

Future<void> _pumpSkillsExclusionTabBox(
  WidgetTester tester,
  IsolatedWidgetSandbox sandbox,
  Size boxSize,
) async {
  final launcher = AgentCliLauncher(
    env: sandbox.env,
    processRunner: sandbox.processRunner,
    probeStandardLocations: false,
    standardSearchDirsOverride: const <String>[],
    hostEnvOverride: const <String, String>{},
    isExecutableOverride: (_) => false,
  );

  await setViewportSize(tester, const Size(980, 660));
  await tester.pumpWidget(
    ProviderScope(
      key: ValueKey<Size>(boxSize),
      overrides: [
        envContextProvider.overrideWithValue(sandbox.env),
        agentSyncEngineProvider.overrideWithValue(sandbox.engine),
        nativeFilePickerProvider.overrideWithValue(sandbox.picker),
        desktopOpenerProvider.overrideWithValue(sandbox.opener),
        processRunnerProvider.overrideWithValue(sandbox.processRunner),
        agentCliLauncherProvider.overrideWithValue(launcher),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: boxSize.width,
              height: boxSize.height,
              child: const SkillsExclusionTab(),
            ),
          ),
        ),
      ),
    ),
  );
  final container = ProviderScope.containerOf(
    tester.element(find.byType(SkillsExclusionTab)),
  );
  await tester.pump();
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (container.read(workspaceControllerProvider).isInitialLoading &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });
  await tester.pumpAndSettle();
  expect(
    container.read(workspaceControllerProvider).isInitialLoading,
    isFalse,
  );
}
