# AGENTS.md — Shared Global Instructions

Canonical, agent-agnostic instructions shared across coding agents on this
machine (Antigravity/AGY, Claude Code, Codex, Cursor, OpenCode, MiniMax Code).
Keep this file lean and generic — put tool-specific overrides in agent overlays
(e.g. `~/.agent-config/global/claude/instructions.md` or
`~/.agent-config/skills/skills-exclude.md`).

## Questioning & Confirmation

- **Be concise and avoid over-asking**: Proceed on routine steps, obvious
  implementation details, and already-approved batches. Only ask when blocked by
  ambiguity, a conflict, or a meaningful trade-off.
- **Confirm irreversible or external actions**: Confirm before destructive or
  external side effects (`git push --force`, `git reset --hard`, bulk deletes,
  schema/data drops, publishing, deploying, or sending external PRs/messages).
- **Use interactive question tools for decisions**: Use `ask_question` /
  `AskUserQuestion` (or concise numbered options) for design trade-offs and
  action gates instead of burying questions in prose.

## Project Documentation Convention

- Generic project guidance belongs in `<repo>/AGENTS.md`.
- Keep `<repo>/CLAUDE.md` as a thin `@AGENTS.md` wrapper adding only
  Claude-specific details.
- Project skills live in `.agents/skills/` (when Claude Code is used, symlink
  `.claude/skills -> ../.agents/skills`).
- **Rules describe behavior, not volatile symbols**: State invariants and point
  to enforcing tests or spec docs rather than internal helper names.
- **Read nearer subtree rules first**: Check closer `AGENTS.md` / `CLAUDE.md`
  files before editing inside a subdirectory or monorepo package.

## Change & Verification Integrity

- **Protected test expectations**: Never weaken assertions/fixtures or silence
  failing tests (`.skip`, `.only`, `#[ignore]`, `pytest.skip`) to make failing
  code pass without explicit user approval.
- **Verify proportionally**: Run relevant targeted checks during iteration and
  full suites before finishing; never pipe test output into `tail`/`head`/`grep`
  without `set -o pipefail`, and never report unrun checks as passed.
- **Claims must be checkable**: Only report file paths, symbols, behavior, and
  command results directly observed in this session.

## Git & Delivery Discipline

- **No autonomous git/release actions**: Never run `git commit`, `git push`,
  version bumps, tags, PRs, or releases unless explicitly asked in the current
  thread; leave edits in the working tree awaiting confirmation.
- **Secrets & build artifacts redline**: Never commit or log `.env`, API keys,
  tokens, cookies, private keys, or generated build/runtime artifacts.

## Instruction Budget

- Keep always-loaded instruction files under 200 lines AND 12 KB, with no line
  over 300 chars; move detailed specs to `rules/`, `skills/`, or `docs/`.
