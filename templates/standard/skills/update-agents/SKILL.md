---
name: update-agents
description: >-
  Use when updating, splitting, or auditing existing agent instructions
  (AGENTS.md, CLAUDE.md, GEMINI.md) or adding/editing modular rules/, after
  post-mortems on repeated agent mistakes, or when persisting a durable user
  preference (/update-agents); use setup-agents for first-time project bootstrap.
---

# Update Agents (`AGENTS.md` & Modular Rules)

Standardized workflow for evolving agent instructions across global (`~/.agent-config/`) and project repositories without bloating always-loaded context or duplicating rules. When bootstrapping a repository's first `AGENTS.md` and thin `CLAUDE.md` from scratch, use [`setup-agents`](../setup-agents/SKILL.md) instead.

## 1. Scope Routing (Place Each Rule at the Narrowest Scope)

Decide where the new or updated constraint belongs **before** editing any file:

| Kind of Knowledge | Canonical Location | Notes |
|---|---|---|
| Universal, cross-repo iron rules | `~/.agent-config/global/instructions.md` | Always loaded in every session; keep minimal and agent-agnostic (never put global rules in repo root `AGENTS.md`) |
| Cross-repo rules scoped to file types or domains | `~/.agent-config/rules/<topic>.md` | Must include YAML frontmatter (`trigger`, `description`, `paths` for `glob`) |
| Reusable multi-step workflow / runbook | `~/.agent-config/skills/<name>/SKILL.md` or `.agents/skills/<name>/SKILL.md` | Use lowercase hyphenated `[a-z0-9-]+` names (no dots `.`) |
| Verified cross-task lesson (with evidence) | `~/.agent-config/experience/INDEX.md` (universal) or `<repo>/.agents/memory/` (project) | Distill via [`harness-reflect`](../harness-reflect/SKILL.md) before promoting to always-loaded rules |
| Single-project architecture, commands, invariants | `<repo>/AGENTS.md` | If Claude Code is used, pair with a thin `<repo>/CLAUDE.md` importing `@AGENTS.md` |
| Single-project domain details / long specs | `<repo>/.agents/rules/<topic>.md` or `<repo>/docs/<spec>.md` | Leave only a 1–2 line invariant + link + enforcing test path in `<repo>/AGENTS.md` |
| Mechanical enforcement (must never be skipped) | Local Git Hook / CI check / agent lifecycle hook | Rules guide judgment; hooks enforce invariants deterministically |

**Single-agent overlays** (e.g., `~/.agent-config/global/claude/instructions.md`, `~/.agent-config/skills/skills-exclude.md`, or thin project `CLAUDE.md`) hold **only** tool-specific syntax or overrides — never duplicate generic guidance there.

## 2. Authoring Standards

1. **Read first; merge and deduplicate**:
   - Always read the target `AGENTS.md`, sibling `CLAUDE.md`, and relevant `rules/*.md` before editing.
   - Integrate into the closest existing section and consolidate overlapping bullets — never blindly append duplicate paragraphs at the bottom.
2. **State behavior invariants, not volatile symbols**:
   - Describe required behaviors/invariants and point to the enforcing test suite or spec doc (e.g., `test/policy-invariants.test.ts`, `docs/permission-model.md`).
   - Avoid pinning internal function, helper, or constant names that routine refactors will break.
3. **Prune stale statements honestly**:
   - When cleaning up outdated claims (e.g., removed providers or old architecture), search the target files first and report exactly what was searched. Never claim an exhaustive sweep unless verified.
4. **Enforce the 3D instruction budget on always-loaded files**:
   - `< 200` lines **AND** `< 12 KB` (`12,288` bytes) **AND** no single line `> 300` characters.
   - Never stuff multi-sentence paragraphs onto one unwrapped line to game the line count. When approaching budget, move details to `rules/` or `docs/` and keep a short pointer in `AGENTS.md`.
5. **Maintain Claude Code parity on projects**:
   - When creating or updating `<repo>/AGENTS.md`, check whether `<repo>/CLAUDE.md` exists:
     - If missing in a repo used with Claude Code, create a thin `CLAUDE.md` containing `@AGENTS.md` plus any Claude-only notes.
     - If an existing `CLAUDE.md` is fat and duplicates generic guidance, propose splitting generic rules into `AGENTS.md` and reducing `CLAUDE.md` to a thin `@AGENTS.md` wrapper.
6. **Protect invariant tests & pair with mechanical guardrails**:
   - If the update follows a regression where assertions were weakened or tests were silenced (`.skip`/`.only`/`#[ignore]`), mark the enforcing test suite as protected in `<repo>/AGENTS.md` and evaluate adding a Git/CI hook check (`audit-skips` / protected-file diff gate).
7. **Keep private overrides & public hygiene separate**:
   - Keep machine-local personal instructions in gitignored `CLAUDE.local.md`; never put real credentials, local absolute user paths, or private project names in public `AGENTS.md` files.

## 3. Automated Budget, Link & Schema Audit

Immediately after editing any instruction or rule file, run the shared validator:

```bash
# Audit specific edited files or a project root:
agent-sync check <path-or-dir>...
agent-sync check-links <path-or-dir>...

# Example — audit global config data:
agent-sync check ~/.agent-config
```

The checker verifies:
- Always-loaded files (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, plus `~/.agent-config/global/instructions.md` and `~/.agent-config/global/claude/instructions.md`): `<= 200` lines, `<= 12,288` bytes (12 KB), and every line `<= 300` characters.
- Modular rules (`rules/*.md`): valid YAML frontmatter, recognized `trigger` (`always_on | glob | model_decision | manual`), non-empty `paths`/`globs` for `glob`, non-empty `description` for `model_decision`, and size `<= 24,000` bytes.
- Local relative Markdown links (`check-links`): every `[label](relative/path)` points to an existing file (excluding code fences, URLs, anchors, and `<placeholder>` examples).

Fix every reported violation before finishing (the `Stop` lifecycle hook will also block turn completion if edited instruction files fail these checks).

## 4. Sync & Backup (`~/.agent-config/` Edits)

- Edits sync silently via `PostToolUse` hooks (and optional `agent-sync watch` listener).
- For manual sync, skill adoption or exclusions, watcher control, diagnostics, or optional private git backup (`agent-sync backup`), use [`agent-config-ops`](../agent-config-ops/SKILL.md).
