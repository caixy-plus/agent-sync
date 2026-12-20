/// Target coding agents managed by `agent-sync`.
enum AgentKind {
  agy,
  claude,
  codex,
  cursor,
  mcode,
  opencode;

  String get displayName => switch (this) {
        AgentKind.agy => 'AGY',
        AgentKind.claude => 'Claude Code',
        AgentKind.codex => 'Codex',
        AgentKind.cursor => 'Cursor',
        AgentKind.mcode => 'MiniMax Code',
        AgentKind.opencode => 'OpenCode',
      };

  String get cliCommand => switch (this) {
        AgentKind.agy => 'agy',
        AgentKind.claude => 'claude',
        AgentKind.codex => 'codex',
        AgentKind.cursor => 'cursor',
        AgentKind.mcode => 'mcode',
        AgentKind.opencode => 'opencode',
      };

  bool get supportsModularRules => switch (this) {
        AgentKind.agy || AgentKind.claude || AgentKind.cursor => true,
        AgentKind.codex || AgentKind.mcode || AgentKind.opencode => false,
      };

  bool get supportsSubagents => switch (this) {
        AgentKind.agy || AgentKind.claude || AgentKind.mcode => true,
        AgentKind.codex || AgentKind.cursor || AgentKind.opencode => false,
      };
}

/// Section targets supported inside `skills/skills-exclude.md`.
enum ExclusionTarget {
  all,
  agy,
  claude,
  codex,
  mcode,
  public;

  String get headingName => name;

  /// Mirrors target alias resolution in `lib/sync.sh` `load_excluded_skills()`.
  static ExclusionTarget? tryParse(String raw) {
    final normalized = raw.trim().toLowerCase();
    return switch (normalized) {
      'all' || 'global' || '*' => ExclusionTarget.all,
      'agy' || 'antigravity' => ExclusionTarget.agy,
      'claude' || 'claude-code' => ExclusionTarget.claude,
      'codex' || 'codex-cli' => ExclusionTarget.codex,
      'mcode' || 'minimax' || 'minimax-code' || 'mavis' => ExclusionTarget.mcode,
      'public' || 'shared' || 'agents' => ExclusionTarget.public,
      _ => null,
    };
  }
}

/// Starter template kind accepted by `agent-sync init --template`.
enum TemplateKind {
  standard,
  minimal;

  String get cliValue => name;
}

/// Sync phase scope accepted by `agent-sync sync --only`.
enum SyncScope {
  all,
  links,
  rules,
  agents;

  String get cliValue => name;
}

/// Canonical rule trigger mode in `rules/*.md` frontmatter.
enum RuleTrigger {
  alwaysOn,
  glob,
  modelDecision,
  manual;

  String get cliValue => switch (this) {
        RuleTrigger.alwaysOn => 'always_on',
        RuleTrigger.glob => 'glob',
        RuleTrigger.modelDecision => 'model_decision',
        RuleTrigger.manual => 'manual',
      };

  static RuleTrigger? tryParse(String raw) {
    return switch (raw.trim()) {
      'always_on' => RuleTrigger.alwaysOn,
      'glob' => RuleTrigger.glob,
      'model_decision' => RuleTrigger.modelDecision,
      'manual' => RuleTrigger.manual,
      _ => null,
    };
  }
}

/// Overall health status for agent cards and tray state.
enum HealthSeverity {
  healthy,
  syncing,
  warning,
  error,
}

/// Budget health status:
/// - `healthy`: < 80% of cap
/// - `warning`: 80%..100% of cap
/// - `error`: > 100% of cap
enum BudgetStatus {
  healthy,
  warning,
  error,
}

/// Status of an individual check item in `agent-sync doctor`.
enum DoctorItemStatus {
  ok,
  warn,
  fail,
}

/// High-level classification of a `backup` dry-run or push result.
enum BackupStatus {
  clean,
  pendingChanges,
  pushed,
  notGitRepo,
  noRemote,
  detachedHead,
  behindOrDiverged,
  syncFailed,
  checkFailed,
  aborted,
  error,
}

/// Observed state of an agent's global instruction file (`AGENTS.md`/`CLAUDE.md`/`GEMINI.md`).
enum InstructionLinkState {
  linked,
  consolidated,
  copied,
  missing,
  broken,
  drifted,
}

/// Severity level for unified sync & watcher logs.
enum LogLevel {
  info,
  warn,
  error,
}

/// Origin category for unified sync & watcher logs.
enum LogCategory {
  sync,
  watch,
  check,
  backup,
  schedule,
  doctor,
  lock,
  system,
}

/// Schedule cadence supported by `BackupScheduler`.
enum BackupFrequency {
  hourly,
  daily,
  weekly,
  customCron;

  static BackupFrequency fromName(String? raw) {
    for (final value in BackupFrequency.values) {
      if (value.name == raw) return value;
    }
    return BackupFrequency.daily;
  }
}

/// How `ProfileManager.applyTemplate` merges template files into a profile.
enum TemplateApplyMode {
  addMissingOnly,
  overwriteCanonical,
}

/// Line operation inside a unified diff hunk.
enum DiffLineKind {
  context,
  removed,
  added,
}

/// Classification of cross-agent config drift.
enum DiffDriftKind {
  missingTarget,
  brokenSymlink,
  symlinkMismatch,
  contentDrifted,
  staleConsolidated,
  unmanagedExtraTarget,
}

/// Artifact category for cross-agent config diff items.
enum DiffCategory {
  instruction,
  consolidatedInstruction,
  rule,
  skill,
  subagent,
}

/// Preset task focus options for `AgentHandoffPromptBuilder`.
enum HandoffTaskFocus {
  reconcileDiffAndSkills,
  resolveGitConflict,
  trim3DBudget,
  troubleshootSync,
  createSkillOrRule,
}

/// Supported terminal emulators for launching AI CLIs interactively.
enum TerminalKind {
  system,
  terminalApp,
  iterm2,
  warp,
  ghostty,
  windowsTerminal,
  powershell,
  cmd;

  String get id => switch (this) {
        TerminalKind.system => 'system',
        TerminalKind.terminalApp => 'terminal_app',
        TerminalKind.iterm2 => 'iterm2',
        TerminalKind.warp => 'warp',
        TerminalKind.ghostty => 'ghostty',
        TerminalKind.windowsTerminal => 'wt',
        TerminalKind.powershell => 'pwsh',
        TerminalKind.cmd => 'cmd',
      };

  static TerminalKind fromId(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in TerminalKind.values) {
      if (value.id == normalized || value.name.toLowerCase() == normalized) {
        return value;
      }
    }
    return TerminalKind.system;
  }
}

/// Theme preference persisted in `<appDataDir>/settings.json`.
enum AppThemePreference {
  light,
  dark,
  system;

  static AppThemePreference fromName(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in AppThemePreference.values) {
      if (value.name == normalized) return value;
    }
    return AppThemePreference.system;
  }
}
