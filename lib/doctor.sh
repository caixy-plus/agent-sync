#!/bin/bash
# Diagnostic command verifying user config, 5-agent links, exclusions, hooks, and schema checks.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL_DIR="${AGENT_SYNC_TOOL_DIR:-$(cd -P "$SCRIPT_DIR/.." && pwd)}"
# shellcheck source=platform.sh
. "$SCRIPT_DIR/platform.sh"

TARGET_HOME="$HOME"
AGENTS_DIR=""

usage() {
  cat <<'EOF'
Usage: agent-sync doctor [--agents-dir <dir>] [--home <dir>]

Inspect user data, 5-agent links, hooks, and run budget/schema/link checks.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --agents-dir) AGENTS_DIR="${2:-}"; shift 2 ;;
    --home) TARGET_HOME="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
done

mkdir -p "$TARGET_HOME"
TARGET_HOME="$(cd -P "$TARGET_HOME" && pwd)"
[ -n "$AGENTS_DIR" ] || AGENTS_DIR="$TARGET_HOME/.agent-config"
if [ -d "$AGENTS_DIR" ]; then
  AGENTS_DIR="$(cd -P "$AGENTS_DIR" && pwd)"
fi

fails=0
warns=0

ok() { printf '  [OK]   %s\n' "$1"; }
warn() { printf '  [WARN] %s\n' "$1"; warns=$((warns + 1)); }
fail() { printf '  [FAIL] %s\n' "$1"; fails=$((fails + 1)); }

echo "=== agent-sync doctor ==="
echo "  Tool dir:   $TOOL_DIR"
echo "  Config dir: $AGENTS_DIR"
echo "  Home dir:   $TARGET_HOME"
echo ""

echo "1. Canonical config"
if [ -f "$AGENTS_DIR/global/instructions.md" ]; then
  ok "global/instructions.md present"
else
  fail "missing $AGENTS_DIR/global/instructions.md (run 'agent-sync init')"
fi
if [ -d "$AGENTS_DIR/skills" ]; then
  ok "skills/ directory present"
else
  warn "missing $AGENTS_DIR/skills/"
fi

echo "2. Global instruction links (5 agents)"
for p in \
  "$TARGET_HOME/.gemini/config/AGENTS.md" \
  "$TARGET_HOME/.gemini/GEMINI.md" \
  "$TARGET_HOME/.claude/CLAUDE.md" \
  "$TARGET_HOME/.codex/AGENTS.md" \
  "$TARGET_HOME/.cursor/AGENTS.md" \
  "$TARGET_HOME/.config/opencode/AGENTS.md"; do
  if [ -e "$p" ]; then
    ok "$p"
  else
    fail "missing $p (run 'agent-sync sync')"
  fi
done

echo "3. Skills & hooks"
for d in "$TARGET_HOME/.agents/skills" "$TARGET_HOME/.claude/skills" "$TARGET_HOME/.gemini/config/skills"; do
  if [ -d "$d" ]; then
    ok "skills dir: $d"
  else
    fail "missing skills dir: $d"
  fi
done

for h in \
  "$TARGET_HOME/.gemini/config/hooks.json" \
  "$TARGET_HOME/.claude/settings.json" \
  "$TARGET_HOME/.codex/hooks.json" \
  "$TARGET_HOME/.cursor/hooks.json"; do
  if [ -f "$h" ] && grep -Fq "agents-md-hook.sh" "$h" 2>/dev/null; then
    ok "hook registered: $h"
  else
    fail "hook missing or not synced: $h"
  fi
done

oc_plug="$TARGET_HOME/.config/opencode/plugins/agents-md-guard.js"
if [ -e "$oc_plug" ]; then
  ok "OpenCode plugin linked: $oc_plug"
else
  fail "OpenCode plugin missing: $oc_plug"
fi

echo "4. Budget, schema & link validators"
if [ -d "$AGENTS_DIR" ]; then
  HOOK_BIN="$TOOL_DIR/hooks/agents-md-hook.sh"
  if "${BASH:-bash}" "$HOOK_BIN" check "$AGENTS_DIR" >/dev/null 2>&1; then
    ok "3D instruction budget & rule schema"
  else
    fail "budget/schema check failed (run 'agent-sync check $AGENTS_DIR')"
  fi
  if [ -d "$AGENTS_DIR/skills" ]; then
    if "${BASH:-bash}" "$HOOK_BIN" check-skills "$AGENTS_DIR/skills" >/dev/null 2>&1; then
      ok "skill frontmatter & script syntax"
    else
      fail "skill check failed (run 'agent-sync check-skills $AGENTS_DIR/skills')"
    fi
  fi
  link_targets=()
  for p in "$AGENTS_DIR/global/instructions.md" "$AGENTS_DIR/global/claude/instructions.md" \
    "$AGENTS_DIR/README.md" "$AGENTS_DIR/skills" "$AGENTS_DIR/experience" "$AGENTS_DIR/agents"; do
    [ -e "$p" ] && link_targets+=("$p")
  done
  if [ "${#link_targets[@]}" -gt 0 ]; then
    if "${BASH:-bash}" "$HOOK_BIN" check-links "${link_targets[@]}" >/dev/null 2>&1; then
      ok "local markdown links"
    else
      fail "broken markdown links (run 'agent-sync check-links ...')"
    fi
  fi
fi

echo ""
printf 'Summary: %d failure(s), %d warning(s)\n' "$fails" "$warns"
[ "$fails" -eq 0 ]
