#!/bin/bash
# Diagnostic command verifying user config, agent links, exclusions and schema checks.
# Covers global instructions and the skills and agents supported by each target.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL_DIR="${AGENT_SYNC_TOOL_DIR:-$(cd -P "$SCRIPT_DIR/.." && pwd)}"
# shellcheck source=platform.sh
. "$SCRIPT_DIR/platform.sh"
# shellcheck source=mcode-instructions.sh
. "$SCRIPT_DIR/mcode-instructions.sh"

TARGET_HOME="$HOME"
AGENTS_DIR=""

usage() {
  cat <<'EOF'
Usage: agent-sync doctor [--agents-dir <dir>] [--home <dir>]

Inspect user data, agent links and run budget/schema/link checks.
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

MCODE_DATA_DIR="$(resolve_mcode_data_dir "$TARGET_HOME")"
MCODE_INSTRUCTIONS="$MCODE_DATA_DIR/AGENTS.md"
MCODE_SKILLS_DIR="$MCODE_DATA_DIR/skills"
MCODE_AGENTS_DIR="$MCODE_DATA_DIR/agents"

# Canonical agent name from a ~/.agent-config/agents/*.md frontmatter.
mcode_agent_name() {
  awk '
    NR==1 && $0=="---" { fm=1; next }
    fm && $0=="---" { exit }
    fm && /^name:/ { v=$0; sub(/^name:[[:space:]]*/, "", v); gsub(/["\047]/, "", v); gsub(/[[:space:]]/, "", v); print v; exit }
  ' "$1"
}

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

echo "2. Global instructions (6 agents)"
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

canonical_instructions="$AGENTS_DIR/global/instructions.md"
if [ -L "$MCODE_INSTRUCTIONS" ]; then
  if [ -f "$MCODE_INSTRUCTIONS" ] && [ "$MCODE_INSTRUCTIONS" -ef "$canonical_instructions" ]; then
    ok "$MCODE_INSTRUCTIONS"
  else
    fail "MiniMax Code instruction link is broken or points outside the active profile: $MCODE_INSTRUCTIONS (run 'agent-sync sync')"
  fi
elif [ -f "$MCODE_INSTRUCTIONS" ] && cmp -s "$canonical_instructions" "$MCODE_INSTRUCTIONS"; then
  ok "$MCODE_INSTRUCTIONS (matches canonical instructions)"
elif [ "$IS_WINDOWS" = true ] && [ -f "$MCODE_INSTRUCTIONS" ] &&
  deployed_snapshot="$(mcode_deployed_instruction_snapshot "$MCODE_DATA_DIR")" &&
  [ "$deployed_snapshot" = "$(mcode_instruction_snapshot "$MCODE_INSTRUCTIONS")" ]; then
  fail "MiniMax Code instruction copy is stale: $MCODE_INSTRUCTIONS (run 'agent-sync sync')"
elif [ -e "$MCODE_INSTRUCTIONS" ]; then
  warn "MiniMax Code local instructions left untouched: $MCODE_INSTRUCTIONS. Review or merge them, then move the local file aside before syncing."
else
  fail "missing MiniMax Code instructions: $MCODE_INSTRUCTIONS (run 'agent-sync sync')"
fi

echo "3. Skills"
for d in "$TARGET_HOME/.agents/skills" "$TARGET_HOME/.claude/skills" "$TARGET_HOME/.gemini/config/skills"; do
  if [ -d "$d" ]; then
    ok "skills dir: $d"
  else
    fail "missing skills dir: $d"
  fi
done

echo "4. MiniMax Code (MCode): shared skills + custom agents"
if [ ! -d "$MCODE_DATA_DIR" ]; then
  warn "MCode data dir not present (MiniMax Code not set up for this profile): $MCODE_DATA_DIR"
else
  if [ -d "$MCODE_SKILLS_DIR" ]; then
    mcode_skill_count=0
    for s in "$MCODE_SKILLS_DIR"/*; do
      [ -e "$s" ] || [ -L "$s" ] || continue
      if [ -L "$s" ] && [ ! -e "$s" ]; then
        warn "broken MCode skill link: $s (check its source before relinking)"
      elif [ -d "$s" ]; then
        mcode_skill_count=$((mcode_skill_count + 1))
      fi
    done
    ok "skills dir: $MCODE_SKILLS_DIR ($mcode_skill_count skills)"
  else
    warn "missing MCode skills dir: $MCODE_SKILLS_DIR (run 'agent-sync sync')"
  fi
  mcode_agent_count=0
  mcode_agent_missing=0
  if [ -d "$AGENTS_DIR/agents" ]; then
    for af in "$AGENTS_DIR"/agents/*.md; do
      [ -f "$af" ] || continue
      case "$(basename "$af")" in README.md|.*|*.bak-*|*.conflict-*) continue ;; esac
      aname="$(mcode_agent_name "$af")"
      [ -n "$aname" ] || aname="$(basename "$af" .md)"
      case "$aname" in
        ""|.*|*[!A-Za-z0-9._-]*)
          fail "unsafe subagent name '$aname' in $af"
          continue
          ;;
      esac
      mcode_agent_count=$((mcode_agent_count + 1))
      if [ -f "$MCODE_AGENTS_DIR/$aname/agent.md" ]; then
        ok "MCode agent: $MCODE_AGENTS_DIR/$aname/agent.md"
      else
        warn "missing MCode agent: $MCODE_AGENTS_DIR/$aname/agent.md (run 'agent-sync sync')"
        mcode_agent_missing=$((mcode_agent_missing + 1))
      fi
    done
  fi
  mcode_present=0
  for ad in "$MCODE_AGENTS_DIR"/*/; do
    [ -d "$ad" ] || continue
    case "$(basename "$ad")" in .*) continue ;; esac
    [ -f "$ad/agent.md" ] || continue
    mcode_present=$((mcode_present + 1))
  done
  echo "  MCode custom agents: $mcode_present present, $mcode_agent_count canonical, $mcode_agent_missing missing"
fi

echo "5. Budget, schema & link validators"
if [ -d "$AGENTS_DIR" ]; then
  VALIDATOR="$TOOL_DIR/lib/validate.sh"
  if report="$("${BASH:-bash}" "$VALIDATOR" check "$AGENTS_DIR" 2>&1)"; then
    ok "3D instruction budget & rule schema"
  else
    fail "budget/schema check failed (run 'agent-sync check $AGENTS_DIR')"
    printf '%s\n' "$report" | sed 's/^/         /'
  fi
  if [ -d "$AGENTS_DIR/skills" ]; then
    if "${BASH:-bash}" "$VALIDATOR" check-skills "$AGENTS_DIR/skills" >/dev/null 2>&1; then
      ok "skill frontmatter & script syntax"
    else
      fail "skill check failed (run 'agent-sync check-skills $AGENTS_DIR/skills')"
    fi
  fi
  link_targets=()
  for p in "$AGENTS_DIR/global/instructions.md" "$AGENTS_DIR/global/claude/instructions.md" \
    "$AGENTS_DIR/README.md" "$AGENTS_DIR/rules" "$AGENTS_DIR/skills" "$AGENTS_DIR/experience" "$AGENTS_DIR/agents"; do
    [ -e "$p" ] && link_targets+=("$p")
  done
  if [ "${#link_targets[@]}" -gt 0 ]; then
    if "${BASH:-bash}" "$VALIDATOR" check-links "${link_targets[@]}" >/dev/null 2>&1; then
      ok "local markdown links"
    else
      fail "broken markdown links (run 'agent-sync check-links ...')"
    fi
  fi
fi

echo ""
printf 'Summary: %d failure(s), %d warning(s)\n' "$fails" "$warns"
[ "$fails" -eq 0 ]
