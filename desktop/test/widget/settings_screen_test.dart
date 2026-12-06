import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'test_harness.dart';

void main() {
  group('SettingsScreen (06)', () {
    testWidgets('default window shows the start of the log stream on entry', (
      tester,
    ) async {
      final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
      addTearDown(sandbox.dispose);
      // 980 × 660 native window, excluding its macOS title bar.
      await setViewportSize(tester, const Size(980, 628));
      await tester.pumpWidget(sandbox.buildApp(initialTab: AppTab.settings));
      await tester.pumpAndSettle();
      final filters = tester.getRect(find.text('INFO'));
      expect(filters.bottom, lessThan(628 - 48));
      final emptyState = tester.getRect(find.text('当前筛选条件下暂无日志记录'));
      expect(emptyState.bottom, lessThan(628));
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
            'renders residency, CLI probes, watcher controls, and live logs without overflow at ${viewport.width.toInt()}x${viewport.height.toInt()} ($themeMode, ${scale}x)',
            (WidgetTester tester) async {
              final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
              addTearDown(sandbox.dispose);

              SettingsStore(env: sandbox.env).saveSync(
                const DesktopSettings(defaultTerminal: TerminalKind.windowsTerminal),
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
                    initialTab: AppTab.settings,
                  ),
                ),
              );
              await tester.pumpAndSettle();

              expect(tester.takeException(), isNull);
              expect(find.text('后台常驻、CLI 探测与实时日志'), findsOneWidget);
              expect(find.text('常驻与启动行为'), findsOneWidget);
              expect(find.text('智能体 CLI 探测与监听协同'), findsOneWidget);
              expect(find.text('实时事件与同步日志 (.generated/sync.log)'), findsOneWidget);
              expect(find.text('隔离测试模式已禁用真实系统自启写入'), findsOneWidget);
            },
          );
        }
      }
    }

    testWidgets(
      'supports theme selection, CLI override modal, diagnostic copy, and live log filtering/clearing/exporting',
      (WidgetTester tester) async {
        final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
        addTearDown(sandbox.dispose);

        final binDir = Directory(p.join(sandbox.tempRoot.path, 'bin'))
          ..createSync(recursive: true);
        final fakeAgy = File(p.join(binDir.path, Platform.isWindows ? 'agy.cmd' : 'agy'))
          ..writeAsStringSync('#!/bin/sh\necho "2.0.0"\n');
        if (!Platform.isWindows) {
          Process.runSync('chmod', <String>['+x', fakeAgy.path]);
        }

        final launcher = AgentCliLauncher(
          env: sandbox.env,
          processRunner: sandbox.processRunner,
          probeStandardLocations: true,
          standardSearchDirsOverride: <String>[binDir.path],
          hostEnvOverride: <String, String>{'PATH': binDir.path},
          isExecutableOverride: (String path) => path == fakeAgy.path,
        );

        final exportedLog = p.join(sandbox.tempRoot.path, 'exported.log');
        sandbox.picker.nextSaveFile = exportedLog;

        await setViewportSize(tester, const Size(980, 660));
        await tester.pumpWidget(
          sandbox.buildApp(
            initialTab: AppTab.settings,
            cliLauncher: launcher,
          ),
        );
        await tester.pumpAndSettle();

        // Append logs into AppLogService
        final container = ProviderScope.containerOf(
          tester.element(find.byType(AgentSyncApp)),
        );
        final logs = container.read(appLogServiceProvider);
        logs.log(LogLevel.error, LogCategory.sync, 'Sync failed on codex');
        logs.log(LogLevel.info, LogCategory.backup, 'Backup snapshot clean');
        await tester.pumpAndSettle();

        expect(find.text('Sync failed on codex'), findsOneWidget);
        expect(find.text('Backup snapshot clean'), findsOneWidget);

        // Filter by ERR severity pill
        await tester.ensureVisible(find.text('ERR'));
        await tester.tap(find.text('ERR'));
        await tester.pumpAndSettle();
        expect(find.text('Sync failed on codex'), findsOneWidget);
        expect(find.text('Backup snapshot clean'), findsNothing);

        // Export filtered logs
        await tester.ensureVisible(find.text('导出日志'));
        await tester.tap(find.text('导出日志'));
        await tester.pumpAndSettle();
        expect(File(exportedLog).existsSync(), isTrue);
        expect(
          File(exportedLog).readAsStringSync(),
          contains('Sync failed on codex'),
        );

        // Clear logs
        await tester.tap(find.text('清空'));
        await tester.pumpAndSettle();
        expect(find.text('当前筛选条件下暂无日志记录'), findsOneWidget);

        // Copy diagnostic bundle
        await tester.ensureVisible(find.text('复制诊断信息'));
        await tester.tap(find.text('复制诊断信息'));
        await tester.pumpAndSettle();
        expect(find.text('已复制脱敏诊断信息到剪贴板'), findsOneWidget);

        // Open CLI custom path override modal for first edit button
        await tester.ensureVisible(find.byIcon(Icons.edit_outlined).first);
        await tester.tap(find.byIcon(Icons.edit_outlined).first);
        await tester.pumpAndSettle();
        expect(find.textContaining('配置 AGY CLI 路径'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
      },
    );

    for (final Size viewport in const <Size>[
      Size(980, 770),
      Size(840, 560),
    ]) {
      for (final double scale in const <double>[1.0, 1.5]) {
        testWidgets(
          'regression (Bug 1): SettingsScreen does not overflow at ${viewport.width.toInt()}x${viewport.height.toInt()} (${scale}x) when ErrorBanner is visible',
          (WidgetTester tester) async {
            final sandbox = IsolatedWidgetSandbox.create(seedWorkspace: true);
            addTearDown(sandbox.dispose);

            await setViewportSize(tester, viewport);
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

            await tester.pumpWidget(
              sandbox.buildApp(initialTab: AppTab.settings),
            );
            await tester.pumpAndSettle();

            // Trigger lastError != null via starting in-process watcher in isolated test mode
            await tester.ensureVisible(find.text('启动进程监听'));
            await tester.tap(find.text('启动进程监听'));
            await tester.pumpAndSettle();

            expect(
              tester.takeException(),
              isNull,
              reason:
                  'Unexpected FlutterError/overflow at ${viewport.width.toInt()}x${viewport.height.toInt()} @ ${scale}x',
            );
            expect(find.text('设置或监听操作异常'), findsOneWidget);
            expect(find.text('实时事件与同步日志 (.generated/sync.log)'), findsOneWidget);
          },
        );
      }
    }
  });
}
