#!/usr/bin/env bash
# Deterministic redacted environment & repro snapshot collector for diagnosing-bugs.
# Pure Bash 3.2+ & POSIX tools — zero Python, jq, or Node.js dependencies.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  collect-env-snapshot.sh [repo_dir] [--ports 3000,8080] [--cmd "<repro command>"]

Captures a redacted diagnostic snapshot:
  1. OS, shell, and installed toolchain versions (git, node, pnpm, python3, cargo, go).
  2. Git branch, HEAD, last 5 commits, and dirty file count (if inside a git repo).
  3. Listening processes on specified ports (lsof -> ss -> netstat fallback).
  4. Optional --cmd execution with `set -o pipefail`, wall-clock timing, exit code,
     and secret-redacted first/last 30 lines of combined output.
EOF
}

REPO="."
PORTS=""
REPRO_CMD=""

while [ $# -gt 0 ]; do
  case "$1" in
    --ports)
      [ $# -ge 2 ] || { echo "ERROR: --ports requires a comma-separated list" >&2; exit 1; }
      PORTS="$2"
      shift 2
      ;;
    --cmd)
      [ $# -ge 2 ] || { echo "ERROR: --cmd requires a command string" >&2; exit 1; }
      REPRO_CMD="$2"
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

# Portable POSIX-awk redaction (no GNU awk gensub dependency).
redact_lines() {
  awk '
    {
      line = $0
      gsub(/AKIA[0-9A-Z]{16}/, "<REDACTED>", line)
      gsub(/(ghp|gho|ghu|ghs)_[A-Za-z0-9]{20,}/, "<REDACTED>", line)
      gsub(/github_pat_[A-Za-z0-9_]{20,}/, "<REDACTED>", line)
      gsub(/sk-[A-Za-z0-9]{20,}/, "<REDACTED>", line)
      if (line ~ /[A-Za-z0-9_]*([Kk][Ee][Yy]|[Ss][Ee][Cc][Rr][Ee][Tt]|[Tt][Oo][Kk][Ee][Nn]|[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd]|[Cc][Oo][Oo][Kk][Ii][Ee]|[Aa][Uu][Tt][Hh][Oo][Rr][Ii][Zz][Aa][Tt][Ii][Oo][Nn])[[:space:]]*[:=]/) {
        sub(/([:=][[:space:]]*).*/, "= <REDACTED>", line)
      }
      print line
    }
  '
}

echo "## Diagnostic Environment Snapshot"
echo "- **Timestamp**: $(date '+%Y-%m-%d %H:%M:%S %z')"
echo "- **OS**: $(uname -srm 2>/dev/null || uname -a)"
echo "- **Shell**: ${SHELL:-unknown}"
echo "- **Target Dir**: \`$REPO\`"

echo ""
echo "### Installed Toolchains"
for bin in git node pnpm npm python3 cargo rustc go; do
  if command -v "$bin" >/dev/null 2>&1; then
    ver="$("$bin" --version 2>&1 | head -n 1 || true)"
    echo "- \`$bin\`: $ver"
  fi
done

if git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch="$(git -C "$REPO" symbolic-ref --short HEAD 2>/dev/null || echo detached)"
  head_sha="$(git -C "$REPO" rev-parse --verify --short HEAD 2>/dev/null || echo none)"
  dirty_cnt="$(git -C "$REPO" status --porcelain 2>/dev/null | wc -l | tr -d '[:space:]')"
  echo ""
  echo "### Git Baseline"
  echo "- **Branch**: \`$branch\` @ \`$head_sha\` (dirty files: $dirty_cnt)"
  echo "- **Recent Commits**:"
  git -C "$REPO" log -n 5 --oneline 2>/dev/null | sed 's/^/  - /' || true
fi

if [ -n "$PORTS" ]; then
  echo ""
  echo "### Port Listeners"
  OLD_IFS="$IFS"
  IFS=','
  for p in $PORTS; do
    p="$(printf '%s' "$p" | tr -d '[:space:]')"
    [ -n "$p" ] || continue
    echo "- **Port $p**:"
    if command -v lsof >/dev/null 2>&1; then
      out="$(lsof -nP -iTCP:"$p" -sTCP:LISTEN 2>/dev/null || true)"
    elif command -v ss >/dev/null 2>&1; then
      out="$(ss -ltnp 2>/dev/null | grep -E "[:.]$p([[:space:]]|$)" || true)"
    elif command -v netstat >/dev/null 2>&1; then
      out="$(netstat -an 2>/dev/null | grep -E "[:.]$p[[:space:]].*LISTEN" || true)"
    else
      out="(no lsof/ss/netstat available)"
    fi
    if [ -n "$out" ]; then
      printf '%s\n' "$out" | sed 's/^/  /'
    else
      echo "  (not listening)"
    fi
  done
  IFS="$OLD_IFS"
fi

if [ -n "$REPRO_CMD" ]; then
  echo ""
  echo "### Repro Command Capture"
  TMP_OUT="$(mktemp "${TMPDIR:-/tmp}/repro-snap.XXXXXX")"
  trap 'rm -f "$TMP_OUT"' EXIT
  start_s="$(date +%s)"
  set +e
  (cd "$REPO" && bash -c "set -o pipefail; $REPRO_CMD") > "$TMP_OUT" 2>&1
  rc=$?
  set -e
  end_s="$(date +%s)"
  elapsed=$((end_s - start_s))
  total_lines="$(wc -l < "$TMP_OUT" | tr -d '[:space:]')"
  echo "- **Command**: \`$(printf '%s' "$REPRO_CMD" | redact_lines)\`"
  echo "- **Exit Code**: \`$rc\` (${elapsed}s, $total_lines output lines)"
  echo '```text'
  if [ "$total_lines" -le 60 ]; then
    redact_lines < "$TMP_OUT"
  else
    head -n 30 "$TMP_OUT" | redact_lines
    echo "... ($((total_lines - 60)) middle lines omitted) ..."
    tail -n 30 "$TMP_OUT" | redact_lines
  fi
  echo '```'
fi
exit 0
