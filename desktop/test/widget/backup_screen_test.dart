import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/features/backup/widgets/git_backup_card.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/shared/widgets/app_toggle.dart';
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

class _ConfigurableBackupEngine extends StubAgentSyncEngine {
  _ConfigurableBackupEngine({required super.env});

  BackupPreview? previewOverride;
  BackupResult? pushOverride;

  @override
  Future<BackupPreview> backupDryRun({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async {
    return previewOverride ?? await super.backupDryRun(agentsDir: agentsDir);
  }

  @override
  Future<BackupResult> backupPush({
    required String agentsDir,
    required String message,
    bool syncBefore = true,
    bool verifyBefore = true,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async {
    return pushOverride ??
        await super.backupPush(agentsDir: agentsDir, message: message);
  }
}

void main() {
  group('BackupScreen (05 / 05b)', () {
    testWidgets('marks and changes the scheduled day for weekly backups', (
      tester,
    ) async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);
      await setViewportSize(tester, const Size(840, 560));
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.backup));
      await tester.pumpAndSettle();

      final weekly = find.text('每周');
      await tester.ensureVisible(weekly);
      await tester.tap(weekly);
      await tester.pumpAndSettle();
      final sunday = find.text('每周日');
      await tester.ensureVisible(sunday);
      await tester.tap(sunday);
      await tester.pumpAndSettle();

      final selected = find.widgetWithIcon(
        PopupMenuItem<int>,
        Icons.check_rounded,
      );
      expect(selected, findsOneWidget);
      expect(
        find.descendant(of: selected, matching: find.text('每周日')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('每周三').hitTestable());
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AgentSyncApp)),
      );
      final config =
          container.read(workspaceControllerProvider).backupSchedule?.config;
      expect(config?.weekday, DateTime.wednesday);
      expect(config?.frequency, BackupFrequency.weekly);
      expect(find.text('每周三'), findsOneWidget);
    });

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
            'renders No-Git guidance + schedule + local export cleanly at ${viewport.width.toInt()}x${viewport.height.toInt()} ($themeMode, ${scale}x)',
            (WidgetTester tester) async {
              final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
              addTearDown(sandbox.dispose);

              await setViewportSize(tester, viewport);
              await tester.pumpWidget(
                MediaQuery(
                  data: MediaQueryData(
                    size: viewport,
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: sandbox.buildApp(
                    themeMode: themeMode,
                    initialTab: AppTab.backup,
                  ),
                ),
              );
              await tester.pumpAndSettle();

              expect(tester.takeException(), isNull);
              expect(find.text('Git 备份、定时调度与本地导出'), findsOneWidget);
              expect(find.text('未启用 Git 云端备份（不影响本地同步）'), findsOneWidget);
              expect(find.text('定时 Git 备份调度'), findsOneWidget);
              expect(find.text('本地配置打包与迁移 (.zip)'), findsOneWidget);
              // R3: redundant static meta card removed from right column
              expect(find.text('无 Git 配置降级态说明'), findsNothing);
            },
          );
        }
      }
    }

    testWidgets(
      'supports Git connected dry-run/push, diverged rebase alert, schedule cron validation, and .zip export/import',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        // Initialize real git repo + bare origin remote inside sandbox
        final bareRemote =
            Directory(p.join(sandbox.tempRoot.path, 'bare-origin.git'))
              ..createSync(recursive: true);
        Process.runSync('git', <String>['init', '--bare'],
            workingDirectory: bareRemote.path);
        Process.runSync('git', <String>['init', '-b', 'main'],
            workingDirectory: sandbox.defaultAgentsDir);
        Process.runSync(
            'git', <String>['remote', 'add', 'origin', bareRemote.path],
            workingDirectory: sandbox.defaultAgentsDir);

        final customEngine = _ConfigurableBackupEngine(env: sandbox.env)
          ..previewOverride = const BackupPreview(
            status: BackupStatus.pendingChanges,
            isGitRepo: true,
            hasOriginRemote: true,
            originUrl: '/tmp/bare',
            branch: 'main',
            detachedHead: false,
            uncommittedFiles: <String>['M global/instructions.md'],
            unpushedCommits: <String>[],
            isClean: false,
            rawOutput: 'M global/instructions.md',
          )
          ..pushOverride = const BackupResult(
            status: BackupStatus.behindOrDiverged,
            success: false,
            branch: 'main',
            wasNoOp: false,
            isDiverged: true,
            aheadCount: 1,
            behindCount: 2,
            pullRebaseHint: 'git -C "/sandbox" pull --rebase origin "main"',
            rawResult: EngineResult(
              exitCode: 1,
              stdout: '',
              stderr: 'diverged',
              duration: Duration.zero,
              executable: '/bin/bash',
              arguments: <String>['backup'],
            ),
          );

        final exportOut = p.join(sandbox.tempRoot.path, 'exported.zip');
        sandbox.picker.nextSaveFile = exportOut;

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(
            initialTab: AppTab.backup,
            engineOverride: customEngine,
            processRunnerOverride: _SyncGitProcessRunner(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Git 云端备份'), findsOneWidget);
        expect(find.textContaining('M global/instructions.md'), findsOneWidget);

        // Trigger push -> diverged error banner surfaces
        await tester.ensureVisible(find.text('立即安全备份'));
        await tester.tap(find.text('立即安全备份'));
        await tester.pumpAndSettle();
        expect(find.text('Git 远端分支已分叉 — 已安全中止推送'), findsOneWidget);
        expect(find.text('转交智能体合并冲突'), findsOneWidget);
        expect(find.textContaining('pull --rebase'), findsWidgets);

        await tester.ensureVisible(find.text('转交智能体合并冲突'));
        await tester.tap(find.text('转交智能体合并冲突'));
        await tester.pumpAndSettle();
        expect(find.byType(DiffScreen), findsOneWidget);
        expect(find.textContaining('Git Branch Divergence & Conflict:'), findsOneWidget);

        await tester.tap(find.text(AppTab.backup.label));
        await tester.pumpAndSettle();

        // Switch schedule to customCron and enter invalid expression
        await tester.ensureVisible(find.text('自定义 Cron'));
        await tester.tap(find.text('自定义 Cron'));
        await tester.pumpAndSettle();

        final cronField = find.widgetWithText(TextField, '0 9 * * 0');
        await tester.ensureVisible(cronField);
        await tester.enterText(cronField, 'invalid');
        await tester.ensureVisible(find.text('应用调度'));
        await tester.tap(find.text('应用调度'));
        await tester.pumpAndSettle();
        expect(find.textContaining('5 fields'), findsOneWidget);

        // Export current profile to .zip
        await tester.ensureVisible(find.text('导出当前配置套 (.zip)'));
        await tester.tap(find.text('导出当前配置套 (.zip)'));
        await tester.pumpAndSettle();
        expect(File(exportOut).existsSync(), isTrue);
        expect(find.textContaining('导出完成'), findsOneWidget);

        // Import exported .zip back as a new profile via ZipImportDialog
        sandbox.picker.nextZipFile = exportOut;
        await tester.ensureVisible(find.text('从配置包导入为新配置套'));
        await tester.tap(find.text('从配置包导入为新配置套'));
        await tester.pumpAndSettle();
        expect(find.text('从 .zip 配置包导入'), findsOneWidget);
        await tester.tap(find.text('导入配置套'));
        await tester.pumpAndSettle();
        expect(find.textContaining('已导入配置套'), findsOneWidget);
      },
    );

    testWidgets(
      'regression (Bug 2): switching from Git+origin profile to No-Git profile clears remote URL input',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        // Profile 1 (default): Git repo with origin remote
        final bareRemote =
            Directory(p.join(sandbox.tempRoot.path, 'p1-remote.git'))
              ..createSync(recursive: true);
        Process.runSync('git', <String>['init', '--bare'],
            workingDirectory: bareRemote.path);
        Process.runSync('git', <String>['init', '-b', 'main'],
            workingDirectory: sandbox.defaultAgentsDir);
        Process.runSync(
            'git', <String>['remote', 'add', 'origin', bareRemote.path],
            workingDirectory: sandbox.defaultAgentsDir);

        // Profile 2: No-Git canonical directory
        final profile2Dir = p.join(sandbox.tempRoot.path, 'profile-no-git');
        seedCanonicalDir(profile2Dir);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(
            initialTab: AppTab.backup,
            processRunnerOverride: _SyncGitProcessRunner(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Git 云端备份'), findsOneWidget);
        expect(find.text(bareRemote.path), findsOneWidget);

        // Create and switch to Profile 2 (No-Git)
        final container = ProviderScope.containerOf(
          tester.element(find.byType(AgentSyncApp)),
        );
        final profile2 = await container
            .read(profileManagerProvider)
            .registerExistingProfile(
              name: 'no-git-profile',
              path: profile2Dir,
              setActive: false,
            );
        await container
            .read(workspaceControllerProvider.notifier)
            .switchProfile(profile2.id);
        await tester.pumpAndSettle();

        expect(find.text('未启用 Git 云端备份（不影响本地同步）'), findsOneWidget);
        final remoteField = tester.widget<TextField>(
          find.byWidgetPredicate(
            (Widget w) =>
                w is TextField &&
                (w.decoration?.hintText?.contains('输入私有仓库') ?? false),
          ),
        );
        expect(remoteField.controller?.text, isEmpty);

        // Also verify standalone GitBackupCard didUpdateWidget resets remote URL when inspection switches to No-Git
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: GitBackupCard(
                agentsDir: '/sandbox/p1',
                inspection: const GitRepoInspection(
                  isGitRepo: true,
                  hasOriginRemote: true,
                  detachedHead: false,
                  hasHeadCommit: true,
                  uncommittedFiles: <String>[],
                  unpushedCommits: <String>[],
                  aheadCount: 0,
                  behindCount: 0,
                  isDiverged: false,
                  isClean: true,
                  branch: 'main',
                  originUrl: 'git@example.com:org/p1.git',
                ),
                preview: null,
                lastPushResult: null,
                isLoadingPreview: false,
                isPushing: false,
                isMutatingProfile: false,
                onRefreshPreview: () {},
                onBackupNow: (_) {},
                onInitGitAndBindRemote: (_) {},
                onOpenProfilesForBranch: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: GitBackupCard(
                agentsDir: '/sandbox/p2',
                inspection: const GitRepoInspection(
                  isGitRepo: false,
                  hasOriginRemote: false,
                  detachedHead: false,
                  hasHeadCommit: false,
                  uncommittedFiles: <String>[],
                  unpushedCommits: <String>[],
                  aheadCount: 0,
                  behindCount: 0,
                  isDiverged: false,
                  isClean: true,
                ),
                preview: null,
                lastPushResult: null,
                isLoadingPreview: false,
                isPushing: false,
                isMutatingProfile: false,
                onRefreshPreview: () {},
                onBackupNow: (_) {},
                onInitGitAndBindRemote: (_) {},
                onOpenProfilesForBranch: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final standaloneField = tester.widget<TextField>(
          find.byWidgetPredicate(
            (Widget w) =>
                w is TextField &&
                (w.decoration?.hintText?.contains('输入私有仓库') ?? false),
          ),
        );
        expect(standaloneField.controller?.text, isEmpty);
      },
    );

    testWidgets(
      'regression (Bug 4): ScheduledBackupCard merges unsaved HH:MM and custom cron inputs on toggle and validates invalid input',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(initialTab: AppTab.backup),
        );
        await tester.pumpAndSettle();

        // Enter '04:45' without tapping '应用调度', then toggle '启用定时 Git 备份'
        final timeField = find.widgetWithText(TextField, '09:00');
        await tester.ensureVisible(timeField);
        await tester.enterText(timeField, '04:45');
        await tester.pump();

        final enableToggle = find.byWidgetPredicate(
          (Widget w) => w is AppToggle && w.semanticLabel == '启用定时 Git 备份',
        );
        await tester.ensureVisible(enableToggle);
        await tester.tap(enableToggle);
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(AgentSyncApp)),
        );
        final savedConfig =
            container.read(workspaceControllerProvider).backupSchedule?.config;
        expect(savedConfig?.enabled, isTrue);
        expect(savedConfig?.timeOfDay, '04:45');
        expect(find.textContaining('Cron: 45 4 * * *'), findsOneWidget);

        // Invalid HH:MM blocks toggle save and shows validation error
        await tester.enterText(find.widgetWithText(TextField, '04:45'), '99:99');
        await tester.pump();
        final skipToggle = find.byWidgetPredicate(
          (Widget w) => w is AppToggle && w.semanticLabel == '无变更时跳过',
        );
        await tester.ensureVisible(skipToggle);
        await tester.tap(skipToggle);
        await tester.pumpAndSettle();
        expect(find.textContaining('timeOfDay'), findsOneWidget);
        expect(
          container
              .read(workspaceControllerProvider)
              .backupSchedule
              ?.config
              .skipIfClean,
          isTrue,
        );

        // Switch to customCron, type '*/15 * * * *', and toggle skipIfClean
        await tester.ensureVisible(find.text('自定义 Cron'));
        await tester.tap(find.text('自定义 Cron'));
        await tester.pumpAndSettle();

        final cronField = find.widgetWithText(TextField, '0 9 * * 0');
        await tester.ensureVisible(cronField);
        await tester.enterText(cronField, '*/15 * * * *');
        await tester.pump();

        await tester.ensureVisible(skipToggle);
        await tester.tap(skipToggle);
        await tester.pumpAndSettle();

        final afterCron =
            container.read(workspaceControllerProvider).backupSchedule?.config;
        expect(afterCron?.frequency, BackupFrequency.customCron);
        expect(afterCron?.cronExpression, '*/15 * * * *');
        expect(afterCron?.skipIfClean, isFalse);
      },
    );
  });
}
