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

IS_WINDOWS=false
case "$(uname -s 2>/dev/null || true)" in
  MINGW*|MSYS*|CYGWIN*) IS_WINDOWS=true ;;
esac

pass() { printf 'PASS: %s\n' "$1"; }

echo "=== [1/9] Syntax & JS Runtime Check ==="
bash -n "$CLI" "$REPO_SRC/install.sh"
for sf in "$REPO_SRC/lib/"*.sh "$REPO_SRC/hooks/agents-md-hook.sh"; do
  bash -n "$sf"
done
while IFS= read -r hs; do
  [ -n "$hs" ] && bash -n "$hs"
done < <(find "$REPO_SRC/templates" -type f -name '*.sh')
for es in "$REPO_SRC/templates/standard/skills/executing-plans/scripts/"*; do
  [ -f "$es" ] && bash -n "$es"
done
if command -v node >/dev/null 2>&1; then
  node --check "$REPO_SRC/hooks/opencode-plugin.js"
fi
pass "shell and JS syntax checks"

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

echo "=== [3/9] 5-Agent Sync, Exclusions, Subagents & Decoupled Hooks ==="
mkdir -p "$STD_HOME/.codex"
printf 'model = "gpt-5"\n' > "$STD_HOME/.codex/config.toml"
printf '\n## codex\n- `diagnosing-bugs` — test codex exclusion\n' >> "$STD_HOME/.agent-config/skills/skills-exclude.md"

mkdir -p "$STD_HOME/.config/opencode/rules" "$STD_HOME/.cursor/rules"
printf 'local OpenCode rule\n' > "$STD_HOME/.config/opencode/rules/personal.md"
printf 'local Cursor rule\n' > "$STD_HOME/.cursor/rules/frontend-ui.mdc"
mkdir -p "$STD_HOME/.claude" "$STD_HOME/.gemini/config"
printf '%s\n' '{"agents-md-guard":{"Stop":[{"type":"command","command":"my-agy-stop"}],"localSetting":true}}' > "$STD_HOME/.gemini/config/hooks.json"
cat > "$STD_HOME/.claude/settings.json" <<'JSON'
{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"bash \"/old/hooks/agents-md-hook.sh\" stop --agent claude"},{"type":"command","command":"my-personal-hook"}]},{"hooks":[{"type":"command","command":"echo agents-md-hook.sh"}]}]},"userPreference":true}
JSON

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

# Subagents & decoupled hooks (pointing to REPO_SRC/hooks, NOT ~/.agent-config/hooks)
[ -f "$STD_HOME/.gemini/config/plugins/agent-config-subagents/agents/diff-auditor.md" ]
[ -f "$STD_HOME/.claude/agents/diff-auditor.md" ]
EXPECTED_HOOK_PATH="$REPO_SRC/hooks/agents-md-hook.sh"
if [ "$IS_WINDOWS" = true ] && command -v cygpath >/dev/null 2>&1; then
  EXPECTED_HOOK_PATH="$(cygpath -m "$EXPECTED_HOOK_PATH")"
fi
for hf in \
  "$STD_HOME/.gemini/config/hooks.json" \
  "$STD_HOME/.claude/settings.json" \
  "$STD_HOME/.codex/hooks.json" \
  "$STD_HOME/.cursor/hooks.json"; do
  [ -f "$hf" ]
  grep -Fq "$EXPECTED_HOOK_PATH" "$hf"
done
[ -e "$STD_HOME/.config/opencode/plugins/agents-md-guard.js" ]
HOME="$STD_HOME" bash "$CLI" sync --home "$STD_HOME" -q
! find "$STD_HOME/.config/opencode/plugins" -maxdepth 1 -name '*.bak-*' | grep -q .
grep -Fxq 'local OpenCode rule' "$STD_HOME/.config/opencode/rules/personal.md"
grep -Fxq 'local Cursor rule' "$STD_HOME/.cursor/rules/frontend-ui.mdc"
[ ! -e "$STD_HOME/.agent-config/rules/personal.md" ]
grep -Fq 'my-agy-stop' "$STD_HOME/.gemini/config/hooks.json"
grep -Fq 'localSetting' "$STD_HOME/.gemini/config/hooks.json"
for preserved in 'my-personal-hook' 'echo agents-md-hook.sh' 'userPreference'; do
  grep -Fq "$preserved" "$STD_HOME/.claude/settings.json"
done
if grep -Fq '/old/hooks/' "$STD_HOME/.claude/settings.json"; then exit 1; fi
[ "$(grep -cF "$EXPECTED_HOOK_PATH" "$STD_HOME/.claude/settings.json")" -eq 3 ]
pass "5-agent sync, exclusions, subagents, and decoupled hook paths"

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
pass "check, check-skills, check-links, and doctor"

echo "=== [5/9] Hook Runtime Gates & OpenCode Sibling Resolution ==="
pre_cc() {
  printf '{"session_id":"t","tool_input":{"command":"%s"}}' "$2" |
    HOME="$STD_HOME" AGENTS_DIR="$STD_HOME/.agent-config" bash "$CLI" hook pre-tool-use --agent "$1"
}
pre_cc claude 'npm test | tail -n 20' | grep -Fq '"permissionDecision":"deny"'
pre_cc claude 'git reset --hard HEAD~1' | grep -Fq '"permissionDecision":"ask"'
pre_cc claude 'git status' | grep -Fq '{}'
printf '{"session_id":"t","tool_input":{"command":"npm test | tail -n 20"}}' |
  HOME="$STD_HOME" bash "$REPO_SRC/hooks/agents-md-hook.sh" --agents-dir "$STD_HOME/.agent-config" pre-tool-use --agent claude |
  grep -Fq '"permissionDecision":"deny"'

# PostToolUse auto-sync triggered via $TOOL_DIR/lib/sync.sh (with a new rule file)
cat > "$STD_HOME/.agent-config/rules/sample-rule.md" <<'EOF'
---
trigger: always_on
description: Sample rule for decoupled auto-sync check
---
# Sample Rule
EOF
printf '{"session_id":"t","tool_input":{"file_path":"%s/.agent-config/rules/sample-rule.md"}}' "$STD_HOME" |
  HOME="$STD_HOME" AGENTS_DIR="$STD_HOME/.agent-config" bash "$CLI" hook post-tool-use --agent claude >/dev/null
[ -f "$STD_HOME/.claude/rules/sample-rule.md" ]

# A desktop bundle delegates sync to its listener while retaining hook gates.
DESKTOP_RESOURCES="$TMP_ROOT/desktop-resources"
DESKTOP_TOOL="$DESKTOP_RESOURCES/agent-sync"
mkdir -p "$DESKTOP_TOOL"
cp -R "$REPO_SRC/hooks" "$REPO_SRC/lib" "$DESKTOP_TOOL/"
touch "$DESKTOP_RESOURCES/agent-sync-desktop-mode"
cp "$STD_HOME/.agent-config/rules/sample-rule.md" "$STD_HOME/.agent-config/rules/desktop-rule.md"
printf '{"session_id":"desktop","tool_input":{"file_path":"%s/.agent-config/rules/desktop-rule.md"}}' "$STD_HOME" |
  HOME="$STD_HOME" AGENTS_DIR="$STD_HOME/.agent-config" bash "$DESKTOP_TOOL/hooks/agents-md-hook.sh" post-tool-use --agent claude >/dev/null
[ ! -e "$STD_HOME/.claude/rules/desktop-rule.md" ]
printf '{"session_id":"desktop","tool_input":{"command":"npm test | tail -n 20"}}' |
  HOME="$STD_HOME" AGENTS_DIR="$STD_HOME/.agent-config" bash "$DESKTOP_TOOL/hooks/agents-md-hook.sh" pre-tool-use --agent claude |
  grep -Fq '"permissionDecision":"deny"'
HOME="$STD_HOME" bash "$CLI" sync --only rules --home "$STD_HOME" -q
[ -f "$STD_HOME/.claude/rules/desktop-rule.md" ]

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

if command -v node >/dev/null 2>&1; then
  OC_PLUGIN_PATH="$STD_HOME/.config/opencode/plugins/agents-md-guard.js"
  OC_WORKDIR="$STD_HOME"
  if [ "$IS_WINDOWS" = true ] && command -v cygpath >/dev/null 2>&1; then
    OC_PLUGIN_PATH="$(cygpath -m "$OC_PLUGIN_PATH")"
    OC_WORKDIR="$(cygpath -m "$OC_WORKDIR")"
  fi
  oc_out="$(HOME="$STD_HOME" AGENTS_DIR="$TMP_ROOT/no_hooks_here" OC_PLUGIN_PATH="$OC_PLUGIN_PATH" OC_WORKDIR="$OC_WORKDIR" node -e '
    import { pathToFileURL } from "node:url";
    import(pathToFileURL(process.env.OC_PLUGIN_PATH).href).then(async m => {
      const p = await m.AgentsMdGuardPlugin({ directory: process.env.OC_WORKDIR });
      try {
        await p["tool.execute.before"]({ tool: "bash" }, { args: { command: "npm test | tail" } });
        process.exit(1);
      } catch (e) {
        if (!String(e.message).includes("pipefail")) process.exit(2);
      }
      console.log("OPENCODE_OK");
    });
  ')"
  [ "$oc_out" = "OPENCODE_OK" ]
fi
pass "hook gates, auto-sync, diff-triage, and OpenCode sibling resolution"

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
  if grep -rn -E "$pat" "$REPO_SRC" --exclude-dir=.git --exclude-dir=.generated >/dev/null 2>&1; then
    echo "FAIL: privacy/hygiene pattern '$pat' matched in repo:" >&2
    grep -rn -E "$pat" "$REPO_SRC" --exclude-dir=.git --exclude-dir=.generated >&2
    bad_hits=1
  fi
done
[ "$bad_hits" -eq 0 ]

# Check LF line endings across all text files in repo
if find "$REPO_SRC" -type f -not -path '*/.git/*' -exec grep -l $'\r' {} + | grep -q .; then
  echo "FAIL: CRLF line endings detected" >&2
  exit 1
fi

# Check pure ASCII on Windows batch / PowerShell files
if LC_ALL=C grep -n $'[^ -~\t]' "$REPO_SRC/install.ps1" "$REPO_SRC/bin/agent-sync.ps1" "$REPO_SRC/bin/agent-sync.cmd" 2>/dev/null; then
  echo "FAIL: non-ASCII characters detected in Windows scripts" >&2
  exit 1
fi
pass "static privacy, zero-secret, LF, and Windows ASCII hygiene gates"

echo "ALL AGENT-SYNC E2E & HYGIENE CHECKS PASSED"
