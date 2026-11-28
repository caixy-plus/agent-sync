# Cross-Task Experience Library (`~/.agent-config/experience/`)

Evidence-backed, cross-repository lessons distilled from real session transcripts (`harness-reflect`).

## Scope Boundary

- **`~/.agent-config/experience/` (tracked in git)**: Universal, sanitized lessons applicable across repositories (never store credentials, tokens, private repo names, or machine-specific secrets).
- **`<repo>/.agents/memory/` (inside target repo)**: Project-specific architecture, quirks, and domain lessons.

## Evidence Admission Criteria

An entry belongs in `entries/<YYYY-MM>-<slug>.md` only when it includes:
1. **Observed failure signal**: Concrete error output, transcript pattern, or user correction.
2. **Invariant vs. Domain split**: Clear scoping so universal rules stay clean.
3. **Target component & diff**: Rule, script, skill, or hook (only after >=2 prose-ignored incidents).
4. **Before/after evidence**: Measured reduction in errors, steps, or regressions.
5. **Retirement trigger**: When the lesson becomes obsolete and should be pruned.

## Entry Template

```markdown
# <Short Descriptive Title>

- **ID**: `EXP-YYYYMM-NN`
- **Scope**: `invariant` | `domain:<topic>`
- **Trigger Signal**: <When to recall this lesson>
- **Target Component**: <rules/... | skills/... | hooks/...>
- **Retirement Trigger**: <Condition under which this entry can be removed>

## Failure Evidence
...

## Resolution & Before/After Verification
...
```
