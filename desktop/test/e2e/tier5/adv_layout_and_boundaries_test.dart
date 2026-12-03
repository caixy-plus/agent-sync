import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/features/backup/widgets/zip_import_dialog.dart';
import 'package:agent_sync_desktop/features/onboarding/onboarding_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/doctor_report_drawer.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/git_branch_dialog.dart';
import 'package:agent_sync_desktop/features/profiles/widgets/profile_modals.dart';
import 'package:agent_sync_desktop/features/skills/skills_controller.dart';
import 'package:agent_sync_desktop/shared/widgets/confirm_dialog.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 5 Adversarial — Accessibility Layout & Parser/Lock Boundaries', () {
    testWidgets(
      'E2E-T5-ADV-07: 840x560 @ 2.0x textScale sweep across Light & Dark themes renders Onboarding, all 6 tabs, all 4 Skills subtabs (dirty + SyncLockBusy), and 5 modals with zero overflows',
      (WidgetTester tester) async {
        // 1. Uninitialized OnboardingScreen at 840x560 @ 2.0x (Light + Dark)
        for (final ThemeMode themeMode in const <ThemeMode>[
          ThemeMode.light,
          ThemeMode.dark,
        ]) {
          late IsolatedSandbox emptySandbox;
          await tester.runAsync(() async {
            emptySandbox = await IsolatedSandbox.create(
              prefix: 'e2e_t5_adv_07_onboard_',
            );
          });
          addTearDown(
            () => tester.runAsync(emptySandbox.verifyHostUntouchedAndDispose),
          );

          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          await pumpAgentSyncApp(
            tester,
            sandbox: emptySandbox,
            themeMode: themeMode,
            windowSize: const Size(840, 560),
          );
          expect(find.byType(OnboardingScreen), findsOneWidget);
          expect(tester.takeException(), isNull);
          tester.platformDispatcher.clearTextScaleFactorTestValue();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }

        // 2. Full initialized AgentSyncApp + OnboardingScreen + Modals under MediaQuery textScaler 2.0
        for (final ThemeMode themeMode in const <ThemeMode>[
          ThemeMode.light,
          ThemeMode.dark,
        ]) {
          late IsolatedSandbox sandbox;
          await tester.runAsync(() async {
            sandbox = await IsolatedSandbox.create(
              prefix: 'e2e_t5_adv_07_${themeMode.name}_',
            );
            await initAndSync(sandbox, template: TemplateKind.standard);
          });
          addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final handle = await pumpAgentSyncApp(
            tester,
            sandbox: sandbox,
            themeMode: themeMode,
            windowSize: const Size(840, 560),
          );
          expect(tester.takeException(), isNull);

          // Visit all 6 AppTabs at 840x560 @ 2.0x
          for (final AppTab tab in AppTab.values) {
            handle.container.read(navigationProvider.notifier).goTo(tab);
            await pumpUntilSettled(tester);
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow or exception on $tab ($themeMode @ 2.0x)',
            );

            if (tab == AppTab.skills) {
              for (var sub = 0; sub < 4; sub++) {
                handle.container.read(skillsSubTabProvider.notifier).select(sub);
                await pumpUntilSettled(tester);
                expect(
                  tester.takeException(),
                  isNull,
                  reason: 'Overflow on Skills subtab $sub ($themeMode @ 2.0x)',
                );
              }

              // Return to ExclusionTab (subtab 0), trigger dirty bar + SyncLockBusy ErrorBanner.
              handle.container.read(skillsSubTabProvider.notifier).select(0);
              await pumpUntilSettled(tester);
              final codexCell = find.byTooltip('Codex').first;
              await tester.ensureVisible(codexCell);
              await tester.pumpAndSettle();
              await tester.tap(codexCell);
              await tester.pumpAndSettle();
              expect(find.text('保存并立即同步'), findsOneWidget);
              expect(tester.takeException(), isNull);

              final lockDir = Directory(
                p.join(sandbox.agentsDir, '.generated', 'sync.lock'),
              );
              lockDir.createSync(recursive: true);
              handle.container
                  .read(workspaceControllerProvider.notifier)
                  .reportLockBusy(lockDir.path);
              await tester.pumpAndSettle();
              expect(find.byType(ErrorBanner), findsAtLeastNWidgets(1));
              expect(tester.takeException(), isNull);

              // Discard & clear error before leaving Skills tab.
              handle.container.read(skillsControllerProvider.notifier).discardChanges();
              handle.container.read(workspaceControllerProvider.notifier).dismissError();
              if (lockDir.existsSync()) lockDir.deleteSync();
              await tester.pumpAndSettle();
            }
          }

          // Verify all 5 key modals at 840x560 @ 2.0x
          final ctx = tester.element(find.byType(Scaffold).first);
          final snap = handle.container.read(workspaceControllerProvider);
          final active = snap.activeProfile!;

          // Modal 1: NewOrCloneProfileDialog
          unawaitedShow(
            NewOrCloneProfileDialog.show(
              ctx,
              templates: snap.templates,
              profiles: snap.registry.profiles,
              onPickDirectory: (_) async => null,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();

          // Modal 2: GitBranchDialog
          unawaitedShow(
            GitBranchDialog.show(
              ctx,
              profile: active,
              gitStatus: const ProfileGitStatus(
                isGitRepo: true,
                hasOriginRemote: false,
                detachedHead: false,
                unbornHead: false,
                currentBranch: 'main',
                localBranches: <String>['main', 'feat/adversarial'],
                isDirty: false,
                dirtyFiles: <String>[],
              ),
              onCheckout: ({required branchName, required createNew}) async =>
                  const GitBranchSwitchResult(
                success: true,
                conflictDetected: false,
                dirtyFiles: <String>[],
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('关闭'));
          await tester.pumpAndSettle();

          // Modal 3: ZipImportDialog
          unawaitedShow(
            ZipImportDialog.show(
              ctx,
              zipPath: p.join(sandbox.exportsDir, 'sample.zip'),
              inspection: const ArchiveInspectionResult(
                isMultiProfile: false,
                entryCount: 4,
                totalUncompressedBytes: 256,
                hasGlobalInstructions: true,
              ),
              defaultParentDir: sandbox.homeDir,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();

          // Modal 4: DoctorReportDrawer
          unawaitedShow(
            DoctorReportDrawer.show(
              ctx,
              DoctorReport(
                toolDir: sandbox.toolDir,
                configDir: sandbox.agentsDir,
                homeDir: sandbox.homeDir,
                exitCode: 0,
                okCount: 3,
                warningCount: 0,
                failureCount: 0,
                items: const <DoctorCheckItem>[
                  DoctorCheckItem(
                    section: 'Global',
                    status: DoctorItemStatus.ok,
                    message: 'instructions.md healthy',
                  ),
                ],
                rawOutput: 'OK',
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('关闭'));
          await tester.pumpAndSettle();

          // Modal 5: UnsavedChangesDialog
          unawaitedShow(UnsavedChangesDialog.show(ctx, dirtyCount: 2));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();

          tester.platformDispatcher.clearTextScaleFactorTestValue();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
      },
    );

    test(
      'E2E-T5-ADV-08: SkillsExcludeParser #/BOM/CRLF/duplicate parity with CLI, BudgetCalculator UTF-8 byte vs rune line limit, and SyncLock exact staleTimeout & contention',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t5_adv_08_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final engine = await initAndSync(sandbox, template: TemplateKind.standard);

        // 1. SkillsExcludeParser round-trip with `#` in reasons, UTF-8 BOM, CRLF, duplicates & CLI parity
        const parser = SkillsExcludeParser();
        final excludePath = p.join(sandbox.agentsDir, 'skills', 'skills-exclude.md');
        const bom = '\uFEFF';
        const crlf = '\r\n';
        final seeded = '$bom# Skill Exclusions$crlf'
            '## claude$crlf'
            '- `code-review` — disabled for issue #123$crlf'
            '- `code-review` — duplicate entry$crlf'
            '- `diagnosing-bugs` # trailing comment$crlf';
        await File(excludePath).writeAsString(seeded);

        final doc = parser.parseFile(excludePath);
        expect(
          doc.excludedSkillsFor(ExclusionTarget.claude),
          equals(<String>{'code-review', 'diagnosing-bugs'}),
        );
        final rule = doc.toRules().firstWhere((r) => r.skillName == 'code-review');
        expect(
          rule.reasonsByTarget[ExclusionTarget.claude],
          'disabled for issue #123',
        );

        // UI mutation preserving `#` reason + LF output
        final updated = parser.setSkillExclusion(
          doc,
          skillName: 'setup-agents',
          target: ExclusionTarget.claude,
          excluded: true,
          reason: 'tracked in #456',
        );
        parser.writeFile(excludePath, updated);
        final writtenText = await File(excludePath).readAsString();
        expect(writtenText.contains('\r'), isFalse);
        expect(writtenText, contains('- `setup-agents` — tracked in #456'));

        final reparsed = parser.parseFile(excludePath);
        expect(
          reparsed
              .toRules()
              .firstWhere((r) => r.skillName == 'setup-agents')
              .reasonsByTarget[ExclusionTarget.claude],
          'tracked in #456',
        );

        // CLI sync parity: excluded skills must NOT be linked into ~/.claude/skills
        final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
        expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);
        expect(
          Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'code-review')).existsSync(),
          isFalse,
        );
        expect(
          Directory(p.join(sandbox.homeDir, '.claude', 'skills', 'setup-agents')).existsSync(),
          isFalse,
        );

        // 2. BudgetCalculator UTF-8 multi-byte line-length boundary (300 bytes vs 300 runes)
        // 101 CJK chars = 101 runes, 303 UTF-8 bytes -> fails on macOS (UTF-8 bytes) and passes in rune mode.
        final cjk101 = '${'中' * 101}\n';
        const byteCalc = BudgetCalculator(countLineCharsAsUtf8Bytes: true);
        const runeCalc = BudgetCalculator(countLineCharsAsUtf8Bytes: false);
        final byteMetrics = byteCalc.measureContent(cjk101, path: 'cjk.md');
        final runeMetrics = runeCalc.measureContent(cjk101, path: 'cjk.md');
        expect(byteMetrics.maxLineChars, 303);
        expect(byteMetrics.passed, isFalse);
        expect(runeMetrics.maxLineChars, 101);
        expect(runeMetrics.passed, isTrue);

        if (Platform.isMacOS) {
          final defaultMetrics = const BudgetCalculator().measureContent(
            cjk101,
            path: 'cjk.md',
          );
          expect(defaultMetrics.passed, isFalse);
        }

        // 3. SyncLock exact staleTimeout boundary (age == 300s NOT evicted; age > 300s evicted) & contention
        final lockDir = Directory(
          p.join(sandbox.agentsDir, '.generated', 'sync.lock'),
        )..createSync(recursive: true);
        final mtime = lockDir.statSync().modified;

        final exactBoundaryLock = SyncLock(
          agentsDir: sandbox.agentsDir,
          maxAttempts: 1,
          retryDelay: Duration.zero,
          staleTimeout: const Duration(seconds: 300),
          now: () => mtime.add(const Duration(seconds: 300)),
        );
        expect(await exactBoundaryLock.acquire(), isFalse);
        expect(lockDir.existsSync(), isTrue);

        final pastBoundaryLock = SyncLock(
          agentsDir: sandbox.agentsDir,
          maxAttempts: 1,
          retryDelay: Duration.zero,
          staleTimeout: const Duration(seconds: 300),
          now: () => mtime.add(const Duration(seconds: 301)),
        );
        expect(await pastBoundaryLock.acquire(), isTrue);
        expect(pastBoundaryLock.isHeldByThisInstance, isTrue);

        // Concurrent contender must fail while pastBoundaryLock holds the lock.
        final contender = SyncLock(
          agentsDir: sandbox.agentsDir,
          maxAttempts: 1,
          retryDelay: Duration.zero,
        );
        expect(await contender.acquire(), isFalse);
        await pastBoundaryLock.release();
        expect(contender.isLocked, isFalse);
      },
    );
  });
}

void unawaitedShow(Future<Object?> future) {
  future.ignore();
}
