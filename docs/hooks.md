# Lifecycle Hooks & Validators

`hooks/agents-md-hook.sh` and `hooks/opencode-plugin.js` provide shared deterministic guardrails across all 5 agents:

## CLI Validators

- `agent-sync check [path ...]`: Enforces the 3D instruction budget on always-loaded files (`<= 200` lines, `<= 12,288` bytes, `<= 300` chars/line) and validates YAML frontmatter on `rules/*.md` (`<= 24,000` bytes).
- `agent-sync check-skills [path ...]`: Validates `SKILL.md` frontmatter (`name` matching directory `^[a-z0-9-]+$`, trigger-based `description`) and syntax-checks `.sh` / `.js` helper scripts.
- `agent-sync check-links [path ...]`: Verifies relative Markdown links point to existing files.
- `agent-sync audit-skips [repo-dir]`: Flags newly added test skip/focus markers (`.skip`, `.only`, `#[ignore]`, `pytest.skip`, etc.) in git diffs.

## Runtime Hook Events

- **`pre-tool-use`**:
  - Denies test commands piped into `tail`, `head`, or `grep` without `set -o pipefail` (prevents masked test failures).
  - Prompts confirmation (`ask` / `force_ask`) on irreversible or ship commands (`git commit`, `git push`, `git reset --hard`, `rm -rf`, `DROP TABLE`, etc.).
- **`post-tool-use`**:
  - Silently triggers `lib/sync.sh --triggered` when canonical or agent-side rules/skills/agents change.
  - Tracks consecutive `run_command` failure streaks (`failstreak`).
- **`pre-invocation` / `session-start` (AGY)**:
  - Injects experience index pointers when `experience/INDEX.md` (or repo `.agents/memory/INDEX.md`) is populated.
  - Emits a one-shot circuit-breaker reminder after 3 consecutive `run_command` failures (`AGENTS_HOOK_DISABLE_NUDGE=1` disables nudges).
- **`stop`**:
  - Checks recently edited instruction/rule files against the 3D budget and flags newly added test skip markers (`AGENTS_HOOK_DISABLE_STOP_GATE=1` disables).
