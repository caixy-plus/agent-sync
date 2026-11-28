---
description: Universal tool error triage, bounded fallback, and retry circuit-breaker rules
trigger: always_on
---

# Tool Guidance & Retry Circuit Breaker

1. **Classify before retrying**: When any tool or command fails, identify the failure class before the next call:
   - **Argument / Path error**: Verify exact path, schema, or flag via file search / `--help` first, then retry at most once.
   - **Missing dependency / binary**: Switch once to a built-in or POSIX alternative; do not install global packages unasked.
   - **Timeout / Truncated output**: Narrow the query, inspect line ranges, or move long commands to a background task; never re-run the identical heavy command unchanged.
   - **Permission / Hook denial**: Stop immediately, read the denial reason, and fix the command or confirm with the user — never work around or bypass a guard.
   - **Unexpected runtime error**: Inspect the error trace and workspace state before editing or re-running.
2. **Bounded fallback (max 1)**: Allow at most one deliberate alternative strategy after a failure. Never repeat the exact same failing call twice in a row.
3. **2-failure stop rule**: After 2 consecutive failures in the same error class, stop retrying, switch to root-cause diagnosis (`diagnosing-bugs`), or ask the user with the observed error. Hook-enabled agents also get an automatic reminder after 3 consecutive command failures of any class; it is a looser backstop, not a higher threshold.
