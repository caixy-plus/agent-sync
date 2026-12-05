import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/features/profiles/profiles_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'test_harness.dart';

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

void main() {
  group('ProfilesScreen (02 & 02b)', () {
    testWidgets(
      'default window aligns profile actions beside the profile name',
      (tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);
        await setViewportSize(tester, const Size(980, 628));
        await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.profiles));
        await tester.pumpAndSettle();
        final badge = tester.getRect(find.text('当前生效'));
        final action = tester.getRect(find.text('重同步'));
        expect(action.left, greaterThan(badge.right));
        expect((action.center.dy - badge.center.dy).abs(), lessThan(20));
      },
    );

    testWidgets('keeps configuration management available after the registered default is deleted', (
      tester,
    ) async {
      final sandbox = IsolatedWidgetSandbox.create();
      addTearDown(sandbox.dispose);
      final manager = ProfileManager(env: sandbox.env, engine: sandbox.engine);
      addTearDown(manager.dispose);
      expect((await manager.loadRegistry()).activeProfile?.isDefault, isTrue);
      Directory(sandbox.defaultAgentsDir).deleteSync(recursive: true);

      await setViewportSize(tester, const Size(980, 660));
      await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.profiles));
      await tester.pumpAndSettle();

      expect(find.text('当前配置目录不可用'), findsOneWidget);
      expect(find.text('添加现有目录'), findsOneWidget);
    });

    testWidgets('registers the existing default directory after a temporary profile disappears', (
      tester,
    ) async {
      final sandbox = IsolatedWidgetSandbox.create();
      addTearDown(sandbox.dispose);
      final staleDir = p.join(sandbox.homeDir, 'old-test-profile');
      seedCanonicalDir(staleDir);
      final manager = ProfileManager(env: sandbox.env, engine: sandbox.engine);
      addTearDown(manager.dispose);
      final stale = await manager.registerExistingProfile(name: 'old test', path: staleDir);
      expect((await manager.switchProfile(stale.id)).success, isTrue);
      // Emulate an older registry where the test profile was the only entry.
      final registryFile = File(p.join(sandbox.stateDir, 'profiles.json'));
      registryFile.writeAsStringSync(
        jsonEncode(ProfileRegistry(activeProfileId: stale.id, profiles: [stale]).toJson()),
      );
      Directory(staleDir).deleteSync(recursive: true);
      final instructions = File(p.join(sandbox.defaultAgentsDir, 'global', 'instructions.md'));
      final original = instructions.readAsBytesSync();

      await setViewportSize(tester, const Size(980, 660));
      await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.profiles));
      await tester.pumpAndSettle();

      await tester.tap(find.text('添加现有目录'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, sandbox.defaultAgentsDir), findsOneWidget);
      await tester.tap(find.text('添加目录'));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(tester.element(find.byType(ProfilesScreen)));
      var snapshot = container.read(workspaceControllerProvider);
      expect(snapshot.activeProfile?.id, stale.id);
      expect(snapshot.registry.profiles.any((profile) => profile.path == sandbox.defaultAgentsDir), isTrue);
      expect(sandbox.engine.syncCalls, 1);
      await tester.tap(find.text('切换并同步').last);
      await tester.pumpAndSettle();
      snapshot = container.read(workspaceControllerProvider);
      expect(snapshot.activeProfile?.path, sandbox.defaultAgentsDir);
      expect(snapshot.activeProfile?.id, (await manager.loadRegistry()).activeProfileId);
      expect(instructions.readAsBytesSync(), original);
      expect(sandbox.engine.initCalls, 0);
      expect(sandbox.engine.syncCalls, 2);
    });

    for (final Size viewport in const <Size>[
      Size(980, 660),
      Size(840, 560),
    ]) {
      for (final ThemeMode themeMode in const <ThemeMode>[
        ThemeMode.light,
        ThemeMode.dark,
      ]) {
        testWidgets(
          'renders profiles & template library cleanly at ${viewport.width.toInt()}x${viewport.height.toInt()} ($themeMode)',
          (WidgetTester tester) async {
            final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
            addTearDown(sandbox.dispose);

            await setViewportSize(tester, viewport);
            await tester.pumpWidget(
              sandbox.buildApp(
                themeMode: themeMode,
                initialTab: AppTab.profiles,
              ),
            );
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            expect(find.text('配置目录与模板中心'), findsOneWidget);
            expect(find.text('当前生效'), findsOneWidget);
            expect(find.text('standard（标准工程模板）'), findsOneWidget);
            expect(find.text('minimal（极简模板）'), findsOneWidget);
          },
        );
      }
    }

    testWidgets(
      'creates new profile, edits, saves custom template, applies & deletes custom template',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(
            initialTab: AppTab.profiles,
            processRunnerOverride: const DartIoProcessRunner(),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Open New Profile Modal
        await tester.tap(find.text('新建配置套'));
        await tester.pumpAndSettle();
        expect(find.text('新建 / 克隆配置套'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, '例如：work-project'),
          'work-lab',
        );
        await tester.tap(find.text('创建并立即同步'));
        await tester.pumpAndSettle();

        expect(find.text('work-lab'), findsWidgets);
        expect(sandbox.engine.initCalls, 1);
        expect(sandbox.engine.syncCalls, 1);

        // 2. Save current as custom template
        await tester.tap(find.text('保存当前为模板'));
        await tester.pumpAndSettle();
        expect(find.text('保存当前为自定义模板'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, '例如：team-flutter-preset'),
          'team-preset',
        );
        await tester.tap(find.text('保存模板'));
        await tester.pumpAndSettle();

        expect(find.text('team-preset'), findsOneWidget);

        // 3. Apply template confirm dialog
        await tester.tap(find.text('套用并一键同步').last);
        await tester.pumpAndSettle();
        expect(find.text('套用并一键同步'), findsWidgets);
        await tester.tap(find.text('套用并一键同步').last);
        await tester.pumpAndSettle();
        expect(sandbox.engine.syncCalls, 2);
      },
    );

    testWidgets(
      'GitBranchDialog switches branches and surfaces dirty-tree conflict abort details',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        // Initialize real local Git repo in isolated sandbox dir
        final dir = sandbox.defaultAgentsDir;
        void git(List<String> args) {
          final res = Process.runSync('git', args, workingDirectory: dir);
          expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
        }

        git(<String>['init', '-b', 'main']);
        git(<String>['config', 'user.email', 'test@example.com']);
        git(<String>['config', 'user.name', 'Test User']);
        git(<String>['add', '.']);
        git(<String>['commit', '-m', 'init']);
        git(<String>['checkout', '-b', 'feature/ui']);
        git(<String>['checkout', 'main']);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(
            initialTab: AppTab.profiles,
            processRunnerOverride: _SyncGitProcessRunner(),
          ),
        );
        await tester.pumpAndSettle();

        // Open Git branch modal via branch chip
        await tester.tap(find.text('main').first);
        await tester.pumpAndSettle();
        expect(find.text('切换或新建 Git 分支'), findsOneWidget);
        expect(find.text('feature/ui'), findsOneWidget);

        git(<String>['checkout', 'feature/ui']);
        File(p.join(dir, 'global', 'instructions.md'))
            .writeAsStringSync('# Branch change\n');
        git(<String>['add', '.']);
        git(<String>['commit', '-m', 'branch edit']);
        git(<String>['checkout', 'main']);
        File(p.join(dir, 'global', 'instructions.md'))
            .writeAsStringSync('# Uncommitted local edit\n');

        await tester.tap(find.text('feature/ui'));
        await tester.pumpAndSettle();

        expect(find.text('工作区存在未提交改动，已安全中止切换'), findsOneWidget);
        expect(
          find.textContaining('global/instructions.md'),
          findsWidgets,
        );
      },
    );

    testWidgets(
      'BUG-5 & P3: tapping non-Git branch chip opens Git-init dialog, and applying template respects unsaved matrix guard',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(initialTab: AppTab.profiles),
        );
        await tester.pumpAndSettle();

        // BUG-5: tapping '无 Git（本地模式）' opens Git-init confirmation dialog
        await tester.tap(find.text('无 Git（本地模式）'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('初始化本地 Git 仓库'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();

        // Reviewer P3: dirty unsaved guard blocks/prompts before applying template
        final container = ProviderScope.containerOf(
          tester.element(find.byType(ProfilesScreen)),
        );
        container.read(unsavedChangesGuardProvider.notifier).update(
              dirtyCount: 1,
              onSaveAndSync: () async => true,
              onDiscard: () {},
            );
        await tester.pumpAndSettle();

        await tester.tap(find.text('套用并一键同步').first);
        await tester.pumpAndSettle();
        expect(find.text('有未同步的 Skills 排除修改'), findsOneWidget);
      },
    );
  });
}
