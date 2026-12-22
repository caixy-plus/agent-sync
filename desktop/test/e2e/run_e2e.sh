#!/bin/bash
# Unified opaque-box E2E test runner for Agent Sync.
# Pure Bash 3.2+ & POSIX tools — zero Python, jq, or Node.js dependencies.
set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
E2E_DIR="$SCRIPT_DIR"
DESKTOP_DIR="$(cd -P "$E2E_DIR/../.." && pwd)"
REPO_ROOT="$(cd -P "$DESKTOP_DIR/.." && pwd)"

TIER="all"
TIER_EXPLICIT=0
FEATURE=""
HYGIENE_ONLY=0

usage() {
  cat <<'EOF'
Usage: run_e2e.sh [options]

With no selector, run init, sync and doctor in one disposable home.

Options:
  --tier=1|2|3|4|5|all Run the selected Flutter E2E tier
  --feature=F<01..20>  Filter E2E tests by feature ID (e.g., --feature=F08)
  --jobs=1             Use one Flutter test worker (the default)
  --hygiene-only       Run static privacy, secret, and LF hygiene checks only
  -h, --help           Show this help message
EOF
}

for arg in "$@"; do
  case "$arg" in
    --tier=*)
      TIER="${arg#--tier=}"
      TIER_EXPLICIT=1
      ;;
    --feature=*)
      FEATURE="${arg#--feature=}"
      ;;
    --jobs=1) ;;
    --jobs=*) echo "ERROR: this runner supports --jobs=1 only" >&2; exit 2 ;;
    --hygiene-only)
      HYGIENE_ONLY=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: unknown option: $arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done

case "$TIER" in
  1|2|3|4|5|all) ;;
  *)
    echo "ERROR: invalid --tier value '$TIER' (expected 1|2|3|4|5|all)" >&2
    exit 2
    ;;
esac

FEATURE_NUM=""
FEATURE_GREP_REGEX=""
FEATURE_NAME_REGEX=""
if [ -n "$FEATURE" ]; then
  case "$FEATURE" in
    F[1-9])
      FEATURE_NUM="${FEATURE#F}"
      FEATURE="F0${FEATURE_NUM}"
      ;;
    F0[1-9]|F1[0-9]|F20)
      FEATURE_NUM="${FEATURE#F}"
      FEATURE_NUM="${FEATURE_NUM#0}"
      ;;
    *)
      echo "ERROR: invalid --feature value '$FEATURE' (expected F01..F20)" >&2
      exit 2
      ;;
  esac
  if [ "$FEATURE_NUM" -le 9 ]; then
    FEATURE_GREP_REGEX="(^|[^A-Za-z0-9_])(F0${FEATURE_NUM}|F${FEATURE_NUM})([^0-9]|$)"
    FEATURE_NAME_REGEX="\\b(F0${FEATURE_NUM}|F${FEATURE_NUM})\\b"
  else
    FEATURE_GREP_REGEX="(^|[^A-Za-z0-9_])F${FEATURE_NUM}([^0-9]|$)"
    FEATURE_NAME_REGEX="\\bF${FEATURE_NUM}\\b"
  fi
fi

run_hygiene_gate() {
  local bad_hits=0
  local p_mac p_ghp p_sk p_aiza
  p_mac="/Us""ers/[A-Za-z0-9_-]+"
  p_ghp="gh""p_[A-Za-z0-9]{10,}"
  p_sk="(^|[^A-Za-z0-9_-])s""k-[A-Za-z0-9]{12,}"
  p_aiza="AI""za[0-9A-Za-z_-]{16,}"

  local pat
  for pat in "$p_mac" "$p_ghp" "$p_sk" "$p_aiza"; do
    if grep -rn -E "$pat" "$E2E_DIR" --exclude=".DS_Store" >/dev/null 2>&1; then
      echo "FAIL: hygiene pattern '$pat' matched inside $E2E_DIR:" >&2
      grep -rn -E "$pat" "$E2E_DIR" --exclude=".DS_Store" >&2
      bad_hits=1
    fi
  done

  # Keep the CR match inside Git on Windows, where a literal CR argument can be translated.
  local cr_files
  cr_files="$(git -C "$E2E_DIR" grep --no-index -l -P '\r' -- . ':!.DS_Store' || [ "$?" -eq 1 ])"
  if [ -n "$cr_files" ]; then
    echo "FAIL: CRLF line endings detected in $E2E_DIR:" >&2
    printf '%s\n' "$cr_files" >&2
    bad_hits=1
  fi

  if [ "$bad_hits" -ne 0 ]; then
    return 1
  fi
  echo "PASS: E2E hygiene gate (zero hardcoded user paths, zero secrets, zero CRLF)"
}

snapshot_host_paths() {
  local real_home="$1"
  local out_file="$2"
  local os_name
  os_name="$(uname -s)"

  : > "$out_file"

  local target
  for target in \
    "$real_home/.agent-config" \
    "$real_home/.gemini" \
    "$real_home/.claude" \
    "$real_home/.codex" \
    "$real_home/.cursor" \
    "$real_home/.config/opencode" \
    "$real_home/.agents/skills" \
    "$real_home/.minimax" \
    "$real_home/Library/LaunchAgents" \
    "${AGENT_SYNC_E2E_HOST_MINIMAX_DATA_DIR:-}" \
    "${AGENT_SYNC_E2E_HOST_MAVIS_DATA_DIR:-}"
  do
    [ -n "$target" ] || continue
    if [ ! -e "$target" ] && [ ! -L "$target" ]; then
      printf 'ABSENT|%s\n' "$target" >> "$out_file"
      continue
    fi
    printf 'PRESENT|%s\n' "$target" >> "$out_file"

    local raw_file
    raw_file="${out_file}.raw"
    : > "$raw_file"

    if [ "$target" = "$real_home/.gemini" ]; then
      # Exclude live IDE runtime dir (.gemini/antigravity) except antigravity/skills
      if [ "$os_name" = "Darwin" ]; then
        find "$target" \
          -path "$target/antigravity" -prune \
          -o -exec stat -f '%N|%m|%z|%HT' {} + 2>/dev/null > "$raw_file" || true
        if [ -e "$target/antigravity/skills" ] || [ -L "$target/antigravity/skills" ]; then
          find "$target/antigravity/skills" -exec stat -f '%N|%m|%z|%HT' {} + 2>/dev/null >> "$raw_file" || true
        fi
      else
        find "$target" \
          -path "$target/antigravity" -prune \
          -o -exec stat -c '%n|%Y|%s|%F' {} + 2>/dev/null > "$raw_file" || true
        if [ -e "$target/antigravity/skills" ] || [ -L "$target/antigravity/skills" ]; then
          find "$target/antigravity/skills" -exec stat -c '%n|%Y|%s|%F' {} + 2>/dev/null >> "$raw_file" || true
        fi
      fi
    elif [ "$target" = "$real_home/.agent-config" ]; then
      if [ "$os_name" = "Darwin" ]; then
        find "$target" ! -path "$target/.git" ! -name 'index.lock' \
          -exec stat -f '%N|%m|%z|%HT' {} + 2>/dev/null > "$raw_file" || true
      else
        find "$target" ! -path "$target/.git" ! -name 'index.lock' \
          -exec stat -c '%n|%Y|%s|%F' {} + 2>/dev/null > "$raw_file" || true
      fi
    elif [ "$target" = "$real_home/.codex" ]; then
      # Exclude live host Codex daemon telemetry/runtime noise while keeping
      # AGENTS.md, config.toml, hooks.json, skills/, and other config surfaces.
      if [ "$os_name" = "Darwin" ]; then
        find "$target" \
          \( -path "$target/skills" \
          -o -path "$target/ipc" \
          -o -path "$target/sessions" \
          -o -path "$target/shell_snapshots" \
          -o -path "$target/tmp" \
          -o -path "$target/.tmp" \
          -o -path "$target/sqlite" \
          -o -path "$target/thread-writer-locks" \
          -o -path "$target/project-metadata-locks" \
          -o -path "$target/cache" \
          -o -path "$target/node_repl" \
          -o -path "$target/browser/sessions" \) -prune \
          -o \( -path "$target" \
          -o -name 'logs_*.sqlite*' \
          -o -name 'memories_*.sqlite*' \
          -o -name '*.sqlite' \
          -o -name '*.sqlite-wal' \
          -o -name '*.sqlite-shm' \
          -o -name '*.sqlite-journal' \
          -o -name 'history.jsonl' \
          -o -name 'session_index.jsonl' \
          -o -name 'session_index.jsonl.*' \
          -o -name 'models_cache.json' \
          -o -name 'models_cache.json.*' \
          -o -name '.codex.lock' \
          -o -name '*.lock' \) \
          -o -exec stat -f '%N|%m|%z|%HT' {} + 2>/dev/null > "$raw_file" || true
        if [ -e "$target/skills" ] || [ -L "$target/skills" ]; then
          find "$target/skills" -exec stat -f '%N|%m|%z|%HT' {} + 2>/dev/null >> "$raw_file" || true
        fi
      else
        find "$target" \
          \( -path "$target/skills" \
          -o -path "$target/ipc" \
          -o -path "$target/sessions" \
          -o -path "$target/shell_snapshots" \
          -o -path "$target/tmp" \
          -o -path "$target/.tmp" \
          -o -path "$target/sqlite" \
          -o -path "$target/thread-writer-locks" \
          -o -path "$target/project-metadata-locks" \
          -o -path "$target/cache" \
          -o -path "$target/node_repl" \
          -o -path "$target/browser/sessions" \) -prune \
          -o \( -path "$target" \
          -o -name 'logs_*.sqlite*' \
          -o -name 'memories_*.sqlite*' \
          -o -name '*.sqlite' \
          -o -name '*.sqlite-wal' \
          -o -name '*.sqlite-shm' \
          -o -name '*.sqlite-journal' \
          -o -name 'history.jsonl' \
          -o -name 'session_index.jsonl' \
          -o -name 'session_index.jsonl.*' \
          -o -name 'models_cache.json' \
          -o -name 'models_cache.json.*' \
          -o -name '.codex.lock' \
          -o -name '*.lock' \) \
          -o -exec stat -c '%n|%Y|%s|%F' {} + 2>/dev/null > "$raw_file" || true
        if [ -e "$target/skills" ] || [ -L "$target/skills" ]; then
          find "$target/skills" -exec stat -c '%n|%Y|%s|%F' {} + 2>/dev/null >> "$raw_file" || true
        fi
      fi
    else
      if [ "$os_name" = "Darwin" ]; then
        find "$target" -exec stat -f '%N|%m|%z|%HT' {} + 2>/dev/null > "$raw_file" || true
      else
        find "$target" -exec stat -c '%n|%Y|%s|%F' {} + 2>/dev/null > "$raw_file" || true
      fi
    fi

    LC_ALL=C sort "$raw_file" >> "$out_file"
    rm -f "$raw_file"
  done
}

if [ "$HYGIENE_ONLY" -eq 1 ]; then
  run_hygiene_gate
  exit 0
fi

REAL_HOME="${HOME:-}"
if [ -z "$REAL_HOME" ]; then
  echo "ERROR: HOME is not set; cannot snapshot host isolation targets." >&2
  exit 1
fi

E2E_RUN_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/agent_sync_e2e_XXXXXX")"
PRE_SNAPSHOT="$E2E_RUN_ROOT/host_pre.snapshot"
POST_SNAPSHOT="$E2E_RUN_ROOT/host_post.snapshot"

cleanup() {
  rm -rf "$E2E_RUN_ROOT"
}
trap cleanup EXIT

# Preserve pub cache read-only outside temp HOME so offline flutter test works.
if [ -z "${PUB_CACHE:-}" ]; then
  if [ -d "$REAL_HOME/.pub-cache" ]; then
    export PUB_CACHE="$REAL_HOME/.pub-cache"
  elif [ -n "${LOCALAPPDATA:-}" ] && [ -d "$LOCALAPPDATA/Pub/Cache" ]; then
    export PUB_CACHE="$LOCALAPPDATA/Pub/Cache"
  fi
fi

ISOLATED_HOME="$E2E_RUN_ROOT/home"
ISOLATED_STATE="$E2E_RUN_ROOT/state"
mkdir -p "$ISOLATED_HOME" "$ISOLATED_STATE"

export AGENT_SYNC_E2E_REAL_HOME="$REAL_HOME"
export AGENT_SYNC_E2E_HOST_MINIMAX_DATA_DIR="${MINIMAX_DATA_DIR:-}"
export AGENT_SYNC_E2E_HOST_MAVIS_DATA_DIR="${MAVIS_DATA_DIR:-}"
export HOME="$ISOLATED_HOME"
export AGENTS_DIR="$ISOLATED_HOME/.agent-config"
export AGENT_SYNC_DESKTOP_STATE_DIR="$ISOLATED_STATE"
export AGENT_SYNC_TOOL_DIR="$REPO_ROOT"
export AGENTS_NO_NOTIFY=1
export AGENTS_NO_SCHEDULE_LOAD=1
export FLUTTER_SUPPRESS_ANALYTICS=true
unset MINIMAX_DATA_DIR MAVIS_DATA_DIR

if [ "$TIER_EXPLICIT" -eq 0 ] && [ -z "$FEATURE" ]; then
  cli="$REPO_ROOT/bin/agent-sync"
  bash "$cli" init --template standard >/dev/null
  bash "$cli" sync --quiet
  bash "$cli" doctor
  echo "PASS: CLI smoke test (init, sync, doctor)"
  exit 0
fi

run_hygiene_gate
snapshot_host_paths "$REAL_HOME" "$PRE_SNAPSHOT"

TIER_DIRS=()
if [ "$TIER" = "all" ]; then
  if [ -n "$FEATURE" ] && [ "$TIER_EXPLICIT" -eq 0 ]; then
    TIER_DIRS=("$E2E_DIR/tier1" "$E2E_DIR/tier2")
  else
    TIER_DIRS=("$E2E_DIR/tier1" "$E2E_DIR/tier2" "$E2E_DIR/tier3" "$E2E_DIR/tier4" "$E2E_DIR/tier5")
  fi
else
  TIER_DIRS=("$E2E_DIR/tier$TIER")
fi

TEST_FILES=()
FEAT_LOWER=""
if [ -n "$FEATURE" ]; then
  FEAT_LOWER="$(printf '%s' "$FEATURE" | tr '[:upper:]' '[:lower:]')"
fi

for tdir in "${TIER_DIRS[@]}"; do
  [ -d "$tdir" ] || continue
  while IFS= read -r fpath; do
    [ -z "$fpath" ] && continue
    if [ -n "$FEATURE" ]; then
      base_name="$(basename "$fpath")"
      case "$base_name" in
        *"$FEAT_LOWER"*)
          TEST_FILES+=("$fpath")
          ;;
        *)
          if grep -Eq "$FEATURE_GREP_REGEX" "$fpath" 2>/dev/null; then
            TEST_FILES+=("$fpath")
          fi
          ;;
      esac
    else
      TEST_FILES+=("$fpath")
    fi
  done < <(find "$tdir" -type f -name '*_test.dart' 2>/dev/null | LC_ALL=C sort)
done

TEST_RC=0
if [ "${#TEST_FILES[@]}" -eq 0 ]; then
  echo "INFO: no *_test.dart files found for tier='$TIER' feature='${FEATURE:-all}'; skipping flutter test."
else
  FLUTTER_ARGS=("test" "--no-pub" "--concurrency=1")
  echo "INFO: running ${#TEST_FILES[@]} test files (tier=$TIER, feature=${FEATURE:-all})."
  if [ -n "$FEATURE" ]; then
    FLUTTER_ARGS+=("--name" "$FEATURE_NAME_REGEX")
  fi
  FLUTTER_ARGS+=("${TEST_FILES[@]}")

  set +e
  (
    cd "$DESKTOP_DIR" && flutter "${FLUTTER_ARGS[@]}"
  )
  TEST_RC=$?
  set -e
fi

snapshot_host_paths "$REAL_HOME" "$POST_SNAPSHOT"
if ! diff -u "$PRE_SNAPSHOT" "$POST_SNAPSHOT" > "$E2E_RUN_ROOT/host_diff.txt"; then
  echo "FAIL: host isolation breach detected in real user home ($REAL_HOME):" >&2
  cat "$E2E_RUN_ROOT/host_diff.txt" >&2
  exit 1
fi
echo "PASS: host isolation guard verified 0 mutations under $REAL_HOME"

exit "$TEST_RC"
