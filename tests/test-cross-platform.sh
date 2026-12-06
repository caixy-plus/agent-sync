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
unset MINIMAX_DATA_DIR MAVIS_DATA_DIR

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

echo "=== [3/9] 5-Agent Sync, Exclusions, Subagents, MCode & Native Settings ==="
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

# MiniMax Code (MCode): shared skills + custom agents only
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
# No global instructions and no modular rules in the MCode data dir
[ ! -e "$MCODE_DIR/AGENTS.md" ]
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
pass "5-agent sync, exclusions, subagents, MCode skills/agents, and native settings preservation"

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
  HOME="$STD_HOME" bash "$CLI" watch install --no-load --home "$STD_HOME" >/dev/null
  if [ "$(uname -s)" = "Darwin" ]; then
    PLIST="$STD_HOME/Library/LaunchAgents/com.agent-sync.auto-sync.plist"
    [ -f "$PLIST" ]
    grep -Fq "$REPO_SRC/lib/sync.sh" "$PLIST"
    ! grep -Fq "$STD_HOME/.agent-config/hooks" "$PLIST"
    HOME="$STD_HOME" bash "$CLI" watch uninstall --no-load --home "$STD_HOME" >/dev/null
    [ ! -e "$PLIST" ]
  else
    SVC="$STD_HOME/.config/systemd/user/agent-sync.service"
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
[ "$(HOME="$INST_HOME" "$INST_HOME/.local/bin/agent-sync" version)" = "agent-sync 0.1.0" ]
HOME="$INST_HOME" "$INST_HOME/.local/bin/agent-sync" doctor --help >/dev/null
[ ! -e "$INST_HOME/.agent-config" ]

# In-place install must not wipe source when --prefix resolves to source checkout
INPLACE_DIR="$TMP_ROOT/inplace_repo"
cp -R "$REPO_SRC" "$INPLACE_DIR"
HOME="$INST_HOME" bash "$INPLACE_DIR/install.sh" \
  --prefix "$INPLACE_DIR" \
  --bin-dir "$INST_HOME/.local/bin_inplace" >/dev/null
[ -f "$INPLACE_DIR/bin/agent-sync" ]
[ -f "$INPLACE_DIR/README.zh-CN.md" ]
[ "$(HOME="$INST_HOME" "$INST_HOME/.local/bin_inplace/agent-sync" version)" = "agent-sync 0.1.0" ]
pass "install.sh installs CLI (including in-place) without touching ~/.agent-config"

echo "=== [9/9] Static Privacy & Hygiene Gate on agent-sync Repo ==="
# The gate must inspect every file that can be committed (tracked files plus new
# untracked, non-ignored files) and skip gitignored build output such as Flutter,
# Dart and CocoaPods artifacts left in the tree by a local build.
scan_source_files() {
  if git -C "$REPO_SRC" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$REPO_SRC" ls-files --cached --others --exclude-standard
  else
    find "$REPO_SRC" -type f \
      -not -path '*/.git/*' \
      -not -path '*/.generated/*' \
      -not -path '*/.dart_tool/*' \
      -not -path '*/build/*' \
      -not -path '*/ephemeral/*' \
      -not -path '*/Pods/*' \
      -not -path '*/node_modules/*' \
      | sed "s|^$REPO_SRC/||"
  fi
}
SCAN_LIST="$TMP_ROOT/scan-files.txt"
scan_source_files > "$SCAN_LIST"
bad_hits=0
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
for pat in "${check_patterns[@]}"; do
  pattern_hits="$(cd "$REPO_SRC" && tr '\n' '\0' < "$SCAN_LIST" | xargs -0 grep -nE "$pat" 2>/dev/null || true)"
  if [ -n "$pattern_hits" ]; then
    echo "FAIL: privacy/hygiene pattern '$pat' matched in repo:" >&2
    printf '%s\n' "$pattern_hits" >&2
    bad_hits=1
  fi
done
[ "$bad_hits" -eq 0 ]

# Check LF line endings across all source files in repo
crlf_hits="$(cd "$REPO_SRC" && tr '\n' '\0' < "$SCAN_LIST" | xargs -0 grep -l $'\r' 2>/dev/null || true)"
if [ -n "$crlf_hits" ]; then
  echo "FAIL: CRLF line endings detected" >&2
  printf '%s\n' "$crlf_hits" >&2
  exit 1
fi

# Check pure ASCII on Windows batch / PowerShell files
if LC_ALL=C grep -n $'[^ -~\t]' "$REPO_SRC/install.ps1" "$REPO_SRC/bin/agent-sync.ps1" "$REPO_SRC/bin/agent-sync.cmd" 2>/dev/null; then
  echo "FAIL: non-ASCII characters detected in Windows scripts" >&2
  exit 1
fi
pass "static privacy, zero-secret, LF, and Windows ASCII hygiene gates"

echo "ALL AGENT-SYNC E2E & HYGIENE CHECKS PASSED"
