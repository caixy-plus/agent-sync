# Architecture

`agent-sync` separates the cross-platform **engine** (`TOOL_DIR`) from the user's **config data** (`AGENTS_DIR`, defaulting to `~/.agent-config`).

## Sync Phases

1. **Links & Skills (`--only links`)**:
   - Links `global/instructions.md` (and Claude thin wrapper `global/claude/instructions.md`) to all 5 agents.
   - Populates `~/.agents/skills/<name>` with per-skill symlinks (never symlinks the parent directory, preserving third-party skills unless `--adopt` is passed).
   - Mirrors per-skill links to `~/.claude/skills/` and `~/.gemini/config/skills/`, filtered by `skills/skills-exclude.md`.
   - Applies target-specific hiding for native `~/.agents/skills/` readers:
     - **AGY**: manages a top-level `"exclude"` list in `~/.gemini/config/skills.json` when `## agy` / `## all` excludes exist (leaving user-authored `skills.json` untouched).
     - **Codex**: manages `[[skills.config]]` `enabled = false` blocks in `~/.codex/config.toml` between managed markers.
   - On Windows without Developer Mode, `lib/platform.sh` falls back from NTFS symlinks to NTFS directory junctions (`mklink /J`) and file hardlinks/copies.

2. **Bidirectional Rules (`--only rules`)**:
   - Converts `rules/*.md` between canonical format (`trigger`, `description`, `paths`), AGY/Claude `.md`, and Cursor `.mdc` (`globs`, `alwaysApply`) with SHA-256 drift detection.
   - Renders `.generated/AGENTS.consolidated.md` for Codex and OpenCode (`always_on` rules inlined; conditional rules indexed).

3. **Custom Subagents (`--only agents`)**:
   - Converts `agents/*.md` (`tools: [read, shell, web, edit]`) into AGY plugin manifests (`~/.gemini/config/plugins/agent-config-subagents/agents/*.md`) and Claude Code subagents (`~/.claude/agents/*.md`).

4. **Lifecycle Hooks (`--only hooks`)**:
   - Losslessly merges `PreToolUse`, `PostToolUse`, `SessionStart`, `PreInvocation`, and `Stop` hooks into AGY, Claude Code, Codex, and Cursor configs (preserving user settings), and links `hooks/opencode-plugin.js` for OpenCode.
   - All registered hooks invoke `$TOOL_DIR/hooks/agents-md-hook.sh`.
