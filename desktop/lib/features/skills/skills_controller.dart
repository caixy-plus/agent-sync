import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app/navigation.dart';
import '../../app/providers/core_providers.dart';
import '../../app/providers/workspace_providers.dart';

enum SkillsFilterMode {
  all,
  excludedOnly,
  enabledOnly,
}

class SkillsPageState {
  const SkillsPageState({
    this.agentsDir,
    this.skills = const <SkillItem>[],
    this.rules = const <RuleFile>[],
    this.subagents = const <SubagentFile>[],
    this.budgetMetrics,
    this.savedDoc = const SkillsExcludeDoc(
      preambleLines: <String>['# Skill Exclusions (Per-Agent)'],
      sections: <SkillsExcludeSection>[],
    ),
    this.draftDoc = const SkillsExcludeDoc(
      preambleLines: <String>['# Skill Exclusions (Per-Agent)'],
      sections: <SkillsExcludeSection>[],
    ),
    this.pendingReasons = const <String, String>{},
    this.pendingSyncAfterSave = false,
    this.searchQuery = '',
    this.filterMode = SkillsFilterMode.all,
    this.isSaving = false,
    this.errorMessage,
  });

  final String? agentsDir;
  final List<SkillItem> skills;
  final List<RuleFile> rules;
  final List<SubagentFile> subagents;
  final BudgetMetrics? budgetMetrics;
  final SkillsExcludeDoc savedDoc;
  final SkillsExcludeDoc draftDoc;
  final Map<String, String> pendingReasons;
  final bool pendingSyncAfterSave;
  final String searchQuery;
  final SkillsFilterMode filterMode;
  final bool isSaving;
  final String? errorMessage;

  Iterable<String> get _canonicalSkillNames =>
      skills.map((skill) => p.basename(skill.dirPath));

  List<ExclusionRule> get allRules =>
      draftDoc.toRules(canonicalSkillNames: _canonicalSkillNames);

  Map<String, SkillItem> get skillsByName => <String, SkillItem>{
        for (final skill in skills) p.basename(skill.dirPath): skill,
      };

  int get totalCount => allRules.length;
  int get excludedCount =>
      allRules.where((ExclusionRule r) => r.hasAnyExclusion).length;
  int get enabledCount => totalCount - excludedCount;

  List<ExclusionRule> get filteredRules {
    final q = searchQuery.trim().toLowerCase();
    return allRules.where((ExclusionRule rule) {
      if (filterMode == SkillsFilterMode.excludedOnly &&
          !rule.hasAnyExclusion) {
        return false;
      }
      if (filterMode == SkillsFilterMode.enabledOnly && rule.hasAnyExclusion) {
        return false;
      }
      if (q.isNotEmpty) {
        final reason =
            (rule.primaryReason ?? pendingReasons[rule.skillName] ?? '')
                .toLowerCase();
        final desc = (skillsByName[rule.skillName]?.description ?? '')
            .toLowerCase();
        if (!rule.skillName.toLowerCase().contains(q) &&
            !reason.contains(q) &&
            !desc.contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  int computeDirtyCount(SkillsExcludeParser parser) {
    final savedText = parser.format(savedDoc);
    final draftText = parser.format(draftDoc);
    if (savedText == draftText) return 0;

    final savedRules = <String, ExclusionRule>{
      for (final r in savedDoc.toRules(
        canonicalSkillNames: _canonicalSkillNames,
      ))
        r.skillName: r,
    };
    final draftRules = <String, ExclusionRule>{
      for (final r in allRules) r.skillName: r,
    };
    final allNames = <String>{...savedRules.keys, ...draftRules.keys};
    var count = 0;
    for (final name in allNames) {
      final a = savedRules[name];
      final b = draftRules[name];
      if (a == null || b == null) {
        count++;
        continue;
      }
      if (!_setsEqual(a.targets, b.targets) ||
          a.primaryReason != b.primaryReason) {
        count++;
      }
    }
    return count == 0 ? 1 : count;
  }

  bool hasPendingChanges(SkillsExcludeParser parser) =>
      pendingSyncAfterSave || computeDirtyCount(parser) > 0;

  bool hasUnsavedChanges(SkillsExcludeParser parser) =>
      computeDirtyCount(parser) > 0 || pendingReasons.isNotEmpty;

  static bool _setsEqual<T>(Set<T> a, Set<T> b) =>
      a.length == b.length && a.containsAll(b);

  SkillsPageState copyWith({
    String? agentsDir,
    List<SkillItem>? skills,
    List<RuleFile>? rules,
    List<SubagentFile>? subagents,
    BudgetMetrics? budgetMetrics,
    bool clearBudgetMetrics = false,
    SkillsExcludeDoc? savedDoc,
    SkillsExcludeDoc? draftDoc,
    Map<String, String>? pendingReasons,
    bool? pendingSyncAfterSave,
    String? searchQuery,
    SkillsFilterMode? filterMode,
    bool? isSaving,
    String? errorMessage,
    bool clearError = false,
  }) {
    return SkillsPageState(
      agentsDir: agentsDir ?? this.agentsDir,
      skills: skills ?? this.skills,
      rules: rules ?? this.rules,
      subagents: subagents ?? this.subagents,
      budgetMetrics:
          clearBudgetMetrics ? null : (budgetMetrics ?? this.budgetMetrics),
      savedDoc: savedDoc ?? this.savedDoc,
      draftDoc: draftDoc ?? this.draftDoc,
      pendingReasons: pendingReasons ?? this.pendingReasons,
      pendingSyncAfterSave:
          pendingSyncAfterSave ?? this.pendingSyncAfterSave,
      searchQuery: searchQuery ?? this.searchQuery,
      filterMode: filterMode ?? this.filterMode,
      isSaving: isSaving ?? this.isSaving,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class SkillsController extends Notifier<SkillsPageState> {
  static const List<ExclusionTarget> _concreteTargets = <ExclusionTarget>[
    ExclusionTarget.agy,
    ExclusionTarget.claude,
    ExclusionTarget.codex,
    ExclusionTarget.mcode,
    ExclusionTarget.public,
  ];

  @override
  SkillsPageState build() {
    final activePath = ref.watch(
      workspaceControllerProvider.select(
        (WorkspaceSnapshot s) => s.activeProfile?.path,
      ),
    );
    // Refresh workspace data when a sync completes without wiping dirty Tab 0 edits.
    ref.listen<DateTime?>(
      workspaceControllerProvider.select((WorkspaceSnapshot s) => s.lastSyncedAt),
      (DateTime? prev, DateTime? next) {
        if (next != null && next != prev) {
          _handleExternalSyncCompleted();
        }
      },
    );

    if (activePath == null || !Directory(activePath).existsSync()) {
      Future<void>.microtask(() {
        if (!ref.mounted) return;
        ref.read(unsavedChangesGuardProvider.notifier).clear();
      });
      return const SkillsPageState();
    }

    return _loadFromDisk(activePath);
  }

  ({
    List<SkillItem> skills,
    List<RuleFile> rules,
    List<SubagentFile> subagents,
    SkillsExcludeDoc doc,
    BudgetMetrics budget,
  }) _readWorkspaceData(String agentsDir) {
    final frontmatter = ref.read(frontmatterParserProvider);
    final excludeParser = ref.read(skillsExcludeParserProvider);
    final budgetCalc = ref.read(budgetCalculatorProvider);

    final baseBudget = budgetCalc.evaluateWorkspace(
      agentsDir,
      includeConsolidatedIfPresent: false,
    );
    final consolidatedPath =
        p.join(agentsDir, '.generated', 'AGENTS.consolidated.md');
    final consolidatedMetrics = File(consolidatedPath).existsSync()
        ? budgetCalc.measureFile(consolidatedPath)
        : null;
    final budget = consolidatedMetrics == null
        ? baseBudget
        : BudgetMetrics(
            primaryFile: baseBudget.primaryFile,
            claudeFile: baseBudget.claudeFile,
            consolidatedFile: consolidatedMetrics,
            ruleFiles: baseBudget.ruleFiles,
            rulesTotalBytes: baseBudget.rulesTotalBytes,
            rulesTotalCapBytes: baseBudget.rulesTotalCapBytes,
            overallStatus: baseBudget.overallStatus,
            violations: baseBudget.violations,
          );

    return (
      skills: frontmatter.loadSkillsDir(p.join(agentsDir, 'skills')),
      rules: frontmatter.loadRulesDir(p.join(agentsDir, 'rules')),
      subagents: frontmatter.loadSubagentsDir(p.join(agentsDir, 'agents')),
      doc: excludeParser.parseFile(
        p.join(agentsDir, 'skills', 'skills-exclude.md'),
      ),
      budget: budget,
    );
  }

  SkillsPageState _loadFromDisk(String agentsDir) {
    final excludeParser = ref.read(skillsExcludeParserProvider);
    final data = _readWorkspaceData(agentsDir);

    Future<void>.microtask(() {
      if (!ref.mounted) return;
      if (!state.hasPendingChanges(excludeParser)) {
        ref.read(unsavedChangesGuardProvider.notifier).clear();
      }
    });

    return SkillsPageState(
      agentsDir: agentsDir,
      skills: data.skills,
      rules: data.rules,
      subagents: data.subagents,
      budgetMetrics: data.budget,
      savedDoc: data.doc,
      draftDoc: data.doc,
    );
  }

  void _handleExternalSyncCompleted() {
    final ws = ref.read(workspaceControllerProvider);
    final activePath = ws.activeProfile?.path;
    if (activePath == null ||
        state.agentsDir == null ||
        activePath != state.agentsDir ||
        !Directory(activePath).existsSync()) {
      return;
    }

    final excludeParser = ref.read(skillsExcludeParserProvider);
    final data = _readWorkspaceData(activePath);
    final dirtyCount = state.computeDirtyCount(excludeParser);

    if (dirtyCount > 0 || state.pendingReasons.isNotEmpty) {
      // Preserve dirty draftDoc, pendingReasons, and unsavedChangesGuardProvider.
      state = state.copyWith(
        skills: data.skills,
        rules: data.rules,
        subagents: data.subagents,
        budgetMetrics: data.budget,
        savedDoc: data.doc,
      );
      return;
    }

    final nextState = state.copyWith(
      skills: data.skills,
      rules: data.rules,
      subagents: data.subagents,
      budgetMetrics: data.budget,
      savedDoc: data.doc,
      draftDoc: data.doc,
      pendingSyncAfterSave: false,
    );
    state = nextState;
    _syncUnsavedGuard(nextState);
  }

  void reload() {
    final activePath = state.agentsDir ??
        ref.read(workspaceControllerProvider).activeProfile?.path;
    if (activePath == null || !Directory(activePath).existsSync()) return;
    state = _loadFromDisk(activePath);
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void setFilterMode(SkillsFilterMode mode) {
    state = state.copyWith(filterMode: mode);
  }

  /// Toggles an exclusion column (`all`, `agy`, `claude`, `codex`, `public`).
  ///
  /// When a skill currently resides under `## all` and a single agent column
  /// is unchecked, `## all` is cleanly expanded into the remaining concrete
  /// targets so `SkillsExcludeParser` splits sections losslessly.
  void toggleTarget(String skillName, ExclusionTarget target) {
    final parser = ref.read(skillsExcludeParserProvider);
    final currentRule = state.allRules.firstWhere(
      (ExclusionRule r) => r.skillName == skillName,
      orElse: () => ExclusionRule(
        skillName: skillName,
        targets: const <ExclusionTarget>{},
        reasonsByTarget: const <ExclusionTarget, String>{},
      ),
    );
    final reason =
        currentRule.primaryReason ?? state.pendingReasons[skillName];

    late Set<ExclusionTarget> nextTargets;
    if (target == ExclusionTarget.all) {
      if (currentRule.targets.contains(ExclusionTarget.all)) {
        nextTargets = <ExclusionTarget>{};
      } else {
        nextTargets = <ExclusionTarget>{ExclusionTarget.all};
      }
    } else {
      if (currentRule.targets.contains(ExclusionTarget.all)) {
        // Unchecking a single agent while `all` is active: expand `all` into
        // all concrete targets except `target`.
        nextTargets = _concreteTargets
            .where((ExclusionTarget t) => t != target)
            .toSet();
      } else if (currentRule.targets.contains(target)) {
        nextTargets = Set<ExclusionTarget>.from(currentRule.targets)
          ..remove(target);
      } else {
        nextTargets = Set<ExclusionTarget>.from(currentRule.targets)
          ..add(target);
        if (_concreteTargets.every(nextTargets.contains)) {
          nextTargets = <ExclusionTarget>{ExclusionTarget.all};
        }
      }
    }

    final nextDoc = parser.setAllExclusionsForSkill(
      state.draftDoc,
      skillName: skillName,
      targets: nextTargets,
      reason: reason,
    );
    final nextState = state.copyWith(draftDoc: nextDoc, clearError: true);
    state = nextState;
    _syncUnsavedGuard(nextState);
  }

  /// Updates the exclusion reason note for [skillName] in draft state.
  void updateReason(String skillName, String reason) {
    final trimmed = reason.trim();
    final nextPending = Map<String, String>.from(state.pendingReasons);
    if (trimmed.isEmpty) {
      nextPending.remove(skillName);
    } else {
      nextPending[skillName] = trimmed;
    }

    final currentRule = state.allRules.firstWhere(
      (ExclusionRule r) => r.skillName == skillName,
      orElse: () => ExclusionRule(
        skillName: skillName,
        targets: const <ExclusionTarget>{},
        reasonsByTarget: const <ExclusionTarget, String>{},
      ),
    );

    if (currentRule.targets.isEmpty) {
      state = state.copyWith(pendingReasons: nextPending);
      return;
    }

    final parser = ref.read(skillsExcludeParserProvider);
    var nextDoc = state.draftDoc;
    if (trimmed.isEmpty) {
      // Rebuild entries without reason when cleared.
      nextDoc = parser.setAllExclusionsForSkill(
        nextDoc,
        skillName: skillName,
        targets: const <ExclusionTarget>{},
      );
      nextDoc = parser.setAllExclusionsForSkill(
        nextDoc,
        skillName: skillName,
        targets: currentRule.targets,
      );
    } else {
      nextDoc = parser.setAllExclusionsForSkill(
        nextDoc,
        skillName: skillName,
        targets: currentRule.targets,
        reason: trimmed,
      );
    }

    final nextState = state.copyWith(
      draftDoc: nextDoc,
      pendingReasons: nextPending,
      clearError: true,
    );
    state = nextState;
    _syncUnsavedGuard(nextState);
  }

  void discardChanges() {
    final nextState = state.copyWith(
      draftDoc: state.savedDoc,
      pendingReasons: const <String, String>{},
      pendingSyncAfterSave: false,
      clearError: true,
    );
    state = nextState;
    ref.read(unsavedChangesGuardProvider.notifier).clear();
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }

  String? _validateSkillAction(String profile, SkillItem? skill) {
    if (state.agentsDir != profile) return '当前配置已切换，请重新选择技能。';
    if (ref.read(workspaceControllerProvider).switchingProfileId != null) {
      return '正在切换配置，请切换完成后重新选择技能。';
    }
    if (skill == null) return null;

    final skillsDir = p.join(profile, 'skills');
    if (!p.equals(p.dirname(skill.dirPath), skillsDir) ||
        FileSystemEntity.typeSync(skillsDir, followLinks: false) !=
            FileSystemEntityType.directory ||
        FileSystemEntity.typeSync(skill.dirPath, followLinks: false) !=
            FileSystemEntityType.directory ||
        !File(skill.skillMdPath).existsSync()) {
      return '共享技能 ${p.basename(skill.dirPath)} 已不存在或目录已更改，请重新选择技能。';
    }
    return null;
  }

  Future<String?> launchSkillConversation({
    required String profile,
    required AgentKind agent,
    SkillItem? skill,
  }) async {
    final validationError = _validateSkillAction(profile, skill);
    if (validationError != null) return validationError;
    final launcher = ref.read(agentCliLauncherProvider);
    try {
      final scope = skill == null
          ? '和用户确认新技能的名称、用途和触发场景。在 skills/<name>/SKILL.md 创建技能，相关文件放在该技能目录内。'
          : '先阅读 ${p.relative(skill.skillMdPath, from: profile)}，再和用户确认要修改的内容。修改范围是 ${p.relative(skill.dirPath, from: profile)}。';
      final result = await launcher.launch(
        CliLaunchRequest(
          agent: agent,
          activeProfilePath: profile,
          inTerminal: true,
          separateConsole: true,
          prompt: '这是 Agent Sync 当前配置目录。$scope '
              '等用户在本次终端对话中确认需求后再写入文件，并校验改动的技能。'
              '保留其他技能及各智能体的本地配置。',
        ),
      );
      if (result.launched) return null;
      final error = result.errorMessage?.trim();
      return error == null || error.isEmpty ? '无法启动智能体终端。' : error;
    } catch (error) {
      return '无法启动智能体终端。$error';
    }
  }

  Future<String> removeSharedSkill({
    required String profile,
    required SkillItem skill,
  }) async {
    final validationError = _validateSkillAction(profile, skill);
    if (validationError != null) return validationError;
    try {
      final name = p.basename(skill.dirPath);
      final result = await ref.read(cliEngineAdapterProvider).removeSkill(
            agentsDir: profile,
            name: name,
          );
      if (!result.isSuccess) return '删除技能失败。\n${result.combinedOutput}';

      final backup = result.stdout
          .split('\n')
          .where((line) => line.startsWith('Backup: '))
          .map((line) => line.substring('Backup: '.length).trim())
          .firstOrNull;
      final message = backup == null
          ? '已删除 $name'
          : '已删除 $name，备份位置：$backup';
      if (!ref.mounted) return message;
      if (state.agentsDir != profile) {
        return '$message\n配置已切换，切回原配置后可以同步受管链接。';
      }
      final synced =
          await ref.read(workspaceControllerProvider.notifier).syncNow();
      if (!synced && ref.mounted && state.agentsDir == profile) {
        _handleExternalSyncCompleted();
        return '$message\n受管链接尚未同步，可以重试同步。';
      }
      return message;
    } catch (error) {
      return '删除技能时发生错误。$error';
    }
  }

  Future<bool> saveAndSync() async {
    final activeDir = state.agentsDir;
    if (activeDir == null || state.isSaving) return false;
    if (!Directory(activeDir).existsSync()) {
      state = state.copyWith(
        isSaving: false,
        errorMessage: '配置目录不存在: $activeDir',
      );
      return false;
    }
    if (ref.read(workspaceControllerProvider).isSyncing) {
      state = state.copyWith(
        isSaving: false,
        errorMessage: '同步正在进行中，请稍后再试。',
      );
      return false;
    }

    final currentRef = ref;
    final draftToSave = state.draftDoc;
    final parser = currentRef.read(skillsExcludeParserProvider);
    final excludePath = p.join(activeDir, 'skills', 'skills-exclude.md');
    final excludeFile = File(excludePath);
    final existedBefore = excludeFile.existsSync();
    final bytesBefore = existedBefore ? excludeFile.readAsBytesSync() : null;

    state = state.copyWith(isSaving: true, clearError: true);

    final probeLock = SyncLock(
      agentsDir: activeDir,
      maxAttempts: 1,
      retryDelay: Duration.zero,
    );
    final lockAvailable = await probeLock.acquire();
    if (!currentRef.mounted || state.agentsDir != activeDir) {
      if (lockAvailable) {
        await probeLock.release();
      }
      return false;
    }
    if (!lockAvailable) {
      currentRef
          .read(workspaceControllerProvider.notifier)
          .reportLockBusy(probeLock.lockPath);
      final wsError = currentRef.read(workspaceControllerProvider).errorMessage;
      final nextState = state.copyWith(
        isSaving: false,
        errorMessage: wsError ?? '同步锁被占用，尚未写入 skills-exclude.md。',
      );
      state = nextState;
      _syncUnsavedGuard(nextState);
      return false;
    }
    await probeLock.release();
    if (!currentRef.mounted || state.agentsDir != activeDir) return false;

    try {
      parser.writeFile(excludePath, draftToSave);
    } catch (err) {
      _restoreExcludeSnapshot(
        excludeFile,
        existedBefore: existedBefore,
        bytesBefore: bytesBefore,
      );
      state = state.copyWith(
        isSaving: false,
        errorMessage: '写入 skills-exclude.md 失败: $err',
      );
      return false;
    }

    final synced =
        await currentRef.read(workspaceControllerProvider.notifier).syncNow();
    if (!currentRef.mounted || state.agentsDir != activeDir) return synced;
    if (!synced) {
      final ws = currentRef.read(workspaceControllerProvider);
      if (ws.lockBusy) {
        _restoreExcludeSnapshot(
          excludeFile,
          existedBefore: existedBefore,
          bytesBefore: bytesBefore,
        );
        final nextState = state.copyWith(
          isSaving: false,
          errorMessage: ws.errorMessage ?? '同步锁被占用，已回滚对 skills-exclude.md 的写入。',
        );
        state = nextState;
        _syncUnsavedGuard(nextState);
        return false;
      }

      final nextState = state.copyWith(
        isSaving: false,
        savedDoc: draftToSave,
        pendingSyncAfterSave: true,
        errorMessage: ws.errorMessage ?? '已写入排除规则，但同步执行失败。',
      );
      state = nextState;
      _syncUnsavedGuard(nextState);
      return false;
    }

    final reloaded = _loadFromDisk(activeDir);
    state = reloaded.copyWith(
      isSaving: false,
      pendingSyncAfterSave: false,
      searchQuery: state.searchQuery,
      filterMode: state.filterMode,
    );
    currentRef.read(unsavedChangesGuardProvider.notifier).clear();
    return true;
  }

  void _restoreExcludeSnapshot(
    File excludeFile, {
    required bool existedBefore,
    required List<int>? bytesBefore,
  }) {
    try {
      if (existedBefore && bytesBefore != null) {
        excludeFile.writeAsBytesSync(bytesBefore, flush: true);
      } else if (!existedBefore && excludeFile.existsSync()) {
        excludeFile.deleteSync();
      }
    } catch (_) {
      // Best-effort rollback when restoring pre-write snapshot fails.
    }
  }

  void _syncUnsavedGuard(SkillsPageState s) {
    final parser = ref.read(skillsExcludeParserProvider);
    final dirtyCount = s.computeDirtyCount(parser);
    final guardCount =
        dirtyCount > 0 ? dirtyCount : (s.pendingSyncAfterSave ? 1 : 0);
    ref.read(unsavedChangesGuardProvider.notifier).update(
          dirtyCount: guardCount,
          onSaveAndSync: saveAndSync,
          onDiscard: discardChanges,
        );
  }
}

final skillsControllerProvider =
    NotifierProvider<SkillsController, SkillsPageState>(
  SkillsController.new,
);
