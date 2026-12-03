import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/budget_health_card.dart';
import 'package:agent_sync_desktop/features/overview/widgets/doctor_report_drawer.dart';
import 'package:agent_sync_desktop/features/overview/widgets/overview_header_banner.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 2 Group B — F02: 5-Agent Sync Status Boundaries', () {
    testWidgets(
      'E2E-T2-F02-01: broken symlink causes doctor failure, AgentTargetParser error, and OverviewScreen error badge',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late DoctorReport report;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f02_01_');
          final engine = await initAndSync(sandbox, template: TemplateKind.minimal);

          final agyInstr =
              Link(p.join(sandbox.homeDir, '.gemini', 'config', 'AGENTS.md'));
          if (agyInstr.existsSync()) {
            agyInstr.deleteSync();
          }
          agyInstr.createSync(p.join(sandbox.homeDir, 'does-not-exist.md'));

          report = await engine.doctor(agentsDir: sandbox.agentsDir);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        expect(report.exitCode, isNot(0));
        expect(report.isHealthy, isFalse);
        expect(report.failureCount, greaterThanOrEqualTo(1));

        final status = const AgentTargetParser().inspectAgent(
          AgentKind.agy,
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        );
        expect(status.instructionState, InstructionLinkState.broken);
        expect(status.health, HealthSeverity.error);
        expect(status.issues, isNotEmpty);

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.overview,
        );
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(find.text('异常'), findsAtLeastNWidgets(2));
      },
    );

    testWidgets(
      'E2E-T2-F02-02: missing hook config flags agent on OverviewScreen and DoctorReportDrawer reports warnings/failures',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late DoctorReport report;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f02_02_');
          final engine = await initAndSync(sandbox, template: TemplateKind.minimal);

          final claudeSettings =
              File(p.join(sandbox.homeDir, '.claude', 'settings.json'));
          claudeSettings.writeAsStringSync('{"hooks": {}}\n');

          report = await engine.doctor(agentsDir: sandbox.agentsDir);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        expect(report.exitCode, isNot(0));
        expect(report.isHealthy, isFalse);

        final claudeStatus = const AgentTargetParser().inspectAgent(
          AgentKind.claude,
          env: sandbox.envContext,
          agentsDir: sandbox.agentsDir,
        );
        expect(claudeStatus.hookStatus.registered, isFalse);
        expect(claudeStatus.health, HealthSeverity.warning);

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.overview,
        );
        expect(find.byType(OverviewScreen), findsOneWidget);
        expect(find.text('待处理'), findsWidgets);

        await tester.tap(find.text('健康检查'));
        await pumpUntilSettled(tester);

        expect(find.byType(DoctorReportDrawer), findsOneWidget);
        expect(
          find.text('${report.failureCount} 项失败 · ${report.warningCount} 警告'),
          findsOneWidget,
        );
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
      },
    );

    test(
      'E2E-T2-F02-03: pre-existing regular file at agent target is backed up to .bak-<ts>',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f02_03_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final engine = await initAndSync(sandbox, template: TemplateKind.minimal);

        final cursorAgents = File(p.join(sandbox.homeDir, '.cursor', 'AGENTS.md'));
        if (FileSystemEntity.isLinkSync(cursorAgents.path)) {
          Link(cursorAgents.path).deleteSync();
        }
        const userCustomContent = '# User Pre-Existing Cursor Instructions\n';
        cursorAgents.writeAsStringSync(userCustomContent);

        final syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
        expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

        expect(FileSystemEntity.isLinkSync(cursorAgents.path), isTrue);
        final backups = Directory(p.join(sandbox.homeDir, '.cursor'))
            .listSync(followLinks: false)
            .whereType<File>()
            .where((File f) => p.basename(f.path).startsWith('AGENTS.md.bak-'))
            .toList();
        expect(backups.length, 1);
        expect(backups.single.readAsStringSync(), userCustomContent);
      },
    );

    testWidgets(
      'E2E-T2-F02-04: missing global/instructions.md fails sync/doctor and surfaces ErrorBanner on OverviewScreen',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late CliEngineAdapter engine;
        late EngineResult syncRes;
        late DoctorReport report;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f02_04_');
          engine = await initAndSync(sandbox, template: TemplateKind.minimal);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.overview,
        );
        expect(find.byType(OverviewScreen), findsOneWidget);

        File(p.join(sandbox.agentsDir, 'global', 'instructions.md')).deleteSync();

        await tester.tap(find.text('立即同步'));
        await pumpUntilSettled(tester);

        expect(find.byType(ErrorBanner), findsOneWidget);
        expect(find.text('同步失败 (exit 1)'), findsOneWidget);

        await tester.runAsync(() async {
          syncRes = await engine.sync(agentsDir: sandbox.agentsDir);
          report = await engine.doctor(agentsDir: sandbox.agentsDir);
        });
        expect(syncRes.exitCode, 1);
        expect(syncRes.isSuccess, isFalse);
        expect(syncRes.combinedOutput, contains('not found'));

        expect(report.exitCode, isNot(0));
        expect(report.isHealthy, isFalse);
        expect(
          report.items.any(
            (DoctorCheckItem item) =>
                item.status == DoctorItemStatus.fail &&
                item.message.contains('global/instructions.md'),
          ),
          isTrue,
        );
      },
    );

    test(
      'E2E-T2-F02-05: active SyncLock blocks concurrent sync cleanly; stale >300s lock is evicted',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f02_05_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final engine = await initAndSync(
          sandbox,
          template: TemplateKind.minimal,
          lockFactory: (String dir) => SyncLock(
            agentsDir: dir,
            maxAttempts: 2,
            retryDelay: const Duration(milliseconds: 50),
          ),
        );

        final lockDir =
            Directory(p.join(sandbox.agentsDir, '.generated', 'sync.lock'));
        lockDir.createSync(recursive: true);

        await expectLater(
          () => engine.sync(agentsDir: sandbox.agentsDir),
          throwsA(isA<SyncLockBusyException>()),
        );

        final futureNow = DateTime.now().add(const Duration(seconds: 305));
        final staleAwareEngine = CliEngineAdapter(
          env: sandbox.envContext,
          lockFactory: (String dir) => SyncLock(
            agentsDir: dir,
            maxAttempts: 2,
            retryDelay: const Duration(milliseconds: 50),
            now: () => futureNow,
          ),
        );
        final recovered =
            await staleAwareEngine.sync(agentsDir: sandbox.agentsDir);
        expect(recovered.isSuccess, isTrue, reason: recovered.combinedOutput);
        expect(lockDir.existsSync(), isFalse);
      },
    );
  });

  group('Tier 2 Group B — F03: 3D Instruction Budget Boundaries', () {
    testWidgets(
      'E2E-T2-F03-01: exact line budget boundary 200 PASS vs 201 FAIL across CLI, BudgetCalculator, and BudgetHealthCard',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late File instrFile;
        late CheckReport passCheck;
        late CheckReport failCheck;
        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f03_01_');
          final engine = await initAndSync(sandbox, template: TemplateKind.minimal);
          instrFile = File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
          const calc = BudgetCalculator();

          final lines200 =
              '${List<String>.generate(200, (int i) => 'L$i').join('\n')}\n';
          instrFile.writeAsStringSync(lines200);
          final passMetrics = calc.measureFile(instrFile.path);
          expect(passMetrics.lines, 200);
          expect(passMetrics.passed, isTrue);
          passCheck = await engine.checkAll(agentsDir: sandbox.agentsDir);
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        expect(passCheck.passed, isTrue, reason: passCheck.allViolations.join('\n'));

        final handle = await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.overview,
        );
        expect(
          find.descendant(
            of: find.byType(BudgetHealthCard),
            matching: find.text('接近上限'),
          ),
          findsOneWidget,
        );
        expect(find.text('200 / 200 行'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(OverviewHeaderBanner),
            matching: find.text('待处理'),
          ),
          findsOneWidget,
        );

        await tester.runAsync(() async {
          final engine = CliEngineAdapter(env: sandbox.envContext);
          final lines201 =
              '${List<String>.generate(201, (int i) => 'L$i').join('\n')}\n';
          instrFile.writeAsStringSync(lines201);
          final failMetrics = const BudgetCalculator().measureFile(instrFile.path);
          expect(failMetrics.lines, 201);
          expect(failMetrics.status, BudgetStatus.error);
          expect(failMetrics.passed, isFalse);
          failCheck = await engine.checkAll(agentsDir: sandbox.agentsDir);
        });
        expect(failCheck.passed, isFalse);
        expect(failCheck.instructionAndRuleResult.exitCode, 1);

        await handle.container
            .read(workspaceControllerProvider.notifier)
            .refreshSnapshotOnly();
        await pumpUntilSettled(tester);

        expect(
          find.descendant(
            of: find.byType(BudgetHealthCard),
            matching: find.text('超限'),
          ),
          findsOneWidget,
        );
        expect(find.text('201 / 200 行'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(OverviewHeaderBanner),
            matching: find.text('异常'),
          ),
          findsOneWidget,
        );
      },
    );

    test(
      'E2E-T2-F03-02: exact byte budget boundary 12288 PASS vs 12289 FAIL (CLI + BudgetCalculator)',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f03_02_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final engine = await initAndSync(sandbox, template: TemplateKind.minimal);
        final instrFile =
            File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
        const calc = BudgetCalculator();

        final line192 = '${'x' * 191}\n';
        final bytes12288 = line192 * 64;
        expect(utf8.encode(bytes12288).length, 12288);
        instrFile.writeAsStringSync(bytes12288);

        final passMetrics = calc.measureFile(instrFile.path);
        expect(passMetrics.bytes, 12288);
        expect(passMetrics.passed, isTrue);
        final passCheck = await engine.checkAll(agentsDir: sandbox.agentsDir);
        expect(passCheck.passed, isTrue, reason: passCheck.allViolations.join('\n'));

        final bytes12289 = '${bytes12288}y';
        expect(utf8.encode(bytes12289).length, 12289);
        instrFile.writeAsStringSync(bytes12289);

        final failMetrics = calc.measureFile(instrFile.path);
        expect(failMetrics.bytes, 12289);
        expect(failMetrics.status, BudgetStatus.error);
        expect(failMetrics.passed, isFalse);
        final failCheck = await engine.checkAll(agentsDir: sandbox.agentsDir);
        expect(failCheck.passed, isFalse);
        expect(failCheck.instructionAndRuleResult.exitCode, 1);
      },
    );

    test(
      'E2E-T2-F03-03: exact line-char boundary 300 (with CRLF) PASS vs 301 FAIL',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f03_03_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final engine = await initAndSync(sandbox, template: TemplateKind.minimal);
        final instrFile =
            File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
        const calc = BudgetCalculator();
        final cr = String.fromCharCode(13);

        instrFile.writeAsStringSync('${'a' * 300}$cr\n');
        final passMetrics = calc.measureFile(instrFile.path);
        expect(passMetrics.maxLineChars, 300);
        expect(passMetrics.passed, isTrue);
        final passCheck = await engine.checkAll(agentsDir: sandbox.agentsDir);
        expect(passCheck.passed, isTrue, reason: passCheck.allViolations.join('\n'));

        instrFile.writeAsStringSync('${'a' * 301}\n');
        final failMetrics = calc.measureFile(instrFile.path);
        expect(failMetrics.maxLineChars, 301);
        expect(failMetrics.status, BudgetStatus.error);
        expect(failMetrics.longLinesOverLimit.length, 1);
        expect(failMetrics.longLinesOverLimit.single.lineNumber, 1);
        final failCheck = await engine.checkAll(agentsDir: sandbox.agentsDir);
        expect(failCheck.passed, isFalse);
        expect(failCheck.instructionAndRuleResult.exitCode, 1);
      },
    );

    test(
      'E2E-T2-F03-04: non-newline-terminated final line & 0-byte empty file accuracy',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f03_04_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final engine = await initAndSync(sandbox, template: TemplateKind.minimal);
        final instrFile =
            File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
        const calc = BudgetCalculator();

        instrFile.writeAsStringSync('');
        final emptyMetrics = calc.measureFile(instrFile.path);
        expect(emptyMetrics.lines, 0);
        expect(emptyMetrics.bytes, 0);
        expect(emptyMetrics.maxLineChars, 0);
        expect(emptyMetrics.status, BudgetStatus.healthy);
        final emptyCheck = await engine.checkAll(agentsDir: sandbox.agentsDir);
        expect(emptyCheck.passed, isTrue);

        final noTrail200 =
            List<String>.generate(200, (int i) => 'line-$i').join('\n');
        instrFile.writeAsStringSync(noTrail200);
        final m200 = calc.measureFile(instrFile.path);
        expect(m200.lines, 200);
        expect(m200.passed, isTrue);
        final check200 = await engine.checkAll(agentsDir: sandbox.agentsDir);
        expect(check200.passed, isTrue);

        final noTrail201 = '$noTrail200\nlast';
        instrFile.writeAsStringSync(noTrail201);
        final m201 = calc.measureFile(instrFile.path);
        expect(m201.lines, 201);
        expect(m201.status, BudgetStatus.error);
        final check201 = await engine.checkAll(agentsDir: sandbox.agentsDir);
        expect(check201.passed, isFalse);
      },
    );

    test(
      'E2E-T2-F03-05: modular rule per-file byte cap 24000 PASS vs 24001 FAIL',
      () async {
        final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t2_f03_05_');
        addTearDown(sandbox.verifyHostUntouchedAndDispose);

        final engine = await initAndSync(sandbox, template: TemplateKind.minimal);
        final ruleFile = File(p.join(sandbox.agentsDir, 'rules', 'cap-test.md'));
        const header = '---\ntrigger: always_on\n---\n\n';
        const calc = BudgetCalculator();

        final pad24000 = 'z' * (24000 - header.length);
        ruleFile.writeAsStringSync('$header$pad24000');
        expect(ruleFile.lengthSync(), 24000);
        final passEval = calc.evaluateWorkspace(
          sandbox.agentsDir,
          includeConsolidatedIfPresent: false,
        );
        expect(passEval.allPassed, isTrue, reason: passEval.violations.join('\n'));
        final passCheck = await engine.checkAll(agentsDir: sandbox.agentsDir);
        expect(passCheck.passed, isTrue, reason: passCheck.allViolations.join('\n'));

        ruleFile.writeAsStringSync('$header${pad24000}1');
        expect(ruleFile.lengthSync(), 24001);
        final failEval = calc.evaluateWorkspace(
          sandbox.agentsDir,
          includeConsolidatedIfPresent: false,
        );
        expect(failEval.allPassed, isFalse);
        expect(failEval.overallStatus, BudgetStatus.error);
        final failCheck = await engine.checkAll(agentsDir: sandbox.agentsDir);
        expect(failCheck.passed, isFalse);
        expect(failCheck.instructionAndRuleResult.exitCode, 1);
      },
    );
  });
}
