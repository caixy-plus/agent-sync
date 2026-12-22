import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:test/test.dart';

void main() {
  const doctorParser = DoctorReportParser();
  const backupParser = BackupOutputParser();

  EngineResult fakeResult({
    int exitCode = 0,
    String stdout = '',
    String stderr = '',
  }) {
    return EngineResult(
      exitCode: exitCode,
      stdout: stdout,
      stderr: stderr,
      duration: const Duration(milliseconds: 10),
      executable: '/bin/bash',
      arguments: const <String>[],
    );
  }

  group('DoctorReportParser', () {
    test('parses sections, ok/warn/fail items, paths, and summary counts', () {
      const out = '''=== agent-sync doctor ===
  Tool dir:   /sandbox/tool
  Config dir: /sandbox/agents
  Home dir:   /sandbox/home

1. Canonical config
  [OK]   global/instructions.md present
  [WARN] missing /sandbox/agents/skills/
2. Global instruction links (5 agents)
  [OK]   /sandbox/home/.gemini/config/AGENTS.md
  [FAIL] missing /sandbox/home/.cursor/AGENTS.md (run 'agent-sync sync')

Summary: 1 failure(s), 1 warning(s)
''';
      final report = doctorParser.parse(
        fakeResult(exitCode: 1, stdout: out),
      );
      expect(report.toolDir, '/sandbox/tool');
      expect(report.configDir, '/sandbox/agents');
      expect(report.homeDir, '/sandbox/home');
      expect(report.okCount, 2);
      expect(report.warningCount, 1);
      expect(report.failureCount, 1);
      expect(report.isHealthy, isFalse);
      expect(report.items, hasLength(4));
      expect(report.items[1].section, '1. Canonical config');
      expect(report.items[3].status, DoctorItemStatus.fail);
      expect(report.items[3].path, '/sandbox/home/.cursor/AGENTS.md');
    });
  });

  group('BackupOutputParser', () {
    test('classifies dry-run states accurately', () {
      expect(
        backupParser
            .parseDryRun(
              fakeResult(
                exitCode: 1,
                stderr: 'ERROR: /sandbox/agents is not a git repository.',
              ),
            )
            .status,
        BackupStatus.notGitRepo,
      );

      expect(
        backupParser
            .parseDryRun(
              fakeResult(
                exitCode: 1,
                stderr:
                    "ERROR: no 'origin' git remote configured in /sandbox/agents.",
              ),
            )
            .status,
        BackupStatus.noRemote,
      );

      final clean = backupParser.parseDryRun(
        fakeResult(
          exitCode: 0,
          stdout:
              'OK — /sandbox/agents (main) is clean and up to date with origin/main.',
        ),
        originUrl: 'git@example.com:user/cfg.git',
      );
      expect(clean.status, BackupStatus.clean);
      expect(clean.branch, 'main');
      expect(clean.isClean, isTrue);
      expect(clean.canBackup, isTrue);

      final pending = backupParser.parseDryRun(
        fakeResult(
          exitCode: 0,
          stdout: '''=== Pending Backup (/sandbox/agents on feature/ui) ===
-- Uncommitted changes:
 M global/instructions.md
?? rules/new.md
-- Unpushed commits:
abc1234 feat: update rule
Dry run complete — no changes committed or pushed.
''',
        ),
      );
      expect(pending.status, BackupStatus.pendingChanges);
      expect(pending.branch, 'feature/ui');
      expect(pending.uncommittedFiles, hasLength(2));
      expect(pending.unpushedCommits, equals(<String>['abc1234 feat: update rule']));

      final silentValidatorFail = backupParser.parseDryRun(
        fakeResult(exitCode: 1),
      );
      expect(silentValidatorFail.status, BackupStatus.checkFailed);
      expect(silentValidatorFail.canBackup, isFalse);
    });

    test('classifies push success and diverged behind/ahead counts', () {
      final pushed = backupParser.parsePush(
        fakeResult(
          exitCode: 0,
          stdout: 'OK — backed up 9f8e7d6 to origin/main.\n',
        ),
      );
      expect(pushed.status, BackupStatus.pushed);
      expect(pushed.success, isTrue);
      expect(pushed.commitSha, '9f8e7d6');
      expect(pushed.branch, 'main');

      final diverged = backupParser.parsePush(
        fakeResult(
          exitCode: 1,
          stderr: '''ERROR: local main is behind origin/main by 3 commit(s) (ahead=1).
Resolve manually before pushing (never force-pushed automatically):
  git -C "/sandbox/agents" pull --rebase origin "main"
''',
        ),
      );
      expect(diverged.status, BackupStatus.behindOrDiverged);
      expect(diverged.isDiverged, isTrue);
      expect(diverged.behindCount, 3);
      expect(diverged.aheadCount, 1);
      expect(diverged.pullRebaseHint, contains('pull --rebase'));

      // Timeout/cancellation with empty output must not masquerade as checkFailed.
      final timedOut = backupParser.parsePush(
        EngineResult(
          exitCode: -1,
          stdout: '',
          stderr: '',
          duration: const Duration(seconds: 60),
          executable: 'bash',
          arguments: const <String>['backup'],
          timedOut: true,
        ),
      );
      expect(timedOut.status, BackupStatus.error);
      expect(timedOut.errorMessage, contains('timed out'));

      final cancelled = backupParser.parseDryRun(
        EngineResult(
          exitCode: -1,
          stdout: '',
          stderr: '',
          duration: const Duration(seconds: 1),
          executable: 'bash',
          arguments: const <String>['backup', '--dry-run'],
          cancelled: true,
        ),
      );
      expect(cancelled.status, BackupStatus.aborted);

      // Dotted branch name must not be truncated at the first dot.
      final dotted = backupParser.parsePush(
        fakeResult(
          exitCode: 0,
          stdout: 'OK — backed up abc1234 to origin/release/v0.2.\n',
        ),
      );
      expect(dotted.branch, 'release/v0.2');

      // DoctorReportParser strips trailing sentence punctuation from extracted paths.
      final docReport = doctorParser.parse(
        fakeResult(
          exitCode: 0,
          stdout:
              '4. MiniMax Code\n  [WARN] left untouched: /tmp/mcode/AGENTS.md. Review it.\nSummary: 0 failure(s), 1 warning(s)\n',
        ),
      );
      expect(docReport.items.single.path, '/tmp/mcode/AGENTS.md');
    });
  });
}
