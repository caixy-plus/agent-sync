---
name: executing-plans
description: >-
  Use when executing a written implementation plan task-by-task in the current
  session, tracking progress in a ledger with TDD verification and final
  review.
---

<!-- Adapted from obra/superpowers v7.0.2 (MIT) -->

# Executing Plans

Execute a written plan (from [`writing-plans`](../writing-plans/SKILL.md) or user spec) yourself, task by task, in this session, followed by one fresh-context review of the whole change at the end.

**Why inline:** Inline execution keeps one context plus one final reviewer at the end. It preserves per-task reliability through four mechanisms: the brief is the spec, the ledger is your memory across compaction, [`test-driven-development`](../test-driven-development/SKILL.md) is the per-task gate, and the final [`code-review`](../code-review/SKILL.md) is the second pair of eyes.

**Core principle:** The plan already did the thinking. Execute it exactly, prove each step with a test you watched fail and then pass, and leave a record that survives your own forgetting.

**Narration:** Between tool calls, narrate at most one short line — the ledger and tool results carry the record.

**Continuous execution:** Do not pause to check in between approved tasks. Execute all tasks from the plan in order without stopping unless a hard stop is hit.

**Rulings, not stalls.** Conflicts, ambiguities, or minor plan defects — decide them. The spec is the binding authority, the plan is its argument, and your judgment settles what neither answers. Record every deviation in the ledger as `Ruling: <what you decided> — <why> — <what it costs if wrong>`, and keep going. Deviating from the plan without a ledgered ruling is a decision made in secret.

Four things stop you, and only these: an irreversible or destructive operation; a security-sensitive action; an external/git side effect not explicitly authorized by the user (commit, push, merge, tag, publish); and a plan so broken that every path forward is a guess. For those, stop and ask.

## When to Use

- You have a written plan (e.g., from [`writing-plans`](../writing-plans/SKILL.md)) approved by your human partner.
- You are executing tasks inline in the current session (e.g., OpenCode, Codex, Cursor, or Claude Code inline mode). Never fabricate subagent dispatch if the harness lacks one.

## Setup

Check that you are in the intended project before editing. The scripts accept
`### Task 1: Title` and `### 任务 1：标题`. Use the same task IDs in the ledger.

- In a Git worktree without a first commit, use the normal scripts. Pass
  `UNBORN` from `task-start` unchanged to `task-done`. Verify and record the
  task before any authorized initial commit.
- For a new project without Git, first confirm the intended project root
  from the request and workspace. Keep a temporary ledger outside the project,
  read tasks directly, and record each command, exit code and result manually.
  Apply the same verification and review gates. Never initialize a repository
  or create a commit just to run these helpers. If a repository was expected,
  resolve the working directory first.

Conversation memory does not survive compaction. Track progress in a ledger file, not only in chat todos. Harness todos are a live view; the ledger is the record.

- In Git, run this skill's `scripts/sdd-workspace PLAN_FILE` (via `bash` from the working tree you are executing in) — it prints the plan's git-ignored directory (`<repo-root>/.superpowers/sdd/<plan-basename>/`), home to every artifact for THIS plan: ledger, briefs, review packages. Another plan's directory is never yours to read or write.
- Check for this plan's ledger at `<workspace>/progress.md`. If its first line names your plan file, tasks with a `Task <N>: complete` line are DONE — do not redo them; resume at the first task without one. After compaction, trust the ledger and `git log` / `git diff` over your own recollection.
- Create the ledger with its identity as the first line: `# SDD ledger — plan: <plan file path>`.
- `git clean -fdx` will destroy the workspace (it is git-ignored scratch); if that happens, recover from `git log` and `git status`.

Read the plan once, note its context and `Global Constraints`, and create a todo per task. If the plan names a `Spec`, read that too: conflicts inside the plan resolve against it. A plan with no reachable spec gets a ledger note saying so — rulings made without one are provisional.

**REQUIRED SUB-SKILL:** Load [`test-driven-development`](../test-driven-development/SKILL.md) before Task 1. It governs every step of every task below; a plan whose steps already say "write the failing test first" does not exempt you from following it.

Before Task 1, scan the plan for conflicts between tasks using the plan's `Interfaces` blocks: for every task that consumes what an earlier task produces, record one ledger row if needed, or `Pre-flight: no shared interfaces` when none conflict. Rule on each conflict against the spec, record the ruling beside its row, and start Task 1.

## The Task Loop

Keep context lean: redirect long test output to a file in the workspace and read its tail; read each task's brief rather than re-reading the whole plan.

### 1. Take the task

- In Git, run `bash <this-skill-dir>/scripts/task-start PLAN_FILE N` from the working tree you are executing in. It prints the brief path and `BASE` (`HEAD` SHA or `UNBORN`) in one call. Read the brief for every task, including ones you remember from setup — the brief has exact values, signatures, and test cases.
- Mark the task's todo `in_progress`.

### 2. Work the steps

Follow the plan's steps in RED-GREEN order under [`test-driven-development`](../test-driven-development/SKILL.md). Watching a test fail first is a step, not a formality — a test that passes before the implementation exists is a finding about the test.

Every step that runs a command has an `Expected:` line. Run the command, read its output, and compare:

- **Matches.** Next step.
- **The code is wrong.** Use [`diagnosing-bugs`](../diagnosing-bugs/SKILL.md). Find the root cause; never patch the symptom or weaken/skip tests.
- **The plan is wrong** — a step contradicts the spec, an interface from an earlier task doesn't match, or a command cannot work. Rule on the smallest change that satisfies the spec, ledger it as `Task <N>: Ruling: <finding> — <what you decided and why>`, and continue.

Respect global git discipline: run per-task `git commit` **only** when the user explicitly authorized per-task commits; otherwise leave verified edits in the working tree.

### 3. The completion contract

Before recording a task's ledger line, all of the following must be true with observed evidence in this session:

- Every test the brief names exists, ran in this task, and you read its output.
- The final test run for the task passed and the ledger has its command and result. Use `task-done` in Git and record the same evidence manually outside Git.
- Every `Expected:` line in the brief was compared against real output.
- Every deviation from the brief has a `Ruling:` line in the ledger.

If any item is missing, the task is not complete: finish it.

### 4. Complete the task

In Git, run `bash <this-skill-dir>/scripts/task-done PLAN_FILE N BASE -- <test command>` from the working tree with the test command for the whole task. It runs the tests, stores full output in the workspace, prints the tail, and — only if exit code is 0 — appends:

`Task <N>: complete (commits <base7>..<head7>, tests: <command> → <result>)`

Before the first commit the ledger identifies the working tree instead of a commit range. A failed run or a HEAD change during verification leaves the task open.
Review any intervening changes and rerun the affected checks. Mark the todo
complete only after recording a successful result.

## Final Review

Perform one whole-change review under [`code-review`](../code-review/SKILL.md) before finishing:

- **If the project started without a commit**, review the full project changes directly, including new files. In Git inspect staged, unstaged and untracked files and any initial commit. Do not invent a base for `review-package`.
- **If per-task commits were made against an existing base (`MERGE_BASE..HEAD` has commits):** run `bash <this-skill-dir>/scripts/review-package PLAN_FILE MERGE_BASE HEAD` (`MERGE_BASE` = e.g. `git merge-base main HEAD`) and review from the generated package file.
- **If edits remain uncommitted in the working tree:** run [`code-review`](../code-review/SKILL.md) directly against unstaged and staged diffs plus relevant untracked files from `git status --short` (never mark unexecuted checks as `PASS`).

**With a subagent tool:** dispatch a fresh reviewer per [`requesting-code-review`](../requesting-code-review/SKILL.md) on the most capable available model with the review scope/package, plan and spec paths, the plan's `Review Focus` section verbatim, and the ledger's `Ruling:` lines. Do not skip it or replace it with your own read of the diff.

**Without a subagent tool:** perform the [`code-review`](../code-review/SKILL.md) pass yourself against the full diff/package after the last task's ledger line. Record `Final review: self-review (no subagent tool)` in the ledger and state so in your final message.

Sort findings before acting, verifying each one per [`receiving-code-review`](../receiving-code-review/SKILL.md):

- **`P0` / `P1` (Critical / Important):** enter ONE fix pass. Verify each fix via TDD (reproducing test RED → minimal fix → GREEN, then full suite). Record `Final: fixed <finding> — <test name> RED→GREEN, suite <N>/<N>`.
- **`P2` / `P3` (Minor / Deferred):** record as `Final: minor (deferred): <one-liner>` in the ledger and include in your final message under `Deferred minors`.
- **Declined findings / set-aside items:** record as `Final: Ruling: <finding> — <why the code stands> — <cost if wrong>`.

## Finish

Before deleting the scratch workspace, collect every `Ruling:` line into your final message under **Rulings I made** (each with cost if wrong) and every `minor (deferred)` line under **Deferred minors**.

When the final review is clean and its fixes are verified, delete this plan's `.superpowers/sdd/<plan-basename>/` workspace directory (leave sibling plan directories untouched).

Summarize all verification results, `git status`, and ask the user before committing, merging, or pushing (unless already explicitly instructed to ship).

## Common Rationalizations

| Excuse | Reality |
|---|---|
| "I remember what Task N says" | You remember a summary. The brief has exact values. Read it. |
| "The plan's code is right, skip watching the test fail" | A test you never saw fail proves nothing. Run it. |
| "I'll run the full suite at the end instead of per step" | Per-step runs pinpoint which step broke things. |
| "The plan is wrong here, I'll just silently change it" | Fix it and ledger the `Ruling:`. Unledgered deviation is hidden state. |
| "Let me check in before the next task" | Approved inline execution runs continuously unless one of the 4 stops triggers. |
| "Tests should pass, the change was trivial" | "Should" is not evidence. Run the command and read the output. |
| "The fix is obvious, no need for a failing test first" | The failing test is proof the finding existed and is now fixed. |
