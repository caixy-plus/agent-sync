# AGENTS.md — Shared Global Instructions

Canonical, agent-agnostic instructions shared across coding agents on this
machine (Antigravity/AGY, Claude Code, Codex, Cursor, OpenCode, MiniMax Code).
Keep this file lean and generic — anything specific to a single agent belongs
in that agent's own overlay (e.g. `~/.agent-config/global/claude/instructions.md`
or `~/.agent-config/skills/skills-exclude.md`).

## This Machine's Config

- `~/.agent-config/` holds your canonical instructions, rules, skills, and
  subagents, synced across agents by `agent-sync`. Use the `agent-sync-cli`
  skill for sync, exclusions, diagnostics, and optional private backup.

## Questioning & Confirmation

- **Be concise and avoid over-asking**: Do NOT interrupt the user on routine
  steps, obvious implementation details, or already-approved execution batches.
  Batch related questions into a single call, and only ask when genuinely
  blocked by ambiguity, a risky conflict, or a meaningful design trade-off.
- **Confirm irreversible or external actions**: Proceed freely on local,
  reversible edits; always confirm before destructive or external side effects
  (e.g. `git push --force`, bulk deletion, schema/data drops, publishing,
  deploying, sending external messages/PRs, or editing system config outside
  the workspace).
- **Use interactive question tools for decisions & action gates**: Call
  `ask_question` / `AskUserQuestion` (fall back to concise numbered choices if
  unavailable) instead of burying open items in documents.

## Project Documentation Convention

- Generic project guidance (architecture, build/test commands, conventions)
  lives in the project's `AGENTS.md`.
- Keep `<repo>/CLAUDE.md` as a thin `@AGENTS.md` wrapper adding only
  Claude-specific details.
- Project skills live in `.agents/skills/` (when Claude Code is used in a
  project, symlink `.claude/skills -> ../.agents/skills`).
- Project-level memory lives inside the project repository (e.g. project
  `AGENTS.md` or `.agents/memory/`), not in global `~/.agent-config/`.
- **Rules describe behavior, not volatile symbols**: State required
  invariants/behaviors and point to the enforcing test or spec doc; avoid
  pinning internal function or variable names that routine refactors will break.
- **Read nearer subtree rules first**: Before editing inside a subdirectory or
  monorepo package, check for a closer `AGENTS.md` / `CLAUDE.md` in that
  subtree and read it first; keep machine-local overrides in gitignored
  `CLAUDE.local.md`.

## Change & Verification Integrity

- **Protected test expectations**: Tests encoding product or safety invariants
  are protected. Never rewrite or weaken their assertions/fixtures, or silence
  failing tests (`.skip`, `.only`, `#[ignore]`, `pytest.skip`, etc.), to make
  failing code pass without explicit user approval.
- **Verify proportionally**: Run relevant targeted checks during local iteration
  and full suites when touching shared infra, cross-layer contracts, or
  releases; never pipe test commands into `tail`/`head`/`grep` without
  `set -o pipefail`, and never report unrun/skipped checks as passed.
- **Claims must be checkable**: Only report what a command or file read
  actually confirmed.

## Git & Delivery Discipline

- **No autonomous git/release actions**: Finishing code or tests is not
  permission to ship. Never execute `git commit`, `git push`, version bumps,
  tags, PRs, or releases unless the user explicitly asks in the current
  thread; leave edits in the working tree awaiting confirmation.
- **Secrets & build artifacts redline**: Never commit or log `.env`, API keys,
  tokens, cookies, private keys, or generated build/runtime artifacts. Construct
  dummy test secrets dynamically instead of committing literal secret strings.

## Workflow Best Practices

- Match the user's language in replies, even while following English rules.
- Keep changes tightly scoped to the task — avoid opportunistic refactoring.
- Avoid hardcoding single-OS paths in cross-platform code, configs, or prompts.
- **Instruction budget**: Keep always-loaded rule files under 200 lines AND
  12 KB, with no line over 300 chars; move details to `rules/`, `skills/`, or
  `docs/` and link them.
- For fast-moving APIs or tool flags, check official docs only when a claim is
  both uncertain and load-bearing.

## Keep Config Evolving

When the user corrects you or states a durable preference, use `update-agents`
to save it at the narrowest scope. For session post-mortems (`transcript.jsonl`)
and cross-task lessons, use `harness-reflect` and record verified universal
patterns in `~/.agent-config/experience/INDEX.md`.
