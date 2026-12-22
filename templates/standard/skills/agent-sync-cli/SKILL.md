---
name: agent-sync-cli
description: >-
  Operate Agent Sync through its CLI. Use when asked to initialize or sync an
  Agent Sync profile, remove shared skills or manage exclusions, diagnose
  configuration drift, validate shared instructions, rules or skills, manage
  the standalone watcher, or preview or run a private Git backup. Ask the
  user to confirm before removing a shared skill.
---

# Agent Sync CLI

## Choose the engine and profile

- Start with `agent-sync --version` and `agent-sync --help`. If the CLI is
  absent from PATH, use a known checkout or installed engine's `bin/agent-sync`
  on macOS, Linux or WSL. On Windows use `bin/agent-sync.cmd` or
  `bin/agent-sync.ps1` with Git for Windows installed. Use the full engine
  directory so the entry point can find its scripts and templates.
- The CLI defaults to `~/.agent-config`. Use `--agents-dir <path>` for a
  custom profile and `--home <path>` for a separate agent home. Pass the same
  paths to `init`, `sync`, `doctor`, `watch`, and `backup` as needed.
  Verify the path when using a profile selected in the desktop app. The CLI
  does not look up the desktop's active profile. Quote paths with spaces.
- Use the CLI for profile files and engine operations. Desktop profile
  selection, the difference view, ZIP import/export and recurring backup
  schedules require the desktop app.

## Inspect and validate

- Run `agent-sync doctor --agents-dir "$profile"` for a health summary. Read
  its failures and warnings alongside the exit code. For an individual link
  or disabled skill, also check the resolved target or agent settings. A
  passing doctor report does not establish that an agent loaded the asset.
- Run `agent-sync check "$profile"` for budgets and rule schemas,
  `agent-sync check-skills "$profile/skills"` for skill format and scripts,
  and `agent-sync check-links "$profile/global/instructions.md" "$profile/skills"`
  for local Markdown links. For a full profile link check, also include
  `global/claude/instructions.md`, `experience/` and `agents/` when present.
  Supply existing paths and check the number of items reported. Missing paths
  can produce only a warning.
- Use `agent-sync audit-skips "$repo"` to inspect newly added test skip and
  focus markers. Add `--staged` for the index or `--base <ref>` for a branch
  comparison. `agent-sync classify 'git status'` classifies a shell command
  without executing it. The classification is heuristic.

## Initialize and synchronize

- Use `agent-sync init --template standard --agents-dir "$profile"` to fill
  in missing files, or select `minimal` for a lean profile. Use `--force`
  only with approval to overwrite existing files.
- Run `agent-sync sync -v --agents-dir "$profile"` to apply changes. Limit
  the operation with `--only links`, `--only rules`, or `--only agents`
  when applicable. This limits the phase across targets. Sync has no dry-run.
  CLI `sync`, `backup`, and `skill remove` coordinate through the shared
  `.generated/sync.lock` with desktop sync and OS watchers; retry after any
  active operation finishes. Run doctor afterward and verify the requested paths.
- Edit skill exclusions in the profile's `skills/skills-exclude.md` using its
  existing target headings and list format, then run `sync --only links`.
  For a skill installed directly in an agent's folder, keep it there unless
  the user requests adoption. `sync --adopt` can move local skills or
  import local rules across targets in the selected phase. Confirm the scope
  before invoking it for a specific item.

## Manage shared skills

- For user-led creation or editing, use the desktop Skills page's
  **新增技能** or **用智能体修改** action. The desktop opens the selected
  agent in a terminal for the user to describe and review the changes.
- Before deleting a shared skill, name the skill and profile and warn that
  syncing will remove that shared skill from every agent it was synced to.
  Ask the user to confirm, using the interactive question tool when available.
  Wait for explicit confirmation before calling
  `agent-sync skill remove <name> --agents-dir "$profile"` with the directory
  name. The command prints the recoverable backup path beside the profile.
  With the name free, restore by moving the backup directory into
  `"$profile/skills/"`. Run `agent-sync sync` with the same profile after
  removing or restoring a skill to reconcile managed links.

## Watch and back up

- Use `agent-sync watch status` for the standalone watcher. Always specify
  the watch action because bare `watch` defaults to installation. On macOS
  and Linux, use `watch install` or `watch uninstall` only for a requested
  change to the OS watcher. `--no-load` can write the configuration for
  inspection without starting the service. Use the desktop file listener
  for automatic sync in desktop mode and on Windows.
- Use `agent-sync backup --dry-run --agents-dir "$profile"` to preview a
  Git backup. It requires a Git profile with an `origin`, runs validation,
  and reports changes using local Git state without fetching or syncing.
- Before a real backup, verify the profile, branch, private `origin` and
  pending paths. Get authorization before starting the command because it
  normally syncs before its interactive prompt. After authorization use
  `agent-sync backup --yes --agents-dir "$profile"` for non-interactive
  execution. Use `-m "<message>"` for a custom commit message and `--no-sync`
  to skip the preparatory sync. Retain validation. Backup stages all changes
  and can leave a local commit after a rejected push. On failure, check local
  and remote state before retrying and report whether the push succeeded.
