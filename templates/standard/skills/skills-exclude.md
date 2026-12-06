# Skill Exclusions (Per-Agent)

> Unified per-agent skill exclusion rules. Canonical skills remain in
> `~/.agent-config/skills/` and are filtered per target when synced.
>
> Group exclusions under `## <target>` headings using `- `<skill-name>` — <reason>`:
> - `## all` — disable a skill everywhere (skip syncing to all targets)
> - `## agy` — skip Antigravity (`~/.gemini/config/skills/` + managed `skills.json` top-level `exclude`)
> - `## claude` — skip Claude Code (`~/.claude/skills/`)
> - `## codex` — skip Codex via managed `[[skills.config]]` entries in `~/.codex/config.toml`
> - `## mcode` — skip MiniMax Code (`~/.minimax/skills/`; aliases `minimax`, `minimax-code`, `mavis`)
> - `## public` — skip shared `~/.agents/skills/` (Codex, Cursor, OpenCode)

## agy

- `writing-plans` — AGY uses native `/plan` and plan artifacts
- `executing-plans` — AGY uses native plan-to-execution handoff

## claude

<!-- - `some-skill-name` — optional reason -->

## codex

<!-- - `some-skill-name` — optional reason -->

## mcode

<!-- - `some-skill-name` — optional reason -->

## public

<!-- - `some-skill-name` — optional reason -->

## all

<!-- - `some-skill-name` — optional reason -->
