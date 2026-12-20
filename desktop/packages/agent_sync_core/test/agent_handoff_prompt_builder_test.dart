import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:test/test.dart';

void main() {
  group('AgentHandoffPromptBuilder', () {
    const builder = AgentHandoffPromptBuilder();

    test('emits clean zero-diff prompt when all checks and diffs are empty', () {
      final overview = DiffOverview(
        agentsDir: '/sandbox/.agent-config',
        scannedAt: DateTime.utc(2026, 12, 3),
        unmanagedSkills: const <UnmanagedSkill>[],
        driftFiles: const <DiffFile>[],
        agentErrors: const <DiffAgentError>[],
      );

      final res = builder.build(
        activeProfilePath: '/sandbox/.agent-config',
        activeProfileName: 'default',
        gitBranch: 'main',
        diffOverview: overview,
        focus: HandoffTaskFocus.reconcileDiffAndSkills,
      );

      expect(res.isZeroDiff, isTrue);
      expect(res.unmanagedSkillCount, 0);
      expect(res.driftFileCount, 0);
      expect(res.budgetViolationCount, 0);
      expect(res.prompt, contains('Healthy'));
      expect(res.prompt, contains('/sandbox/.agent-config'));
      expect(res.prompt, isNot(contains('Unmanaged Skills')));
      expect(res.prompt, isNot(contains('Config Drift')));
    });

    test('includes unmanaged skills, drifted files, budget violations, custom note, and verify commands', () {
      final overview = DiffOverview(
        agentsDir: '/sandbox/work-profile',
        scannedAt: DateTime.utc(2026, 12, 3),
        unmanagedSkills: <UnmanagedSkill>[
          UnmanagedSkill(
            name: 'local-helper',
            dirName: 'local-helper',
            description: 'Use when helping locally',
            targetDir: '/sandbox/home/.claude/skills',
            agentLabel: 'claude',
            path: '/sandbox/home/.claude/skills/local-helper',
            fileCount: 2,
            totalBytes: 512,
            modifiedAt: DateTime.utc(2026, 12, 3),
            hasScripts: true,
            frontmatterValid: true,
            validationErrors: const <String>[],
            conflictsWithCanonical: true,
          ),
        ],
        driftFiles: const <DiffFile>[
          DiffFile(
            id: 'cursor:rule:style',
            agent: AgentKind.cursor,
            category: DiffCategory.rule,
            driftKind: DiffDriftKind.contentDrifted,
            canonicalPath: '/sandbox/work-profile/rules/style.md',
            targetPath: '/sandbox/home/.cursor/rules/style.mdc',
            summary: 'Target rule was edited locally.',
            unifiedDiff: '--- a\n+++ b\n',
            hunks: <DiffHunk>[],
          ),
        ],
        agentErrors: const <DiffAgentError>[],
      );

      const budget = BudgetMetrics(
        ruleFiles: <RuleBudgetItem>[],
        rulesTotalBytes: 1000,
        rulesTotalCapBytes: 24000,
        overallStatus: BudgetStatus.error,
        violations: <String>[
          '/sandbox/work-profile/global/instructions.md: 210 lines exceeds 200-line cap',
        ],
      );

      for (final focus in HandoffTaskFocus.values) {
        final res = builder.build(
          activeProfilePath: '/sandbox/work-profile',
          activeProfileName: 'Work',
          diffOverview: overview,
          budgetMetrics: budget,
          focus: focus,
          customNote: 'Keep TypeScript tips intact',
        );

        expect(res.isZeroDiff, isFalse);
        expect(res.unmanagedSkillCount, 1);
        expect(res.driftFileCount, 1);
        expect(res.budgetViolationCount, 1);
        expect(res.prompt, contains('/sandbox/work-profile'));
        expect(res.prompt, contains('/sandbox/home/.claude/skills/local-helper'));
        expect(res.prompt, contains('[CONFLICTS WITH SSOT]'));
        expect(res.prompt, contains('/sandbox/home/.cursor/rules/style.mdc'));
        expect(res.prompt, contains('210 lines exceeds 200-line cap'));
        expect(res.prompt, contains('Keep TypeScript tips intact'));
        expect(
          res.prompt,
          contains('agent-sync sync --agents-dir "/sandbox/work-profile"'),
        );
        expect(
          res.prompt,
          contains('agent-sync doctor --agents-dir "/sandbox/work-profile"'),
        );
      }
    });

    test('resolveGitConflict and diverged/failed backup states never emit Healthy and include git details', () {
      const divergedGit = ProfileGitStatus(
        isGitRepo: true,
        hasOriginRemote: true,
        originUrl: 'https://example.com/team/agent-config.git',
        currentBranch: 'main',
        detachedHead: false,
        unbornHead: false,
        localBranches: <String>['main'],
        isDirty: true,
        dirtyFiles: <String>['global/instructions.md'],
        conflictedFiles: <String>['global/instructions.md'],
        rebaseInProgress: true,
        aheadCount: 1,
        behindCount: 2,
        aheadCommits: <String>['3dcb166 chore: local backup'],
        behindCommits: <String>['a1b2c3d feat: remote update'],
        pullRebaseCommand: 'git -C "/sandbox/.agent-config" pull --rebase origin "main"',
      );
      const divergedSchedule = BackupScheduleState(
        config: BackupScheduleConfig(enabled: true),
        isActive: true,
        lastStatus: BackupStatus.behindOrDiverged,
        lastError: '已将本地提交备份到 origin/backup/3dcb166，main 需要合并。',
        lastPullRebaseHint: 'git -C "/sandbox/.agent-config" pull --rebase origin "main"',
      );

      final res = builder.build(
        activeProfilePath: '/sandbox/.agent-config',
        activeProfileName: 'default',
        gitStatus: divergedGit,
        backupSchedule: divergedSchedule,
        focus: HandoffTaskFocus.troubleshootSync,
      );

      expect(res.isZeroDiff, isFalse);
      expect(res.prompt, isNot(contains('Status: Healthy')));
      expect(res.prompt, contains('Git Branch Divergence & Conflict:'));
      expect(res.prompt, contains('ahead=1, behind=2'));
      expect(res.prompt, contains('rebase in progress'));
      expect(res.prompt, contains('global/instructions.md'));
      expect(res.prompt, contains('3dcb166 chore: local backup'));
      expect(res.prompt, contains('a1b2c3d feat: remote update'));
      expect(res.prompt, contains('git push --force'));
      expect(res.prompt, contains('origin/backup/3dcb166'));
      expect(res.prompt, contains('agent-sync check "/sandbox/.agent-config"'));
      expect(res.prompt, contains('agent-sync sync --agents-dir "/sandbox/.agent-config"'));
      expect(res.prompt, contains('agent-sync doctor --agents-dir "/sandbox/.agent-config"'));

      final explicitFocus = builder.build(
        activeProfilePath: '/sandbox/.agent-config',
        focus: HandoffTaskFocus.resolveGitConflict,
      );
      expect(explicitFocus.prompt, isNot(contains('Status: Healthy')));
      expect(explicitFocus.prompt, contains('Git Branch Divergence & Conflict:'));

      const failedSchedule = BackupScheduleState(
        config: BackupScheduleConfig(enabled: true),
        isActive: true,
        lastStatus: BackupStatus.error,
        lastError: 'HTTPS auth required',
      );
      final failedRes = builder.build(
        activeProfilePath: '/sandbox/.agent-config',
        backupSchedule: failedSchedule,
        focus: HandoffTaskFocus.troubleshootSync,
      );
      expect(failedRes.isZeroDiff, isFalse);
      expect(failedRes.prompt, isNot(contains('Status: Healthy')));
      expect(failedRes.prompt, contains('[scheduled-backup] error: HTTPS auth required'));
    });
  });
}
