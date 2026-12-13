---
name: writing-plans
description: Use when the user explicitly asks for a written implementation plan document (plan file) from a spec or requirements, before touching code — not for routine multi-step tasks or a harness's native planning mode.
---

<!-- Adapted from obra/superpowers v7.0.2 (MIT) -->

# Writing Plans

## Overview

Write implementation plans for an engineer who has not seen this codebase or this spec. Assume they write idiomatic code in the project's language once they know the exact interface and the exact test, and that they will make a reasonable choice wherever the plan leaves one open. What they cannot know is what you decided: which files, which names and signatures, which values from the spec, which tests prove each task. Document those. Give them the whole plan as bite-sized tasks. DRY. YAGNI. TDD. Frequent verification.

**Announce at start:** "I'm using the `writing-plans` skill to create the implementation plan."

**Context:** If working in an isolated git worktree, verify you are inside it before execution.

**Save plans to:** `docs/plans/YYYY-MM-DD-<feature-name>.md` (or `$TMPDIR/plan-YYYY-MM-DD-<feature-name>.md` when avoiding untracked repository clutter; user preferences override this default).

## Scope Check

If the spec covers multiple independent subsystems, break it into separate plans — one per subsystem. Each plan should produce working, testable software on its own.

## File Structure

Before defining tasks, map out which files will be created or modified and what each one is responsible for. This is where decomposition decisions get locked in.

- Design units with clear boundaries and well-defined interfaces. Each file should have one clear responsibility.
- Prefer smaller, focused files over large ones that do too much.
- Files that change together should live together. Split by responsibility, not by technical layer.
- In existing codebases, follow established patterns. If a file you are modifying has grown unwieldy, including a split in the plan is reasonable.

Each task should produce self-contained changes that make sense independently.

## Task Right-Sizing

A task is the smallest unit that carries its own test cycle and is worth a
reviewer's gate. When drawing task boundaries: fold setup, configuration,
scaffolding, and documentation steps into the task whose deliverable needs them;
split only where a reviewer could meaningfully reject one task while approving
its neighbor. Each task ends with an independently testable deliverable.

## Step Granularity

**Each step is one action with a checkable result:**
- "Write the failing test" — step
- "Run it to make sure it fails" — step
- "Implement the minimal code to make the test pass" — step
- "Run the tests and make sure they pass" — step
- "Checkpoint / commit (only if per-task commits were explicitly authorized by the user)" — step

## Plan Document Header

**Every plan MUST start with this header:**

```markdown
# [Feature Name] Implementation Plan

> **For agentic workers:** Use the `executing-plans` skill to implement this plan task-by-task after user approval. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** [One sentence describing what this builds]

**Architecture:** [2-3 sentences about approach]

**Tech Stack:** [Key technologies/libraries]

**Spec:** [path to the spec/design doc this plan implements — the plan
argues from the spec, so the spec travels with it; executors read both]

## Global Constraints

[The spec's project-wide requirements — version floors, dependency limits,
naming and copy rules, platform requirements — one line each, with exact
values copied verbatim from the spec. Every task's requirements implicitly
include this section.]

## Review Focus

[The five input classes or failure modes the spec implies but no task's
tests exercise that are most likely to bite a person using this software
— one line each, naming the input or condition and the behavior a
reasonable person would expect, most likely first. The spec is a vision
document: it says what the software must do, not everything it will
meet, and its silence on an input is not permission for that input to
break the program. Write the list here, once, with the spec in front of
you. Then, for each line, add the test that pins it to the task that
owns the code, in that task's own step style.]

---
```

## Task Structure

Use `### Task 1: Title` or `### 任务 1：标题` with a unique ID for each task.
Keep the ID stable when translating. Refer to skills by name inside the
saved plan, since it lives outside the skills directory.

````markdown
### Task N: [Component Name]

**Files:**
- Create: `exact/path/to/file.py`
- Modify: `exact/path/to/existing.py:123-145`
- Test: `tests/exact/path/to/test.py`

**Interfaces:**
- Consumes: [what this task uses from earlier tasks — exact signatures]
- Produces: [what later tasks rely on — exact function names, parameter
  and return types. A task's implementer sees only their own task; this
  block is how they learn the names and types neighboring tasks use.]

- [ ] **Step 1: Write the failing test**

```python
def test_specific_behavior():
    result = function(input)
    assert result == expected
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pytest tests/path/test.py::test_name -v`
Expected: FAIL with "function not defined"

- [ ] **Step 3: Implement `function(input: InputType) -> ResultType` in `exact/path/to/file.py`**

One line on the approach when the signature and the test leave a choice
(which library call, which data structure); a code block only for an
algorithm they do not determine.

- [ ] **Step 4: Run test to verify it passes**

Run: `pytest tests/path/test.py::test_name -v`
Expected: PASS

- [ ] **Step 5: Checkpoint (or commit only if user authorized per-task commits)**

Run full task verification command (and `git add ... && git commit -m "feat: ..."` only when explicitly authorized; otherwise leave verified edits in the working tree per global git discipline).
````

## What a Step Contains

A step is done when the implementer can write exactly one reasonable thing
from it: unambiguous, not complete. Each kind of step carries what makes it
unambiguous and nothing more:

- **A test step:** the test's name and its assertions, as code, with the
  spec's exact values in them.
- **A code step:** the exact signature (name, parameters, return type), the
  file it lives in, and the specific values the spec pins. The implementer
  writes the body. A body appears only for an algorithm the signature and
  tests do not determine, or for exact copy the spec fixes.
- **A verification step:** the command to run and the output that means it
  passed.
- **A reference to another task:** that task's `Interfaces` block says what
  to use; the plan does not repeat that task's code.

A plan is the set of decisions the implementer cannot make alone. A plan
longer than the code it describes has written the code instead. Lines that
decide nothing (`"TBD"`, `"handle edge cases"`, `"add appropriate validation"`,
`"write tests for the above"`, a type or function no task defines) are the
opposite failure, and the self-review catches both.

## Self-Review

After writing the complete plan, look at the spec with fresh eyes and check the plan against it yourself:

1. **Spec coverage:** Skim each requirement in the spec. Can you point to a task that implements it? List any gaps.
2. **Step scan:** Every step must let the implementer write exactly one reasonable thing, and no step may carry more than that. Fix both under-specified placeholders and code-transcript bloat.
3. **Type consistency:** Do the types, method signatures, and property names used in later tasks match what earlier tasks defined?
4. **Review Focus:** For each input class or failure mode the spec implies, is there a task whose tests exercise it? Pin the top five uncovered ones in `Review Focus` and add their tests to the owning tasks.
5. **Proportion:** If code blocks dominate the document, replace bodies with signatures, test names, and assertions while keeping each step unambiguous.

Fix issues inline before presenting the plan.

## Execution Handoff

After saving and self-reviewing the plan, link it for your human partner to
review and confirm before modifying any business code:

> "Plan complete and saved to `<plan-path>`. Please review the plan. Does it capture what you want, and are you ready to proceed with `executing-plans`?"

Once confirmed, execute task-by-task using [`executing-plans`](../executing-plans/SKILL.md) (paired with [`test-driven-development`](../test-driven-development/SKILL.md)).
