import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/backup/backup_screen.dart';
import 'package:agent_sync_desktop/features/backup/widgets/git_backup_card.dart';
import 'package:agent_sync_desktop/features/backup/widgets/local_export_card.dart';
import 'package:agent_sync_desktop/features/backup/widgets/scheduled_backup_card.dart';
import 'package:agent_sync_desktop/features/backup/widgets/zip_import_dialog.dart';
import 'package:agent_sync_desktop/features/onboarding/onboarding_screen.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/profiles/profiles_screen.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/git_branch_dialog.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/profile_modals.dart';
import 'package:agent_sync_desktop/features/settings/settings_screen.dart';
import 'package:agent_sync_desktop/features/settings/widgets/live_logs_card.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 4 Part 3: Real-World Backup, Scheduled Sync & Archive Migration', () {
    testWidgets(
      'E2E-T4-APP-07 [F1,F5,F7,F13,F15,F20]: Offline no-git archive export (single & multi-profile), zip-slip rejection, ZipImportDialog + OnboardingScreen import, and custom templates',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String sourceDir;
        late String extraDir;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app07_');
          sourceDir = p.join(sandbox.homeDir, 'profiles', 'offline-src');
          extraDir = p.join(sandbox.homeDir, 'profiles', 'offline-extra');

          final manager = ProfileManager(
            env: sandbox.envContext,
            engine: CliEngineAdapter(env: sandbox.envContext),
          );
          await manager.createFromBuiltInTemplate(
            name: 'offline-src',
            template: TemplateKind.standard,
            targetPath: sourceDir,
            initGit: false,
            setActive: true,
          );
          await manager.createFromBuiltInTemplate(
            name: 'offline-extra',
            template: TemplateKind.minimal,
            targetPath: extraDir,
            initGit: false,
            setActive: false,
          );
          await manager.dispose();

          // Seed transient lock & log to verify export excludes them.
          Directory(p.join(sourceDir, '.generated', 'sync.lock'))
              .createSync(recursive: true);
          File(p.join(sourceDir, '.generated', 'sync.log'))
              .writeAsStringSync('log\n');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.backup,
        );
        expect(find.byType(BackupScreen), findsOneWidget);
        expect(find.byType(LocalExportCard), findsOneWidget);
        expect(find.text('未启用 Git 云端备份（不影响本地同步）'), findsOneWidget);
        expect(Directory(p.join(sourceDir, '.git')).existsSync(), isFalse);

        // 1. Export single active profile (.zip) via LocalExportCard UI (F15).
        final singleZip = p.join(sandbox.exportsDir, 'offline-src.zip');
        handle.filePicker.nextSaveFile = singleZip;
        await tester.tap(find.text('导出当前配置套 (.zip)'));
        await pumpUntilSettled(tester);

        expect(File(singleZip).existsSync(), isTrue);
        expect(find.textContaining('导出完成：offline-src.zip'), findsOneWidget);
        final singleEntries = ZipDecoder()
            .decodeBytes(File(singleZip).readAsBytesSync())
            .map((ArchiveFile f) => f.name)
            .toList();
        expect(singleEntries.any((String n) => n.contains('.generated')), isFalse);
        expect(singleEntries.any((String n) => n.endsWith('.lock')), isFalse);

        // 2. Export multi-profile bundle (.zip) via LocalExportCard UI (F15).
        final allZip = p.join(sandbox.exportsDir, 'offline-all.zip');
        handle.filePicker.nextSaveFile = allZip;
        await tester.tap(find.text('导出全部配置套 (2)'));
        await pumpUntilSettled(tester);
        expect(File(allZip).existsSync(), isTrue);

        // 3. Reject zip-slip malicious archive through BackupScreen UI (F15).
        final maliciousZip = p.join(sandbox.exportsDir, 'zip-slip.zip');
        await tester.runAsync(() async {
          await File(maliciousZip).writeAsBytes(
            sandbox.buildZipBytes(<String, List<int>>{
              '../escape.txt': utf8.encode('evil payload'),
              'global/instructions.md': utf8.encode('# Ok\n'),
            }),
          );
        });
        handle.filePicker.nextZipFile = maliciousZip;
        await tester.tap(find.text('从配置包导入为新配置套'));
        await pumpUntilSettled(tester);

        expect(find.text('校验 .zip 配置包失败'), findsOneWidget);
        expect(
          File(p.join(sandbox.homeDir, 'escape.txt')).existsSync(),
          isFalse,
        );

        // 4. Import multi-profile bundle via ZipImportDialog & activate (F5, F15).
        final importedDir = p.join(sandbox.homeDir, 'profiles', 'offline-imported');
        handle.filePicker.nextZipFile = allZip;
        await tester.tap(find.text('从配置包导入为新配置套'));
        await pumpUntilSettled(tester);
        expect(find.byType(ZipImportDialog), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(ZipImportDialog),
            matching: find.textContaining('offline-src'),
          ).first,
        );
        await tester.pumpAndSettle();

        final dialogFields = find.descendant(
          of: find.byType(ZipImportDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(dialogFields.at(0), 'offline-imported');
        await tester.enterText(dialogFields.at(1), importedDir);
        await tester.tap(
          find.descendant(
            of: find.byType(ZipImportDialog),
            matching: find.bySemanticsLabel('导入后立即激活并同步'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('导入配置套'));
        await pumpUntilSettled(tester);

        expect(find.byType(ZipImportDialog), findsNothing);
        expect(
          resolvedDirPath(
            handle.container.read(workspaceControllerProvider).activeProfile!.path,
          ),
          resolvedDirPath(importedDir),
        );

        final doctorRes = await tester.runAsync(
          () => CliEngineAdapter(env: sandbox.envContext).doctor(agentsDir: importedDir),
        );
        expect(doctorRes!.isHealthy, isTrue, reason: doctorRes.rawOutput);

        // 5. Save imported profile as custom template on ProfilesScreen (F7).
        await tester.tap(find.text(AppTab.profiles.label));
        await pumpUntilSettled(tester);
        expect(find.byType(ProfilesScreen), findsOneWidget);

        await tester.tap(find.text('保存当前为模板'));
        await tester.pumpAndSettle();
        expect(find.byType(SaveAsTemplateDialog), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, '例如：team-flutter-preset'),
          'offline-custom-tpl',
        );
        await tester.tap(find.text('保存模板'));
        await pumpUntilSettled(tester);
        expect(find.text('offline-custom-tpl'), findsOneWidget);

        // 6. Cross-machine import from OnboardingScreen in a fresh isolated sandbox (F1, F15, F20).
        // Unmount previous ProviderScope cleanly before mounting a fresh sandbox app.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        late IsolatedSandbox freshSandbox;
        await tester.runAsync(() async {
          freshSandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app07_fresh_');
        });
        addTearDown(() => tester.runAsync(freshSandbox.verifyHostUntouchedAndDispose));

        final freshHandle = await pumpAgentSyncApp(tester, sandbox: freshSandbox);
        expect(find.byType(OnboardingScreen), findsOneWidget);
        freshHandle.filePicker.nextZipFile = singleZip;

        final importLink = find.text('或从已有 .zip 配置包导入...');
        await tester.ensureVisible(importLink);
        await tester.tap(importLink);
        await pumpUntilSettled(tester);

        await tester.tap(find.text('导入并同步'));
        await pumpUntilSettled(tester);

        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(
          File(p.join(freshSandbox.agentsDir, 'global', 'instructions.md')).existsSync(),
          isTrue,
        );
      },
    );

    testWidgets(
      'E2E-T4-APP-08 [F6,F13,F14,F18,F19]: App-bound Git backup, ScheduledBackupCard clean-skip, diverged abort + Tray/Logs, and pull --rebase + branch recovery',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String bareRemote;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t4_app08_');
          await initAndSync(sandbox, template: TemplateKind.minimal, initGit: true);
          bareRemote = await bindBareGitOrigin(sandbox, remoteName: 'app08');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.backup,
        );
        expect(find.byType(BackupScreen), findsOneWidget);
        expect(find.byType(GitBackupCard), findsOneWidget);
        expect(find.byType(ScheduledBackupCard), findsOneWidget);

        // 1. Initial push via GitBackupCard UI (F13).
        await tester.tap(find.text('立即安全备份'));
        await pumpUntilSettled(tester);
        expect(find.textContaining('已推送至 origin/main'), findsOneWidget);

        // 2. Enable ScheduledBackupCard (hourly + skipIfClean) & trigger clean skip (F14).
        await tester.tap(find.bySemanticsLabel('启用定时 Git 备份'));
        await pumpUntilSettled(tester);

        await tester.tap(find.text('立即执行一次'));
        await pumpUntilSettled(tester);

        // 3. Create remote divergence: peer clone pushes commit, local adds commit.
        await tester.runAsync(() async {
          final otherClone = p.join(sandbox.rootDir, 'other_clone');
          final cloneRes = await sandbox.runGit(
            sandbox.rootDir,
            <String>['clone', bareRemote, otherClone],
          );
          expect(cloneRes.exitCode, 0, reason: '${cloneRes.stdout}\n${cloneRes.stderr}');
          final peerNote = File(p.join(otherClone, 'experience', 'REMOTE_NOTE.md'));
          await peerNote.parent.create(recursive: true);
          await peerNote.writeAsString('from peer\n');
          expect((await sandbox.runGit(otherClone, <String>['add', '-A'])).exitCode, 0);
          expect(
            (await sandbox.runGit(otherClone, <String>['commit', '-m', 'remote: peer commit'])).exitCode,
            0,
          );
          expect((await sandbox.runGit(otherClone, <String>['push', 'origin', 'main'])).exitCode, 0);

          final localNote = File(p.join(sandbox.agentsDir, 'experience', 'LOCAL_NOTE.md'));
          await localNote.parent.create(recursive: true);
          await localNote.writeAsString('local commit\n');
          expect((await sandbox.runGit(sandbox.agentsDir, <String>['add', '-A'])).exitCode, 0);
          expect(
            (await sandbox.runGit(sandbox.agentsDir, <String>['commit', '-m', 'local: unpushed commit'])).exitCode,
            0,
          );
        });

        // 4. Trigger ScheduledBackupCard -> surfaces diverged banner, TraySyncHost warning, and LiveLogsCard (F14, F18, F19).
        await tester.tap(find.text('立即执行一次'));
        await pumpUntilSettled(tester);

        expect(find.text('Git 远端分支已分叉 — 已安全中止推送'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ErrorBanner),
            matching: find.textContaining('pull --rebase'),
          ),
          findsWidgets,
        );
        expect(handle.coordinator.status, TrayHealthStatus.warning);
        expect(handle.trayBridge.lastIconPath, contains('tray_warning'));
        expect(
          handle.trayBridge.findMenuItem('status_summary')?.label,
          contains('origin 分叉 · 请先 pull --rebase'),
        );

        await tester.tap(find.text(AppTab.settings.label));
        await pumpUntilSettled(tester);
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(find.byType(LiveLogsCard), findsOneWidget);
        // Earlier sync events can fill the virtualized log viewport.
        await tester.enterText(
          find.widgetWithText(TextFormField, '搜索日志...'),
          'rebase',
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(LiveLogsCard),
            matching: find.textContaining('pull --rebase'),
          ),
          findsWidgets,
        );

        // 5. Recover via git pull --rebase, re-check & re-push on BackupScreen (F13, F19).
        await tester.runAsync(() async {
          final rebaseRes = await sandbox.runGit(
            sandbox.agentsDir,
            <String>['pull', '--rebase', 'origin', 'main'],
          );
          expect(rebaseRes.exitCode, 0, reason: rebaseRes.stderr.toString());
        });

        await tester.tap(find.text(AppTab.backup.label));
        await pumpUntilSettled(tester);
        await tester.tap(find.text('重新检查'));
        await pumpUntilSettled(tester);
        expect(find.text('Git 远端分支已分叉 — 已安全中止推送'), findsNothing);

        await tester.tap(find.text('立即安全备份'));
        await pumpUntilSettled(tester);
        expect(find.textContaining('已推送至 origin/main'), findsOneWidget);
        expect(handle.trayBridge.lastIconPath, contains('tray_healthy'));

        // 6. Create & switch branch in ProfilesScreen GitBranchDialog -> verify reflected in BackupScreen (F6).
        await tester.tap(find.text(AppTab.profiles.label));
        await pumpUntilSettled(tester);
        await tester.tap(find.byTooltip('点击切换或新建 Git 分支').first);
        await tester.pumpAndSettle();
        expect(find.byType(GitBranchDialog), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextField, '输入新分支名 (checkout -b)...'),
          'backup-verified',
        );
        await tester.tap(find.text('新建并切换'));
        await pumpUntilSettled(tester);

        await tester.tap(find.text(AppTab.backup.label));
        await pumpUntilSettled(tester);
        expect(find.text('backup-verified · origin'), findsOneWidget);
      },
    );
  });
}
