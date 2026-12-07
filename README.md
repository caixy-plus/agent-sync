# agent-sync

[English](README.md) · [简体中文](README.zh-CN.md)

Single-source-of-truth CLI and guardrail engine for syncing global instructions,
modular rules, skills and custom subagents across
**Antigravity (AGY)**, **Claude Code**, **Codex**, **Cursor**, **OpenCode**, and
**MiniMax Code (MCode)** on **macOS**, **Linux**, **WSL2**, and **Windows** — with
**zero Python, Node.js, or `jq` dependencies** for core shell sync.

A native macOS, Windows, and Linux app provides a dashboard, profile switching, and backups. [Desktop setup and verification](desktop/README.md)

## Architecture: Engine vs. Personal Config

`agent-sync` cleanly separates the **tool engine** from **your personal config data**:

```text
agent-sync (installed to ~/.local/share/agent-sync)
  ├── bin/agent-sync       Unified CLI (init / sync / watch / check / doctor / backup)
  ├── lib/                 Cross-platform sync, init, doctor, backup
  └── templates/           Starter kits: minimal | standard
          │
          ▼  (init copies starter once; sync links & renders)
~/.agent-config/ (your private data — optional private git repo)
  ├── global/instructions.md
  ├── rules/*.md
  ├── skills/<name>/SKILL.md  (+ skills-exclude.md)
  ├── agents/*.md
  └── experience/
```

- **Zero lock-in & safe upgrades**: Upgrading `agent-sync` never conflicts with your personal rules or skills.
- **Keep your backup private**: `agent-sync` never binds any remote repository URL. Bind `~/.agent-config/` to your own private git repo if you want cloud backup.

## Cross-Agent Mapping

| Agent | Global Instructions | Modular Rules | Global Skills | Custom Subagents |
|---|---|---|---|---|---|
| **AGY** | `~/.gemini/config/AGENTS.md` & `~/.gemini/GEMINI.md` | `~/.gemini/config/rules/*.md` | `~/.gemini/config/skills/<name>` + `~/.agents/skills/` (`## agy` hidden via `skills.json`) | `~/.gemini/config/plugins/agent-config-subagents/agents/*.md` |
| **Claude Code** | `~/.claude/CLAUDE.md` (thin `@` import) | `~/.claude/rules/*.md` | `~/.claude/skills/<name>` | `~/.claude/agents/*.md` |
| **Codex** | `~/.codex/AGENTS.md` (consolidated) | Inlined / indexed | Native `~/.agents/skills/` (`## codex` via `config.toml`) | — |
| **Cursor** | `~/.cursor/AGENTS.md` | `~/.cursor/rules/*.mdc` | Native `~/.agents/skills/` | — |
| **OpenCode** | `~/.config/opencode/AGENTS.md` (consolidated) | Inlined / indexed | Native `~/.agents/skills/` | — |
| **MiniMax Code (MCode)** | — (no user-level global instruction file) | — (no modular rules directory) | `~/.minimax/skills/<name>` | `~/.minimax/agents/<name>/agent.md` (create-only) |

> **MiniMax Code (MCode) receives skills and custom agents only.** Global instructions
> and modular rules are deliberately **not** synced to MCode: it has no modular-rules
> directory, and no user-level global instruction file could be verified for it, so
> agent-sync writes nothing into the MCode data directory beyond `skills/` and
> `agents/`. MCode agents are **create-only** — an existing `agents/<name>/` directory
> (including its `x-mavis` metadata) is never modified, replaced, or deleted.

See [docs/architecture.md](docs/architecture.md) and [validator documentation](docs/validation.md) for details.

## Quick Start

### macOS / Linux / WSL2

```bash
git clone https://github.com/caixy-plus/agent-sync.git ~/.local/share/agent-sync
bash ~/.local/share/agent-sync/install.sh
export PATH="$HOME/.local/bin:$PATH"   # add to ~/.zshrc or ~/.bashrc

# 1. Scaffold ~/.agent-config/ (choose `minimal` or `standard`)
agent-sync init --template standard

# 2. Sync to all agents & verify health
agent-sync sync --verbose
agent-sync doctor

# 3. (Optional) Enable silent OS file watcher (launchd / systemd)
agent-sync watch install
```

### Windows (PowerShell 5.1+ / Git for Windows)

```powershell
git clone https://github.com/caixy-plus/agent-sync.git "$env:LOCALAPPDATA\agent-sync"
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\agent-sync\install.ps1"
# Add %LOCALAPPDATA%\agent-sync\bin to User PATH, then:
agent-sync init --template standard
agent-sync sync --verbose
```

## CLI Reference

| Command | Description |
|---|---|
| `agent-sync init [--template minimal\|standard] [--git] [--force]` | Scaffold `~/.agent-config/` non-destructively |
| `agent-sync sync [--only all\|links\|rules\|agents] [--adopt] [-v\|-q]` | Sync links, skills, bidirectional rules, and subagents |
| `agent-sync skill remove <name>` | Remove one shared skill and keep a recoverable backup |
| `agent-sync watch <install\|uninstall\|status> [--no-load]` | Manage silent OS file watcher (`launchd` / `systemd`) |
| `agent-sync doctor` | Verify agent links, MCode skills/agents, exclusions and run validators |
| `agent-sync check [path...]` | Check 3D instruction budget (`<=200` lines, `<=12 KB`, `<=300` chars/line) & rule YAML |
| `agent-sync check-skills [path...]` | Validate skill frontmatter (`name`, `description`) and helper scripts |
| `agent-sync check-links [path...]` | Verify local relative Markdown links |
| `agent-sync audit-skips [repo]` | Detect newly added `.skip` / `.only` / `#[ignore]` markers in git diffs |
| `agent-sync backup [--dry-run] [-m "<msg>"] [-y]` | Optional commit & push of `~/.agent-config/` to **your own** git `origin` |

## Agent Skill

On the desktop Skills page, select **新增技能** or **用智能体修改** from a
skill's menu. Choose an installed agent and work with it in the terminal
opened by Agent Sync. To remove a shared skill, choose **删除技能** from
its menu and confirm. The desktop app keeps a recoverable backup and
syncs the profile.

`agent-sync skill remove <name>` prints the backup directory. To restore the
skill when its name is free, move that directory back into the profile's
`skills/` directory. Run `agent-sync sync` after removing or
restoring a skill to reconcile managed links. Pass the same `--agents-dir`
to both commands for a custom profile.

Use [`agent-sync-cli`](templates/standard/skills/agent-sync-cli/SKILL.md) to
give an agent the CLI operating instructions. The standard template includes
this skill in place of `agent-config-ops`. For an existing profile, copy the
`agent-sync-cli` folder into its `skills/` directory and sync with
`agent-sync sync --only links`, using
`--agents-dir` for a custom profile. Update references that explicitly name
`agent-config-ops` in your instructions or workflows. Template initialization
preserves an existing copy of the old skill.

## Starter Templates

- **`minimal`**: Lean cross-agent `global/instructions.md`, `tool-guidance.md` rule, empty `skills-exclude.md`, and empty `experience/` structure. Ideal if you want pure engine + your own rules.
- **`standard`**: Everything in `minimal` plus curated rules (`frontend-ui`, `rust`), 3 read-only subagents (`diff-auditor`, `docs-fact-checker`, `log-triage`), and 14 skills (`setup-agents`, `update-agents`, `code-review`, `requesting-code-review`, `receiving-code-review`, `test-driven-development`, `verification-before-completion`, `diagnosing-bugs`, `writing-plans`, `executing-plans`, `using-git-worktrees`, `finishing-a-development-branch`, `harness-reflect`, `agent-sync-cli`).

## Optional Private Backup

`agent-sync` never stores personal remotes or runs background pushes. To back up your `~/.agent-config/` to a private repository of your own, see [docs/backup-guide.md](docs/backup-guide.md).

## License

[MIT](LICENSE) · Third-party skill attributions in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
