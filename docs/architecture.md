# Architecture

`agent-sync` separates the cross-platform **engine** (`TOOL_DIR`) from the user's **config data** (`AGENTS_DIR`, defaulting to `~/.agent-config`).

## Sync Phases

1. **Links & Skills (`--only links`)**:
   - Links `global/instructions.md` (and Claude thin wrapper `global/claude/instructions.md`) to the 5 instruction targets (AGY, Claude Code, Codex, Cursor, OpenCode). MiniMax Code is deliberately not an instruction target.
   - Populates `~/.agents/skills/<name>` with per-skill symlinks (never symlinks the parent directory, preserving third-party skills unless `--adopt` is passed).
   - Mirrors per-skill links to `~/.claude/skills/` and `~/.gemini/config/skills/`, filtered by `skills/skills-exclude.md`.
   - Mirrors per-skill links to the MiniMax Code shared skills directory `<mcode-data-dir>/skills/<name>` (one link per skill, never the parent directory, so third-party skills in that directory survive), filtered by the `## mcode` section of `skills/skills-exclude.md` (aliases: `mcode`, `minimax`, `minimax-code`, `mavis`). The MCode data directory defaults to `~/.minimax` and is overridable via `MINIMAX_DATA_DIR` (with `MAVIS_DATA_DIR` kept as a compatibility fallback).
   - Applies target-specific hiding for native `~/.agents/skills/` readers:
     - **AGY**: manages a top-level `"exclude"` list in `~/.gemini/config/skills.json` when `## agy` / `## all` excludes exist (leaving user-authored `skills.json` untouched).
     - **Codex**: manages `[[skills.config]]` `enabled = false` blocks in `~/.codex/config.toml` between managed markers.
   - On Windows without Developer Mode, `lib/platform.sh` falls back from NTFS symlinks to NTFS directory junctions (`mklink /J`) and file hardlinks/copies.

2. **Bidirectional Rules (`--only rules`)**:
   - Converts `rules/*.md` between canonical format (`trigger`, `description`, `paths`), AGY/Claude `.md`, and Cursor `.mdc` (`globs`, `alwaysApply`) with SHA-256 drift detection.
   - Renders `.generated/AGENTS.consolidated.md` for Codex and OpenCode (`always_on` rules inlined; conditional rules indexed).
   - **MiniMax Code is an explicit, logged no-op in this phase.** It has no modular-rules directory and no verified user-level global instruction file, so no rules file, instruction link, or consolidated `AGENTS.md` is ever written into the MCode data directory.

3. **Custom Subagents (`--only agents`)**:
   - Converts `agents/*.md` (`tools: [read, shell, web, edit]`) into AGY plugin manifests (`~/.gemini/config/plugins/agent-config-subagents/agents/*.md`) and Claude Code subagents (`~/.claude/agents/*.md`).
   - Renders MiniMax Code custom agents as `<mcode-data-dir>/agents/<name>/agent.md` with MCode-shaped frontmatter (`name`, `description`, `tools` mapped to MCode's lowercase snake_case tool names: `read` → `read`/`grep`/`glob`, `shell` → `bash`, `web` → `web_fetch`/`web_search`, `edit` → `edit`/`write`). No plugin manifest is created for MCode.
   - MCode agents are **create-only**: MCode owns the `agent.md` frontmatter (including `features` and `x-mavis`), so an existing `<mcode-data-dir>/agents/<name>/` directory or its `agent.md` is never modified, replaced, or deleted. It is reported as preserved instead.
