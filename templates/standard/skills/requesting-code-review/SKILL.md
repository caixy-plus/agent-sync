---
name: requesting-code-review
description: Use when you have finished a task, major feature, or complex bugfix, or are about to merge, and need an independent review of your own changes from a fresh reviewer instead of reviewing them yourself.
---

<!-- Adapted from obra/superpowers v7.0.2 (MIT) -->

# Requesting Code Review

Hand your changes to a fresh reviewer to catch issues before they cascade. The
reviewer gets precisely crafted context — never your session's history — so it
judges the work product, not your reasoning about it.

**Core principle:** Review early, review often, and never be your own only reviewer.

## When to Request Review

**Mandatory:**
- After completing a major feature or a complex/high-risk bugfix
- Before merging to main
- The final whole-change review in [`executing-plans`](../executing-plans/SKILL.md)

**Optional but valuable:**
- When stuck (fresh perspective)
- Before refactoring (baseline check)

Trivial edits (typo, doc wording, one-line config) may skip review; say so in your report.

## How to Request

**1. Pin the exact scope:**
```bash
# Committed work
BASE_SHA=$(git merge-base origin/main HEAD)   # or HEAD~1 for a single task
HEAD_SHA=$(git rev-parse HEAD)
# Uncommitted work: scope is `git diff` plus the untracked files in `git status --short`
```

**2. Gather the context the reviewer needs** (and nothing more):
- What was implemented (2–3 lines)
- Requirements, plan, or spec — prefer file paths over paraphrase
- Known deviations or rulings you made, or "none"
- Risky areas you want extra scrutiny on, or "none"

**3. Dispatch a fresh reviewer:**

| Harness | How |
|---|---|
| Antigravity | `invoke_subagent` with the read-only `diff-auditor` subagent |
| Claude Code | `Agent` tool (`subagent_type="diff-auditor"` from `~/.claude/agents/`) |
| No subagent tool | Do a separate self-pass: re-read the spec first, then the diff, following [`code-review`](../code-review/SKILL.md); label the result `self-review (no subagent)` |

Prompt template:
```
Review these changes as an independent, read-only reviewer. Follow the
code-review protocol at ~/.agent-config/skills/code-review/SKILL.md end to
end, including Strengths, the Declined-to-judge list, and the verdict format.

## What was implemented
{DESCRIPTION}

## Requirements / plan / spec
{REQUIREMENTS_OR_PATHS}

## Scope
{git diff --stat BASE_SHA..HEAD_SHA and git diff BASE_SHA..HEAD_SHA,
 or: working-tree git diff plus these untracked files: ...}

## Known deviations / rulings
{DEVIATIONS_OR_NONE}

## Focus
{RISKY_AREAS_OR_NONE}

Do the whole review yourself; do not dispatch further subagents.
Never modify the checkout, index, HEAD, or branches.
```

**4. Act on the verdict** with [`receiving-code-review`](../receiving-code-review/SKILL.md):
- Verify every finding against the code before changing anything
- Fix `P0`/`P1` before proceeding; record `P2`/`P3` for later
- Push back with evidence when the reviewer is wrong
- After fixing blocking findings, request a re-review of the full cumulative diff against the original base, not just the fixup

## Common Rationalizations

| Excuse | Reality |
|--------|---------|
| "I'll just review the diff myself instead of dispatching a reviewer" | You share the author's blind spots, and reading the diff inline burns the context you need to keep driving. Let the diff and evaluation live in the reviewer's context; only findings come back. |
| "The reviewer needs my whole session history to understand the change" | Hand it crafted context, never your history. That keeps it on the work product, not your thought process. |
| "It's simple, review is overkill" | Simple changes break callers too. Only truly trivial edits skip review, and you say so. |

## Red Flags

**Never:**
- Skip a mandatory review because "it's simple"
- Ignore `P0`/`P1` findings or proceed with them unfixed
- Report the review as passed when the verdict was `INCOMPLETE`
- Re-review only the latest fixup commit after fixes
