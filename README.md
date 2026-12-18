<div align="center">

<h1>Agent Sync</h1>

<p><strong>Single-Source-of-Truth CLI, Guardrails &amp; Desktop App for AI Coding Agents</strong></p>

<p>Sync global instructions, modular rules, skills, and custom subagents across Antigravity, Claude Code, Codex, Cursor, OpenCode, and MiniMax Code — with zero runtime dependencies.</p>

<p>
  <a href="https://github.com/caixy-plus/agent-sync/releases/latest"><img src="https://img.shields.io/github/v/release/caixy-plus/agent-sync?style=flat-square&label=Release&color=blue" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Platforms-macOS%20%7C%20Windows%20%7C%20Linux%20%7C%20WSL2-555555?style=flat-square" alt="Platforms" />
  <img src="https://img.shields.io/badge/Core-Zero--Dep_Shell_%2B_Flutter_Desktop-7c3aed?style=flat-square" alt="Zero-Dep Shell + Flutter Desktop" />
  <a href="LICENSE"><img src="https://img.shields.io/github/license/caixy-plus/agent-sync?style=flat-square&label=License" alt="MIT License" /></a>
</p>

<p>
  <strong>English</strong> ·
  <a href="README.zh-CN.md">简体中文</a>
</p>

<p>
  <a href="#highlights">Highlights</a> ·
  <a href="#download--install">Download</a> ·
  <a href="#quick-start">Quick Start</a> ·
  <a href="#safety--guardrails">Safety &amp; Guardrails</a> ·
  <a href="#for-developers">For Developers</a>
</p>

</div>

---

## Highlights

- **Six-Agent Single Source of Truth** — Write your rules, skills, and subagents once in `~/.agent-config/` and sync seamlessly to **Antigravity (AGY)**, **Claude Code**, **Codex**, **Cursor**, **OpenCode**, and **MiniMax Code (MCode)**.
- **Zero-Dependency Core Engine** — Core sync, link management, OS file watching, and guardrail validators run in pure POSIX Shell / PowerShell with **no Python, Node.js, or `jq` dependencies**.
- **Engine vs. Personal Config Separation** — Keeps the tool engine (`~/.local/share/agent-sync`) strictly separate from your personal `~/.agent-config/` data so upgrading `agent-sync` never conflicts with your customizations.
- **Native Desktop Companion App** — Cross-platform Flutter app for **macOS, Windows, and Linux** offering a status dashboard, profile switching, backup controls, and skill authoring via installed CLI agents (see [desktop guide](desktop/README.md)).
- **Built-in Guardrails & Diagnostics** — Includes `doctor`, `check` (≤200 lines, ≤12 KB, ≤300 chars/line instruction budgets), `check-skills`, `check-links`, and `audit-skips` to prevent instruction bloat or silenced tests.
- **Curated Starter Templates & Recoverable Skill Ops** — Start lean with `minimal` or adopt `standard` (14 engineering skills, 3 read-only subagents, and language rules), with automatic recoverable backups when removing shared skills.

---

## Download & Install

Prebuilt desktop installers for **macOS, Windows, and Linux** are published on [GitHub Releases](https://github.com/caixy-plus/agent-sync/releases):

| Platform | Package | Download |
| :--- | :--- | :--- |
| **macOS** (Apple Silicon) | `.dmg` (`Agent-Sync-macOS-arm64.dmg`) | [Latest Release](https://github.com/caixy-plus/agent-sync/releases/latest) |
| **Windows** (x64) | `.exe` (`Agent-Sync-Windows-x64.exe`) | [Latest Release](https://github.com/caixy-plus/agent-sync/releases/latest) |
| **Linux** (x64) | `.tar.gz` (`Agent-Sync-Linux-x64.tar.gz`) | [Latest Release](https://github.com/caixy-plus/agent-sync/releases/latest) |
| **CLI Only** | `install.sh` / `install.ps1` | [Quick Start](#quick-start) |

---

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

### Windows (`PowerShell 5.1+` / Git for Windows)

```powershell
git clone https://github.com/caixy-plus/agent-sync.git "$env:LOCALAPPDATA\agent-sync"
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\agent-sync\install.ps1"
# Add %LOCALAPPDATA%\agent-sync\bin to User PATH, then:
agent-sync init --template standard
agent-sync sync --verbose
```

> [!TIP]
> On the desktop **Skills** page, open **管理技能** and choose **新增技能** or **用智能体修改** to author skills directly inside an interactive terminal with your preferred agent.

---

## Safety & Guardrails

- **Private-First Backup Model** — `agent-sync` never binds any third-party remote URL or runs background pushes. Bind `~/.agent-config/` to **your own** private repository when ready (see [docs/backup-guide.md](docs/backup-guide.md)).
- **Non-Destructive Sync & MCode Isolation** — Existing standalone `AGENTS.md` files or MCode custom agent metadata are preserved and surfaced in `doctor` diagnostics rather than overwritten silently.
- **Recoverable Skill Removal** — `agent-sync skill remove <name>` (and desktop **删除技能**) retains a recoverable backup folder before updating managed symlinks.
- **Instruction & Test Integrity Checks** — Enforces rule YAML validity, `≤200` lines / `≤12 KB` / `≤300` chars-per-line budgets, valid relative links, and git-diff checks against newly added `.skip` / `.only` / `#[ignore]` markers.

---

## For Developers

Detailed specifications live in [docs/architecture.md](docs/architecture.md), [docs/validation.md](docs/validation.md), and [desktop/README.md](desktop/README.md).

<details>
<summary><b>Architecture: Engine vs. Personal Config</b></summary>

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

</details>

<details>
<summary><b>Cross-Agent Mapping Matrix</b></summary>

| Agent | Global Instructions | Modular Rules | Global Skills | Custom Subagents |
| :--- | :--- | :--- | :--- | :--- |
| **AGY** | `~/.gemini/config/AGENTS.md` & `~/.gemini/GEMINI.md` | `~/.gemini/config/rules/*.md` | `~/.gemini/config/skills/<name>` + `~/.agents/skills/` (`## agy` hidden via `skills.json`) | `~/.gemini/config/plugins/agent-config-subagents/agents/*.md` |
| **Claude Code** | `~/.claude/CLAUDE.md` (thin `@` import) | `~/.claude/rules/*.md` | `~/.claude/skills/<name>` | `~/.claude/agents/*.md` |
| **Codex** | `~/.codex/AGENTS.md` (consolidated) | Inlined / indexed | Native `~/.agents/skills/` (`## codex` via `config.toml`) | — |
| **Cursor** | `~/.cursor/AGENTS.md` | `~/.cursor/rules/*.mdc` | Native `~/.agents/skills/` | — |
| **OpenCode** | `~/.config/opencode/AGENTS.md` (consolidated) | Inlined / indexed | Native `~/.agents/skills/` | — |
| **MiniMax Code (MCode)** | `~/.minimax/AGENTS.md` | — | `~/.minimax/skills/<name>` | `~/.minimax/agents/<name>/agent.md` (create-only) |

</details>

<details>
<summary><b>CLI Reference &amp; Starter Templates</b></summary>

| Command | Description |
| :--- | :--- |
| `agent-sync init [--template minimal\|standard] [--git] [--force]` | Scaffold `~/.agent-config/` non-destructively |
| `agent-sync sync [--only all\|links\|rules\|agents] [--adopt] [-v\|-q]` | Sync links, skills, bidirectional rules, and subagents |
| `agent-sync skill remove <name>` | Remove one shared skill and keep a recoverable backup |
| `agent-sync watch <install\|uninstall\|status> [--no-load]` | Manage silent OS file watcher (`launchd` / `systemd`) |
| `agent-sync doctor` | Verify agent links, MCode skills/agents, exclusions and run validators |
| `agent-sync check [path...]` | Check rule YAML and instruction budgets (≤200 lines, ≤12 KB, ≤300 chars/line) |
| `agent-sync check-skills [path...]` | Validate skill frontmatter (`name`, `description`) and helper scripts |
| `agent-sync check-links [path...]` | Verify local relative Markdown links |
| `agent-sync audit-skips [repo]` | Detect newly added `.skip` / `.only` / `#[ignore]` markers in git diffs |
| `agent-sync backup [--dry-run] [-m "<msg>"] [-y]` | Optional commit & push of `~/.agent-config/` to your own git `origin` |

- **`minimal`**: Lean cross-agent `global/instructions.md`, `tool-guidance.md` rule, empty `skills-exclude.md`, and `experience/` skeleton.
- **`standard`**: Everything in `minimal` plus `frontend-ui` / `rust` rules, 3 read-only subagents (`diff-auditor`, `docs-fact-checker`, `log-triage`), and 14 skills (including [`agent-sync-cli`](templates/standard/skills/agent-sync-cli/SKILL.md)).

</details>

---

## Community & License

- Feedback, bug reports, and ideas: [GitHub Issues](https://github.com/caixy-plus/agent-sync/issues) · [Releases](https://github.com/caixy-plus/agent-sync/releases)
- Pull requests are welcome! Please run `agent-sync check`, `agent-sync check-links`, and the test suite in `tests/` before submitting.

Licensed under the [MIT License](LICENSE) · Third-party skill attributions in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
