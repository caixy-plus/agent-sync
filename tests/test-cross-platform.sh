#!/bin/bash
# Isolated cross-platform E2E & privacy hygiene test suite for agent-sync.
# Runs strictly inside temporary HOME directories — never touches live ~/.agent-config or OS schedulers.
set -Eeuo pipefail

REPO_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="$REPO_SRC/bin/agent-sync"
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/agent-sync-ci.XXXXXX")"
trap 'echo "FAIL at tests/test-cross-platform.sh:${LINENO} (exit $?)" >&2' ERR
trap 'rm -rf "$TMP_ROOT"' EXIT

export AGENTS_NO_NOTIFY=1
export AGENTS_NO_SCHEDULE_LOAD=1

# MiniMax Code (MCode) data-dir overrides must not leak into the isolated profiles.
unset AGENTS_DIR MINIMAX_DATA_DIR MAVIS_DATA_DIR

IS_WINDOWS=false
case "$(uname -s 2>/dev/null || true)" in
  MINGW*|MSYS*|CYGWIN*) IS_WINDOWS=true ;;
esac

pass() { printf 'PASS: %s\n' "$1"; }

echo "=== [1/9] Shell Syntax ==="
bash -n "$CLI" "$REPO_SRC/install.sh"
for sf in "$REPO_SRC/lib/"*.sh; do
  bash -n "$sf"
done
while IFS= read -r hs; do
  [ -n "$hs" ] && bash -n "$hs"
done < <(find "$REPO_SRC/templates" -type f -name '*.sh')
for es in "$REPO_SRC/templates/standard/skills/executing-plans/scripts/"*; do
  [ -f "$es" ] && bash -n "$es"
done
pass "shell syntax checks"

echo "=== [2/9] Init Templates (minimal & standard, non-destructive) ==="
MIN_HOME="$TMP_ROOT/min_home"
mkdir -p "$MIN_HOME"
HOME="$MIN_HOME" bash "$CLI" init --template minimal --home "$MIN_HOME" >/dev/null
[ -f "$MIN_HOME/.agent-config/global/instructions.md" ]
[ -f "$MIN_HOME/.agent-config/rules/tool-guidance.md" ]
[ -f "$MIN_HOME/.agent-config/skills/skills-exclude.md" ]
[ ! -e "$MIN_HOME/.agent-config/skills/code-review" ]

STD_HOME="$TMP_ROOT/std_home"
mkdir -p "$STD_HOME"
HOME="$STD_HOME" bash "$CLI" init --template standard --home "$STD_HOME" --git >/dev/null
[ -d "$STD_HOME/.agent-config/.git" ]
[ -f "$STD_HOME/.agent-config/skills/setup-agents/SKILL.md" ]
[ -f "$STD_HOME/.agent-config/skills/using-git-worktrees/SKILL.md" ]
[ -f "$STD_HOME/.agent-config/skills/finishing-a-development-branch/SKILL.md" ]
[ ! -e "$STD_HOME/.agent-config/skills/kimi-cu" ]
[ ! -e "$STD_HOME/.agent-config/skills/release-engineering" ]
[ ! -e "$STD_HOME/.agent-config/rules/agy-browser-gui-routing.md" ]
! git -C "$STD_HOME/.agent-config" remote get-url origin >/dev/null 2>&1

# Non-destructive re-run preserves user edits
printf '\n# custom user line\n' >> "$STD_HOME/.agent-config/global/instructions.md"
HOME="$STD_HOME" bash "$CLI" init --template standard --home "$STD_HOME" >/dev/null
grep -Fq '# custom user line' "$STD_HOME/.agent-config/global/instructions.md"
pass "minimal & standard init (non-destructive, no default remote)"

echo "=== [3/9] 6-Agent Sync, Exclusions, Subagents & Native Settings ==="
mkdir -p "$STD_HOME/.codex"
printf 'model = "gpt-5"\n' > "$STD_HOME/.codex/config.toml"
printf '\n## codex\n- `diagnosing-bugs` — test codex exclusion\n' >> "$STD_HOME/.agent-config/skills/skills-exclude.md"
printf '\n## mcode\n- `diagnosing-bugs` — test mcode exclusion\n' >> "$STD_HOME/.agent-config/skills/skills-exclude.md"

# MiniMax Code (MCode): a pre-existing custom agent must survive every sync.
MCODE_DIR="$STD_HOME/.minimax"
mkdir -p "$MCODE_DIR/agents/diff-auditor"
cat > "$MCODE_DIR/agents/diff-auditor/agent.md" <<'MCODE_AGENT_EOF'
---
name: diff-auditor
description: user-owned MCode agent
x-mavis:
  displayName: My Auditor
---
user owned body
MCODE_AGENT_EOF

mkdir -p "$STD_HOME/.config/opencode/rules" "$STD_HOME/.cursor/rules"
printf 'local OpenCode rule\n' > "$STD_HOME/.config/opencode/rules/personal.md"
printf 'local Cursor rule\n' > "$STD_HOME/.cursor/rules/frontend-ui.mdc"
mkdir -p "$STD_HOME/.claude" "$STD_HOME/.gemini/config"
native_settings="$TMP_ROOT/native-settings.json"
printf '%s\n' '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"my-personal-command"}]}]},"userPreference":true}' > "$native_settings"
cp "$native_settings" "$STD_HOME/.claude/settings.json"

HOME="$STD_HOME" bash "$CLI" sync --home "$STD_HOME" --verbose >/dev/null

# Global instruction links & rendered rules
[ -e "$STD_HOME/.gemini/config/AGENTS.md" ]
[ -e "$STD_HOME/.gemini/GEMINI.md" ]
[ -e "$STD_HOME/.claude/CLAUDE.md" ]
[ -e "$STD_HOME/.codex/AGENTS.md" ]
[ -e "$STD_HOME/.cursor/AGENTS.md" ]
[ -e "$STD_HOME/.config/opencode/AGENTS.md" ]
[ -f "$STD_HOME/.gemini/config/rules/frontend-ui.md" ]
[ -f "$STD_HOME/.claude/rules/rust.md" ]
[ -f "$STD_HOME/.cursor/rules/tool-guidance.mdc" ]
[ -f "$STD_HOME/.agent-config/.generated/AGENTS.consolidated.md" ]

# AGY exclusions (both link drop + managed skills.json) and Codex exclusions
[ ! -e "$STD_HOME/.gemini/config/skills/writing-plans" ]
[ ! -e "$STD_HOME/.gemini/config/skills/executing-plans" ]
[ -f "$STD_HOME/.gemini/config/skills.json" ]
grep -Fq '"writing-plans"' "$STD_HOME/.gemini/config/skills.json"
grep -Fq '"executing-plans"' "$STD_HOME/.gemini/config/skills.json"
grep -Fq 'name = "diagnosing-bugs"' "$STD_HOME/.codex/config.toml"
grep -Fq 'model = "gpt-5"' "$STD_HOME/.codex/config.toml"

# Subagents and native settings
[ -f "$STD_HOME/.gemini/config/plugins/agent-config-subagents/agents/diff-auditor.md" ]
[ -f "$STD_HOME/.claude/agents/diff-auditor.md" ]

# MiniMax Code (MCode): global instructions, shared skills and custom agents
cmp "$STD_HOME/.agent-config/global/instructions.md" "$MCODE_DIR/AGENTS.md"
if [ "$IS_WINDOWS" != true ]; then
  [ "$MCODE_DIR/AGENTS.md" -ef "$STD_HOME/.agent-config/global/instructions.md" ]
  [ -L "$MCODE_DIR/AGENTS.md" ]
fi
[ -d "$MCODE_DIR/skills" ]
[ -L "$MCODE_DIR/skills/code-review" ]
[ ! -e "$MCODE_DIR/skills/diagnosing-bugs" ]
[ -L "$STD_HOME/.claude/skills/diagnosing-bugs" ]
[ -f "$MCODE_DIR/agents/docs-fact-checker/agent.md" ]
grep -Fq 'name: docs-fact-checker' "$MCODE_DIR/agents/docs-fact-checker/agent.md"
grep -Fq '  - read' "$MCODE_DIR/agents/docs-fact-checker/agent.md"
grep -Fq '  - web_fetch' "$MCODE_DIR/agents/docs-fact-checker/agent.md"
# Pre-existing MCode agent is preserved untouched (create-only, x-mavis survives)
grep -Fq 'displayName: My Auditor' "$MCODE_DIR/agents/diff-auditor/agent.md"
grep -Fq 'user owned body' "$MCODE_DIR/agents/diff-auditor/agent.md"
# No modular rules in the MCode data dir
[ ! -e "$MCODE_DIR/CLAUDE.md" ]
[ ! -e "$MCODE_DIR/GEMINI.md" ]
[ ! -e "$MCODE_DIR/rules" ]
[ ! -e "$MCODE_DIR/skills.json" ]
[ ! -e "$MCODE_DIR/config.toml" ]
grep -Fxq 'local OpenCode rule' "$STD_HOME/.config/opencode/rules/personal.md"
grep -Fxq 'local Cursor rule' "$STD_HOME/.cursor/rules/frontend-ui.mdc"
[ ! -e "$STD_HOME/.agent-config/rules/personal.md" ]
cp "$MCODE_DIR/agents/docs-fact-checker/agent.md" "$TMP_ROOT/mcode-agent-before.md"
HOME="$STD_HOME" bash "$CLI" sync --home "$STD_HOME" -q
cmp "$native_settings" "$STD_HOME/.claude/settings.json"
# MCode custom agents are create-only: the second run must not rewrite them
cmp "$TMP_ROOT/mcode-agent-before.md" "$MCODE_DIR/agents/docs-fact-checker/agent.md"
[ ! -e "$STD_HOME/.gemini/config/hooks.json" ]
[ ! -e "$STD_HOME/.codex/hooks.json" ]
[ ! -e "$STD_HOME/.cursor/hooks.json" ]
[ ! -d "$STD_HOME/.config/opencode/plugins" ]
pass "6-agent sync, exclusions, subagents, and native settings preservation"

echo "=== [4/9] Doctor & Validators ==="
HOME="$STD_HOME" bash "$CLI" check "$STD_HOME/.agent-config" >/dev/null
HOME="$STD_HOME" bash "$CLI" check-skills "$STD_HOME/.agent-config/skills" >/dev/null
HOME="$STD_HOME" bash "$CLI" check-links \
  "$STD_HOME/.agent-config/global/instructions.md" \
  "$STD_HOME/.agent-config/global/claude/instructions.md" \
  "$STD_HOME/.agent-config/skills" \
  "$STD_HOME/.agent-config/experience" \
  "$STD_HOME/.agent-config/agents" >/dev/null
HOME="$STD_HOME" bash "$CLI" doctor --home "$STD_HOME" >/dev/null
HOME="$STD_HOME" bash "$CLI" doctor --home "$STD_HOME" > "$TMP_ROOT/doctor.out" 2>&1
grep -Fq 'MiniMax Code' "$TMP_ROOT/doctor.out"
HOME="$STD_HOME" bash "$CLI" check-links "$REPO_SRC/templates/minimal/experience/INDEX.md" "$REPO_SRC/templates/standard/experience/INDEX.md" >/dev/null
HOME="$STD_HOME" bash "$CLI" audit-skips --help >/dev/null

# Unsafe subagent frontmatter names must be rejected across all targets.
unsafe_profile="$TMP_ROOT/unsafe agent profile"
HOME="$STD_HOME" bash "$CLI" init --template minimal --agents-dir "$unsafe_profile" >/dev/null
mkdir -p "$unsafe_profile/agents" "$unsafe_profile/rules"
cat > "$unsafe_profile/agents/escape.md" <<'EOF'
---
name: ../rules/injected
description: Should never escape target directory
tools: [read]
---
Unsafe body.
EOF
cat > "$unsafe_profile/rules/folded-desc.md" <<'EOF'
---
trigger: model_decision
description: >-
  Use when verifying folded
  YAML scalar parity.
---
Folded body.
EOF
HOME="$STD_HOME" bash "$CLI" check "$unsafe_profile" >/dev/null
HOME="$STD_HOME" bash "$CLI" sync --agents-dir "$unsafe_profile" > "$TMP_ROOT/unsafe-sync.out" 2>&1
[ ! -e "$STD_HOME/.claude/rules/injected.md" ]
[ ! -e "$STD_HOME/.gemini/config/plugins/agent-config-subagents/rules/injected.md" ]
grep -Fq 'unsafe name' "$TMP_ROOT/unsafe-sync.out"
grep -Fq 'description: "Use when verifying folded YAML scalar parity."' "$STD_HOME/.cursor/rules/folded-desc.mdc"
if HOME="$STD_HOME" bash "$CLI" doctor --agents-dir "$unsafe_profile" > "$TMP_ROOT/unsafe-doctor.out" 2>&1; then
  echo "FAIL: doctor accepted an unsafe subagent name" >&2
  exit 1
fi
grep -Fq 'unsafe subagent name' "$TMP_ROOT/unsafe-doctor.out"

# CLI sync and backup must respect the shared sync.lock.
lock_profile="$TMP_ROOT/lock profile"
HOME="$STD_HOME" bash "$CLI" init --template minimal --agents-dir "$lock_profile" --git >/dev/null
mkdir -p "$lock_profile/.generated/sync.lock"
if HOME="$STD_HOME" bash "$CLI" sync --agents-dir "$lock_profile" > "$TMP_ROOT/lock-sync.out" 2>&1; then
  echo "FAIL: CLI sync bypassed active sync.lock" >&2
  exit 1
fi
grep -Fq 'sync lock' "$TMP_ROOT/lock-sync.out"
git -C "$lock_profile" remote add origin "$TMP_ROOT/lock-remote.git"
if HOME="$STD_HOME" bash "$CLI" backup -y --agents-dir "$lock_profile" > "$TMP_ROOT/lock-backup.out" 2>&1; then
  echo "FAIL: CLI backup bypassed active sync.lock" >&2
  exit 1
fi
grep -Fq 'sync lock' "$TMP_ROOT/lock-backup.out"
rmdir "$lock_profile/.generated/sync.lock"

# Empty string arguments must survive PowerShell wrapper env semantics (run-from-ps.sh).
AGY_PS_TARGET="$CLI" AGY_PS_ARGC=2 AGY_PS_ARG_0="classify" bash "$REPO_SRC/lib/run-from-ps.sh" >/dev/null

# An explicit MCode data directory takes precedence; its existing local
# instructions stay in use until the user moves them aside.
MCODE_CUSTOM="$TMP_ROOT/custom MCode"
MCODE_FALLBACK="$TMP_ROOT/legacy MCode"
mkdir -p "$MCODE_CUSTOM"
MCODE_CUSTOM="$(cd -P "$MCODE_CUSTOM" && pwd)"
printf '# Existing local instructions\n' > "$MCODE_CUSTOM/AGENTS.md"
HOME="$STD_HOME" MINIMAX_DATA_DIR="$MCODE_CUSTOM" MAVIS_DATA_DIR="$MCODE_FALLBACK" \
  bash "$CLI" sync --only links > "$TMP_ROOT/mcode-sync.out" 2>&1
grep -Fxq '# Existing local instructions' "$MCODE_CUSTOM/AGENTS.md"
[ ! -L "$MCODE_CUSTOM/AGENTS.md" ]
grep -Fq "$MCODE_CUSTOM/AGENTS.md" "$TMP_ROOT/mcode-sync.out"
HOME="$STD_HOME" MINIMAX_DATA_DIR="$MCODE_CUSTOM" MAVIS_DATA_DIR="$MCODE_FALLBACK" \
  bash "$CLI" doctor > "$TMP_ROOT/mcode-doctor.out"
grep -F '[WARN]' "$TMP_ROOT/mcode-doctor.out" | grep -Fq "$MCODE_CUSTOM/AGENTS.md"
[ ! -e "$MCODE_FALLBACK/AGENTS.md" ]
HOME="$STD_HOME" MINIMAX_DATA_DIR=' ' MAVIS_DATA_DIR=" $MCODE_CUSTOM " \
  bash "$CLI" doctor > "$TMP_ROOT/mcode-doctor.out"
grep -Fq "$MCODE_CUSTOM/AGENTS.md" "$TMP_ROOT/mcode-doctor.out"
mv "$MCODE_CUSTOM/AGENTS.md" "$MCODE_CUSTOM/AGENTS.md.local"
HOME="$STD_HOME" MINIMAX_DATA_DIR="$MCODE_CUSTOM" MAVIS_DATA_DIR="$MCODE_FALLBACK" \
  bash "$CLI" sync --only links >/dev/null
cmp "$STD_HOME/.agent-config/global/instructions.md" "$MCODE_CUSTOM/AGENTS.md"
if [ "$IS_WINDOWS" != true ]; then
  printf '# Unrelated target\n' > "$MCODE_CUSTOM/unrelated.md"
  ln -sfn "$MCODE_CUSTOM/unrelated.md" "$MCODE_CUSTOM/AGENTS.md"
  if HOME="$STD_HOME" MINIMAX_DATA_DIR="$MCODE_CUSTOM" bash "$CLI" doctor > "$TMP_ROOT/mcode-doctor.out"; then
    echo "FAIL: doctor accepted a MiniMax Code instruction link to the wrong source" >&2
    exit 1
  fi
  grep -F '[FAIL]' "$TMP_ROOT/mcode-doctor.out" | grep -Fq "$MCODE_CUSTOM/AGENTS.md"
fi

# Exercise the Windows hardlink fallback even on hosts with native symlinks.
WIN_TOOLS="$TMP_ROOT/simulated Windows tools"
mkdir -p "$WIN_TOOLS"
if [ "$IS_WINDOWS" != true ]; then
  printf '%s\n' '#!/bin/bash' 'printf "MINGW64_NT-test\n"' > "$WIN_TOOLS/uname"
  chmod +x "$WIN_TOOLS/uname"
fi
fallback_mcode="$TMP_ROOT/Windows MCode"
fallback_sync() {
  PATH="$WIN_TOOLS:$PATH" AGENTS_FORCE_NO_SYMLINK=1 HOME="$STD_HOME" \
    MINIMAX_DATA_DIR="$fallback_mcode" bash "$CLI" sync --only links --agents-dir "$1"
}
fallback_profile="$TMP_ROOT/fallback profile"
HOME="$STD_HOME" bash "$CLI" init --template minimal --agents-dir "$fallback_profile" >/dev/null
fallback_source="$fallback_profile/global/instructions.md"
fallback_sync "$fallback_profile" >/dev/null
cmp "$fallback_source" "$fallback_mcode/AGENTS.md"
printf '# Updated canonical instructions\n' > "$fallback_source.new"
mv "$fallback_source.new" "$fallback_source"
if PATH="$WIN_TOOLS:$PATH" HOME="$STD_HOME" MINIMAX_DATA_DIR="$fallback_mcode" \
  bash "$CLI" doctor --agents-dir "$fallback_profile" > "$TMP_ROOT/mcode-fallback-doctor.out"; then
  echo "FAIL: doctor accepted a stale MiniMax Code instructions fallback" >&2
  exit 1
fi
grep -Fq 'MiniMax Code instruction copy is stale' "$TMP_ROOT/mcode-fallback-doctor.out"
fallback_sync "$fallback_profile" >/dev/null
cmp "$fallback_source" "$fallback_mcode/AGENTS.md"
cp "$fallback_mcode/AGENTS.md" "$fallback_mcode/AGENTS.md.new"
mv "$fallback_mcode/AGENTS.md.new" "$fallback_mcode/AGENTS.md"
fallback_sync "$STD_HOME/.agent-config" >"$TMP_ROOT/mcode-fallback.out" 2>&1
cmp "$fallback_source" "$fallback_mcode/AGENTS.md"
grep -Fq 'left untouched' "$TMP_ROOT/mcode-fallback.out"
printf '# Saved by MiniMax Code\n' > "$fallback_mcode/AGENTS.md.new"
mv "$fallback_mcode/AGENTS.md.new" "$fallback_mcode/AGENTS.md"
fallback_sync "$STD_HOME/.agent-config" >"$TMP_ROOT/mcode-fallback.out" 2>&1
grep -Fxq '# Saved by MiniMax Code' "$fallback_mcode/AGENTS.md"
grep -Fq 'left untouched' "$TMP_ROOT/mcode-fallback.out"

# Simulate the native editor saving after sync has inspected a missing target.
race_mcode="$TMP_ROOT/Racing MCode"
race_tools="$TMP_ROOT/race tools"
mkdir -p "$race_mcode" "$race_tools"
race_mcode="$(cd -P "$race_mcode" && pwd)"
cat > "$race_tools/ln" <<'RACE_EOF'
#!/bin/bash
case "${!#}" in
  "$MCODE_RACE_DIR"/AGENTS.md|"$MCODE_RACE_DIR"/.agent-sync-instructions.*/AGENTS.md)
    if [ ! -e "$MCODE_RACE_DIR/AGENTS.md" ]; then
      printf '# Concurrent native instructions\n' > "$MCODE_RACE_DIR/draft.md"
      mv "$MCODE_RACE_DIR/draft.md" "$MCODE_RACE_DIR/AGENTS.md"
    fi
    ;;
esac
exec "$MCODE_REAL_LN" "$@"
RACE_EOF
chmod +x "$race_tools/ln"
HOME="$STD_HOME" MINIMAX_DATA_DIR="$race_mcode" MCODE_RACE_DIR="$race_mcode" \
  MCODE_REAL_LN="$(command -v ln)" PATH="$race_tools:$PATH" \
  bash "$CLI" sync --only links > "$TMP_ROOT/mcode-race.out" 2>&1
grep -Fxq '# Concurrent native instructions' "$race_mcode/AGENTS.md"
[ ! -L "$race_mcode/AGENTS.md" ]
grep -Fq 'changed during sync' "$TMP_ROOT/mcode-race.out"
# Regression: inline backtick `<!--` must not suppress check-links for the rest of the file.
BT_DOC="$TMP_ROOT/backtick-comment.md"
printf 'Use `<!--` to start a comment.\n\n[broken](missing-target.md)\n' > "$BT_DOC"
if HOME="$STD_HOME" bash "$CLI" check-links "$BT_DOC" >/dev/null 2>&1; then
  echo "FAIL: check-links suppressed link checks after inline backtick comment opener" >&2
  exit 1
fi

# Regression: deleting active profile global/claude/reference prunes dangling link on sync.
if [ "$IS_WINDOWS" != true ]; then
  REF_HOME="$TMP_ROOT/ref_prune_home"
  mkdir -p "$REF_HOME/.agent-config/global/claude/reference"
  printf '# Ref\n' > "$REF_HOME/.agent-config/global/instructions.md"
  printf '# Note\n' > "$REF_HOME/.agent-config/global/claude/reference/note.md"
  HOME="$REF_HOME" bash "$CLI" sync --only links --home "$REF_HOME" >/dev/null
  [ -L "$REF_HOME/.claude/reference" ]
  rm -rf "$REF_HOME/.agent-config/global/claude/reference"
  HOME="$REF_HOME" bash "$CLI" sync --only links --home "$REF_HOME" >/dev/null
  [ ! -L "$REF_HOME/.claude/reference" ]
fi

pass "check, check-skills, check-links, and doctor"

echo "=== [5/9] Manual Command and Diff Audits ==="
if HOME="$STD_HOME" bash "$CLI" hook --help >/dev/null 2>&1 ||
   HOME="$STD_HOME" bash "$CLI" sync --only hooks --home "$STD_HOME" >/dev/null 2>&1; then
  echo "FAIL: retired lifecycle command is still available" >&2
  exit 1
fi
HOME="$STD_HOME" bash "$CLI" classify 'npm test | tail -n 20' | grep -q '^deny'
HOME="$STD_HOME" bash "$CLI" classify 'git reset --hard HEAD~1' | grep -q '^irreversible'
HOME="$STD_HOME" bash "$CLI" classify 'git status' | grep -q '^none'

# Dynamic secret string test in diff-triage (never commit literal token prefix+body)
TRIAGE_REPO="$TMP_ROOT/triage_repo"
mkdir -p "$TRIAGE_REPO/tests"
git -C "$TRIAGE_REPO" init -q -b main
git -C "$TRIAGE_REPO" config user.email "ci@example.com"
git -C "$TRIAGE_REPO" config user.name "CI Runner"
printf 'ok\n' > "$TRIAGE_REPO/README.md"
git -C "$TRIAGE_REPO" add README.md && git -C "$TRIAGE_REPO" commit -q -m "init"
tok_prefix="ghp_"
tok_val="${tok_prefix}1234567890abcdefghij1234"
printf 'it.skip("x", () => {});\nconst tok = "%s";\n' "$tok_val" > "$TRIAGE_REPO/tests/sample.test.js"
triage_out="$(AGENT_SYNC_TOOL_DIR="$REPO_SRC" bash "$STD_HOME/.agent-config/skills/code-review/scripts/diff-triage.sh" "$TRIAGE_REPO")"
printf '%s\n' "$triage_out" | grep -Fq 'it.skip'
printf '%s\n' "$triage_out" | grep -Fq '<REDACTED>'
! printf '%s\n' "$triage_out" | grep -Fq "$tok_val"

pass "manual command classification and diff triage"

echo "=== [6/9] Minimal Backup (Missing Repo/Remote, Dry-Run, Push, Diverged Abort) ==="
# (a) Missing git repo
! HOME="$MIN_HOME" bash "$CLI" backup --home "$MIN_HOME" -y >/dev/null 2>&1
# (a2) Non-git subdirectory inside an enclosing git repo with origin must be rejected
ENCL_REPO="$TMP_ROOT/enclosing_repo"
ENCL_REMOTE="$TMP_ROOT/enclosing_remote.git"
git init --bare -q -b main "$ENCL_REMOTE"
mkdir -p "$ENCL_REPO/subprofile/global"
git -C "$ENCL_REPO" init -q -b main
git -C "$ENCL_REPO" remote add origin "$ENCL_REMOTE"
printf '# Sub\n' > "$ENCL_REPO/subprofile/global/instructions.md"
encl_err="$(HOME="$MIN_HOME" bash "$CLI" backup --dry-run --no-verify --agents-dir "$ENCL_REPO/subprofile" 2>&1 || true)"
printf '%s\n' "$encl_err" | grep -Fq 'is not a git repository'
! HOME="$MIN_HOME" bash "$CLI" backup --dry-run --no-verify --agents-dir "$ENCL_REPO/subprofile" >/dev/null 2>&1
# (b) Git repo without origin remote
! HOME="$STD_HOME" bash "$CLI" backup --home "$STD_HOME" -y >/dev/null 2>&1

# (c) Dry-run & push to user's own private bare remote
BARE_REMOTE="$TMP_ROOT/user_private.git"
git init --bare -q -b main "$BARE_REMOTE"
git -C "$STD_HOME/.agent-config" config user.email "ci@example.com"
git -C "$STD_HOME/.agent-config" config user.name "CI Runner"
git -C "$STD_HOME/.agent-config" remote add origin "$BARE_REMOTE"
HOME="$STD_HOME" bash "$CLI" backup --home "$STD_HOME" --dry-run >/dev/null
HOME="$STD_HOME" bash "$CLI" backup --home "$STD_HOME" -y -m "chore: initial private backup" >/dev/null
[ "$(git -C "$BARE_REMOTE" rev-list --count main)" = "1" ]

# (d) Diverged remote aborts cleanly without force-push
PEER_CLONE="$TMP_ROOT/peer"
git clone -q "$BARE_REMOTE" "$PEER_CLONE"
git -C "$PEER_CLONE" config user.email "peer@example.com"
git -C "$PEER_CLONE" config user.name "Peer"
printf '\n# remote edit\n' >> "$PEER_CLONE/README.md"
git -C "$PEER_CLONE" add README.md && git -C "$PEER_CLONE" commit -q -m "remote update" && git -C "$PEER_CLONE" push -q origin main
printf '\n# local edit\n' >> "$STD_HOME/.agent-config/global/instructions.md"
div_err="$(HOME="$STD_HOME" bash "$CLI" backup --home "$STD_HOME" -y -m "local edit" 2>&1 || true)"
printf '%s\n' "$div_err" | grep -Fq 'pull --rebase'
pass "minimal backup checks (hints, dry-run, push, non-destructive divergence abort)"

echo "=== [7/9] Watch Config Generation (--no-load, Decoupled Paths) ==="
if [ "$IS_WINDOWS" != true ]; then
  HOME="$STD_HOME" MINIMAX_DATA_DIR="$MCODE_CUSTOM" \
    bash "$CLI" watch install --no-load --home "$STD_HOME" >/dev/null
  if [ "$(uname -s)" = "Darwin" ]; then
    PLIST="$STD_HOME/Library/LaunchAgents/com.agent-sync.auto-sync.plist"
    [ -f "$PLIST" ]
    grep -Fq "$REPO_SRC/lib/sync.sh" "$PLIST"
    [ "$(plutil -extract EnvironmentVariables.MINIMAX_DATA_DIR raw -o - "$PLIST")" = "$MCODE_CUSTOM" ]
    ! grep -Fq "$STD_HOME/.agent-config/hooks" "$PLIST"
    HOME="$STD_HOME" bash "$CLI" watch uninstall --no-load --home "$STD_HOME" >/dev/null
    [ ! -e "$PLIST" ]
  else
    SVC="$STD_HOME/.config/systemd/user/agent-sync.service"
    grep -Fxq "Environment=\"MINIMAX_DATA_DIR=$MCODE_CUSTOM\"" "$SVC"
    PTH="$STD_HOME/.config/systemd/user/agent-sync.path"
    [ -f "$SVC" ] && [ -f "$PTH" ]
    grep -Fq "$REPO_SRC/lib/sync.sh" "$SVC"
    ! grep -Fq "$STD_HOME/.agent-config/hooks" "$PTH"
    HOME="$STD_HOME" bash "$CLI" watch uninstall --no-load --home "$STD_HOME" >/dev/null
    [ ! -e "$SVC" ] && [ ! -e "$PTH" ]
  fi
fi
pass "watch install/uninstall uses TOOL_DIR and excludes engine dirs from WatchPaths"

echo "=== [8/9] Local Installer Verification ==="
INST_HOME="$TMP_ROOT/inst_home"
mkdir -p "$INST_HOME"
HOME="$INST_HOME" bash "$REPO_SRC/install.sh" \
  --from-local "$REPO_SRC" \
  --prefix "$INST_HOME/.local/share/agent-sync" \
  --bin-dir "$INST_HOME/.local/bin" >/dev/null
if [ "$IS_WINDOWS" != true ]; then
  [ -L "$INST_HOME/.local/bin/agent-sync" ]
fi
[ -x "$INST_HOME/.local/bin/agent-sync" ]
[ -f "$INST_HOME/.local/share/agent-sync/README.zh-CN.md" ]
[ -f "$INST_HOME/.local/share/agent-sync/bin/agent-sync.cmd" ]
[ "$(HOME="$INST_HOME" "$INST_HOME/.local/bin/agent-sync" version)" = "agent-sync 0.1.7" ]
HOME="$INST_HOME" "$INST_HOME/.local/bin/agent-sync" doctor --help >/dev/null
[ ! -e "$INST_HOME/.agent-config" ]
bash "$REPO_SRC/tests/test-skill-commands.sh" "$INST_HOME/.local/bin/agent-sync"
bash "$REPO_SRC/tests/test-consolidated.sh" "$INST_HOME/.local/bin/agent-sync"
bash "$REPO_SRC/tests/test-executing-plans.sh" "$INST_HOME/.local/share/agent-sync/templates/standard/skills" "$TRIAGE_REPO"

# In-place install must not wipe source when --prefix resolves to source checkout
INPLACE_DIR="$TMP_ROOT/inplace_repo"
cp -R "$REPO_SRC" "$INPLACE_DIR"
HOME="$INST_HOME" bash "$INPLACE_DIR/install.sh" \
  --prefix "$INPLACE_DIR" \
  --bin-dir "$INST_HOME/.local/bin_inplace" >/dev/null
[ -f "$INPLACE_DIR/bin/agent-sync" ]
[ -f "$INPLACE_DIR/README.zh-CN.md" ]
[ "$(HOME="$INST_HOME" "$INST_HOME/.local/bin_inplace/agent-sync" version)" = "agent-sync 0.1.7" ]
pass "install.sh installs CLI (including in-place) without touching ~/.agent-config"

echo "=== [9/9] Static Privacy & Hygiene Gate on agent-sync Repo ==="
# The gate must inspect every file that can be committed (tracked files plus new
# untracked, non-ignored files) and skip gitignored build output such as Flutter,
# Dart and CocoaPods artifacts left in the tree by a local build.
scan_mode=(--no-index --exclude-standard)
if git -C "$REPO_SRC" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  scan_mode=(--untracked --exclude-standard)
fi
reject_matches() {
  local label="$1" result
  shift
  if git -C "$REPO_SRC" grep "${scan_mode[@]}" --threads=1 -l "$@" -- .; then
    echo "FAIL: $label" >&2
    return 1
  else
    result=$?
    [ "$result" -eq 1 ] || return "$result"
  fi
}
p_mac="/Users/""[A-Za-z0-9_-]+"
p_ghp="ghp_""[A-Za-z0-9]{10,}"
p_sk="sk-""[A-Za-z0-9]{20,}"
p_aiza="AIza""[0-9A-Za-z_-]{20,}"
check_patterns=("$p_mac" "$p_ghp" "$p_sk" "$p_aiza")
if [ -n "${AGENT_SYNC_EXTRA_DENY_PATTERNS:-}" ]; then
  OLD_IFS="$IFS"
  IFS=':'
  for ep in $AGENT_SYNC_EXTRA_DENY_PATTERNS; do
    [ -n "$ep" ] && check_patterns+=("$ep")
  done
  IFS="$OLD_IFS"
fi
pattern_args=()
for pat in "${check_patterns[@]}"; do
  pattern_args+=(-e "$pat")
done
reject_matches "privacy/hygiene pattern matched in repo" -E "${pattern_args[@]}"

# Git interprets the escape internally, including on Git Bash for Windows.
reject_matches "CRLF line endings detected" -I -P '\r'

# Check pure ASCII on Windows batch / PowerShell files
if LC_ALL=C grep -n $'[^ -~\t]' "$REPO_SRC/install.ps1" "$REPO_SRC/bin/agent-sync.ps1" "$REPO_SRC/bin/agent-sync.cmd" 2>/dev/null; then
  echo "FAIL: non-ASCII characters detected in Windows scripts" >&2
  exit 1
fi
pass "static privacy, zero-secret, LF, and Windows ASCII hygiene gates"

echo "ALL AGENT-SYNC E2E & HYGIENE CHECKS PASSED"
