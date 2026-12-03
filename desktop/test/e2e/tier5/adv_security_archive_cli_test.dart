import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/features/backup/backup_screen.dart';
import 'package:agent_sync_desktop/features/diff/diff_screen.dart';
import 'package:agent_sync_desktop/shared/widgets/error_banner.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/e2e_app_harness.dart';
import '../helpers/e2e_fixtures.dart';
import '../helpers/e2e_test_doubles.dart';
import '../helpers/isolated_sandbox.dart';

void main() {
  group('Tier 5 Adversarial — Security: Archive Collisions & CLI Escaping', () {
    testWidgets(
      'E2E-T5-ADV-01: zip file-over-dir collision & duplicates throw ArchiveValidationException cleanly in BackupScreen UI and symlink export-inside-self throws ArchiveExportException',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late Directory importsParent;
        late File collisionZip;
        late File duplicateZip;
        late String collisionTarget;
        late String duplicateTarget;

        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t5_adv_01_');
          await initAndSync(sandbox, template: TemplateKind.minimal);

          importsParent = Directory(p.join(sandbox.rootDir, 'adv01_imports'))
            ..createSync(recursive: true);
          collisionTarget = p.join(importsParent.path, 'col_target');
          duplicateTarget = p.join(importsParent.path, 'dup_target');

          collisionZip = File(p.join(sandbox.exportsDir, 'collision.zip'))
            ..writeAsBytesSync(
              sandbox.buildZipBytes(<String, List<int>>{
                'global/instructions.md': utf8.encode('# Valid\n'),
                'rules': utf8.encode('not-a-directory'),
                'rules/a.md': utf8.encode('---\ntrigger: always_on\n---\nBody\n'),
              }),
            );

          final dupArchive = Archive()
            ..addFile(ArchiveFile.bytes('global/instructions.md', utf8.encode('# One\n')))
            ..addFile(ArchiveFile.bytes('Global/instructions.md', utf8.encode('# Two\n')));
          duplicateZip = File(p.join(sandbox.exportsDir, 'duplicate.zip'))
            ..writeAsBytesSync(ZipEncoder().encode(dupArchive));
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        final exporter = LocalArchiveExporter(env: sandbox.envContext);

        await tester.runAsync(() async {
          await expectLater(
            exporter.importProfile(
              zipPath: collisionZip.path,
              targetDir: collisionTarget,
            ),
            throwsA(
              allOf(
                isA<ArchiveValidationException>(),
                isNot(isA<FileSystemException>()),
              ),
            ),
          );
          expect(Directory(collisionTarget).existsSync(), isFalse);
          expect(
            importsParent
                .listSync()
                .where((e) => p.basename(e.path).startsWith('.importing-')),
            isEmpty,
          );

          await expectLater(
            exporter.importProfile(
              zipPath: duplicateZip.path,
              targetDir: duplicateTarget,
            ),
            throwsA(isA<ArchiveValidationException>()),
          );
          expect(Directory(duplicateTarget).existsSync(), isFalse);
          expect(
            importsParent
                .listSync()
                .where((e) => p.basename(e.path).startsWith('.importing-')),
            isEmpty,
          );

          if (!Platform.isWindows) {
            final realProf = Directory(p.join(sandbox.rootDir, 'real_prof'))
              ..createSync(recursive: true);
            File(p.join(realProf.path, 'global', 'instructions.md'))
              ..parent.createSync(recursive: true)
              ..writeAsStringSync('# Real profile\n');
            final symProf = p.join(sandbox.rootDir, 'sym_prof');
            Link(symProf).createSync(realProf.path);

            final leakedZip = p.join(realProf.path, 'out.zip');
            await expectLater(
              exporter.exportProfile(
                profile: AgentProfile(
                  id: 'sym-prof',
                  name: 'SymProf',
                  path: symProf,
                  createdAt: DateTime.utc(2026, 12, 3),
                ),
                outputZipPath: leakedZip,
              ),
              throwsA(isA<ArchiveExportException>()),
            );
            expect(File(leakedZip).existsSync(), isFalse);
          }
        });

        final picker = E2EStubNativeFilePicker()
          ..nextZipFile = collisionZip.path;
        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.backup,
          filePicker: picker,
        );
        expect(find.byType(BackupScreen), findsOneWidget);

        await tester.ensureVisible(find.text('从配置包导入为新配置套'));
        await tester.tap(find.text('从配置包导入为新配置套'));
        await pumpUntilSettled(tester);

        expect(find.byType(ErrorBanner), findsOneWidget);
        expect(find.text('校验 .zip 配置包失败'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'E2E-T5-ADV-06: AgentCliLauncher escapes adversarial prompt metacharacters safely across cmd.exe, powershell, terminalApp, iterm2, and preserves cwd on ghostty',
      (WidgetTester tester) async {
        late IsolatedSandbox sandbox;
        late String fakeClaudePosix;
        late String fakeClaudeWin;

        await tester.runAsync(() async {
          sandbox = await IsolatedSandbox.create(prefix: 'e2e_t5_adv_06_');
          await initAndSync(sandbox, template: TemplateKind.minimal);
          fakeClaudePosix = sandbox.createFakeCliBinary('claude');
          fakeClaudeWin = p.join(sandbox.binDir, 'claude.exe');
          await File(fakeClaudeWin).writeAsString('stub');
        });
        addTearDown(() => tester.runAsync(sandbox.verifyHostUntouchedAndDispose));

        const adversarialPrompt =
            'Check "drift" & calc.exe & echo "%PATH%" | `id` \$(id) \'single\'\nline2\\';

        // 1. Windows cmd.exe & powershell.exe escaping probes
        final winRunner = E2ESyncProcessRunner(interceptTerminalCommands: true);
        final winLauncher = createSandboxCliLauncher(
          sandbox,
          processRunner: winRunner,
          isWindowsOverride: true,
          isMacOSOverride: false,
          isExecutableOverride: (String candidate) => candidate == fakeClaudeWin,
        );

        late CliLaunchResult cmdRes;
        late CliLaunchResult psRes;
        await tester.runAsync(() async {
          cmdRes = await winLauncher.launch(
            CliLaunchRequest(
              agent: AgentKind.claude,
              activeProfilePath: sandbox.agentsDir,
              prompt: adversarialPrompt,
              promptArgMode: PromptArgMode.printFlag,
              inTerminal: true,
              terminalOverride: TerminalKind.cmd,
            ),
          );
          psRes = await winLauncher.launch(
            CliLaunchRequest(
              agent: AgentKind.claude,
              activeProfilePath: sandbox.agentsDir,
              prompt: adversarialPrompt,
              promptArgMode: PromptArgMode.printFlag,
              inTerminal: true,
              terminalOverride: TerminalKind.powershell,
            ),
          );
        });

        expect(cmdRes.launched, isTrue);
        expect(cmdRes.executable, 'cmd.exe');
        expect(cmdRes.arguments, hasLength(2));
        expect(cmdRes.arguments[0], '/k');
        final cmdCommand = cmdRes.arguments[1];
        expect(cmdCommand, isNot(contains(r'""drift\"')));
        expect(cmdCommand, isNot(contains(r'\" &')));
        expect(cmdCommand, isNot(contains('\n')));
        expect(cmdCommand, isNot(contains('\r')));
        expect(cmdCommand, contains('""%%PATH%%""'));
        expect(cmdCommand, contains('""drift"" & calc.exe & echo ""%%PATH%%""'));

        expect(psRes.launched, isTrue);
        expect(psRes.executable, 'powershell.exe');
        expect(psRes.arguments[0], '-NoExit');
        expect(psRes.arguments[1], '-Command');
        expect(psRes.arguments[2], contains("''single''"));
        expect(psRes.arguments[2], contains('Set-Location -LiteralPath'));

        // 2. macOS terminalApp, iTerm2, and Ghostty cwd preservation probes
        final macRunner = E2ESyncProcessRunner(interceptTerminalCommands: true);
        final macLauncher = createSandboxCliLauncher(
          sandbox,
          processRunner: macRunner,
          isWindowsOverride: false,
          isMacOSOverride: true,
          isExecutableOverride: (String candidate) => candidate == fakeClaudePosix,
        );

        late CliLaunchResult termRes;
        late CliLaunchResult itermRes;
        late CliLaunchResult ghosttyRes;
        await tester.runAsync(() async {
          termRes = await macLauncher.launch(
            CliLaunchRequest(
              agent: AgentKind.claude,
              activeProfilePath: sandbox.agentsDir,
              prompt: adversarialPrompt,
              promptArgMode: PromptArgMode.printFlag,
              inTerminal: true,
              terminalOverride: TerminalKind.terminalApp,
            ),
          );
          itermRes = await macLauncher.launch(
            CliLaunchRequest(
              agent: AgentKind.claude,
              activeProfilePath: sandbox.agentsDir,
              prompt: adversarialPrompt,
              promptArgMode: PromptArgMode.printFlag,
              inTerminal: true,
              terminalOverride: TerminalKind.iterm2,
            ),
          );
          ghosttyRes = await macLauncher.launch(
            CliLaunchRequest(
              agent: AgentKind.claude,
              activeProfilePath: sandbox.agentsDir,
              prompt: adversarialPrompt,
              promptArgMode: PromptArgMode.printFlag,
              inTerminal: true,
              terminalOverride: TerminalKind.ghostty,
            ),
          );
        });

        expect(termRes.launched, isTrue);
        expect(termRes.executable, 'osascript');
        expect(termRes.arguments.join(' '), contains('Terminal'));

        expect(itermRes.launched, isTrue);
        expect(itermRes.executable, 'osascript');
        expect(itermRes.arguments.join(' '), contains('iTerm'));

        expect(ghosttyRes.launched, isTrue);
        expect(ghosttyRes.executable, 'open');
        expect(
          ghosttyRes.arguments,
          equals(<String>[
            '-a',
            'Ghostty',
            '--args',
            '--working-directory=${sandbox.agentsDir}',
            '-e',
            fakeClaudePosix,
            '--print',
            adversarialPrompt,
          ]),
        );

        // 3. Full UI handoff launch path via DiffScreen with Ghostty selected
        final settingsStore = SettingsStore(env: sandbox.envContext);
        await tester.runAsync(() async {
          await settingsStore.save(
            const DesktopSettings(defaultTerminal: TerminalKind.ghostty),
          );
        });

        final uiRunner = E2ESyncProcessRunner(interceptTerminalCommands: true);
        final uiLauncher = createSandboxCliLauncher(
          sandbox,
          processRunner: uiRunner,
          settingsStore: settingsStore,
          isWindowsOverride: false,
          isMacOSOverride: true,
        );

        await pumpAgentSyncApp(
          tester,
          sandbox: sandbox,
          initialTab: AppTab.diff,
          processRunner: uiRunner,
          cliLauncher: uiLauncher,
        );
        expect(find.byType(DiffScreen), findsOneWidget);

        final handoffBtn = find.byTooltip('携带上方提示词在终端打开 Claude Code');
        await tester.ensureVisible(handoffBtn);
        await tester.tap(handoffBtn);
        await pumpUntilSettled(tester);

        expect(
          uiRunner.calls.any(
            (c) =>
                c.exe == 'open' &&
                c.args.contains('Ghostty') &&
                c.args.contains('--working-directory=${sandbox.agentsDir}'),
          ),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
