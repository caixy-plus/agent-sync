---
name: agent-config-ops
description: >-
  Use when syncing, backing up, validating, or troubleshooting ~/.agent-config/
  with agent-sync — including adopting or excluding skills, managing the file
  watcher, running doctor checks, or debugging lifecycle hooks.
---

# Agent Config Ops (`~/.agent-config/`)

Operational runbook for managing your personal `~/.agent-config/` across
Antigravity (AGY), Claude Code, Codex, Cursor, and OpenCode using `agent-sync`.

## 1. Scope Boundary

- **`agent-config-ops`**: Operate `agent-sync` tooling (`sync`, `watch`,
  `doctor`, `backup`, skill exclusions/adoption, hook diagnostics).
- **[`setup-agents`](../setup-agents/SKILL.md)**: Scan a project repo and
  generate its initial `AGENTS.md` and thin `CLAUDE.md`.
- **[`update-agents`](../update-agents/SKILL.md)**: Evolve, split, or audit
  `AGENTS.md` and `rules/` content.

## 2. Safety & Confirmation Tiers

- **Read-only / safe (run freely)**:
  `agent-sync doctor`, `agent-sync watch status`, `agent-sync backup --dry-run`,
  `agent-sync check|check-skills|check-links|audit-skips|classify`.
- **Local reversible state changes (run when requested)**:
  `agent-sync sync [--only all|links|rules|hooks|agents] [-q|-v]`,
  `agent-sync watch install`, editing `~/.agent-config/skills/skills-exclude.md`.
- **Destructive or external side effects (preview & confirm first)**:
  - `agent-sync backup` (without `--dry-run`): commits and pushes to your own
    `origin` remote; run `--dry-run` first unless the user explicitly asked to push.
  - `agent-sync sync --adopt`: moves real third-party skill directories into
    `~/.agent-config/skills/` and replaces them with links; confirm first.
  - `agent-sync watch uninstall`: disables the background file watcher.

## 3. Workflows

### Sync Links, Rules, Skills & File Watcher

- Full or targeted sync:
  ```bash
  agent-sync sync [--only all|links|rules|hooks|agents] [-q|-v]
  ```
- Exclude a skill per agent (`## agy`, `## claude`, `## codex`, `## public`, `## all`):
  append ``- `<skill-name>` — <reason>`` in
  `~/.agent-config/skills/skills-exclude.md`, then run:
  ```bash
  agent-sync sync --only links -v
  ```
- Silent OS file watcher:
  ```bash
  agent-sync watch status|install|uninstall
  ```

### Optional Private Git Backup

- Preview pending changes, then commit and push to your own configured `origin`:
  ```bash
  agent-sync backup --dry-run
  agent-sync backup -y -m "<Conventional Commit message>"
  ```

### Health Check & Validation

```bash
agent-sync doctor
agent-sync check ~/.agent-config
agent-sync check-skills ~/.agent-config/skills
agent-sync check-links ~/.agent-config/global/instructions.md \
  ~/.agent-config/global/claude/instructions.md ~/.agent-config/skills \
  ~/.agent-config/experience ~/.agent-config/agents
```
