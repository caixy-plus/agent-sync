#!/usr/bin/env bash
# Deterministic diff risk triage pre-check for code-review skill.
# Pure Bash 3.2+ & POSIX tools — zero Python, jq, or Node.js dependencies.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  diff-triage.sh [repo_dir] [--staged | --base <ref>]

Outputs a structured Markdown triage report:
  1. Diff range, file count, churn summary, and Top 10 changed hotspots.
  2. Large file (>500 changed lines) & build/runtime artifact warnings.
  3. Test vs. non-test file ratio.
  4. Newly added test skip/focus markers (via agents-md-hook.sh audit-skips).
  5. Heuristic secret & hardcoded local user path scan (redacted output).
  6. Instruction/rule 3D budget & link audit when rule/instruction files changed.
EOF
}

REPO="."
MODE="worktree"
BASE_REF=""

while [ $# -gt 0 ]; do
  case "$1" in
    --staged|--cached)
      MODE="staged"
      shift
      ;;
    --base)
      [ $# -ge 2 ] || { echo "ERROR: --base requires a git ref" >&2; exit 1; }
      MODE="base"
      BASE_REF="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "ERROR: unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      REPO="$1"
      shift
      ;;
  esac
done

if ! git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "ERROR: not a git repository: $REPO" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK_SCRIPT=""
if [ -n "${AGENT_SYNC_TOOL_DIR:-}" ] && [ -f "$AGENT_SYNC_TOOL_DIR/hooks/agents-md-hook.sh" ]; then
  HOOK_SCRIPT="$AGENT_SYNC_TOOL_DIR/hooks/agents-md-hook.sh"
elif [ -f "${AGENT_SYNC_HOME:-$HOME/.local/share/agent-sync}/hooks/agents-md-hook.sh" ]; then
  HOOK_SCRIPT="${AGENT_SYNC_HOME:-$HOME/.local/share/agent-sync}/hooks/agents-md-hook.sh"
elif [ -f "$SCRIPT_DIR/../../../hooks/agents-md-hook.sh" ]; then
  HOOK_SCRIPT="$(cd "$SCRIPT_DIR/../../.." && pwd)/hooks/agents-md-hook.sh"
elif [ -f "$HOME/.agent-config/hooks/agents-md-hook.sh" ]; then
  HOOK_SCRIPT="$HOME/.agent-config/hooks/agents-md-hook.sh"
fi

TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/diff-triage.XXXXXX")"
trap 'rm -rf "$TMP_WORK"' EXIT

NUMSTAT_FILE="$TMP_WORK/numstat.tsv"
DIFF_FILE="$TMP_WORK/full.diff"

case "$MODE" in
  staged)
    git -C "$REPO" diff --cached --numstat > "$NUMSTAT_FILE"
    git -C "$REPO" diff --cached -U0 --no-color > "$DIFF_FILE"
    RANGE_DESC="staged (--cached)"
    ;;
  base)
    git -C "$REPO" diff --numstat "${BASE_REF}...HEAD" > "$NUMSTAT_FILE"
    git -C "$REPO" diff -U0 --no-color "${BASE_REF}...HEAD" > "$DIFF_FILE"
    RANGE_DESC="${BASE_REF}...HEAD"
    ;;
  worktree)
    {
      git -C "$REPO" diff --numstat
      git -C "$REPO" diff --cached --numstat
    } > "$NUMSTAT_FILE"
    {
      git -C "$REPO" diff -U0 --no-color
      git -C "$REPO" diff --cached -U0 --no-color
      git -C "$REPO" ls-files --others --exclude-standard 2>/dev/null | head -n 200 | while IFS= read -r uf; do
        [ -n "$uf" ] || continue
        if [ -f "$REPO/$uf" ]; then
          lines_n="$(wc -l < "$REPO/$uf" | tr -d '[:space:]')"
          printf '%s\t0\t%s\n' "$lines_n" "$uf" >> "$NUMSTAT_FILE"
          git -C "$REPO" diff --no-index -U0 --no-color -- /dev/null "$uf" 2>/dev/null || true
        fi
      done || true
    } > "$DIFF_FILE"
    RANGE_DESC="working tree (unstaged + staged + untracked)"
    ;;
esac

echo "## Diff Triage Report"
echo "- **Repo**: \`$REPO\`"
echo "- **Range**: $RANGE_DESC"

if [ ! -s "$NUMSTAT_FILE" ]; then
  echo "- **Status**: CLEAN (no diff in selected range)"
  exit 0
fi

TOTAL_FILES="$(awk 'NF >= 3 { files[$3] = 1 } END { n = 0; for (f in files) n++; print n }' "$NUMSTAT_FILE")"
TOTAL_ADD="$(awk 'NF >= 3 && $1 ~ /^[0-9]+$/ { s += $1 } END { print s + 0 }' "$NUMSTAT_FILE")"
TOTAL_DEL="$(awk 'NF >= 3 && $2 ~ /^[0-9]+$/ { s += $2 } END { print s + 0 }' "$NUMSTAT_FILE")"

TEST_FILES="$(awk '
  NF >= 3 { files[$3] = 1 }
  END {
    t = 0
    for (f in files) {
      lf = tolower(f)
      if (lf ~ /(^|\/)(test|tests|__tests__|spec|specs|e2e|cypress)\// || lf ~ /(\.test\.|\.spec\.|_test\.|test_[^\/]+\.py|_spec\.rb|test[-_].*\.sh$)/) t++
    }
    print t
  }
' "$NUMSTAT_FILE")"
NON_TEST_FILES=$((TOTAL_FILES - TEST_FILES))

echo "- **Changed Files**: $TOTAL_FILES (non-test: $NON_TEST_FILES, test: $TEST_FILES)"
echo "- **Total Churn**: +$TOTAL_ADD / -$TOTAL_DEL"

echo ""
echo "### Top Changed Hotspots"
awk '
  NF >= 3 {
    add = ($1 ~ /^[0-9]+$/) ? $1 + 0 : 0
    del = ($2 ~ /^[0-9]+$/) ? $2 + 0 : 0
    a[$3] += add; d[$3] += del; tot[$3] += add + del
  }
  END {
    for (f in tot) printf "%d\t%d\t%d\t%s\n", tot[f], a[f], d[f], f
  }
' "$NUMSTAT_FILE" | sort -rn | head -n 10 | awk -F'\t' '{ printf "- `%s`: +%s / -%s (total %s)\n", $4, $2, $3, $1 }'

FINDINGS=0

LARGE_FILES="$(awk '
  NF >= 3 {
    add = ($1 ~ /^[0-9]+$/) ? $1 + 0 : 0
    del = ($2 ~ /^[0-9]+$/) ? $2 + 0 : 0
    tot[$3] += add + del
  }
  END {
    for (f in tot) if (tot[f] > 500) printf "- Large diff (>500 lines): `%s` (%d lines)\n", f, tot[f]
  }
' "$NUMSTAT_FILE")"

ARTIFACTS="$(awk '
  NF >= 3 { files[$3] = 1 }
  END {
    for (f in files) {
      if (f ~ /(^|\/)(dist|build|\.next|node_modules)\// || f ~ /\.log$/ || f ~ /(^|\/)\.env(\.|$)/) {
        if (f !~ /\.env\.(example|sample|template|schema|dist)$/) {
          printf "- Suspicious build/runtime/env file: `%s`\n", f
        }
      }
    }
  }
' "$NUMSTAT_FILE")"

if [ -n "$LARGE_FILES" ] || [ -n "$ARTIFACTS" ]; then
  FINDINGS=1
  echo ""
  echo "### Size & Artifact Warnings"
  [ -n "$LARGE_FILES" ] && printf '%s\n' "$LARGE_FILES"
  [ -n "$ARTIFACTS" ] && printf '%s\n' "$ARTIFACTS"
fi

if [ -n "$HOOK_SCRIPT" ] && [ -f "$HOOK_SCRIPT" ]; then
  echo ""
  echo "### Test Skip / Focus Marker Audit"
  skip_args=("$REPO")
  if [ "$MODE" = "staged" ]; then
    skip_args+=("--staged")
  elif [ "$MODE" = "base" ]; then
    skip_args+=("--base" "$BASE_REF")
  fi
  if skip_out="$(bash "$HOOK_SCRIPT" audit-skips "${skip_args[@]}" 2>&1)"; then
    echo "- $skip_out"
  else
    FINDINGS=1
    printf '%s\n' "$skip_out" | sed 's/^/- /'
  fi
fi

SECRET_HITS="$(awk '
  /^\+\+\+ b\// { cur = substr($0, 7); ln = 0; next }
  /^\+\+\+ \/dev\/null/ { cur = ""; next }
  /^@@ / {
    h = $0; sub(/^.*\+/, "", h); sub(/[^0-9].*$/, "", h); ln = h + 0; next
  }
  /^\+/ && !/^\+\+\+/ {
    if (cur == "") next
    code = substr($0, 2)
    cur_ln = ln; ln++
    if (code ~ /AKIA[0-9A-Z]{16}/) { printf "- Potential AWS key at `%s:%d` (<REDACTED>)\n", cur, cur_ln; next }
    if (code ~ /(ghp|gho|ghu|ghs)_[A-Za-z0-9]{20,}/ || code ~ /github_pat_[A-Za-z0-9_]{20,}/) { printf "- Potential GitHub token at `%s:%d` (<REDACTED>)\n", cur, cur_ln; next }
    if (code ~ /sk-[A-Za-z0-9]{20,}/) { printf "- Potential API secret key at `%s:%d` (<REDACTED>)\n", cur, cur_ln; next }
    if (code ~ /BEGIN (RSA |EC |DSA |OPENSSH )?PRIVATE KEY/) { printf "- Private key block at `%s:%d` (<REDACTED>)\n", cur, cur_ln; next }
    if (code ~ /Bearer [A-Za-z0-9._-]{16,}/) { printf "- Hardcoded Bearer token at `%s:%d` (<REDACTED>)\n", cur, cur_ln; next }
    if (cur !~ /(^|\/)(docs?|test|tests|__tests__|spec|specs|README\.md)/) {
      if (code ~ /\/Users\/[A-Za-z0-9._-]+\// || code ~ /[A-Za-z]:\\Users\\[A-Za-z0-9._-]+\\/) {
        printf "- Hardcoded local user path at `%s:%d`\n", cur, cur_ln
      }
    }
  }
  /^ / { ln++ }
' "$DIFF_FILE")"

if [ -n "$SECRET_HITS" ]; then
  FINDINGS=1
  echo ""
  echo "### Secret & Local-Path Scan (Redacted)"
  printf '%s\n' "$SECRET_HITS"
fi

RULE_CHANGED="$(awk '
  NF >= 3 {
    f = $3
    if (f ~ /(^|\/)(AGENTS|CLAUDE|GEMINI)\.md$/ || f ~ /(^|\/)global\/(claude\/)?instructions\.md$/ || f ~ /(^|\/)rules\/[^\/]+\.md$/) {
      print f
    }
  }
' "$NUMSTAT_FILE" | awk '!seen[$0]++')"

if [ -n "$RULE_CHANGED" ] && [ -n "$HOOK_SCRIPT" ] && [ -f "$HOOK_SCRIPT" ]; then
  echo ""
  echo "### Instruction Budget & Link Audit"
  if chk_out="$(bash "$HOOK_SCRIPT" check "$REPO" 2>&1)"; then
    echo "- $chk_out"
  else
    FINDINGS=1
    printf '%s\n' "$chk_out" | sed 's/^/- /'
  fi
  if lnk_out="$(bash "$HOOK_SCRIPT" check-links "$REPO" 2>&1)"; then
    echo "- $lnk_out"
  else
    FINDINGS=1
    printf '%s\n' "$lnk_out" | sed 's/^/- /'
  fi
fi

echo ""
if [ "$FINDINGS" -ne 0 ]; then
  echo "**Triage Summary**: FINDINGS — review flagged items above."
else
  echo "**Triage Summary**: CLEAN — no automated triage flags raised."
fi
exit 0
