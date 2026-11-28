---
name: harness-reflect
description: >-
  Use when reflecting on a failed, slow, or corrected session transcript,
  diagnosing recurring agent mistakes across Invariant vs Domain scopes,
  routing fixes to the lowest-cost harness component, recording verified lessons
  in experience/, or running lightweight A/B harness comparisons.
---

# Harness Reflect (Evidence-Driven Evolution)

Turns failed, slow, or user-corrected execution trajectories into targeted, lowest-cost harness upgrades without bloating always-loaded context.

## 1. Scan the Trajectory

When a `transcript.jsonl` is available (from AGY's conversation log or a subagent run), run [scan-transcript.sh](./scripts/scan-transcript.sh) first to surface quantitative hotspots instead of skimming raw JSONL manually:

```bash
bash ~/.agent-config/skills/harness-reflect/scripts/scan-transcript.sh /path/to/transcript.jsonl
```

Look specifically for:
- **Consecutive error clusters (`>= 2`)**: blind tool retries or missing tool guidance.
- **Long no-edit stretches**: exploration drift without convergence.
- **User corrections**: places where expectations or constraints were missed.

## 2. Mandatory Dual-Scope Diagnosis (Scoping)

Before proposing any edit, explicitly split every root cause into two scopes:
1. **Invariant Scope**: Cross-domain workflow, tool-routing, context-budget, or verification defect (belongs in shared `~/.agent-config/`).
2. **Domain Scope**: Repository-, stack-, or business-specific fact/quirk (belongs in `<repo>/AGENTS.md`, `<repo>/.agents/rules/`, or `<repo>/.agents/memory/` — **never** pollute global `instructions.md` with domain one-offs).

## 3. Lowest-Cost Component Routing

Route each diagnosed fix to the narrowest, lowest-cost component that prevents recurrence:

| Diagnosis | Target Component | Promotion & Guardrail Rule |
|---|---|---|
| Tool error, wrong tool choice, retry loop | `~/.agent-config/rules/tool-guidance.md` | State 1 bounded fallback + explicit stop condition. |
| Repeated mechanical extraction, diffing, or checks | `skills/<name>/scripts/` | Deterministic pure-Bash/POSIX script; link from `SKILL.md`. |
| Missing multi-step SOP for a recurring task | `skills/<name>/SKILL.md` | Keep concise; include clear `Use when...` trigger in `description`. |
| Reusable cross-session lesson with proof | `~/.agent-config/experience/INDEX.md` + `entries/` (or `<repo>/.agents/memory/`) | Require failure evidence, before/after metric, and retirement trigger; keep universal lessons sanitized. |
| Deterministic safety or format invariant ignored in prose | `agent-sync` hook guard (`hooks/agents-md-hook.sh`) | **Hard gate**: promote to a blocking Hook/Middleware **only** after `>= 2` separate session trajectories show clear prose was ignored, and keep a bypass/env guard against over-tightening. |

For edits to `AGENTS.md`, `global/instructions.md`, or `rules/*.md`, follow [`update-agents`](../update-agents/SKILL.md) (3D budget, deduplication, and `check`/`check-links` validation).

## 4. Lightweight Propose–Probe–Compose A/B Check (High-Impact Changes)

When evaluating a major new rule, skill, or hook change on a high-value task:
1. Run baseline vs. candidate harness on the same prompt in isolated branches (`invoke_subagent(..., Workspace="branch")` or `run_workflow`).
2. Compare both `transcript.jsonl` files quantitatively:
   ```bash
   bash ~/.agent-config/skills/harness-reflect/scripts/scan-transcript.sh --compare baseline.jsonl candidate.jsonl
   ```
3. Merge the candidate change only when it reduces error steps/clusters or improves output correctness without introducing regressions or excessive token/step overhead.
