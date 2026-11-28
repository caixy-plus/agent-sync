---
name: setup-agents
description: >-
  Use when initializing a repository's AGENTS.md (plus thin CLAUDE.md wrapper
  and optional .agents/rules/) from scratch, migrating legacy CLAUDE.md or
  .cursorrules into AGENTS.md, or when the user invokes /setup-agents — for
  first-time project bootstrap; use update-agents for ongoing edits.
---

# Setup Agents (Project Bootstrap)

Scan a repository and generate its initial, high-signal `<repo>/AGENTS.md`
paired with a thin `<repo>/CLAUDE.md` wrapper (`@AGENTS.md`) and optional
`.agents/rules/` files.

## Scope Boundary

- **`setup-agents`**: First-time repository scan and initial creation of
  `<repo>/AGENTS.md` (+ thin `<repo>/CLAUDE.md` and optional `.agents/rules/`).
- **[`update-agents`](../update-agents/SKILL.md)**: Incremental rule updates,
  scope routing, deduplication, and pruning once `<repo>/AGENTS.md` exists.
- Never use this skill to overwrite `~/.agent-config/` global payloads.

## Step 1 — Preflight & Existing-File Check

1. Resolve the repository root (`git rev-parse --show-toplevel` or workspace root).
2. Inspect existing agent files: `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`,
   `.cursorrules`, `.cursor/rules/`, `.agents/rules/`, `.agents/skills/`,
   `.claude/skills`, and subtree `AGENTS.md` / `CLAUDE.md` files.
3. **If a non-empty `AGENTS.md` already exists**: stop and ask the user whether
   to switch to [`update-agents`](../update-agents/SKILL.md) for incremental
   edits, restructure in place while preserving existing invariants, or
   regenerate from scratch.
4. **If a fat `CLAUDE.md` or `.cursorrules` exists without `AGENTS.md`**:
   extract generic project guidance into `<repo>/AGENTS.md`. For `CLAUDE.md`,
   reduce it to a thin `@AGENTS.md` wrapper keeping only Claude-specific lines.
   For `.cursorrules`, move any Cursor-specific path rules into `.agents/rules/`
   or `.cursor/rules/`, then confirm with the user before deleting or archiving
   the legacy `.cursorrules` file so Cursor does not load duplicate rules.

## Step 2 — Evidence-Based Codebase Scan (Read-Only)

Inspect actual project files rather than guessing (skip `node_modules/`,
`dist/`, `build/`, `target/`, `.git/`):

1. **Layout & boundaries**: Top-level directories, packages/crates/apps, and
   entrypoints. For monorepos, decide whether root `AGENTS.md` plus
   package-level subtree `AGENTS.md` files are warranted.
2. **Commands**: Build, dev, test, lint, format, and typecheck commands from
   manifests (`package.json`, `Cargo.toml`, `pyproject.toml`, `go.mod`,
   `Makefile`, `justfile`, `.github/workflows/*`).
3. **Architecture & contracts**: Core modules, data flow, public APIs/schemas,
   and protected invariant/security/policy test suites.
4. **Repo conventions & gotchas**: `README.md`, `CONTRIBUTING.md`, linter/format
   configs, git hooks, and `git log -n 15 --oneline`.

## Step 3 — Draft Lean `<repo>/AGENTS.md` & Thin `<repo>/CLAUDE.md`

- **Signal only, zero global duplication**: Omit generic rules already in
  `~/.agent-config/global/instructions.md` (git discipline, generic TDD,
  clean-code platitudes).
- **Behavior invariants over volatile symbols**: Point to enforcing tests or
  spec docs instead of internal helper names or exhaustive file trees that rot.
- **Verified commands only**: Every command must come from an inspected manifest,
  script, or CI workflow; flag any command not actually executed in the handoff.
- **Enforce the 3D instruction budget**: Keep `<repo>/AGENTS.md` strictly
  `<= 200` lines, `<= 12 KB` (`12,288` bytes), and `<= 300` chars/line (aim for
  60–140 lines). Move lengthy domain specs or path-scoped rules to
  `.agents/rules/<topic>.md` (with YAML frontmatter: `trigger`, `description`,
  and `paths` for `glob`) or `docs/` and link them.
- **Recommended outline** (omit sections that do not apply):
  - Overview & Tech Stack
  - Layout & Module Boundaries
  - Verified Commands (build, test, lint/typecheck)
  - Core Architecture & Invariants
  - Protected Tests & High-Risk Areas
  - Repo-Specific Gotchas
  - Modular / Subtree Rule Pointers
- **Claude Code parity & hygiene**:
  - Write `<repo>/CLAUDE.md` as `@AGENTS.md` (plus only Claude-specific lines).
  - Do not create empty `.agents/rules/` or `.agents/skills/` directories unless
    needed; if `.agents/skills/` exists in a Claude-used repo, symlink
    `.claude/skills -> ../.agents/skills`.
  - Never include real secrets or local absolute paths; note gitignored
    `CLAUDE.local.md` for machine-local overrides.

## Step 4 — Validate & Hand Off

1. Run the shared validators on the target repository (directory mode only checks
   root-level files and `rules/`, so pass any monorepo subtree files explicitly):
   ```bash
   agent-sync check <repo-root> [<subtree-AGENTS-or-CLAUDE.md> ...]
   agent-sync check-links <created-or-edited-md-files>
   ```
2. Fix every reported budget, schema, or link violation before finishing.
3. Summarize created/updated files with line and byte counts, any migrated
   legacy rules, and any commands that were not executed. Leave changes
   uncommitted unless explicitly asked, and point future incremental updates to
   [`update-agents`](../update-agents/SKILL.md).
