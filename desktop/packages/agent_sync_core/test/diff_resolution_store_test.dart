import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('DiffResolutionStore & ProfileGitService.readRecentCommitHistory', () {
    late Directory tempRoot;
    late String homeDir;
    late String appDataDir;
    late String agentsDir;
    late EnvContext env;
    late DiffResolutionStore store;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_res_');
      homeDir = p.join(tempRoot.path, 'home');
      appDataDir = p.join(tempRoot.path, 'state');
      agentsDir = p.join(homeDir, '.agent-config');
      Directory(p.join(agentsDir, 'global')).createSync(recursive: true);
      Directory(p.join(agentsDir, 'rules')).createSync(recursive: true);
      Directory(appDataDir).createSync(recursive: true);
      File(p.join(agentsDir, 'global', 'instructions.md')).writeAsStringSync(
        '# Shared Instructions\nLine A\n',
      );
      File(p.join(agentsDir, 'rules', 'tool-guidance.md')).writeAsStringSync(
        '---\ndescription: Tool rules\n---\nKeep tools tidy.\n',
      );
      env = EnvContext(
        homeDir: homeDir,
        defaultAgentsDir: agentsDir,
        appDataDir: appDataDir,
        toolDir: p.join(tempRoot.path, 'tool'),
        mcodeDataDir: p.join(homeDir, '.minimax'),
        isIsolatedTestMode: true,
      );
      store = DiffResolutionStore(env: env);
    });

    tearDown(() {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    DiffOverview makeDriftOverview() => DiffOverview(
          agentsDir: agentsDir,
          scannedAt: DateTime.utc(2026, 12, 21, 10, 0),
          unmanagedSkills: const <UnmanagedSkill>[],
          driftFiles: const <DiffFile>[
            DiffFile(
              id: 'cursor:rule:tool-guidance',
              agent: AgentKind.cursor,
              category: DiffCategory.rule,
              driftKind: DiffDriftKind.contentDrifted,
              canonicalPath: 'rules/tool-guidance.md',
              targetPath: '.cursor/rules/tool-guidance.mdc',
              summary: 'Local drift detected.',
              unifiedDiff: '--- a\n+++ b\n',
              hunks: <DiffHunk>[],
            ),
          ],
          agentErrors: const <DiffAgentError>[],
        );

    DiffOverview makeCleanOverview() => DiffOverview(
          agentsDir: agentsDir,
          scannedAt: DateTime.utc(2026, 12, 21, 10, 5),
          unmanagedSkills: const <UnmanagedSkill>[],
          driftFiles: const <DiffFile>[],
          agentErrors: const <DiffAgentError>[],
        );

    test('tracks aiHandoff lifecycle with JSON report, unified diff, persistence, and artifact cleanup', () {
      final started = store.startHandoff(
        profilePath: agentsDir,
        profileName: 'default',
        source: DiffResolutionSource.aiHandoff,
        focus: HandoffTaskFocus.reconcileDiffAndSkills,
        agent: AgentKind.agy,
        userNote: '保留双边核心规则',
        diffOverview: makeDriftOverview(),
      );

      expect(started.status, DiffResolutionStatus.pending);
      expect(started.reportFilePath, isNotNull);
      expect(
        File(p.join(appDataDir, 'resolutions', '${started.id}.baseline.json'))
            .existsSync(),
        isTrue,
      );
      // Strictly never writes into AGENTS_DIR.
      expect(
        File(p.join(agentsDir, 'diff_resolutions.json')).existsSync(),
        isFalse,
      );

      // Simulate AI editing canonical file and writing UTF-8 JSON report.
      File(p.join(agentsDir, 'global', 'instructions.md')).writeAsStringSync(
        '# Shared Instructions\nLine A\nLine B (merged)\n',
      );
      File(p.join(agentsDir, 'rules', 'new-rule.md')).writeAsStringSync(
        '---\ndescription: New\n---\nBody\n',
      );
      File(started.reportFilePath!).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'summary': '合并全局指令并补齐工具规则',
          'why': '保留远端跨平台兼容性与本地规则要求，并控制 3D 预算达标。',
          'changes': <String>[
            'global/instructions.md：新增 Line B 兼容说明',
            'rules/new-rule.md：拆出独立规则以降低常驻体积',
          ],
        }),
      );

      final updated = store.reconcileWorkspace(
        profilePath: agentsDir,
        profileName: 'default',
        diffOverview: makeCleanOverview(),
      );
      expect(updated, hasLength(1));
      final rec = updated.single;
      expect(rec.status, DiffResolutionStatus.resolved);
      expect(rec.hasAiRationale, isTrue);
      expect(rec.summary, '合并全局指令并补齐工具规则');
      expect(rec.why, contains('跨平台兼容性'));
      expect(rec.changeNotes, hasLength(2));
      expect(
        rec.resolvedFindings,
        contains('已修复配置漂移：Cursor tool-guidance.mdc (contentDrifted)'),
      );
      expect(rec.fileChanges.length, 2);

      final instrChange = rec.fileChanges
          .singleWhere((f) => f.relativePath == 'global/instructions.md');
      expect(instrChange.changeKind, 'modified');
      expect(instrChange.addedLines, 1);
      expect(instrChange.removedLines, 0);
      expect(instrChange.unifiedDiff, contains('+Line B (merged)'));

      final addedChange =
          rec.fileChanges.singleWhere((f) => f.relativePath == 'rules/new-rule.md');
      expect(addedChange.changeKind, 'added');
      expect(addedChange.addedLines, 4);

      // Report & baseline are cleaned up once resolved with AI rationale.
      expect(File(started.reportFilePath!).existsSync(), isFalse);
      expect(
        File(p.join(appDataDir, 'resolutions', '${started.id}.baseline.json'))
            .existsSync(),
        isFalse,
      );

      // Persisted reload matches exactly.
      final reloaded = DiffResolutionStore(env: env).loadAllSync();
      expect(reloaded, hasLength(1));
      expect(reloaded.single.summary, rec.summary);
      expect(reloaded.single.fileChanges.length, 2);
    });

    test('parses markdown-fenced JSON and plain-text reports and cleans up on discardRecord', () {
      final first = store.startHandoff(
        profilePath: agentsDir,
        profileName: 'default',
        source: DiffResolutionSource.copiedPrompt,
        focus: HandoffTaskFocus.troubleshootSync,
        diffOverview: makeDriftOverview(),
      );
      File(first.reportFilePath!).writeAsStringSync(
        '```json\n'
        '{"title":"已修复漂移","reason":"覆盖目标目录旧副本","items":["同步 Cursor 规则"]}\n'
        '```',
      );
      final afterFirst = store.ingestPendingReportsSync(agentsDir);
      expect(afterFirst.single.status, DiffResolutionStatus.resolved);
      expect(afterFirst.single.hasAiRationale, isTrue);
      expect(afterFirst.single.summary, '已修复漂移');
      expect(afterFirst.single.why, '覆盖目标目录旧副本');
      expect(afterFirst.single.changeNotes, <String>['同步 Cursor 规则']);

      final second = store.startHandoff(
        profilePath: agentsDir,
        profileName: 'default',
        source: DiffResolutionSource.aiHandoff,
        focus: HandoffTaskFocus.reconcileDiffAndSkills,
        agent: AgentKind.claude,
        diffOverview: makeDriftOverview(),
      );
      File(second.reportFilePath!).writeAsStringSync('精简了指令\n移除重复段落');
      final afterSecond = store.ingestPendingReportsSync(agentsDir);
      final secRec = afterSecond.singleWhere((r) => r.id == second.id);
      expect(secRec.summary, '精简了指令');
      expect(secRec.why, '移除重复段落');

      final discarded = store.startHandoff(
        profilePath: agentsDir,
        profileName: 'default',
        source: DiffResolutionSource.aiHandoff,
        focus: HandoffTaskFocus.reconcileDiffAndSkills,
        agent: AgentKind.codex,
        diffOverview: makeDriftOverview(),
      );
      final baselinePath =
          p.join(appDataDir, 'resolutions', '${discarded.id}.baseline.json');
      expect(File(baselinePath).existsSync(), isTrue);
      store.discardRecord(discarded.id);
      expect(File(baselinePath).existsSync(), isFalse);
      expect(store.loadAllSync().any((r) => r.id == discarded.id), isFalse);
    });

    test('autoDetected baseline stays hidden while pending and synthesizes Chinese fallback when resolved', () {
      const divergedGit = ProfileGitStatus(
        isGitRepo: true,
        hasOriginRemote: true,
        currentBranch: 'main',
        detachedHead: false,
        unbornHead: false,
        localBranches: <String>['main'],
        isDirty: false,
        dirtyFiles: <String>[],
        headSha: 'aaa1111',
        aheadCount: 1,
        behindCount: 1,
        conflictedFiles: <String>['global/instructions.md'],
      );
      final passive = store.reconcileWorkspace(
        profilePath: agentsDir,
        profileName: 'default',
        gitStatus: divergedGit,
        diffOverview: makeCleanOverview(),
      );
      expect(passive, hasLength(1));
      expect(passive.single.source, DiffResolutionSource.autoDetected);
      expect(passive.single.status, DiffResolutionStatus.pending);
      expect(passive.single.isVisibleInHistory, isFalse);

      // Edit file & resolve git divergence.
      File(p.join(agentsDir, 'global', 'instructions.md')).writeAsStringSync(
        '# Shared Instructions\nLine A\nResolved conflict line\n',
      );
      const cleanGit = ProfileGitStatus(
        isGitRepo: true,
        hasOriginRemote: true,
        currentBranch: 'main',
        detachedHead: false,
        unbornHead: false,
        localBranches: <String>['main'],
        isDirty: false,
        dirtyFiles: <String>[],
        headSha: 'bbb2222',
      );
      final resolvedList = store.reconcileWorkspace(
        profilePath: agentsDir,
        profileName: 'default',
        gitStatus: cleanGit,
        diffOverview: makeCleanOverview(),
      );
      expect(resolvedList, hasLength(1));
      final rec = resolvedList.single;
      expect(rec.status, DiffResolutionStatus.resolved);
      expect(rec.isVisibleInHistory, isTrue);
      expect(rec.hasAiRationale, isFalse);
      expect(rec.resolvedFindings.single, contains('HEAD aaa1111 → bbb2222'));
      expect(rec.why, contains('自动检测到问题已消除'));
      expect(rec.fileChanges.single.unifiedDiff, contains('+Resolved conflict line'));
    });

    test('ProfileGitService.readRecentCommitHistory parses commits and unified diffs', () async {
      final repoDir = p.join(tempRoot.path, 'git-repo');
      Directory(repoDir).createSync(recursive: true);
      Process.runSync('git', <String>['init', '-b', 'main', repoDir]);
      Process.runSync(
        'git',
        <String>['-C', repoDir, 'config', 'user.email', 'test@example.com'],
      );
      Process.runSync(
        'git',
        <String>['-C', repoDir, 'config', 'user.name', 'Test User'],
      );

      File(p.join(repoDir, 'README.md')).writeAsStringSync('# Base\n');
      Process.runSync('git', <String>['-C', repoDir, 'add', '-A']);
      Process.runSync(
        'git',
        <String>['-C', repoDir, 'commit', '-m', 'chore: initial'],
      );

      File(p.join(repoDir, 'README.md')).writeAsStringSync(
        '# Base\nAdded note\n',
      );
      File(p.join(repoDir, 'extra.md')).writeAsStringSync('Extra line\n');
      File(p.join(repoDir, 'my rule.md')).writeAsStringSync('Space path\n');
      Process.runSync('git', <String>['-C', repoDir, 'add', '-A']);
      Process.runSync(
        'git',
        <String>['-C', repoDir, 'commit', '-m', 'fix: merge notes'],
      );

      final service = ProfileGitService(env: env);
      final commits = await service.readRecentCommitHistory(repoDir, limit: 5);
      expect(commits, hasLength(2));
      expect(commits.first.subject, 'fix: merge notes');
      expect(commits.first.fileChanges, hasLength(3));
      expect(
        commits.first.fileChanges.any((f) => f.relativePath == 'my rule.md'),
        isTrue,
      );

      final readmeChange = commits.first.fileChanges
          .singleWhere((f) => f.relativePath == 'README.md');
      expect(readmeChange.changeKind, 'modified');
      expect(readmeChange.addedLines, 1);
      expect(readmeChange.removedLines, 0);
      expect(readmeChange.unifiedDiff, contains('+Added note'));

      final extraChange = commits.first.fileChanges
          .singleWhere((f) => f.relativePath == 'extra.md');
      expect(extraChange.changeKind, 'added');
      expect(extraChange.addedLines, 1);
    });

    test('redacts secrets in diffs/notes, avoids premature mid-handoff resolution, and enriches post-ingest records', () {
      final secretVal = 'plain' 'quotedsecret99';
      final started = store.startHandoff(
        profilePath: agentsDir,
        profileName: 'default',
        source: DiffResolutionSource.aiHandoff,
        focus: HandoffTaskFocus.reconcileDiffAndSkills,
        agent: AgentKind.agy,
        userNote: 'token="$secretVal"',
        diffOverview: makeDriftOverview(),
      );
      expect(started.userNote, 'token="<REDACTED>"');

      // Copying prompt must NOT clobber an in-flight aiHandoff record.
      final copied = store.startHandoff(
        profilePath: agentsDir,
        profileName: 'default',
        source: DiffResolutionSource.copiedPrompt,
        focus: HandoffTaskFocus.reconcileDiffAndSkills,
        userNote: 'separate copy note',
        diffOverview: makeDriftOverview(),
      );
      expect(copied.id, isNot(started.id));
      expect(copied.source, DiffResolutionSource.copiedPrompt);

      // Re-launching the SAME aiHandoff agent with no file edits reuses started.
      final reused = store.startHandoff(
        profilePath: agentsDir,
        profileName: 'default',
        source: DiffResolutionSource.aiHandoff,
        focus: HandoffTaskFocus.reconcileDiffAndSkills,
        agent: AgentKind.agy,
        userNote: 'updated note',
        diffOverview: makeDriftOverview(),
      );
      expect(reused.id, started.id);
      store.discardRecord(copied.id);

      // Editing a canonical file while drift still exists without a report stays pending.
      File(p.join(agentsDir, 'global', 'instructions.md')).writeAsStringSync(
        '# Shared Instructions\nLine A\ntoken="$secretVal"\n',
      );
      final midSession = store.reconcileWorkspace(
        profilePath: agentsDir,
        profileName: 'default',
        diffOverview: makeDriftOverview(),
      );
      expect(midSession.single.status, DiffResolutionStatus.pending);

      // Standalone ingestPendingReportsSync resolves & redacts while keeping baseline for reconcile.
      File(started.reportFilePath!).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'summary': 'Cleaned secret api_key="$secretVal"',
          'why': 'Removed credential',
          'changes': <String>['password: \'$secretVal\''],
        }),
      );
      final ingested = store.ingestPendingReportsSync(agentsDir);
      expect(ingested.single.status, DiffResolutionStatus.resolved);
      expect(ingested.single.summary, isNot(contains(secretVal)));
      expect(ingested.single.changeNotes.single, isNot(contains(secretVal)));
      expect(
        ingested.single.fileChanges.single.unifiedDiff,
        isNot(contains(secretVal)),
      );
      expect(
        File(p.join(appDataDir, 'resolutions', '${started.id}.baseline.json'))
            .existsSync(),
        isTrue,
      );

      // Subsequent reconcileWorkspace enriches resolvedFindings & removes baseline.
      final enriched = store.reconcileWorkspace(
        profilePath: agentsDir,
        profileName: 'default',
        diffOverview: makeCleanOverview(),
      );
      expect(enriched.single.resolvedFindings, isNotEmpty);
      expect(
        File(p.join(appDataDir, 'resolutions', '${started.id}.baseline.json'))
            .existsSync(),
        isFalse,
      );
    });

    test('redacts escaped-quote JSON values, keeps unmanaged-only records pending on managedOnly scan, and avoids rewriting unchanged post-ingest records', () {
      final secretHead = 'esc' 'secretA';
      final secretTail = 'secretB' 'tail';
      final escapedJson = '{"token": "$secretHead\\"$secretTail"}';
      final redactedJson = SecretRedactor.redact(escapedJson);
      expect(redactedJson, '{"token": "<REDACTED>"}');
      expect(redactedJson, isNot(contains(secretHead)));
      expect(redactedJson, isNot(contains(secretTail)));

      final extraSkillDir = Directory(p.join(tempRoot.path, 'unmanaged-skill'))
        ..createSync(recursive: true);
      final fullOverview = DiffOverview(
        agentsDir: agentsDir,
        scannedAt: DateTime.utc(2026, 12, 21, 10, 0),
        managedOnly: false,
        unmanagedSkills: <UnmanagedSkill>[
          UnmanagedSkill(
            name: 'unmanaged-skill',
            dirName: 'unmanaged-skill',
            description: 'Extra skill',
            targetDir: tempRoot.path,
            agentLabel: 'Claude Code',
            path: extraSkillDir.path,
            fileCount: 1,
            totalBytes: 12,
            modifiedAt: DateTime.utc(2026, 12, 21, 10, 0),
            hasScripts: false,
            frontmatterValid: true,
            validationErrors: const <String>[],
          ),
        ],
        driftFiles: const <DiffFile>[
          DiffFile(
            id: 'agy:rule-extra:custom.md',
            agent: AgentKind.agy,
            category: DiffCategory.rule,
            driftKind: DiffDriftKind.unmanagedExtraTarget,
            canonicalPath: '',
            targetPath: '.gemini/config/rules/custom.md',
            summary: 'Extra local rule.',
            unifiedDiff: '--- a\n+++ b\n',
            hunks: <DiffHunk>[],
          ),
        ],
        agentErrors: const <DiffAgentError>[],
      );
      final managedOnlyClean = DiffOverview(
        agentsDir: agentsDir,
        scannedAt: DateTime.utc(2026, 12, 21, 10, 1),
        managedOnly: true,
        unmanagedSkills: const <UnmanagedSkill>[],
        driftFiles: const <DiffFile>[],
        agentErrors: const <DiffAgentError>[],
      );
      final started = store.startHandoff(
        profilePath: agentsDir,
        profileName: 'default',
        source: DiffResolutionSource.copiedPrompt,
        focus: HandoffTaskFocus.reconcileDiffAndSkills,
        diffOverview: fullOverview,
      );
      final afterManagedScan = store.reconcileWorkspace(
        profilePath: agentsDir,
        profileName: 'default',
        diffOverview: managedOnlyClean,
      );
      expect(afterManagedScan.single.status, DiffResolutionStatus.pending);
      store.discardRecord(started.id);

      // Post-ingest on a non-git profile with remaining drift must not rewrite every tick.
      final driftRec = store.startHandoff(
        profilePath: agentsDir,
        profileName: 'default',
        source: DiffResolutionSource.aiHandoff,
        focus: HandoffTaskFocus.reconcileDiffAndSkills,
        agent: AgentKind.claude,
        diffOverview: makeDriftOverview(),
      );
      File(driftRec.reportFilePath!).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'summary': 'Partial note',
          'why': 'Still investigating',
        }),
      );
      store.ingestPendingReportsSync(agentsDir);
      final storeFile = File(p.join(appDataDir, 'diff_resolutions.json'));
      store.reconcileWorkspace(
        profilePath: agentsDir,
        profileName: 'default',
        diffOverview: makeDriftOverview(),
      );
      final mtimeAfterFirst = storeFile.lastModifiedSync();
      final sizeAfterFirst = storeFile.lengthSync();
      store.reconcileWorkspace(
        profilePath: agentsDir,
        profileName: 'default',
        diffOverview: makeDriftOverview(),
      );
      expect(storeFile.lastModifiedSync(), mtimeAfterFirst);
      expect(storeFile.lengthSync(), sizeAfterFirst);
    });
  });
}
