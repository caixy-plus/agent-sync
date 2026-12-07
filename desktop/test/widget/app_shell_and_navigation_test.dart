import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/features/settings/update_check.dart';
import 'package:agent_sync_desktop/features/settings/widgets/update_check_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';

import 'test_harness.dart';
import 'window_tray_coordinator_test.dart';

void main() {
  group('AppShell & Navigation', () {
    testWidgets(
      'both footer layouts show the complete version at double text scale',
      (tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);
        await setViewportSize(tester, const Size(840, 560));
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(
          sandbox.buildApp(
            themeMode: ThemeMode.dark,
            extraOverrides: [
              installedAppVersionProvider.overrideWith((ref) async => '0.1.1'),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final version = find.text('v0.1.1');
        expect(
          tester.renderObject<RenderParagraph>(version).didExceedMaxLines,
          isFalse,
        );
        await tester.tap(find.byTooltip('收起侧栏'));
        await tester.pumpAndSettle();
        expect(
          tester.renderObject<RenderParagraph>(version).didExceedMaxLines,
          isFalse,
        );
        expect(find.byTooltip('检查更新').hitTestable(), findsOneWidget);
      },
    );

    testWidgets(
      'the update action stays in the footer when the sidebar collapses',
      (tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);
        const viewport = Size(840, 560);
        await setViewportSize(tester, viewport);
        await tester.pumpWidget(
          sandbox.buildApp(
            initialTab: AppTab.settings,
            extraOverrides: [
              installedAppVersionProvider.overrideWith((ref) async => '0.1.1'),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final updateAction = find.byTooltip('检查更新');
        expect(updateAction, findsOneWidget);
        final expanded = tester.getRect(updateAction);
        expect(expanded.left, lessThan(216));
        expect(
          expanded.bottom,
          inInclusiveRange(viewport.height - 60, viewport.height),
        );

        final container = ProviderScope.containerOf(
          tester.element(find.byType(AgentSyncApp)),
        );
        final profile = container
            .read(workspaceControllerProvider)
            .activeProfile
            ?.id;
        await tester.tap(find.byTooltip('收起侧栏'));
        await tester.pumpAndSettle();

        final updateFrame = tester.getRect(updateAction);
        final watchIcon = tester.getRect(
          find.byKey(const ValueKey('watch-icon')),
        );
        final updateIcon = tester.getRect(
          find.descendant(
            of: updateAction,
            matching: find.byIcon(Icons.refresh),
          ),
        );
        expect(updateFrame.size, const Size(48, 37));
        expect(watchIcon.size, const Size.square(16));
        expect(updateIcon.size, watchIcon.size);
        expect(updateIcon.center.dx, watchIcon.center.dx);
        expect(
          updateFrame.bottom,
          inInclusiveRange(viewport.height - 60, viewport.height),
        );
        expect(find.text('v0.1.1'), findsOneWidget);
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(
          container.read(workspaceControllerProvider).activeProfile?.id,
          profile,
        );

        final button = tester.widget<IconButton>(
          find.descendant(of: updateAction, matching: find.byType(IconButton)),
        );
        button.focusNode!.requestFocus();
        await tester.pumpAndSettle();
        expect(find.text('检查更新'), findsOneWidget);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.backslash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();
        expect(find.byTooltip('收起侧栏'), findsOneWidget);
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(find.text('v0.1.1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets(
      'checks for updates on demand and retries from the shared footer',
      (tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);
        final firstCheck = Completer<UpdateCheckResult>();
        var checks = 0;
        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(
            extraOverrides: [
              installedAppVersionProvider.overrideWith((ref) async => '0.1.1'),
              checkForUpdateProvider.overrideWithValue(() {
                checks++;
                return checks == 1
                    ? firstCheck.future
                    : Future.value(
                        UpdateCheckResult(
                          currentVersion: '0.1.1',
                          latestVersion: '0.1.2',
                          releasePage: Uri.https(
                            'github.com',
                            '/caixy-plus/agent-sync/releases/tag/v0.1.2',
                          ),
                        ),
                      );
              }),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('v0.1.1'), findsOneWidget);
        await tester.tap(find.text('设置与日志'));
        await tester.pumpAndSettle();
        expect(find.text('v0.1.1'), findsOneWidget);
        expect(checks, 0);

        await tester.tap(find.byTooltip('检查更新'));
        await tester.pump();
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        firstCheck.completeError(const SocketException('Offline'));
        await tester.pumpAndSettle();
        expect(find.textContaining('更新检查失败'), findsOneWidget);

        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        expect(find.text('发现新版本'), findsOneWidget);
        expect(find.textContaining('0.1.2'), findsOneWidget);
        expect(find.text('打开发布页'), findsOneWidget);
        expect(checks, 2);
      },
    );

    testWidgets('sidebar keeps the hover fill while the mouse is held down', (tester) async {
      final sandbox = IsolatedWidgetSandbox.create();
      addTearDown(sandbox.dispose);
      await setViewportSize(tester, const Size(980, 660));
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key: boundaryKey, child: sandbox.buildApp()));
      await tester.pumpAndSettle();
      final label = find.text('差异中心');
      final point = tester.getCenter(label);
      final sample = tester.getTopLeft(label) + const Offset(-2, 4);
      Future<List<int>> pixel() async {
        final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final offset = 4 * (sample.dy.floor() * image.width + sample.dx.floor());
          return bytes.buffer.asUint8List(offset, 4).toList();
        } finally {
          image.dispose();
        }
      }
      final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await mouse.addPointer(location: point);
      await mouse.moveTo(point);
      await tester.pumpAndSettle();
      final hover = (await tester.runAsync(pixel))!;
      await mouse.down(point);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(await tester.runAsync(pixel), hover);
      await mouse.up();
      await tester.pump();
      final transition = <List<int>>[];
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 25));
        transition.add((await tester.runAsync(pixel))!);
      }
      await tester.pumpAndSettle();
      final selected = (await tester.runAsync(pixel))!;
      expect(selected, isNot(hover));
      for (var c = 0; c < 3; c++) {
        var previous = hover[c];
        for (final frame in transition) {
          expect(frame[c], inInclusiveRange(previous, selected[c]));
          previous = frame[c];
        }
      }
      await mouse.removePointer();
      await tester.pumpAndSettle();
      expect(await tester.runAsync(pixel), selected);
    });

    testWidgets(
      'macOS sidebar leaves room for native window controls',
      (tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);
        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(sandbox.buildApp());
        await tester.pumpAndSettle();

        expect(
          tester.getTopLeft(find.text('agent-sync')).dy,
          greaterThanOrEqualTo(32),
        );
        expect(find.text('多智能体配置总览'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets('all menu icons keep their bounds throughout both sidebar transitions', (tester) async {
      final sandbox = IsolatedWidgetSandbox.create();
      addTearDown(sandbox.dispose);
      await setViewportSize(tester, const Size(980, 660));
      await tester.pumpWidget(sandbox.buildApp());
      await tester.pumpAndSettle();

      List<Rect> iconBounds() => [
        for (final tab in AppTab.values) tester.getRect(find.byIcon(tab.icon).first),
        for (final key in ['profile-icon', 'profile-dot', 'watch-icon', 'watch-dot'])
          tester.getRect(find.byKey(ValueKey(key))),
      ];
      final expanded = iconBounds();
      for (final toggle in ['收起侧栏', '展开侧栏']) {
        await tester.tap(find.byTooltip(RegExp('^$toggle')));
        await tester.pump();
        for (var frame = 0; frame < 15; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(iconBounds(), expanded, reason: '$toggle frame $frame');
        }
      }
    });

    testWidgets(
      'sidebar animates into a usable icon rail without replacing the current page',
      (tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);
        await setViewportSize(tester, const Size(840, 560));
        await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.settings));
        await tester.pumpAndSettle();

        final settings = find.byType(SettingsScreen);
        final page = tester.element(settings);
        final expandedWidth = tester.getSize(settings).width;

        await tester.tap(find.byTooltip(RegExp('^收起侧栏')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        final midTransitionWidth = tester.getSize(settings).width;
        await tester.pumpAndSettle();

        expect(midTransitionWidth, greaterThan(expandedWidth));
        final railWidth = tester.getSize(settings).width;
        expect(midTransitionWidth, lessThan(railWidth));
        expect(find.text('agent-sync'), findsNothing);
        expect(find.text('总览'), findsNothing);
        final semantics = tester.ensureSemantics();
        try {
          for (final tab in AppTab.values) {
            expect(find.byTooltip(RegExp('^${tab.label}')), findsOneWidget);
            final button = find.bySemanticsLabel(tab.label);
            expect(button, findsOneWidget);
            expect(
              tester
                  .getSemantics(button)
                  .getSemanticsData()
                  .hasAction(ui.SemanticsAction.tap),
              isTrue,
            );
          }
        } finally {
          semantics.dispose();
        }
        expect(tester.element(settings), same(page));

        await tester.tap(find.byTooltip(RegExp('^展开侧栏')));
        await tester.pumpAndSettle();

        expect(find.text('总览'), findsOneWidget);
        expect(tester.element(settings), same(page));
        expect(tester.getSize(settings).width, expandedWidth);

        await tester.tap(find.byTooltip(RegExp('^收起侧栏')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip(RegExp('^总览')));
        await tester.pumpAndSettle();
        expect(find.text('多智能体配置总览'), findsOneWidget);
        expect(find.byTooltip(RegExp('^展开侧栏')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets('profile menu uses compact rows below its desktop trigger', (
      tester,
    ) async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);
      await setViewportSize(tester, const Size(980, 660));
      await tester.pumpWidget(sandbox.buildApp());
      await tester.pumpAndSettle();

      final trigger = find.byTooltip('切换配置套或管理分支');
      final triggerRect = tester.getRect(trigger);
      await tester.tap(trigger);
      await tester.pumpAndSettle();

      final items = find.byType(PopupMenuItem<String>);
      expect(items, findsAtLeastNWidgets(2));
      expect(find.descendant(of: items.first, matching: find.text('~/.agent-config')), findsOneWidget);
      final firstRow = tester.getRect(items.first);
      expect(firstRow.top, greaterThan(triggerRect.bottom));
      expect(firstRow.left - triggerRect.left, inInclusiveRange(0, 8));
      expect(firstRow.height, lessThanOrEqualTo(36));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(items, findsNothing);
    });

    testWidgets('profile switch shows progress and failure from settings, then can be retried', (
      tester,
    ) async {
      final sandbox = IsolatedWidgetSandbox.create();
      addTearDown(sandbox.dispose);
      final secondDir = p.join(sandbox.homeDir, 'work-profile');
      seedCanonicalDir(secondDir);
      final manager = ProfileManager(env: sandbox.env, engine: sandbox.engine);
      addTearDown(manager.dispose);
      final second = await manager.registerExistingProfile(name: 'work', path: secondDir);

      await setViewportSize(tester, const Size(980, 660));
      await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.settings));
      await tester.pumpAndSettle();

      final trigger = find.byTooltip('切换配置套或管理分支');
      Future<void> selectWork() async {
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'work'));
      }

      final pending = Completer<void>();
      addTearDown(() {
        if (!pending.isCompleted) pending.complete();
      });
      sandbox.engine.pendingSyncCompleter = pending;
      sandbox.engine.failNextSync = true;
      await selectWork();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      expect(find.text('正在切换…'), findsOneWidget);
      await tester.tap(trigger);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(PopupMenuItem<String>), findsNothing);
      expect((await manager.loadRegistry()).activeProfileId, 'default');

      pending.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('sync failed'), findsOneWidget);
      expect((await manager.loadRegistry()).activeProfileId, 'default');
      expect(find.byType(SettingsScreen), findsOneWidget);

      await selectWork();
      await tester.pumpAndSettle();
      expect((await manager.loadRegistry()).activeProfileId, second.id);
      expect(sandbox.engine.syncCalls, 2);
    });

    for (final Size viewport in const <Size>[Size(980, 660), Size(840, 560)]) {
      for (final ThemeMode themeMode in const <ThemeMode>[
        ThemeMode.light,
        ThemeMode.dark,
      ]) {
        testWidgets(
          'renders 6 .pen nav items, diff badge, and 3-line footer cleanly at ${viewport.width.toInt()}x${viewport.height.toInt()} ($themeMode)',
          (WidgetTester tester) async {
            final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
            addTearDown(sandbox.dispose);
            sandbox.addUnmanagedSkillToHome('local-only-skill');
            final expectedDiffCount =
                (await const DiffInspectionService().inspect(
                  env: sandbox.env,
                  managedOnly: true,
                  agentsDir: sandbox.defaultAgentsDir,
                )).totalIssueCount;
            expect(expectedDiffCount, greaterThanOrEqualTo(1));

            await setViewportSize(tester, viewport);
            await tester.pumpWidget(sandbox.buildApp(themeMode: themeMode));
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            expect(find.text('agent-sync'), findsOneWidget);
            for (final tab in AppTab.values) {
              expect(find.text(tab.label), findsOneWidget);
            }
            // Live Diff badge matching DiffInspectionService totalIssueCount
            expect(find.text('$expectedDiffCount'), findsWidgets);
            // 3-line footer items
            expect(find.textContaining('实时监听'), findsOneWidget);
            expect(find.textContaining('上次同步'), findsOneWidget);
            expect(find.textContaining('定时备份'), findsOneWidget);

            // Navigate through M5 placeholder stubs and verify zero overflow
            for (final tab in <AppTab>[
              AppTab.diff,
              AppTab.backup,
              AppTab.settings,
            ]) {
              await tester.tap(find.text(tab.label));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
            }
          },
        );
      }
    }

    testWidgets(
      'prompts 3-action UnsavedChangesDialog when navigating away with dirty Skills edits',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.skills));
        await tester.pumpAndSettle();

        // Toggle CODEX exclusion checkbox on first row (code-review)
        final codexBox = find.byTooltip('Codex').first;
        await tester.tap(codexBox);
        await tester.pumpAndSettle();

        expect(find.text('保存并立即同步'), findsOneWidget);

        // Attempt to switch sidebar route -> guard dialog pops up
        await tester.tap(find.text('总览'));
        await tester.pumpAndSettle();

        expect(find.text('有未同步的 Skills 排除修改'), findsOneWidget);
        expect(find.text('保存并同步'), findsOneWidget);
        expect(
          find.descendant(of: find.byType(Dialog), matching: find.text('放弃修改')),
          findsOneWidget,
        );
        expect(find.text('取消'), findsOneWidget);

        // Cancel stays on Skills
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(find.text('Skills 排除规则与内容校验'), findsOneWidget);

        // Attempt again and choose '保存并同步'
        await tester.tap(find.text('总览'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('保存并同步'));
        await tester.pumpAndSettle();

        expect(sandbox.engine.syncCalls, 1);
        expect(find.text('多智能体配置总览'), findsOneWidget);
      },
    );

    testWidgets(
      'tray profile switch brings window to front and prompts UnsavedChangesDialog when Skills matrix is dirty',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        final secondDir = p.join(sandbox.homeDir, 'work-profile');
        seedCanonicalDir(secondDir);
        final manager = ProfileManager(
          env: sandbox.env,
          engine: sandbox.engine,
        );
        await manager.loadRegistry(autoDiscoverDefault: true);
        final second = await manager.registerExistingProfile(
          name: 'work',
          path: secondDir,
          setActive: false,
        );
        await manager.dispose();

        final win = FakeWindowBridge();
        final tray = FakeTrayBridge();
        final coord = WindowTrayCoordinator(
          env: sandbox.env,
          windowBridge: win,
          trayBridge: tray,
          autoLaunchBridge: FakeAutoLaunchBridge(),
          isMacOSOverride: true,
        );
        await coord.initialize(startHidden: true);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(
            initialTab: AppTab.skills,
            trayCoordinatorOverride: coord,
          ),
        );
        await tester.pumpAndSettle();

        String? activeTrayPath() => tray.lastMenu?.items
            ?.where((item) => item.key == 'active_profile_path')
            .singleOrNull?.label;
        expect(activeTrayPath(), sandbox.defaultAgentsDir);

        // Dirty Skills Matrix
        await tester.tap(find.byTooltip('Codex').first);
        await tester.pumpAndSettle();
        expect(find.text('保存并立即同步'), findsOneWidget);

        win.calls.clear();
        MenuItem? switchItem;
        for (final item in tray.lastMenu?.items ?? const <MenuItem>[]) {
          for (final sub in item.submenu?.items ?? const <MenuItem>[]) {
            if (sub.key == 'switch_profile:${second.id}') {
              switchItem = sub;
            }
          }
        }
        expect(switchItem, isNotNull);

        coord.onTrayMenuItemClick(switchItem!);
        await tester.pumpAndSettle();

        expect(win.calls, containsAllInOrder(<String>['show', 'focus']));
        expect(find.text('有未同步的 Skills 排除修改'), findsOneWidget);

        await tester.tap(find.text('保存并同步'));
        await tester.pumpAndSettle();
        expect(find.text('work'), findsWidgets);
        expect(activeTrayPath(), secondDir);
      },
    );

    testWidgets(
      'TraySyncHost displays diverged schedule warning and pull --rebase hint automatically',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        final bareRemote = Directory(
          p.join(sandbox.tempRoot.path, 'remote.git'),
        )..createSync(recursive: true);
        Process.runSync('git', <String>['init', '--bare', bareRemote.path]);
        Process.runSync('git', <String>[
          '-C',
          sandbox.defaultAgentsDir,
          'init',
          '-b',
          'main',
        ]);
        Process.runSync('git', <String>[
          '-C',
          sandbox.defaultAgentsDir,
          'remote',
          'add',
          'origin',
          bareRemote.path,
        ]);
        Process.runSync('git', <String>[
          '-C',
          sandbox.defaultAgentsDir,
          'config',
          'user.email',
          'test@example.com',
        ]);
        Process.runSync('git', <String>[
          '-C',
          sandbox.defaultAgentsDir,
          'config',
          'user.name',
          'Test',
        ]);
        Process.runSync('git', <String>[
          '-C',
          sandbox.defaultAgentsDir,
          'add',
          '-A',
        ]);
        Process.runSync('git', <String>[
          '-C',
          sandbox.defaultAgentsDir,
          'commit',
          '-m',
          'init',
        ]);

        await tester.runAsync(() async {
          final realSync = await CliEngineAdapter(
            env: sandbox.env,
          ).sync(agentsDir: sandbox.defaultAgentsDir);
          expect(realSync.isSuccess, isTrue);
        });

        final divergedEngine = _DivergedStubEngine(env: sandbox.env);
        final win = FakeWindowBridge();
        final tray = FakeTrayBridge();
        final coord = WindowTrayCoordinator(
          env: sandbox.env,
          windowBridge: win,
          trayBridge: tray,
          autoLaunchBridge: FakeAutoLaunchBridge(),
          isMacOSOverride: true,
        );
        await coord.initialize(startHidden: false);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              envContextProvider.overrideWithValue(sandbox.env),
              agentSyncEngineProvider.overrideWithValue(divergedEngine),
              nativeFilePickerProvider.overrideWithValue(sandbox.picker),
              desktopOpenerProvider.overrideWithValue(sandbox.opener),
              processRunnerProvider.overrideWithValue(_SyncGitProcessRunner()),
              windowTrayCoordinatorProvider.overrideWithValue(coord),
            ],
            child: const AgentSyncApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.text('agent-sync')),
        );
        final scheduler = container.read(backupSchedulerProvider);
        await scheduler.updateConfig(
          const BackupScheduleConfig(
            enabled: true,
            frequency: BackupFrequency.hourly,
            skipIfClean: false,
          ),
        );
        await scheduler.triggerNow(ignoreSkipIfClean: true);
        await tester.pumpAndSettle();

        expect(coord.status, TrayHealthStatus.warning);
        expect(tray.lastIconPath, contains('tray_warning'));
        final summaryItem = tray.lastMenu?.items?.firstWhere(
          (MenuItem i) => i.key == 'status_summary',
        );
        expect(summaryItem?.label, contains('origin 分叉 · 请先 pull --rebase'));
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

class _DivergedStubEngine extends StubAgentSyncEngine {
  _DivergedStubEngine({required super.env});

  @override
  Future<BackupResult> backupPush({
    required String agentsDir,
    required String message,
    bool syncBefore = true,
    bool verifyBefore = true,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async => const BackupResult(
    status: BackupStatus.behindOrDiverged,
    success: false,
    branch: 'main',
    wasNoOp: false,
    isDiverged: true,
    aheadCount: 1,
    behindCount: 1,
    pullRebaseHint: 'git pull --rebase origin main',
    errorMessage: 'Local branch diverged from origin/main.',
    rawResult: EngineResult(
      exitCode: 1,
      stdout: '',
      stderr: 'diverged',
      duration: Duration.zero,
      executable: '/bin/bash',
      arguments: <String>['backup'],
    ),
  );
}
