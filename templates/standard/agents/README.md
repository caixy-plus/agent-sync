# Subagents (`~/.agent-config/agents/`)

Canonical single source of truth for read-only / specialized subagents synced across **Antigravity (AGY)**, **Claude Code**, and **MiniMax Code (MCode, create-only)**.

## Canonical Schema

```markdown
---
name: diff-auditor
description: Read-only code review and test-integrity auditor
tools: [read, shell]
---
System prompt body...
```

- **`name`**: Lowercase hyphenated `[a-z0-9-]+`, matching the filename stem. Never reuse AGY built-in names (`self`, `browser`, `research`, `deepagent`, `review-agent`).
- **`description`**: Concise when-to-invoke summary.
- **`tools`**: Canonical abstract capability list (`read`, `shell`, `web`, `edit`), mapped by `agent-sync sync`:
  - **AGY** (`~/.gemini/config/plugins/agent-config-subagents/agents/<name>.md` with `subagent: true`, `mainAgent: false`): `read` → `read_file`; `shell` → `run_command, manage_task`; `web` → `search_web`; `edit` → `edit_file, write_file`.
  - **Claude Code** (`~/.claude/agents/<name>.md`): `read` → `Read, Grep, Glob`; `shell` → `Bash`; `web` → `WebSearch, WebFetch`; `edit` → `Edit, Write, MultiEdit`.
  - **MiniMax Code** (`<data-dir>/agents/<name>/agent.md`, create-only): `read` → `read_file`; `shell` → `bash`; `web` → `web_search`; `edit` → `write_file, edit_file`. Existing MCode agent directories are left untouched so MCode owns their frontmatter.
