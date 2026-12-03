import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/providers/tray_sync_bridge.dart';
import 'package:agent_sync_desktop/app/providers/workspace_providers.dart';
import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/features/overview/overview_screen.dart';
import 'package:agent_sync_desktop/features/overview/widgets/doctor_report_drawer.dart';
import 'package:agent_sync_desktop/features/overview/widgets/overview_header_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 1 Group B — F02: 5-Agent Sync Status Dashboard', () {
    test('E2E-T1-F02-01: standard init + sync links all 5 agent instructions',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f02_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);

      const parser = AgentTargetParser();
      final statuses = parser.inspectAll(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );

      expect(statuses.length, 5);
      for (final status in statuses) {
        expect(
          status.health,
          HealthSeverity.healthy,
          reason: '${status.displayName} issues: ${status.issues}',
        );
        expect(status.hookStatus.registered, isTrue);
      }

      final byKind = <AgentKind, AgentTargetStatus>{
        for (final s in statuses) s.agent: s,
      };
      expect(byKind[AgentKind.agy]!.instructionState, InstructionLinkState.linked);
      expect(
        byKind[AgentKind.agy]!.secondaryInstructionState,
        InstructionLinkState.linked,
      );
      expect(byKind[AgentKind.claude]!.instructionState, InstructionLinkState.linked);
      expect(
        File(p.join(sandbox.homeDir, '.claude', 'reference', 'config-fields.md'))
            .existsSync(),
        isTrue,
      );
      expect(
        byKind[AgentKind.codex]!.instructionState,
        InstructionLinkState.consolidated,
      );
      expect(byKind[AgentKind.codex]!.rulesConsolidated, isTrue);
      expect(byKind[AgentKind.cursor]!.instructionState, InstructionLinkState.linked);
      expect(
        byKind[AgentKind.opencode]!.instructionState,
        InstructionLinkState.consolidated,
      );
      expect(byKind[AgentKind.opencode]!.rulesConsolidated, isTrue);
    });

    test(
        'E2E-T1-F02-02: sync creates per-skill links, rules, subagents, and 5 hooks',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f02_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);

      final publicSkillsDir =
          Directory(p.join(sandbox.homeDir, '.agents', 'skills'));
      final claudeSkillsDir =
          Directory(p.join(sandbox.homeDir, '.claude', 'skills'));
      final agySkillsDir =
          Directory(p.join(sandbox.homeDir, '.gemini', 'config', 'skills'));

      expect(FileSystemEntity.isLinkSync(publicSkillsDir.path), isFalse);
      expect(FileSystemEntity.isLinkSync(claudeSkillsDir.path), isFalse);
      expect(FileSystemEntity.isLinkSync(agySkillsDir.path), isFalse);

      const parser = AgentTargetParser();
      final statuses = parser.inspectAll(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      final byKind = <AgentKind, AgentTargetStatus>{
        for (final s in statuses) s.agent: s,
      };

      expect(parser.countSharedPublicSkills(sandbox.envContext), 14);
      expect(byKind[AgentKind.claude]!.skillsCount, 14);
      expect(byKind[AgentKind.agy]!.skillsCount, 12);
      expect(byKind[AgentKind.agy]!.excludedSkillsCount, 2);
      expect(byKind[AgentKind.agy]!.rulesCount, 3);
      expect(byKind[AgentKind.agy]!.subagentsCount, 3);
      expect(byKind[AgentKind.claude]!.rulesCount, 3);
      expect(byKind[AgentKind.claude]!.subagentsCount, 3);
      expect(byKind[AgentKind.cursor]!.rulesCount, 3);

      final claudeSettings =
          File(p.join(sandbox.homeDir, '.claude', 'settings.json'));
      expect(claudeSettings.existsSync(), isTrue);
      expect(claudeSettings.readAsStringSync(), contains('agents-md-hook.sh'));
      if (!Platform.isWindows) {
        expect(claudeSettings.statSync().mode & 0x1ff, 0x180);
      }

      for (final hookPath in <String>[
        p.join(sandbox.homeDir, '.gemini', 'config', 'hooks.json'),
        p.join(sandbox.homeDir, '.codex', 'hooks.json'),
        p.join(sandbox.homeDir, '.cursor', 'hooks.json'),
      ]) {
        expect(File(hookPath).existsSync(), isTrue);
        expect(File(hookPath).readAsStringSync(), contains('agents-md-hook.sh'));
      }
      expect(
        FileSystemEntity.typeSync(
          p.join(
            sandbox.homeDir,
            '.config',
            'opencode',
            'plugins',
            'agents-md-guard.js',
          ),
          followLinks: false,
        ),
        isNot(FileSystemEntityType.notFound),
      );
    });

    test('E2E-T1-F02-03: doctor exits 0 with zero failures after clean sync',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f02_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final report = await engine.doctor(agentsDir: sandbox.agentsDir);

      expect(report.exitCode, 0);
      expect(report.failureCount, 0);
      expect(report.isHealthy, isTrue);
      expect(report.okCount, greaterThanOrEqualTo(18));
      expect(report.configDir, resolvedDirPath(sandbox.agentsDir));
      expect(report.homeDir, resolvedDirPath(sandbox.homeDir));

      final sections = report.items.map((DoctorCheckItem i) => i.section).toSet();
      expect(sections.any((String s) => s.startsWith('1.')), isTrue);
      expect(sections.any((String s) => s.startsWith('2.')), isTrue);
      expect(sections.any((String s) => s.startsWith('3.')), isTrue);
      expect(sections.any((String s) => s.startsWith('4.')), isTrue);
    });

    test(
        'E2E-T1-F02-04: minimal template & zero-rule Codex/OpenCode fallback stay healthy',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f02_04_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.minimal);
      const parser = AgentTargetParser();

      final initialStatuses = parser.inspectAll(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      final byKindInitial = <AgentKind, AgentTargetStatus>{
        for (final s in initialStatuses) s.agent: s,
      };
      expect(byKindInitial[AgentKind.agy]!.skillsCount, 0);
      expect(byKindInitial[AgentKind.agy]!.rulesCount, 1);
      expect(byKindInitial[AgentKind.codex]!.rulesConsolidated, isTrue);

      final toolGuidance =
          File(p.join(sandbox.agentsDir, 'rules', 'tool-guidance.md'));
      expect(toolGuidance.existsSync(), isTrue);
      toolGuidance.deleteSync();

      final resync = await engine.sync(agentsDir: sandbox.agentsDir);
      expect(resync.isSuccess, isTrue, reason: resync.combinedOutput);

      final afterStatuses = parser.inspectAll(
        env: sandbox.envContext,
        agentsDir: sandbox.agentsDir,
      );
      final byKindAfter = <AgentKind, AgentTargetStatus>{
        for (final s in afterStatuses) s.agent: s,
      };
      expect(byKindAfter[AgentKind.codex]!.rulesConsolidated, isFalse);
      expect(
        byKindAfter[AgentKind.codex]!.instructionState,
        InstructionLinkState.linked,
      );
      expect(byKindAfter[AgentKind.opencode]!.rulesConsolidated, isFalse);
      expect(
        byKindAfter[AgentKind.opencode]!.instructionState,
        InstructionLinkState.linked,
      );
    });

    testWidgets(
        'E2E-T1-F02-05: sync never adopts unmanaged skills and OverviewScreen + TraySyncHost trigger real sync & doctor',
        (WidgetTester tester) async {
      late IsolatedSandbox sandbox;
      late Directory unmanagedSkillDir;

      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f02_05_');
        unmanagedSkillDir = await writeSkillDir(
          p.join(sandbox.homeDir, '.claude', 'skills'),
          'unmanaged-demo',
        );
        await initAndSync(sandbox, template: TemplateKind.minimal);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      expect(unmanagedSkillDir.existsSync(), isTrue);
      expect(FileSystemEntity.isLinkSync(unmanagedSkillDir.path), isFalse);
      expect(
        Directory(p.join(sandbox.agentsDir, 'skills', 'unmanaged-demo'))
            .existsSync(),
        isFalse,
      );

      final win = FakeWindowBridge();
      final tray = FakeTrayBridge();
      final bridge = TrayActionBridge();
      final coordinator = WindowTrayCoordinator(
        env: sandbox.envContext,
        windowBridge: win,
        trayBridge: tray,
        autoLaunchBridge: FakeAutoLaunchBridge(),
        isMacOSOverride: true,
        onSyncRequested: () => bridge.onSyncRequested?.call(),
        onDoctorRequested: () => bridge.onDoctorRequested?.call(),
      );
      await coordinator.initialize(startHidden: false);

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        coordinator: coordinator,
        windowBridge: win,
        trayBridge: tray,
        trayActionBridge: bridge,
      );

      expect(find.byType(OverviewScreen), findsOneWidget);
      expect(find.text('多智能体配置总览'), findsOneWidget);
      expect(find.text('Antigravity (AGY)'), findsOneWidget);
      expect(find.text('Claude Code'), findsWidgets);
      expect(find.text('Codex'), findsWidgets);
      expect(find.text('Cursor'), findsOneWidget);
      expect(find.text('OpenCode'), findsWidgets);
      expect(find.text('3D 指令预算健康度'), findsOneWidget);

      final headerBanner = find.byType(OverviewHeaderBanner);
      await tester.ensureVisible(
        find.descendant(of: headerBanner, matching: find.text('立即同步')),
      );
      await tester.tap(
        find.descendant(of: headerBanner, matching: find.text('立即同步')),
      );
      await pumpUntilSettled(tester);
      expect(
        handle.container.read(workspaceControllerProvider).lastSyncedAt,
        isNotNull,
      );

      await tester.ensureVisible(
        find.descendant(of: headerBanner, matching: find.text('健康检查')),
      );
      await tester.tap(
        find.descendant(of: headerBanner, matching: find.text('健康检查')),
      );
      await pumpUntilSettled(tester);
      expect(find.byType(DoctorReportDrawer), findsOneWidget);
      expect(find.text('Doctor 环境健康检查报告'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(DoctorReportDrawer),
          matching: find.text('关闭'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DoctorReportDrawer), findsNothing);

      expect(handle.trayBridge.findMenuItem('sync_now'), isNotNull);
      expect(handle.trayBridge.findMenuItem('doctor'), isNotNull);

      handle.coordinator.onTrayMenuItemClick(
        handle.trayBridge.findMenuItem('sync_now')!,
      );
      await pumpUntilSettled(tester);
      expect(
        handle.container.read(workspaceControllerProvider).lastSyncedAt,
        isNotNull,
      );

      handle.coordinator.onTrayMenuItemClick(
        handle.trayBridge.findMenuItem('doctor')!,
      );
      await pumpUntilSettled(tester);
      expect(find.byType(DoctorReportDrawer), findsOneWidget);
      expect(find.text('Doctor 环境健康检查报告'), findsOneWidget);

      await handle.coordinator.quit();
    });
  });

  group('Tier 1 Group B — F03: 3D Instruction Budget Health Card', () {
    test(
        'E2E-T1-F03-01: standard workspace passes checkAll and BudgetCalculator',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f03_01_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.standard);
      final check = await engine.checkAll(agentsDir: sandbox.agentsDir);

      expect(check.passed, isTrue, reason: check.allViolations.join('\n'));
      expect(check.instructionAndRuleResult.exitCode, 0);
      expect(check.skillsResult?.passed, isTrue);
      expect(check.linksResult?.passed, isTrue);

      const calc = BudgetCalculator();
      final metrics = calc.evaluateWorkspace(
        sandbox.agentsDir,
        includeConsolidatedIfPresent: false,
      );
      expect(metrics.allPassed, isTrue, reason: metrics.violations.join('\n'));
      expect(metrics.overallStatus, BudgetStatus.healthy);
      expect(metrics.primaryFile, isNotNull);
      expect(metrics.primaryFile!.lines, lessThan(200));
      expect(metrics.primaryFile!.bytes, lessThan(12288));
      expect(metrics.primaryFile!.maxLineChars, lessThanOrEqualTo(300));
    });

    test(
        'E2E-T1-F03-02: <80% healthy vs 80-100% warning classification matches CLI pass',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f03_02_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.minimal);
      final instrFile =
          File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));
      const calc = BudgetCalculator();

      final healthyLines =
          List<String>.generate(159, (int i) => 'line $i').join('\n');
      instrFile.writeAsStringSync('$healthyLines\n');
      final mHealthy = calc.measureFile(instrFile.path);
      expect(mHealthy.lines, 159);
      expect(mHealthy.status, BudgetStatus.healthy);

      final warnLines =
          List<String>.generate(160, (int i) => 'line $i').join('\n');
      instrFile.writeAsStringSync('$warnLines\n');
      final mWarnLines = calc.measureFile(instrFile.path);
      expect(mWarnLines.lines, 160);
      expect(mWarnLines.status, BudgetStatus.warning);
      expect(mWarnLines.passed, isTrue);

      final checkRes = await engine.checkAll(agentsDir: sandbox.agentsDir);
      expect(checkRes.passed, isTrue, reason: checkRes.allViolations.join('\n'));

      instrFile.writeAsStringSync('${'a' * 240}\n');
      final mWarnChars = calc.measureFile(instrFile.path);
      expect(mWarnChars.maxLineChars, 240);
      expect(mWarnChars.status, BudgetStatus.warning);
      final checkResChars = await engine.checkAll(agentsDir: sandbox.agentsDir);
      expect(checkResChars.passed, isTrue);

      final chunk = '${'b' * 99}\n';
      final contentBytes = '${chunk * 98}${'c' * 30}\n';
      instrFile.writeAsStringSync(contentBytes);
      final mWarnBytes = calc.measureFile(instrFile.path);
      expect(mWarnBytes.bytes, 9831);
      expect(mWarnBytes.status, BudgetStatus.warning);
      final checkResBytes = await engine.checkAll(agentsDir: sandbox.agentsDir);
      expect(checkResBytes.passed, isTrue);
    });

    test(
        'E2E-T1-F03-03: workspace evaluation includes claude overlay, consolidated, and rules',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f03_03_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      await initAndSync(sandbox, template: TemplateKind.standard);

      const calc = BudgetCalculator();
      final metrics = calc.evaluateWorkspace(
        sandbox.agentsDir,
        includeConsolidatedIfPresent: false,
      );
      final withConsolidated = calc.evaluateWorkspace(sandbox.agentsDir);

      expect(metrics.primaryFile, isNotNull);
      expect(metrics.claudeFile, isNotNull);
      expect(withConsolidated.consolidatedFile, isNotNull);
      expect(metrics.ruleFiles.length, 3);
      expect(
        metrics.ruleFiles.map((RuleBudgetItem r) => r.fileName).toList(),
        <String>['frontend-ui.md', 'rust.md', 'tool-guidance.md'],
      );
      expect(metrics.rulesTotalBytes, greaterThan(0));
      expect(metrics.violations, isEmpty);
    });

    testWidgets(
        'E2E-T1-F03-04: theme tokens and OverviewScreen budget card expose Dark semantic budget colors and tabularNums',
        (WidgetTester tester) async {
      late IsolatedSandbox sandbox;
      await tester.runAsync(() async {
        sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f03_04_');
        await initAndSync(sandbox, template: TemplateKind.minimal);
      });
      addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

      final handle = await pumpAgentSyncApp(
        tester,
        sandbox: sandbox,
        themeMode: ThemeMode.dark,
      );
      expect(find.byType(OverviewScreen), findsOneWidget);
      expect(find.text('3D 指令预算健康度'), findsOneWidget);
      expect(find.text('达标'), findsWidgets);

      await handle.coordinator.quit();

      final light = AppThemeTokens.lightTokens(isMacOSOverride: true);
      final dark = AppThemeTokens.darkTokens(isMacOSOverride: true);

      expect(light.statusHealthy, const Color(0xFF10B981));
      expect(light.statusWarning, const Color(0xFFF59E0B));
      expect(light.statusError, const Color(0xFFEF4444));

      expect(dark.statusHealthy, const Color(0xFF34D399));
      expect(dark.statusWarning, const Color(0xFFFBBF24));
      expect(dark.statusError, const Color(0xFFF87171));

      expect(
        dark.tabularMono().fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
    });

    test(
        'E2E-T1-F03-05: multi-byte UTF-8 byte count and rune char count match CLI check',
        () async {
      final sandbox = await IsolatedSandbox.create(prefix: 'e2e_t1_f03_05_');
      addTearDown(sandbox.verifyHostUntouchedAndDispose);

      final engine = await initAndSync(sandbox, template: TemplateKind.minimal);
      final instrFile =
          File(p.join(sandbox.agentsDir, 'global', 'instructions.md'));

      final utf8Line80 = '规' * 80;
      instrFile.writeAsStringSync('# UTF-8 Instruction\n$utf8Line80\n');

      const calc = BudgetCalculator();
      const runeCalc = BudgetCalculator(countLineCharsAsUtf8Bytes: false);
      const utf8ByteCalc = BudgetCalculator(countLineCharsAsUtf8Bytes: true);

      final m80 = calc.measureFile(instrFile.path);
      final m80Runes = runeCalc.measureFile(instrFile.path);
      final m80Bytes = utf8ByteCalc.measureFile(instrFile.path);
      final expectedTotalBytes80 =
          utf8.encode('# UTF-8 Instruction\n$utf8Line80\n').length;

      expect(m80.lines, 2);
      expect(m80.bytes, expectedTotalBytes80);
      expect(m80.maxLineChars, Platform.isMacOS ? 240 : 80);
      expect(
        m80.status,
        Platform.isMacOS ? BudgetStatus.warning : BudgetStatus.healthy,
      );
      expect(m80.passed, isTrue);

      expect(m80Runes.maxLineChars, 80);
      expect(m80Runes.status, BudgetStatus.healthy);
      expect(m80Runes.passed, isTrue);

      expect(m80Bytes.maxLineChars, 240);
      expect(m80Bytes.status, BudgetStatus.warning);
      expect(m80Bytes.passed, isTrue);

      final check80 = await engine.checkAll(agentsDir: sandbox.agentsDir);
      expect(check80.passed, isTrue, reason: check80.allViolations.join('\n'));

      final utf8Line101 = '规' * 101;
      instrFile.writeAsStringSync('# UTF-8 Instruction\n$utf8Line101\n');

      final m101 = calc.measureFile(instrFile.path);
      final m101Runes = runeCalc.measureFile(instrFile.path);
      final m101Bytes = utf8ByteCalc.measureFile(instrFile.path);

      expect(m101Runes.maxLineChars, 101);
      expect(m101Runes.status, BudgetStatus.healthy);
      expect(m101Runes.passed, isTrue);

      expect(m101Bytes.maxLineChars, 303);
      expect(m101Bytes.status, BudgetStatus.error);
      expect(m101Bytes.passed, isFalse);
      expect(m101Bytes.longLinesOverLimit.single.lineNumber, 2);
      expect(m101Bytes.longLinesOverLimit.single.length, 303);

      expect(m101.maxLineChars, Platform.isMacOS ? 303 : 101);
      if (Platform.isMacOS) {
        expect(m101.status, BudgetStatus.error);
        expect(m101.passed, isFalse);
        final check101 = await engine.checkAll(agentsDir: sandbox.agentsDir);
        expect(check101.passed, isFalse);
        expect(check101.instructionAndRuleResult.exitCode, 1);
        expect(
          check101.allViolations.join('\n'),
          contains('line length 303 exceeds 300 chars'),
        );
      }
    });
  });
}
