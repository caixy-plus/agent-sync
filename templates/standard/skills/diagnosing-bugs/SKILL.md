---
name: diagnosing-bugs
description: >-
  Use when diagnosing hard bugs, flaky failures, or performance regressions —
  whenever asked to debug a failure or root-cause something broken, throwing,
  failing, or slow.
---

<!-- Adapted from mattpocock/skills (MIT) -->

# Diagnosing Bugs

Evidence-driven 6-phase discipline for hard bugs. Skip phases only when
explicitly justified.

## Secret Redaction

Before showing any command, output, or captured artifact, replace credentials,
tokens, cookies, passwords, and PII with `<REDACTED>`. Keep secrets in env vars
rather than command arguments or printed logs, and quote only signal-bearing
lines from captured traces. If redacted output is insufficient to diagnose, stop
and ask the user.

## Phase 1: Build a Tight Feedback Loop

Start by capturing a redacted environment & repro baseline with [collect-env-snapshot.sh](./scripts/collect-env-snapshot.sh) when diagnosing non-trivial failures:

```bash
bash ~/.agent-config/skills/diagnosing-bugs/scripts/collect-env-snapshot.sh . [--ports 3000,8080] [--cmd "<repro>"]
```

Do not read code to guess theories until you have a **tight**, **red-capable**
reproduction signal (a command you have actually run once that fails on *this*
exact symptom). Spend disproportionate effort here.

Strategies in rough priority order:
1. **Failing test** at the seam where the bug occurs (unit, integration, E2E).
2. **HTTP / curl script** against a local dev server.
3. **CLI invocation** with a fixture input, diffing stdout against expected output.
4. **Headless browser script** asserting on DOM, console errors, or network.
5. **Captured trace replay** (feed a redacted request/event log into the code path).
6. **Minimal throwaway harness** (single service/function with boundary mocks).
7. **Property / fuzz loop** (many randomized inputs for intermittent wrong output).
8. **Bisection harness** (`git bisect run` across a known-good and broken ref).
9. **Differential loop** (compare outputs between two versions or configs).
10. **Structured human-in-the-loop (HITL)** as a last resort when UI/hardware
    cannot be automated: give exact numbered steps and collect exact observed
    output/logs after each step.

Tighten the loop for **speed** (seconds, not minutes), **sharpness** (assert the
specific symptom, not just "no crash"), and **determinism** (pin time, RNG seed,
and temp filesystem). For flaky bugs, amplify reproduction rate (repeat 50–100x,
add concurrency or tight timing windows) until it fails reliably enough to debug.

If you genuinely cannot build a red-capable loop, **stop and say so**: list what
you tried and ask the user for access, a redacted artifact, or temporary
instrumentation. Never jump to guessing fixes without a signal.

## Phase 2: Reproduce & Minimise

Run the loop and confirm it reproduces the **user's exact symptom** (wrong bug =
wrong fix). Record the baseline failure output.

Then shrink the repro to the **smallest scenario that still goes red**: remove
inputs, config, callers, and steps one at a time, re-running after each cut
until every remaining piece is load-bearing.

## Phase 3: Hypothesise

Before testing fixes, write **3–5 ranked, falsifiable hypotheses**:

> Format: "If `<X>` is the cause, then `<changing Y>` will make the bug
> disappear (or `<changing Z>` will worsen/shift it)."

Briefly show the ranked list to the user (their domain context often re-ranks
instantly); do not block if they are AFK — proceed with your top hypothesis.

## Phase 4: Instrument

Probe one hypothesis and **one variable at a time**:
1. Prefer **debugger / REPL inspection** when available.
2. Otherwise place **targeted boundary logs** tagged with a unique prefix such as
   `[DEBUG-a4f2]` so cleanup is a single grep. Never "log everything and grep".
3. **Performance branch**: do not guess with logs — establish a baseline
   measurement (timing harness, profiler, query plan) first, then bisect. You can re-run [collect-env-snapshot.sh](./scripts/collect-env-snapshot.sh) with `--cmd` to compare wall-clock timings consistently.

## Phase 5: Fix & Regression Test

Write the regression test **before** applying the fix, at a **real public seam**
exercising the actual call-site failure pattern (follow [`test-driven-development`](../test-driven-development/SKILL.md)
for the red-green cycle and test-quality rules; never weaken protected assertions or
silence failing tests). If no clean seam exists, flag that architectural gap
explicitly instead of writing brittle internal tests.

1. Turn the minimised repro into a failing test and watch it fail.
2. Apply the minimal root-cause fix.
3. Watch the regression test pass.
4. Re-run the **original un-minimised Phase 1 feedback loop** to verify the full
   scenario is fixed.

## Phase 6: Cleanup

Required before declaring done:
- [ ] Original un-minimised repro no longer fails
- [ ] Regression test passes (or missing seam is explicitly documented)
- [ ] All `[DEBUG-...]` instrumentation removed (verify with `grep`/`rg`)
- [ ] Throwaway debug harnesses deleted
- [ ] Confirmed root cause stated clearly for the summary / commit message

For non-trivial or high-risk fixes, get an independent review of the full diff via
[`requesting-code-review`](../requesting-code-review/SKILL.md) before proposing to ship.
