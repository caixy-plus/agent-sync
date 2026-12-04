#!/bin/bash
# Unified cross-agent sync for ~/.agent-config/ — links, skills, modular rules,
# lifecycle hooks, and silent OS file watcher (macOS launchd WatchPaths / Linux systemd .path).
# Pure Bash 3.2+ & POSIX awk/shasum — zero Python, jq, or Node.js dependencies.
# Covers: Antigravity (AGY), Claude Code, Codex, Cursor, OpenCode
# across macOS, Linux, WSL2, and Windows (Git Bash / PowerShell .ps1 wrapper).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL_DIR="${AGENT_SYNC_TOOL_DIR:-$(cd -P "$SCRIPT_DIR/.." && pwd)}"
# shellcheck source=platform.sh
. "$SCRIPT_DIR/platform.sh"

MODE="sync"
WATCH_ACTION="install"
ONLY="all"
TARGET_HOME="$HOME"
AGENTS_DIR=""
RUN_TS="$(timestamp)"
VERBOSITY="default"   # default (actions only) | quiet | triggered | verbose
NO_LOAD=false
ADOPT_SKILLS=false

WATCH_LABEL="com.agent-sync.auto-sync"
MARKER_PREFIX="<!-- managed-by: agent-sync"
LEGACY_MARKER_PREFIX="<!-- managed-by: ~/.agent-config/scripts/sync-agent-links.sh"
LEGACY_MARKER_PREFIX_2="<!-- managed-by: ~/.agents/scripts/sync-agent-links.sh"
MANAGED_HOOK_TAG="agents-md-hook.sh"

usage() {
  cat <<'EOF'
Usage:
  agent-sync sync [OPTIONS]                         Sync links, skills, rules, and hooks
  agent-sync watch <install|uninstall|status>       Manage silent OS file watcher

Options:
  --only <all|links|rules|hooks|agents>  Run only one sync phase (default: all)
  --adopt                                Adopt local skills and rules into the canonical configuration
  --home <dir>                           Target home directory (default: $HOME)
  --agents-dir <dir>                     Canonical .agent-config directory (default: <home>/.agent-config)
  --timestamp <ts>                       Override backup/conflict timestamp
  -q, --quiet                            Silent on success; emit only warnings/conflicts/errors
  --triggered                            Silent trigger mode (shared lock + log errors to .generated/sync.log)
  -v, --verbose                          Print full summary output
  --no-load                              With `watch`: write config without activating OS service
  -h, --help                             Show this help message and exit
EOF
}

if [ $# -gt 0 ] && [ "$1" = "watch" ]; then
  MODE="watch"
  shift
  if [ $# -gt 0 ]; then
    case "$1" in
      install|uninstall|status)
        WATCH_ACTION="$1"
        shift
        ;;
    esac
  fi
fi

while [ $# -gt 0 ]; do
  case "$1" in
    --only)
      ONLY="${2:-}"
      shift 2
      ;;
    --home)
      TARGET_HOME="${2:-}"
      shift 2
      ;;
    --agents-dir)
      AGENTS_DIR="${2:-}"
      shift 2
      ;;
    --timestamp)
      RUN_TS="${2:-}"
      shift 2
      ;;
    -q|--quiet)
      VERBOSITY="quiet"
      shift
      ;;
    --triggered)
      VERBOSITY="triggered"
      shift
      ;;
    -v|--verbose)
      VERBOSITY="verbose"
      shift
      ;;
    --adopt)
      ADOPT_SKILLS=true
      shift
      ;;
    --no-load)
      NO_LOAD=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

case "$ONLY" in
  all|links|rules|hooks|agents) ;;
  *) echo "ERROR: invalid --only value: $ONLY (expected all|links|rules|hooks|agents)" >&2; exit 1 ;;
esac

mkdir -p "$TARGET_HOME"
TARGET_HOME="$(cd -P "$TARGET_HOME" && pwd)"
if [ -z "$AGENTS_DIR" ]; then
  AGENTS_DIR="$TARGET_HOME/.agent-config"
fi
if [ -d "$AGENTS_DIR" ]; then
  AGENTS_DIR="$(cd -P "$AGENTS_DIR" && pwd)"
fi

SRC_AGENTS="$AGENTS_DIR/global/instructions.md"
SRC_CLAUDE_MD="$AGENTS_DIR/global/claude/instructions.md"
SRC_CLAUDE_REF="$AGENTS_DIR/global/claude/reference"
SRC_SKILLS_EXCLUDE="$AGENTS_DIR/skills/skills-exclude.md"
SRC_RULES="$AGENTS_DIR/rules"
SRC_SKILLS="$AGENTS_DIR/skills"
SRC_SUBAGENTS="$AGENTS_DIR/agents"

# Unified temp workspace + shared lock cleanup (prevents overlapping PostToolUse & WatchPaths runs).
TMP_WORK=""
LOCK_DIR="$AGENTS_DIR/.generated/sync.lock"
LOCK_HELD=false

cleanup_all() {
  if [ -n "$TMP_WORK" ] && [ -d "$TMP_WORK" ]; then
    rm -rf "$TMP_WORK" 2>/dev/null || true
  fi
  if [ "$LOCK_HELD" = true ]; then
    rmdir "$LOCK_DIR" 2>/dev/null || true
    LOCK_HELD=false
  fi
}
trap cleanup_all EXIT

init_tmp_work() {
  if [ -z "$TMP_WORK" ]; then
    TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/sync-agent-links.XXXXXX")"
  fi
}

dir_mtime() {
  local mtime
  # GNU stat treats -f as a filesystem query and can emit text before failing.
  mtime="$(stat -c %Y "$1" 2>/dev/null)" || mtime="$(stat -f %m "$1" 2>/dev/null)" || mtime=0
  printf '%s\n' "$mtime"
}

acquire_sync_lock() {
  mkdir -p "$AGENTS_DIR/.generated" 2>/dev/null || true
  local attempt=0 now mt age
  while [ "$attempt" -lt 4 ]; do
    if mkdir "$LOCK_DIR" 2>/dev/null; then
      LOCK_HELD=true
      return 0
    fi
    now="$(date +%s)"
    mt="$(dir_mtime "$LOCK_DIR")"
    case "$mt" in ''|*[!0-9]*) mt=0 ;; esac
    age=$((now - mt))
    if [ "$mt" -gt 0 ] && [ "$age" -gt 300 ] && rmdir "$LOCK_DIR" 2>/dev/null; then
      continue
    fi
    attempt=$((attempt + 1))
    sleep 1
  done
  return 1
}

log_info() {
  if [ "$VERBOSITY" = "default" ] || [ "$VERBOSITY" = "verbose" ]; then
    printf '%s\n' "$*"
  fi
}

log_summary() {
  if [ "$VERBOSITY" = "verbose" ]; then
    printf '%s\n' "$*"
  fi
}

log_warn() {
  printf '%s\n' "$*" >&2
}

xml_escape() {
  printf '%s' "$1" | awk '
    BEGIN { ORS = "" }
    {
      if (NR > 1) printf "\n"
      s = $0
      gsub(/&/, "\\&amp;", s)
      gsub(/</, "\\&lt;", s)
      gsub(/>/, "\\&gt;", s)
      printf "%s", s
    }
  '
}

should_activate_live() {
  if [ "$NO_LOAD" = true ] || [ "${AGENTS_NO_SCHEDULE_LOAD:-0}" = "1" ]; then
    return 1
  fi
  local u real_home=""
  u="$(id -un 2>/dev/null || true)"
  if [ -n "$u" ]; then
    real_home="$(eval "printf '%s' ~$u" 2>/dev/null || true)"
    if [ -n "$real_home" ] && [ -d "$real_home" ]; then
      real_home="$(cd -P "$real_home" 2>/dev/null && pwd || printf '%s' "$real_home")"
    fi
  fi
  if [ -n "$real_home" ] && [ "$TARGET_HOME" != "$real_home" ]; then
    return 1
  fi
  return 0
}

# ==============================================================================
# PHASE 1: Global Instructions & Skills Links
# ==============================================================================

adopt_real_skills() {
  local dir="$1"
  local label="$2"
  [ -d "$dir" ] && ! is_link_or_junction "$dir" || return 0
  local entry name
  for entry in "$dir"/*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    is_link_or_junction "$entry" && continue
    [ -d "$entry" ] || continue
    [ -f "$entry/SKILL.md" ] || continue
    name="${entry##*/}"
    case "$name" in
      .*|*.conflict-*|*.bak-*) continue ;;
    esac
    if [ -e "$SRC_SKILLS/$name" ]; then
      mv "$entry" "${entry}.conflict-${RUN_TS}"
      log_warn "conflict: $name already exists in $SRC_SKILLS; $label copy set aside"
    else
      mv "$entry" "$SRC_SKILLS/$name"
      log_info "adopted from $label: $name"
    fi
  done
}

load_excluded_skills() {
  local exclude_file="${1:-}"
  local target="${2:-all}"
  [ -n "$exclude_file" ] && [ -f "$exclude_file" ] || return 0
  awk -v target="$target" '
    function trim(s) {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
      return s
    }
    BEGIN { active = 0 }
    {
      line = $0
      sub(/\r$/, "", line)
      if (line ~ /^[[:space:]]*##[[:space:]]+/) {
        hdr = line
        sub(/^[[:space:]]*##[[:space:]]+/, "", hdr)
        sub(/[[:space:]]*(\(|—|--|:).*$/, "", hdr)
        hdr = tolower(trim(hdr))
        n = split(hdr, toks, /[,\/[:space:]]+/)
        active = 0
        for (i = 1; i <= n; i++) {
          t = toks[i]
          if (t == "antigravity") t = "agy"
          else if (t == "claude-code") t = "claude"
          else if (t == "codex-cli") t = "codex"
          else if (t == "shared" || t == "agents") t = "public"
          else if (t == "global" || t == "*") t = "all"
          if (t == target || t == "all") {
            active = 1
            break
          }
        }
        next
      }
      sub(/#.*$/, "", line)
      line = trim(line)
      if (line == "" || line ~ /^>/ || line ~ /^<!--/) next
      if (!active) next
      is_bullet = 0
      if (line ~ /^[-*][[:space:]]+/) {
        is_bullet = 1
        sub(/^[-*][[:space:]]+/, "", line)
        sub(/[[:space:]]+(—|--|:).*$/, "", line)
        line = trim(line)
      }
      if (substr(line, 1, 1) == "`" && substr(line, length(line), 1) == "`" && length(line) >= 2) {
        line = substr(line, 2, length(line) - 2)
        line = trim(line)
      }
      if (line ~ /^[A-Za-z0-9._-]+$/ && (is_bullet || line !~ /[[:space:]]/)) {
        if (!seen[line]++) print line
      }
    }
  ' "$exclude_file"
}

is_name_in_list() {
  local needle="$1"
  local list="$2"
  [ -n "$list" ] || return 1
  case "$list" in
    *$'\n'"$needle"$'\n'*) return 0 ;;
    *) return 1 ;;
  esac
}

sync_per_skill_links() {
  local target_dir="$1"
  local excluded_list="${2:-}"
  local real_src_skills real_target_dir
  real_src_skills="$(cd -P "$SRC_SKILLS" 2>/dev/null && pwd || printf '%s' "$SRC_SKILLS")"
  if is_link_or_junction "$target_dir"; then
    if ! is_same_dir_link "$SRC_SKILLS" "$target_dir"; then
      log_warn "skill target uses a custom directory link; left untouched: $target_dir"
      return 0
    fi
    remove_link "$target_dir"
  fi
  [ -d "$target_dir" ] || mkdir -p "$target_dir"
  real_target_dir="$(cd -P "$target_dir" 2>/dev/null && pwd || printf '%s' "$target_dir")"
  if [ "$real_target_dir" = "$real_src_skills" ]; then
    return 0
  fi

  local skill name link target_real
  for skill in "$SRC_SKILLS"/*; do
    [ -d "$skill" ] || continue
    [ -f "$skill/SKILL.md" ] || continue
    name="${skill##*/}"
    case "$name" in .*|*.bak-*|*.conflict-*) continue ;; esac
    if is_name_in_list "$name" "$excluded_list"; then
      continue
    fi
    if [ -e "$target_dir/$name" ] || [ -L "$target_dir/$name" ]; then
      if ! is_same_dir_link "$skill" "$target_dir/$name"; then
        log_warn "skill target already occupied; left untouched: $target_dir/$name"
      fi
      continue
    fi
    safe_dir_link "${skill%/}" "$target_dir/$name" "$RUN_TS"
  done

  for link in "$target_dir"/*; do
    [ -e "$link" ] || [ -L "$link" ] || continue
    is_link_or_junction "$link" || continue
    name="${link##*/}"
    if [ ! -d "$link" ]; then
      case "$(readlink "$link" 2>/dev/null || true)" in
        "$SRC_SKILLS/$name"|"$real_src_skills/$name") remove_link "$link" ;;
      esac
      continue
    fi
    target_real="$(cd -P "$link" 2>/dev/null && pwd || true)"
    case "$target_real" in
      "$real_src_skills"/*)
        if is_name_in_list "$name" "$excluded_list"; then
          remove_link "$link"
          log_info "pruned excluded link: $link"
        elif [ ! -f "$SRC_SKILLS/$name/SKILL.md" ]; then
          remove_link "$link"
          log_info "pruned stale link: $link"
        fi
        ;;
    esac
  done
}

prune_native_skill_dir() {
  local dir="$1"
  if is_link_or_junction "$dir"; then
    local target
    target="$(readlink "$dir" 2>/dev/null || true)"
    case "$target" in
      "$SRC_SKILLS"|"$SRC_SKILLS"/|"$TARGET_HOME/.agents/skills"|"$TARGET_HOME/.agents/skills"/|"$TARGET_HOME/.claude/skills"|"$TARGET_HOME/.claude/skills"/)
        remove_link "$dir"
        log_info "removed redundant dir link: $dir -> $target"
        ;;
    esac
    return 0
  fi
  [ -d "$dir" ] || return 0
  local link target
  for link in "$dir"/*; do
    [ -e "$link" ] || [ -L "$link" ] || continue
    is_link_or_junction "$link" || continue
    target="$(readlink "$link" 2>/dev/null || true)"
    case "$target" in
      "$SRC_SKILLS/${link##*/}"|"$TARGET_HOME/.agents/skills/${link##*/}"|"$TARGET_HOME/.claude/skills/${link##*/}"|"$TARGET_HOME/.claude/skills-library/${link##*/}")
        remove_link "$link"
        log_info "pruned redundant link: $link -> $target"
        ;;
    esac
  done
}

count_skills() {
  local d="$1" n=0 e
  [ -d "$d" ] || { echo 0; return 0; }
  for e in "$d"/*; do
    [ -e "$e" ] || continue
    [ -d "$e" ] || continue
    [ -f "$e/SKILL.md" ] || continue
    case "${e##*/}" in .*|*.bak-*|*.conflict-*) continue ;; esac
    n=$((n + 1))
  done
  echo "$n"
}

count_excluded() {
  local excluded_list="${1:-}"
  [ -n "$excluded_list" ] || { echo 0; return 0; }
  local n=0 skill name
  for skill in "$SRC_SKILLS"/*; do
    [ -d "$skill" ] || continue
    [ -f "$skill/SKILL.md" ] || continue
    name="${skill##*/}"
    case "$name" in .*|*.bak-*|*.conflict-*) continue ;; esac
    if is_name_in_list "$name" "$excluded_list"; then
      n=$((n + 1))
    fi
  done
  echo "$n"
}

PUBLIC_EXCLUDED_LIST=""
CLAUDE_EXCLUDED_LIST=""
AGY_EXCLUDED_LIST=""
CODEX_EXCLUDED_LIST=""

sync_codex_excluded_skills() {
  local config_toml="$1"
  local excluded_list="${2:-}"
  init_tmp_work
  local skills_tmp="$TMP_WORK/codex_excl_skills.txt"
  local base_tmp="$TMP_WORK/codex_toml_base.txt"
  local out_tmp="$TMP_WORK/codex_toml_out.txt"
  local begin_m="# BEGIN managed-by: agent-sync (skills-exclude)"
  local end_m="# END managed-by: agent-sync (skills-exclude)"
  local leg_begin_m="# BEGIN managed-by: ~/.agent-config/scripts/sync-agent-links.sh (skills-exclude)"
  local leg_end_m="# END managed-by: ~/.agent-config/scripts/sync-agent-links.sh (skills-exclude)"

  : > "$skills_tmp"
  if [ -n "$excluded_list" ]; then
    printf '%s' "$excluded_list" | awk 'NF && !seen[$0]++' > "$skills_tmp"
  fi

  if [ ! -f "$config_toml" ] && [ ! -s "$skills_tmp" ]; then
    return 0
  fi

  : > "$base_tmp"
  if [ -f "$config_toml" ]; then
    awk -v begin_m="$begin_m" -v end_m="$end_m" -v leg_begin_m="$leg_begin_m" -v leg_end_m="$leg_end_m" '
      BEGIN { in_blk = 0; n = 0 }
      {
        line = $0
        sub(/\r$/, "", line)
        if (line == begin_m || line == leg_begin_m) { in_blk = 1; next }
        if (in_blk) {
          if (line == end_m || line == leg_end_m) in_blk = 0
          next
        }
        lines[++n] = line
      }
      END {
        while (n > 0 && lines[n] == "") n--
        for (i = 1; i <= n; i++) print lines[i]
      }
    ' "$config_toml" > "$base_tmp"
  fi

  {
    if [ -s "$base_tmp" ]; then
      cat "$base_tmp"
    fi
    if [ -s "$skills_tmp" ]; then
      [ -s "$base_tmp" ] && echo ""
      echo "$begin_m"
      local sk esc_sk
      while IFS= read -r sk; do
        [ -n "$sk" ] || continue
        esc_sk="$(printf '%s' "$sk" | sed 's/\\/\\\\/g; s/"/\\"/g')"
        echo "[[skills.config]]"
        printf 'name = "%s"\n' "$esc_sk"
        echo "enabled = false"
      done < "$skills_tmp"
      echo "$end_m"
    fi
  } > "$out_tmp"

  if [ -f "$config_toml" ] && [ ! -L "$config_toml" ] && cmp -s "$out_tmp" "$config_toml"; then
    return 0
  fi
  mkdir -p "$(dirname "$config_toml")"
  (
    umask 077
    if [ -f "$config_toml" ]; then
      cat "$out_tmp" > "$config_toml"
    else
      cp "$out_tmp" "$config_toml"
      chmod 600 "$config_toml" 2>/dev/null || true
    fi
  )
}

# AGY also discovers the public ~/.agents/skills/ globally, so per-skill link
# pruning alone cannot hide a public skill from it. A top-level "exclude" list in
# ~/.gemini/config/skills.json filters skills by name across AGY discovery
# sources (verified empirically; not in AGY's bundled docs). JSON has no comment
# syntax, so ownership is structural: we only rewrite/delete a file whose layout
# is exactly the one generated below, and leave any user-authored file alone.
sync_agy_skills_json() {
  local json="$1"
  local excluded_list="${2:-}"
  init_tmp_work
  local names_tmp="$TMP_WORK/agy_excl_names.txt"
  local skel_tmp="$TMP_WORK/agy_skills_json_skel.txt"
  local out_tmp="$TMP_WORK/agy_skills_json_out.txt"

  : > "$names_tmp"
  if [ -n "$excluded_list" ]; then
    printf '%s' "$excluded_list" | awk 'NF && !seen[$0]++' > "$names_tmp"
  fi

  local managed=false
  if [ -e "$json" ] || [ -L "$json" ]; then
    if [ -f "$json" ] && [ ! -L "$json" ]; then
      tr -d '\r' < "$json" | grep -Ev '^    "[A-Za-z0-9._-]+",?$' > "$skel_tmp" || true
      if printf '{\n  "exclude": [\n  ]\n}\n' | cmp -s - "$skel_tmp"; then
        managed=true
      fi
    fi
    if [ "$managed" != true ]; then
      if [ -s "$names_tmp" ]; then
        log_info "skipped user-owned AGY skills.json (add a top-level \"exclude\" list manually): $json"
      fi
      return 0
    fi
  fi

  if [ ! -s "$names_tmp" ]; then
    if [ "$managed" = true ]; then
      rm -f "$json"
      log_info "removed managed AGY skills.json (no agy exclusions): $json"
    fi
    return 0
  fi

  {
    echo "{"
    echo '  "exclude": ['
    awk 'NR > 1 { print prev "," } { prev = "    \"" $0 "\"" } END { if (NR) print prev }' "$names_tmp"
    echo "  ]"
    echo "}"
  } > "$out_tmp"

  if [ "$managed" = true ] && cmp -s "$out_tmp" "$json"; then
    return 0
  fi
  mkdir -p "$(dirname "$json")"
  cat "$out_tmp" > "$json"
  log_info "updated AGY skills.json exclusions: $json"
}

run_sync_links() {
  if [ ! -f "$SRC_AGENTS" ]; then
    echo "ERROR: $SRC_AGENTS not found" >&2
    exit 1
  fi
  mkdir -p "$SRC_SKILLS" "$SRC_RULES"

  if [ "$ADOPT_SKILLS" = true ]; then
    adopt_real_skills "$TARGET_HOME/.agents/skills" "public"
    adopt_real_skills "$TARGET_HOME/.claude/skills" "claude"
    adopt_real_skills "$TARGET_HOME/.gemini/config/skills" "agy"
    adopt_real_skills "$TARGET_HOME/.codex/skills" "codex"
    adopt_real_skills "$TARGET_HOME/.cursor/skills" "cursor"
    adopt_real_skills "$TARGET_HOME/.config/opencode/skills" "opencode"
    adopt_real_skills "$TARGET_HOME/.gemini/antigravity-cli/skills" "agy-cli"
  fi

  safe_file_link "$SRC_AGENTS" "$TARGET_HOME/.gemini/config/AGENTS.md" "$RUN_TS"
  safe_file_link "$SRC_AGENTS" "$TARGET_HOME/.gemini/GEMINI.md" "$RUN_TS"
  if [ -f "$SRC_CLAUDE_MD" ]; then
    safe_file_link "$SRC_CLAUDE_MD" "$TARGET_HOME/.claude/CLAUDE.md" "$RUN_TS"
  fi
  if [ -d "$SRC_CLAUDE_REF" ]; then
    safe_dir_link "$SRC_CLAUDE_REF" "$TARGET_HOME/.claude/reference" "$RUN_TS"
  fi
  safe_file_link "$SRC_AGENTS" "$TARGET_HOME/.codex/AGENTS.md" "$RUN_TS"
  safe_file_link "$SRC_AGENTS" "$TARGET_HOME/.cursor/AGENTS.md" "$RUN_TS"
  safe_file_link "$SRC_AGENTS" "$TARGET_HOME/.config/opencode/AGENTS.md" "$RUN_TS"

  PUBLIC_EXCLUDED_LIST=""
  CLAUDE_EXCLUDED_LIST=""
  AGY_EXCLUDED_LIST=""
  CODEX_EXCLUDED_LIST=""
  if [ -f "$SRC_SKILLS_EXCLUDE" ]; then
    local raw_excl
    raw_excl="$(load_excluded_skills "$SRC_SKILLS_EXCLUDE" "public")"
    if [ -n "$raw_excl" ]; then
      PUBLIC_EXCLUDED_LIST=$'\n'"$raw_excl"$'\n'
    fi
    raw_excl="$(load_excluded_skills "$SRC_SKILLS_EXCLUDE" "claude")"
    if [ -n "$raw_excl" ]; then
      CLAUDE_EXCLUDED_LIST=$'\n'"$raw_excl"$'\n'
    fi
    raw_excl="$(load_excluded_skills "$SRC_SKILLS_EXCLUDE" "agy")"
    if [ -n "$raw_excl" ]; then
      AGY_EXCLUDED_LIST=$'\n'"$raw_excl"$'\n'
    fi
    raw_excl="$(load_excluded_skills "$SRC_SKILLS_EXCLUDE" "codex")"
    if [ -n "$raw_excl" ]; then
      CODEX_EXCLUDED_LIST=$'\n'"$raw_excl"$'\n'
    fi
  fi

  # Public ~/.agents/skills/ gets per-skill symlinks from ~/.agent-config/skills/
  # (third-party skill folders/links already there stay untouched).
  sync_per_skill_links "$TARGET_HOME/.agents/skills" "$PUBLIC_EXCLUDED_LIST"
  # Agents without native ~/.agents/skills/ discovery also get per-skill links:
  sync_per_skill_links "$TARGET_HOME/.claude/skills" "$CLAUDE_EXCLUDED_LIST"
  sync_per_skill_links "$TARGET_HOME/.gemini/config/skills" "$AGY_EXCLUDED_LIST"
  sync_agy_skills_json "$TARGET_HOME/.gemini/config/skills.json" "$AGY_EXCLUDED_LIST"
  sync_codex_excluded_skills "$TARGET_HOME/.codex/config.toml" "$CODEX_EXCLUDED_LIST"

  prune_native_skill_dir "$TARGET_HOME/.codex/skills"
  prune_native_skill_dir "$TARGET_HOME/.cursor/skills"
  prune_native_skill_dir "$TARGET_HOME/.config/opencode/skills"
  prune_native_skill_dir "$TARGET_HOME/.gemini/antigravity-cli/skills"
  refresh_installed_watcher_if_stale
}

print_links_summary() {
  [ "$VERBOSITY" = "verbose" ] || return 0
  local consolidated="$AGENTS_DIR/.generated/AGENTS.consolidated.md"
  echo "OK — global rules synced:"
  local p
  for p in \
    "$TARGET_HOME/.gemini/config/AGENTS.md" \
    "$TARGET_HOME/.gemini/GEMINI.md" \
    "$TARGET_HOME/.claude/CLAUDE.md" \
    "$TARGET_HOME/.codex/AGENTS.md" \
    "$TARGET_HOME/.cursor/AGENTS.md" \
    "$TARGET_HOME/.config/opencode/AGENTS.md"; do
    printf "  %s -> %s\n" "$p" "$(describe_file_link "$p" "$SRC_AGENTS" "$consolidated" "$SRC_CLAUDE_MD")"
  done

  local pub_excluded agy_excluded cc_excluded codex_excluded
  pub_excluded="$(count_excluded "$PUBLIC_EXCLUDED_LIST")"
  agy_excluded="$(count_excluded "$AGY_EXCLUDED_LIST")"
  cc_excluded="$(count_excluded "$CLAUDE_EXCLUDED_LIST")"
  codex_excluded="$(printf '%s' "$CODEX_EXCLUDED_LIST" | awk 'NF && !seen[$0]++ { c++ } END { print c + 0 }')"
  echo "OK — skills synced:"
  echo "  canonical (~/.agent-config/skills): $(count_skills "$SRC_SKILLS") skills"
  if [ "$pub_excluded" -gt 0 ]; then
    echo "  public (~/.agents/skills):          $(count_skills "$TARGET_HOME/.agents/skills") skills (native: AGY, Codex, Cursor, OpenCode; $pub_excluded excluded via skills/skills-exclude.md)"
  else
    echo "  public (~/.agents/skills):          $(count_skills "$TARGET_HOME/.agents/skills") skills (native: AGY, Codex, Cursor, OpenCode)"
  fi
  if [ "$agy_excluded" -gt 0 ]; then
    echo "  AGY (~/.gemini/config/skills):      $(count_skills "$TARGET_HOME/.gemini/config/skills") links ($agy_excluded excluded via skills/skills-exclude.md; public copies hidden via skills.json)"
  else
    echo "  AGY (~/.gemini/config/skills):      $(count_skills "$TARGET_HOME/.gemini/config/skills") links"
  fi
  if [ "$cc_excluded" -gt 0 ]; then
    echo "  Claude Code (~/.claude/skills):     $(count_skills "$TARGET_HOME/.claude/skills") links ($cc_excluded excluded via skills/skills-exclude.md)"
  else
    echo "  Claude Code (~/.claude/skills):     $(count_skills "$TARGET_HOME/.claude/skills") links"
  fi
  if [ "$codex_excluded" -gt 0 ]; then
    echo "  Codex (~/.codex/config.toml):       $codex_excluded excluded via skills/skills-exclude.md"
  fi
}

# ==============================================================================
# PHASE 2: Bidirectional Modular Rules Sync & 5-Agent Consolidation
# ==============================================================================

sha256_file_12() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print substr($1, 1, 12)}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print substr($1, 1, 12)}'
  else
    openssl dgst -sha256 "$1" | awk '{print substr($NF, 1, 12)}'
  fi
}

yaml_quote() {
  printf '%s\n' "$1" | awk 'NR==1 { gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); printf "\"%s\"", $0 }'
}

has_line() {
  grep -Fxq -- "$1" "$2" 2>/dev/null
}

is_managed_rule_file() {
  grep -Fq "$MARKER_PREFIX" "$1" 2>/dev/null ||
    grep -Fq "$LEGACY_MARKER_PREFIX" "$1" 2>/dev/null ||
    grep -Fq "$LEGACY_MARKER_PREFIX_2" "$1" 2>/dev/null
}

strip_marker_to_file() {
  local infile="$1" stripped_out="$2" meta_out="$3"
  awk -v stripped_out="$stripped_out" -v meta_out="$meta_out" '
    { lines[++n] = $0 }
    END {
      managed = 0; src = ""; rsha = ""; ssha = ""; marker_idx = 0
      for (i = 1; i <= n; i++) {
        t = lines[i]; sub(/\r$/, "", t)
        if (marker_idx == 0 && t ~ /^<!-- managed-by: (agent-sync|~\/(\.agent-config|\.agents)\/scripts\/sync-agent-links\.sh);[[:space:]]*source:/) {
          managed = 1; marker_idx = i; tmp = t
          sub(/^<!-- managed-by: (agent-sync|~\/(\.agent-config|\.agents)\/scripts\/sync-agent-links\.sh);[[:space:]]*source:[[:space:]]*/, "", tmp)
          sub(/[[:space:]]*-->[[:space:]]*$/, "", tmp)
          cnt = split(tmp, parts, ";")
          src = parts[1]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", src)
          for (p = 2; p <= cnt; p++) {
            kv = parts[p]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", kv)
            if (kv ~ /^render-sha256:[[:space:]]*/) { sub(/^render-sha256:[[:space:]]*/, "", kv); rsha = kv }
            else if (kv ~ /^source-sha256:[[:space:]]*/) { sub(/^source-sha256:[[:space:]]*/, "", kv); ssha = kv }
          }
        }
      }
      print managed > meta_out
      print src > meta_out
      print rsha > meta_out
      print ssha > meta_out
      close(meta_out)

      skip_next_blank = 0
      for (i = 1; i <= n; i++) {
        if (i == marker_idx) { skip_next_blank = 1; continue }
        if (skip_next_blank) {
          t = lines[i]; sub(/\r$/, "", t); skip_next_blank = 0
          if (t == "") continue
        }
        printf "%s\n", lines[i] > stripped_out
      }
      close(stripped_out)
    }
  ' "$infile"
}

parse_rule_file() {
  local mode="$1" infile="$2" meta_out="$3" body_out="$4"
  awk -v mode="$mode" -v infile="$infile" -v meta_out="$meta_out" -v body_out="$body_out" '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    function unquote(s,    fc, lc) {
      s = trim(s)
      if (length(s) >= 2) {
        fc = substr(s, 1, 1); lc = substr(s, length(s), 1)
        if (fc == "\"" && lc == "\"") {
          s = substr(s, 2, length(s) - 2); gsub(/\\"/, "\"", s); gsub(/\\\\/, "\\", s)
        } else if (fc == "\047" && lc == "\047") {
          s = substr(s, 2, length(s) - 2)
        }
      }
      return s
    }
    function add_csv_paths(raw,    m, k, arr, item) {
      raw = trim(raw)
      if (substr(raw, 1, 1) == "[" && substr(raw, length(raw), 1) == "]") raw = substr(raw, 2, length(raw) - 2)
      else raw = unquote(raw)
      m = split(raw, arr, ",")
      for (k = 1; k <= m; k++) {
        item = unquote(arr[k])
        if (item != "") paths[++pcount] = item
      }
    }
    { line = $0; sub(/\r$/, "", line); lines[++n] = line }
    END {
      end_fm = 0
      if (n >= 2 && lines[1] == "---") {
        for (i = 2; i <= n; i++) if (lines[i] == "---") { end_fm = i; break }
      }
      raw_trig = ""; desc = ""; always_apply = ""; pcount = 0; in_list = 0
      if (end_fm > 0) {
        for (i = 2; i < end_fm; i++) {
          ln = lines[i]; st = trim(ln)
          if (st == "" || substr(st, 1, 1) == "#") continue
          if (in_list && ln ~ /^[[:space:]]*-[[:space:]]+/) {
            item = ln; sub(/^[[:space:]]*-[[:space:]]+/, "", item); item = unquote(item)
            if (item != "") paths[++pcount] = item
            continue
          }
          in_list = 0; colon = index(ln, ":")
          if (colon == 0) continue
          key = trim(substr(ln, 1, colon - 1)); val = trim(substr(ln, colon + 1))
          if (key !~ /^[A-Za-z0-9_-]+$/) continue
          if (key == "trigger") raw_trig = unquote(val)
          else if (key == "description") desc = unquote(val)
          else if (key == "alwaysApply") always_apply = tolower(unquote(val))
          else if (key == "paths" || key == "globs" || key == "glob") {
            if (val == "") in_list = 1
            else add_csv_paths(val)
          }
        }
        bstart = end_fm + 1
      } else {
        bstart = 1
      }
      while (bstart <= n && lines[bstart] == "") bstart++
      bend = n
      while (bend >= bstart && lines[bend] == "") bend--

      printf "" > body_out
      for (i = bstart; i <= bend; i++) printf "%s\n", lines[i] >> body_out
      close(body_out)

      if (mode == "canonical") {
        trig = (raw_trig != "" ? raw_trig : "always_on")
        if (trig != "always_on" && trig != "glob" && trig != "model_decision" && trig != "manual") {
          printf "ERROR: invalid trigger \047%s\047 in %s\n", trig, infile > "/dev/stderr"; exit 2
        }
        if (trig == "glob" && pcount == 0) {
          printf "ERROR: trigger \047glob\047 requires non-empty paths in %s\n", infile > "/dev/stderr"; exit 2
        }
      } else if (mode == "claude") {
        trig = (pcount > 0 ? "glob" : "always_on"); desc = ""
      } else if (mode == "cursor") {
        if (always_apply == "true") trig = "always_on"
        else if (pcount > 0) trig = "glob"
        else if (desc != "") trig = "model_decision"
        else if (end_fm == 0) trig = "always_on"
        else trig = "manual"
      } else {
        trig = (raw_trig != "" ? raw_trig : (pcount > 0 ? "glob" : "always_on"))
        if (trig != "always_on" && trig != "glob" && trig != "model_decision" && trig != "manual") trig = "always_on"
      }

      print trig > meta_out
      print desc > meta_out
      for (i = 1; i <= pcount; i++) print paths[i] > meta_out
      close(meta_out)
    }
  ' "$infile"
}

rules_match_normalized() {
  local meta_a="$1" body_a="$2" meta_b="$3" body_b="$4"
  [ "$(sed -n '1p' "$meta_a")" = "$(sed -n '1p' "$meta_b")" ] || return 1
  [ "$(tail -n +3 "$meta_a")" = "$(tail -n +3 "$meta_b")" ] || return 1
  cmp -s "$body_a" "$body_b"
}

render_canonical_to_file() {
  local meta_file="$1" body_file="$2" desc_override="$3" out_file="$4"
  local trig desc p
  trig="$(sed -n '1p' "$meta_file")"
  if [ "$desc_override" = "__USE_META__" ]; then desc="$(sed -n '2p' "$meta_file")"; else desc="$desc_override"; fi
  {
    echo "---"
    [ -n "$desc" ] && echo "description: $(yaml_quote "$desc")"
    echo "trigger: $trig"
    if [ "$trig" = "glob" ]; then
      echo "paths:"
      while IFS= read -r p; do
        [ -n "$p" ] || continue
        echo "  - $(yaml_quote "$p")"
      done < <(tail -n +3 "$meta_file")
    fi
    echo "---"
    echo ""
    cat "$body_file"
  } > "$out_file"
}

join_paths_csv() {
  tail -n +3 "$1" | awk 'NF { if (c++) printf ", "; printf "%s", $0 }'
}

render_target_to_file() {
  local agent="$1" stem="$2" meta_file="$3" body_file="$4" source_sha="$5" out_file="$6"
  local trig desc globs_csv p
  trig="$(sed -n '1p' "$meta_file")"
  desc="$(sed -n '2p' "$meta_file")"
  globs_csv="$(join_paths_csv "$meta_file")"

  local fm_file="$TMP_WORK/render_fm.tmp"
  local nomarker_file="$TMP_WORK/render_nomarker.tmp"
  : > "$fm_file"

  case "$agent" in
    agy)
      case "$trig" in
        always_on) printf -- "---\ntrigger: always_on\n---\n\n" > "$fm_file" ;;
        glob) printf -- "---\ntrigger: glob\nglobs: %s\ndescription: %s\n---\n\n" "$(yaml_quote "$globs_csv")" "$(yaml_quote "$desc")" > "$fm_file" ;;
        model_decision) printf -- "---\ntrigger: model_decision\ndescription: %s\n---\n\n" "$(yaml_quote "$desc")" > "$fm_file" ;;
        manual) printf -- "---\ntrigger: manual\n---\n\n" > "$fm_file" ;;
      esac
      ;;
    claude)
      case "$trig" in
        always_on) : > "$fm_file" ;;
        glob)
          {
            echo "---"
            echo "paths:"
            while IFS= read -r p; do [ -n "$p" ] && echo "  - $(yaml_quote "$p")"; done < <(tail -n +3 "$meta_file")
            echo "---"
            echo ""
          } > "$fm_file"
          ;;
        *) return 1 ;;
      esac
      ;;
    cursor)
      case "$trig" in
        always_on) printf -- "---\ndescription: %s\nalwaysApply: true\n---\n\n" "$(yaml_quote "$desc")" > "$fm_file" ;;
        glob) printf -- "---\ndescription: %s\nglobs: %s\nalwaysApply: false\n---\n\n" "$(yaml_quote "$desc")" "$(yaml_quote "$globs_csv")" > "$fm_file" ;;
        model_decision) printf -- "---\ndescription: %s\nalwaysApply: false\n---\n\n" "$(yaml_quote "$desc")" > "$fm_file" ;;
        manual) printf -- "---\ndescription: \"\"\nalwaysApply: false\n---\n\n" > "$fm_file" ;;
      esac
      ;;
    *) return 1 ;;
  esac

  cat "$fm_file" "$body_file" > "$nomarker_file"
  local render_sha
  render_sha="$(sha256_file_12 "$nomarker_file")"
  {
    cat "$fm_file"
    printf "%s; source: %s.md; render-sha256: %s; source-sha256: %s -->\n\n" \
      "$MARKER_PREFIX" "$stem" "$render_sha" "$source_sha"
    cat "$body_file"
  } > "$out_file"
  return 0
}

write_if_changed() {
  local src_tmp="$1" dst="$2"
  mkdir -p "$(dirname "$dst")"
  if [ -f "$dst" ] && [ ! -L "$dst" ] && cmp -s "$src_tmp" "$dst"; then
    return 0
  fi
  cp "$src_tmp" "$dst"
}

preserve_conflict() {
  local path="$1" msg="$2"
  local dst="${path}.conflict-${RUN_TS}" n=1
  while [ -e "$dst" ] || [ -L "$dst" ]; do
    dst="${path}.conflict-${RUN_TS}-${n}"
    n=$((n + 1))
  done
  mv "$path" "$dst"
  log_warn "conflict: ${msg}; preserved as ${dst}"
}

write_managed_rule() {
  local src_tmp="$1" dst="$2"
  mkdir -p "$(dirname "$dst")"
  if [ -L "$dst" ] || { [ -e "$dst" ] && ! is_managed_rule_file "$dst"; }; then
    if [ "$ADOPT_SKILLS" != true ]; then
      log_warn "target occupied; left untouched: $dst"
      return 0
    fi
  fi
  if [ -L "$dst" ]; then
    local bak="${dst}.bak-${RUN_TS}"
    mv "$dst" "$bak"
    log_info "backed up existing symlink: $dst -> $bak"
  elif [ -f "$dst" ]; then
    if cmp -s "$src_tmp" "$dst"; then
      return 0
    fi
    if ! is_managed_rule_file "$dst" && ! has_line "$dst" "${ALLOW_OVERWRITE_FILE:-/dev/null}"; then
      local bak="${dst}.bak-${RUN_TS}"
      mv "$dst" "$bak"
      log_info "backed up existing unmanaged rule: $dst -> $bak"
    fi
  fi
  cp "$src_tmp" "$dst"
}

prune_managed_rules() {
  local target_dir="$1" ext="$2" expected_file="$3"
  local kept=0 entry name
  [ -d "$target_dir" ] || { echo 0; return 0; }
  for entry in "$target_dir"/*"$ext"; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    [ -L "$entry" ] && continue
    [ -f "$entry" ] || continue
    name="$(basename "$entry")"
    case "$name" in .*|*.bak-*|*.conflict-*) continue ;; esac
    if has_line "$name" "$expected_file"; then
      kept=$((kept + 1))
      continue
    fi
    if is_managed_rule_file "$entry"; then
      rm "$entry"
      log_info "pruned stale managed rule: $entry" >&2
    fi
  done
  echo "$kept"
}

scan_agent_rule_dir() {
  local agent_kind="$1" rdir="$2"
  shift 2
  [ -d "$rdir" ] || return 0

  local ext entry name stem canonical_path
  local stripped_file="$TMP_WORK/p1_stripped.tmp"
  local marker_meta="$TMP_WORK/p1_marker.tmp"
  local a_meta="$TMP_WORK/p1_ameta.tmp"
  local a_body="$TMP_WORK/p1_abody.tmp"
  local c_meta="$TMP_WORK/p1_cmeta.tmp"
  local c_body="$TMP_WORK/p1_cbody.tmp"
  local candidate_file="$TMP_WORK/p1_candidate.tmp"

  for ext in "$@"; do
    for entry in "$rdir"/*"$ext"; do
      [ -e "$entry" ] || [ -L "$entry" ] || continue
      [ -L "$entry" ] && continue
      [ -f "$entry" ] || continue
      name="$(basename "$entry")"
      case "$name" in README.md|.*|*.bak-*|*.conflict-*) continue ;; esac

      stem="${name%"$ext"}"
      canonical_path="$R_SRC_RULES/${stem}.md"
      strip_marker_to_file "$entry" "$stripped_file" "$marker_meta"

      local is_managed stored_render_sha stored_source_sha
      is_managed="$(sed -n '1p' "$marker_meta")"
      stored_render_sha="$(sed -n '3p' "$marker_meta")"
      stored_source_sha="$(sed -n '4p' "$marker_meta")"

      if [ "$is_managed" = "0" ]; then
        [ "$ADOPT_SKILLS" = true ] || continue
        parse_rule_file "$agent_kind" "$entry" "$a_meta" "$a_body"
        if [ ! -f "$canonical_path" ]; then
          render_canonical_to_file "$a_meta" "$a_body" "__USE_META__" "$candidate_file"
          write_if_changed "$candidate_file" "$canonical_path"
          log_info "adopted rule from ${agent_kind}: ${stem}.md"
          if [ "$agent_kind" = "agy-cli" ] || [ "$agent_kind" = "opencode" ] || { [ "$agent_kind" = "cursor" ] && [ "$ext" = ".md" ]; }; then
            rm "$entry"
          else
            printf '%s\n' "$entry" >> "$ALLOW_OVERWRITE_FILE"
          fi
        else
          parse_rule_file "canonical" "$canonical_path" "$c_meta" "$c_body"
          if rules_match_normalized "$a_meta" "$a_body" "$c_meta" "$c_body"; then
            if [ "$agent_kind" = "cursor" ] && [ "$ext" = ".md" ]; then
              rm "$entry"
            else
              printf '%s\n' "$entry" >> "$ALLOW_OVERWRITE_FILE"
            fi
          else
            preserve_conflict "$entry" "${agent_kind} rule ${name} differs from canonical ${stem}.md"
          fi
        fi
      else
        if [ -z "$stored_render_sha" ] || [ -z "$stored_source_sha" ]; then continue; fi
        local current_render_sha
        current_render_sha="$(sha256_file_12 "$stripped_file")"
        if [ "$current_render_sha" = "$stored_render_sha" ]; then continue; fi

        parse_rule_file "$agent_kind" "$stripped_file" "$a_meta" "$a_body"
        if [ ! -f "$canonical_path" ]; then
          preserve_conflict "$entry" "locally edited ${agent_kind} rule ${name} whose canonical source ${stem}.md was removed"
          continue
        fi

        parse_rule_file "canonical" "$canonical_path" "$c_meta" "$c_body"
        local e_trig e_desc c_desc merged_desc
        e_trig="$(sed -n '1p' "$a_meta")"
        e_desc="$(sed -n '2p' "$a_meta")"
        c_desc="$(sed -n '2p' "$c_meta")"
        merged_desc="$e_desc"
        [ -z "$merged_desc" ] && merged_desc="$c_desc"
        if [ "$agent_kind" = "claude" ] || { [ "$agent_kind" = "agy" ] && { [ "$e_trig" = "always_on" ] || [ "$e_trig" = "manual" ]; }; }; then
          merged_desc="$c_desc"
        fi

        render_canonical_to_file "$a_meta" "$a_body" "$merged_desc" "$candidate_file"
        if cmp -s "$candidate_file" "$canonical_path"; then
          printf '%s\n' "$entry" >> "$ALLOW_OVERWRITE_FILE"
          continue
        fi

        local current_source_sha
        current_source_sha="$(sha256_file_12 "$canonical_path")"
        if [ "$current_source_sha" = "$stored_source_sha" ] && ! has_line "$stem" "$SYNCED_STEMS_FILE"; then
          write_if_changed "$candidate_file" "$canonical_path"
          printf '%s\n' "$stem" >> "$SYNCED_STEMS_FILE"
          printf '%s\n' "$entry" >> "$ALLOW_OVERWRITE_FILE"
          log_info "synced back rule edit from ${agent_kind}: ${stem}.md"
        else
          preserve_conflict "$entry" "concurrent edit conflict on ${stem}.md between canonical/other agent and ${agent_kind}"
        fi
      fi
    done
  done
}

run_sync_rules() {
  init_tmp_work
  ALLOW_OVERWRITE_FILE="$TMP_WORK/allow_overwrite.txt"
  SYNCED_STEMS_FILE="$TMP_WORK/synced_stems.txt"
  local expected_agy="$TMP_WORK/expected_agy.txt"
  local expected_claude="$TMP_WORK/expected_claude.txt"
  local expected_cursor="$TMP_WORK/expected_cursor.txt"
  : > "$ALLOW_OVERWRITE_FILE"
  : > "$SYNCED_STEMS_FILE"
  : > "$expected_agy"
  : > "$expected_claude"
  : > "$expected_cursor"

  R_SRC_RULES="$SRC_RULES"
  local r_src_agents="$SRC_AGENTS"
  mkdir -p "$R_SRC_RULES"

  local agy_dir="$TARGET_HOME/.gemini/config/rules"
  local agy_cli_dir="$TARGET_HOME/.gemini/antigravity-cli/rules"
  local claude_dir="$TARGET_HOME/.claude/rules"
  local cursor_dir="$TARGET_HOME/.cursor/rules"
  local opencode_dir="$TARGET_HOME/.config/opencode/rules"

  scan_agent_rule_dir "agy" "$agy_dir" ".md"
  [ -d "$agy_cli_dir" ] && scan_agent_rule_dir "agy-cli" "$agy_cli_dir" ".md"
  scan_agent_rule_dir "claude" "$claude_dir" ".md"
  scan_agent_rule_dir "cursor" "$cursor_dir" ".mdc" ".md"
  [ -d "$opencode_dir" ] && scan_agent_rule_dir "opencode" "$opencode_dir" ".md"

  mkdir -p "$agy_dir" "$claude_dir" "$cursor_dir"

  local canonical_count=0
  local always_list="$TMP_WORK/always_list.txt"
  local cond_rows="$TMP_WORK/cond_rows.txt"
  local render_out="$TMP_WORK/render_out.tmp"
  : > "$always_list"
  : > "$cond_rows"

  local cfile cname stem meta_f body_f source_sha trig desc p_formatted scope
  for cfile in "$R_SRC_RULES"/*.md; do
    [ -e "$cfile" ] || continue
    [ -L "$cfile" ] && continue
    [ -f "$cfile" ] || continue
    cname="$(basename "$cfile")"
    case "$cname" in README.md|.*|*.bak-*|*.conflict-*) continue ;; esac

    canonical_count=$((canonical_count + 1))
    stem="${cname%.md}"
    meta_f="$TMP_WORK/canon_${canonical_count}.meta"
    body_f="$TMP_WORK/canon_${canonical_count}.body"
    parse_rule_file "canonical" "$cfile" "$meta_f" "$body_f"
    source_sha="$(sha256_file_12 "$cfile")"

    if render_target_to_file "agy" "$stem" "$meta_f" "$body_f" "$source_sha" "$render_out"; then
      write_managed_rule "$render_out" "$agy_dir/${stem}.md"
      printf '%s\n' "${stem}.md" >> "$expected_agy"
    fi
    if render_target_to_file "claude" "$stem" "$meta_f" "$body_f" "$source_sha" "$render_out"; then
      write_managed_rule "$render_out" "$claude_dir/${stem}.md"
      printf '%s\n' "${stem}.md" >> "$expected_claude"
    fi
    if render_target_to_file "cursor" "$stem" "$meta_f" "$body_f" "$source_sha" "$render_out"; then
      write_managed_rule "$render_out" "$cursor_dir/${stem}.mdc"
      printf '%s\n' "${stem}.mdc" >> "$expected_cursor"
    fi

    trig="$(sed -n '1p' "$meta_f")"
    desc="$(sed -n '2p' "$meta_f")"
    if [ "$trig" = "always_on" ]; then
      printf '%s\t%s\n' "$stem" "$body_f" >> "$always_list"
    else
      if [ "$trig" = "glob" ]; then
        p_formatted="$(tail -n +3 "$meta_f" | awk 'NF { if (c++) printf ", "; printf "`%s`", $0 }')"
        [ -n "$desc" ] && scope="${p_formatted} — ${desc}" || scope="$p_formatted"
      else
        scope="${desc:-(manual \`@\` reference)}"
      fi
      scope="${scope//|/\\|}"
      printf '| `%s` | `%s` | %s | `~/.agent-config/rules/%s.md` |\n' "$stem" "$trig" "$scope" "$stem" >> "$cond_rows"
    fi
  done

  local agy_count claude_count cursor_count
  agy_count="$(prune_managed_rules "$agy_dir" ".md" "$expected_agy")"
  claude_count="$(prune_managed_rules "$claude_dir" ".md" "$expected_claude")"
  cursor_count="$(prune_managed_rules "$cursor_dir" ".mdc" "$expected_cursor")"

  local codex_agents="$TARGET_HOME/.codex/AGENTS.md"
  local opencode_agents="$TARGET_HOME/.config/opencode/AGENTS.md"
  local generated_dir="$AGENTS_DIR/.generated"
  local consolidated_path="$generated_dir/AGENTS.consolidated.md"
  local consolidated_status

  if [ "$canonical_count" -gt 0 ]; then
    local consolidated_tmp="$TMP_WORK/AGENTS.consolidated.tmp"
    {
      cat "$r_src_agents"
      if [ -s "$r_src_agents" ] && [ "$(tail -c 1 "$r_src_agents" | wc -l | tr -d ' ')" = "0" ]; then
        echo ""
      fi
      echo ""
      echo "---"
      echo ""
      echo "## Consolidated Modular Rules (Auto-Generated)"
      echo ""
      echo "> Managed by \`agent-sync\` from \`~/.agent-config/rules/\`. Do not edit this generated file directly."
      if [ -s "$always_list" ]; then
        echo ""
        echo "### Always-On Modular Rules"
        local astem abody
        while IFS=$'\t' read -r astem abody; do
          [ -n "$astem" ] || continue
          echo ""
          echo "<!-- source: ~/.agent-config/rules/${astem}.md -->"
          echo ""
          cat "$abody"
        done < "$always_list"
      fi
      if [ -s "$cond_rows" ]; then
        echo ""
        echo "### Conditional Rules Index (Read On Demand)"
        echo ""
        echo "Read the corresponding canonical rule file under \`~/.agent-config/rules/\` when your task matches its trigger/scope:"
        echo ""
        echo "| Rule | Trigger | Scope / Description | Source |"
        echo "|---|---|---|---|"
        cat "$cond_rows"
      fi
    } > "$consolidated_tmp"

    write_if_changed "$consolidated_tmp" "$consolidated_path"
    safe_file_link "$consolidated_path" "$codex_agents" "$RUN_TS"
    safe_file_link "$consolidated_path" "$opencode_agents" "$RUN_TS"
    consolidated_status="consolidated -> $consolidated_path"
  else
    rm -f "$consolidated_path"
    rmdir "$generated_dir" 2>/dev/null || true
    safe_file_link "$r_src_agents" "$codex_agents" "$RUN_TS"
    safe_file_link "$r_src_agents" "$opencode_agents" "$RUN_TS"
    consolidated_status="direct -> $r_src_agents"
  fi

  log_summary "OK — modular rules synced:"
  log_summary "  canonical (~/.agent-config/rules): ${canonical_count} rules"
  log_summary "  AGY (~/.gemini/config/rules):       ${agy_count} files"
  log_summary "  Claude Code (~/.claude/rules):      ${claude_count} files"
  log_summary "  Cursor (~/.cursor/rules):           ${cursor_count} files"
  log_summary "  Codex & OpenCode (AGENTS.md):       ${consolidated_status}"
}

# ==============================================================================
# PHASE 2.5: Custom Subagents Sync (AGY Managed Plugin + Claude Code Agents)
# ==============================================================================

parse_canonical_agent() {
  local infile="$1" meta_out="$2" body_out="$3"
  awk -v infile="$infile" -v meta_out="$meta_out" -v body_out="$body_out" '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    function unquote(s,    fc, lc) {
      s = trim(s)
      if (length(s) >= 2) {
        fc = substr(s, 1, 1); lc = substr(s, length(s), 1)
        if ((fc == "\"" && lc == "\"") || (fc == "\047" && lc == "\047")) {
          s = substr(s, 2, length(s) - 2); gsub(/\\"/, "\"", s); gsub(/\\\\/, "\\", s)
        }
      }
      return s
    }
    function add_tools_csv(raw,    m, k, arr, item) {
      raw = trim(raw)
      if (substr(raw, 1, 1) == "[" && substr(raw, length(raw), 1) == "]") raw = substr(raw, 2, length(raw) - 2)
      m = split(raw, arr, ",")
      for (k = 1; k <= m; k++) {
        item = tolower(unquote(arr[k]))
        if (item != "") tools[++tcount] = item
      }
    }
    { line = $0; sub(/\r$/, "", line); lines[++n] = line }
    END {
      end_fm = 0
      if (n >= 2 && lines[1] == "---") {
        for (i = 2; i <= n; i++) if (lines[i] == "---") { end_fm = i; break }
      }
      aname = ""; desc = ""; tcount = 0; in_tools = 0; in_desc = 0
      if (end_fm > 0) {
        for (i = 2; i < end_fm; i++) {
          ln = lines[i]; st = trim(ln)
          if (st == "" || substr(st, 1, 1) == "#") continue
          if (in_tools && ln ~ /^[[:space:]]*-[[:space:]]+/) {
            item = ln; sub(/^[[:space:]]*-[[:space:]]+/, "", item); item = tolower(unquote(item))
            if (item != "") tools[++tcount] = item
            continue
          }
          if (in_desc && ln ~ /^[[:space:]]+[^[:space:]]/) {
            desc = (desc == "" ? st : desc " " st)
            continue
          }
          in_tools = 0; in_desc = 0
          colon = index(ln, ":")
          if (colon == 0) continue
          key = trim(substr(ln, 1, colon - 1)); val = trim(substr(ln, colon + 1))
          if (key == "name") aname = unquote(val)
          else if (key == "description") {
            if (val == ">" || val == ">-" || val == "|" || val == "|-") in_desc = 1
            else desc = unquote(val)
          } else if (key == "tools") {
            if (val == "") in_tools = 1
            else add_tools_csv(val)
          }
        }
        bstart = end_fm + 1
      } else {
        bstart = 1
      }
      while (bstart <= n && lines[bstart] == "") bstart++
      bend = n
      while (bend >= bstart && lines[bend] == "") bend--
      printf "" > body_out
      for (i = bstart; i <= bend; i++) printf "%s\n", lines[i] >> body_out
      close(body_out)

      print aname > meta_out
      print desc > meta_out
      for (i = 1; i <= tcount; i++) print tools[i] > meta_out
      close(meta_out)
    }
  ' "$infile"
}

map_agent_tools() {
  local target_agent="$1" meta_file="$2"
  tail -n +3 "$meta_file" | awk -v target="$target_agent" '
    function push(t) { if (!seen[t]++) list[++cnt] = t }
    {
      c = tolower($0)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", c)
      if (c == "") next
      if (target == "agy") {
        if (c == "read" || c == "read_file") push("read_file")
        else if (c == "shell" || c == "bash" || c == "run_command") { push("run_command"); push("manage_task") }
        else if (c == "web" || c == "search_web") push("search_web")
        else if (c == "edit" || c == "write") { push("edit_file"); push("write_file") }
        else push(c)
      } else if (target == "claude") {
        if (c == "read" || c == "read_file") { push("Read"); push("Grep"); push("Glob") }
        else if (c == "shell" || c == "bash" || c == "run_command") push("Bash")
        else if (c == "web" || c == "search_web") { push("WebSearch"); push("WebFetch") }
        else if (c == "edit" || c == "write") { push("Edit"); push("Write"); push("MultiEdit") }
        else push($0)
      }
    }
    END {
      if (cnt == 0) {
        if (target == "agy") print "read_file"
        else print "Read, Grep, Glob"
        exit 0
      }
      for (i = 1; i <= cnt; i++) {
        if (i > 1) printf ", "
        printf "%s", list[i]
      }
      printf "\n"
    }
  '
}

run_sync_agents() {
  init_tmp_work
  local agy_plugin_dir="$TARGET_HOME/.gemini/config/plugins/agent-config-subagents"
  local agy_agents_dir="$agy_plugin_dir/agents"
  local claude_agents_dir="$TARGET_HOME/.claude/agents"
  local expected_agy="$TMP_WORK/expected_agy_agents.txt"
  local expected_claude="$TMP_WORK/expected_claude_agents.txt"
  : > "$expected_agy"
  : > "$expected_claude"

  local agent_count=0 cfile cname stem meta_f body_f aname adesc agy_tools cc_tools render_tmp
  meta_f="$TMP_WORK/agent_meta.tmp"
  body_f="$TMP_WORK/agent_body.tmp"
  render_tmp="$TMP_WORK/agent_render.tmp"

  if [ -d "$SRC_SUBAGENTS" ]; then
    for cfile in "$SRC_SUBAGENTS"/*.md; do
      [ -e "$cfile" ] || continue
      [ -L "$cfile" ] && continue
      [ -f "$cfile" ] || continue
      cname="$(basename "$cfile")"
      case "$cname" in README.md|.*|*.bak-*|*.conflict-*) continue ;; esac

      agent_count=$((agent_count + 1))
      stem="${cname%.md}"
      parse_canonical_agent "$cfile" "$meta_f" "$body_f"
      aname="$(sed -n '1p' "$meta_f")"
      adesc="$(sed -n '2p' "$meta_f")"
      [ -n "$aname" ] || aname="$stem"
      agy_tools="$(map_agent_tools "agy" "$meta_f")"
      cc_tools="$(map_agent_tools "claude" "$meta_f")"

      mkdir -p "$agy_agents_dir" "$claude_agents_dir"
      {
        echo "---"
        echo "name: $(yaml_quote "$aname")"
        echo "description: $(yaml_quote "$adesc")"
        echo "subagent: true"
        echo "mainAgent: false"
        echo "tools: [$agy_tools]"
        echo "---"
        echo ""
        echo "$MARKER_PREFIX; source: agents/${stem}.md -->"
        echo ""
        cat "$body_f"
      } > "$render_tmp"
      write_managed_rule "$render_tmp" "$agy_agents_dir/${aname}.md"
      printf '%s\n' "${aname}.md" >> "$expected_agy"

      {
        echo "---"
        echo "name: $(yaml_quote "$aname")"
        echo "description: $(yaml_quote "$adesc")"
        echo "tools: $cc_tools"
        echo "---"
        echo ""
        echo "$MARKER_PREFIX; source: agents/${stem}.md -->"
        echo ""
        cat "$body_f"
      } > "$render_tmp"
      write_managed_rule "$render_tmp" "$claude_agents_dir/${aname}.md"
      printf '%s\n' "${aname}.md" >> "$expected_claude"
    done
  fi

  if [ "$agent_count" -gt 0 ]; then
    local plugin_json_tmp="$TMP_WORK/agent_plugin.json"
    cat > "$plugin_json_tmp" <<'EOF'
{
  "name": "agent-config-subagents",
  "displayName": "Agent Config Subagents",
  "description": "Managed cross-agent read-only subagents synced from ~/.agent-config/agents/.",
  "version": "1.0.0"
}
EOF
    write_if_changed "$plugin_json_tmp" "$agy_plugin_dir/plugin.json"
  fi

  local agy_cnt cc_cnt
  agy_cnt="$(prune_managed_rules "$agy_agents_dir" ".md" "$expected_agy")"
  cc_cnt="$(prune_managed_rules "$claude_agents_dir" ".md" "$expected_claude")"
  log_summary "OK — custom subagents synced:"
  log_summary "  canonical (~/.agent-config/agents): ${agent_count} agents"
  log_summary "  AGY plugin (agent-config-subagents): ${agy_cnt} files"
  log_summary "  Claude Code (~/.claude/agents):      ${cc_cnt} files"
}

# ==============================================================================
# PHASE 3: Lossless Cross-Agent Lifecycle Hooks Sync (Pure awk RFC-8259 JSON AST)
# ==============================================================================

build_hook_cmd() {
  local subcmd="$1" agent="$2"
  local esc_adir=""
  if [ "$AGENTS_DIR" != "$TARGET_HOME/.agent-config" ]; then
    esc_adir="$(printf '%s' "$AGENTS_DIR" | sed 's/"/\\"/g')"
  fi
  if [ "$IS_WINDOWS" = true ] && command -v cygpath >/dev/null 2>&1; then
    local git_bash_win="" hook_script_m=""
    if [ -x /bin/bash.exe ]; then
      git_bash_win="$(cygpath -w /bin/bash.exe)"
    elif [ -x /usr/bin/bash.exe ]; then
      git_bash_win="$(cygpath -w /usr/bin/bash.exe)"
    else
      git_bash_win="$(cygpath -w "${BASH:-/usr/bin/bash}")"
    fi
    hook_script_m="$(cygpath -m "$HOOK_SCRIPT")"
    if [ -n "$esc_adir" ]; then
      printf '"%s" "%s" --agents-dir "%s" %s --agent %s' "$git_bash_win" "$hook_script_m" "$(cygpath -m "$AGENTS_DIR" | sed 's/"/\\"/g')" "$subcmd" "$agent"
    else
      printf '"%s" "%s" %s --agent %s' "$git_bash_win" "$hook_script_m" "$subcmd" "$agent"
    fi
  else
    local esc_hook
    esc_hook="$(printf '%s' "$HOOK_SCRIPT" | sed 's/"/\\"/g')"
    if [ -n "$esc_adir" ]; then
      printf 'bash "%s" --agents-dir "%s" %s --agent %s' "$esc_hook" "$esc_adir" "$subcmd" "$agent"
    else
      printf 'bash "%s" %s --agent %s' "$esc_hook" "$subcmd" "$agent"
    fi
  fi
}

json_escape_str() {
  printf '%s' "$1" | awk '
    BEGIN { ORS = "" }
    {
      if (NR > 1) printf "\\n"
      s = $0; gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); printf "%s", s
    }
  '
}

merge_json_hook() {
  local existing_file="$1" mode="$2" out_file="$3" ptu_json="$4" stop_json="$5" pre_json="${6:-}"
  local src_file="$TMP_WORK/in_${mode}.json"
  if [ -f "$existing_file" ] && [ -s "$existing_file" ]; then
    cp "$existing_file" "$src_file"
  else
    printf '{}\n' > "$src_file"
  fi

  HOOK_MODE="$mode" \
  HOOK_TAG="$MANAGED_HOOK_TAG" \
  HOOK_PTU_JSON="$ptu_json" \
  HOOK_STOP_JSON="$stop_json" \
  HOOK_PRE_JSON="$pre_json" \
  awk '
    function skip_ws() {
      while (P <= N) {
        c = substr(S, P, 1)
        if (c == " " || c == "\t" || c == "\r" || c == "\n") P++
        else break
      }
    }
    function next_tok(    c, start, nx) {
      skip_ws()
      if (P > N) { TT = "EOF"; TV = ""; return }
      c = substr(S, P, 1)
      if (index("{}[]:,", c) > 0) { TT = c; TV = c; P++; return }
      if (c == "\"") {
        start = P; P++
        while (P <= N) {
          c = substr(S, P, 1)
          if (c == "\\") {
            if (P + 1 > N) { ERR = 1; TT = "ERR"; return }
            nx = substr(S, P + 1, 1)
            if (index("\"\\/bfnrtu", nx) == 0) { ERR = 1; TT = "ERR"; return }
            if (nx == "u") {
              if (P + 5 > N || substr(S, P + 2, 4) !~ /^[0-9A-Fa-f]{4}$/) { ERR = 1; TT = "ERR"; return }
              P += 6
            } else { P += 2 }
          } else if (c == "\"") {
            P++; TT = "STR"; TV = substr(S, start, P - start); return
          } else if (c == "\n" || c == "\r") {
            ERR = 1; TT = "ERR"; return
          } else { P++ }
        }
        ERR = 1; TT = "ERR"; return
      }
      start = P
      while (P <= N) {
        c = substr(S, P, 1)
        if (index(" \t\r\n{}[]:,", c) > 0) break
        P++
      }
      TV = substr(S, start, P - start)
      if (TV == "true" || TV == "false" || TV == "null" || TV ~ /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$/) {
        TT = "LIT"; return
      }
      ERR = 1; TT = "ERR"
    }
    function new_node(kind, val,    id) { NID++; id = NID; NT[id] = kind; NV[id] = val; NC[id] = 0; return id }
    function parse_val(    id, k, v) {
      if (ERR) return 0
      if (TT == "{") {
        id = new_node("obj", ""); next_tok()
        if (TT == "}") { next_tok(); return id }
        while (!ERR && TT != "EOF") {
          if (TT != "STR") { ERR = 1; return 0 }
          k = TV; next_tok()
          if (TT != ":") { ERR = 1; return 0 }
          next_tok(); v = parse_val()
          if (ERR) return 0
          obj_set(id, k, v)
          if (TT == ",") { next_tok(); continue }
          if (TT == "}") { next_tok(); return id }
          ERR = 1; return 0
        }
        ERR = 1; return 0
      } else if (TT == "[") {
        id = new_node("arr", ""); next_tok()
        if (TT == "]") { next_tok(); return id }
        while (!ERR && TT != "EOF") {
          v = parse_val()
          if (ERR) return 0
          arr_push(id, v)
          if (TT == ",") { next_tok(); continue }
          if (TT == "]") { next_tok(); return id }
          ERR = 1; return 0
        }
        ERR = 1; return 0
      } else if (TT == "STR") { id = new_node("str", TV); next_tok(); return id }
      else if (TT == "LIT") { id = new_node("lit", TV); next_tok(); return id }
      ERR = 1; return 0
    }
    function parse_str_doc(text,    saveS, saveN, saveP, saveTT, saveTV, root) {
      saveS = S; saveN = N; saveP = P; saveTT = TT; saveTV = TV
      S = text; N = length(S); P = 1; next_tok(); root = parse_val()
      if (!ERR && TT != "EOF") ERR = 1
      S = saveS; N = saveN; P = saveP; TT = saveTT; TV = saveTV
      return root
    }
    function obj_get(id, raw_key,    i) {
      for (i = 1; i <= NC[id]; i++) if (OK[id, i] == raw_key) return OV[id, i]
      return 0
    }
    function obj_set(id, raw_key, val_id,    i) {
      for (i = 1; i <= NC[id]; i++) if (OK[id, i] == raw_key) { OV[id, i] = val_id; return }
      NC[id]++; OK[id, NC[id]] = raw_key; OV[id, NC[id]] = val_id
    }
    function obj_ensure_obj(id, raw_key,    child) {
      child = obj_get(id, raw_key)
      if (child == 0) { child = new_node("obj", ""); obj_set(id, raw_key, child) }
      else if (NT[child] != "obj") { ERR = 1; return 0 }
      return child
    }
    function obj_ensure_arr(id, raw_key,    child) {
      child = obj_get(id, raw_key)
      if (child == 0) { child = new_node("arr", ""); obj_set(id, raw_key, child) }
      else if (NT[child] != "arr") { ERR = 1; return 0 }
      return child
    }
    function arr_push(id, val_id) { NC[id]++; AV[id, NC[id]] = val_id }
    function managed_command(id, tag,    cmd, value) {
      if (NT[id] != "obj") return 0
      cmd = obj_get(id, "\"command\"")
      value = NV[cmd]
      return NT[cmd] == "str" && index(value, "/" tag "\\\"") &&
        value ~ / (session-start|pre-invocation|pre-tool-use|post-tool-use|stop) --agent (agy|claude|codex|cursor)"$/
    }
    function retain_hook_item(item, tag,    arr, i, n, child, previous) {
      if (managed_command(item, tag)) return 0
      arr = obj_get(item, "\"hooks\"")
      if (!arr || NT[arr] != "arr") return 1
      previous = NC[arr]; n = 0
      for (i = 1; i <= previous; i++) {
        child = AV[arr, i]
        if (!managed_command(child, tag)) AV[arr, ++n] = child
      }
      NC[arr] = n
      return previous == 0 || n > 0
    }
    function arr_remove_managed(arr_id, tag,    i, kept, item) {
      kept = 0
      for (i = 1; i <= NC[arr_id]; i++) {
        item = AV[arr_id, i]
        if (retain_hook_item(item, tag)) AV[arr_id, ++kept] = item
      }
      NC[arr_id] = kept
    }
    function arr_replace_managed(arr_id, tag, new_item) {
      arr_remove_managed(arr_id, tag)
      arr_push(arr_id, new_item)
    }
    function pad(depth,    i, out) { out = ""; for (i = 0; i < depth; i++) out = out "  "; return out }
    function emit(id, depth,    i) {
      if (NT[id] == "str" || NT[id] == "lit") { printf "%s", NV[id] }
      else if (NT[id] == "obj") {
        if (NC[id] == 0) { printf "{}"; return }
        printf "{\n"
        for (i = 1; i <= NC[id]; i++) {
          printf "%s%s: ", pad(depth + 1), OK[id, i]
          emit(OV[id, i], depth + 1)
          if (i < NC[id]) printf ","
          printf "\n"
        }
        printf "%s}", pad(depth)
      } else if (NT[id] == "arr") {
        if (NC[id] == 0) { printf "[]"; return }
        printf "[\n"
        for (i = 1; i <= NC[id]; i++) {
          printf "%s", pad(depth + 1)
          emit(AV[id, i], depth + 1)
          if (i < NC[id]) printf ","
          printf "\n"
        }
        printf "%s]", pad(depth)
      }
    }
    BEGIN { NID = 0; ERR = 0; DOC = "" }
    { DOC = (NR == 1 ? $0 : DOC "\n" $0) }
    END {
      if (DOC == "") DOC = "{}"
      root = parse_str_doc(DOC)
      if (ERR || NT[root] != "obj") exit 2
      mode = ENVIRON["HOOK_MODE"]; tag = ENVIRON["HOOK_TAG"]

      if (mode == "agy") {
        guard_node = parse_str_doc(ENVIRON["HOOK_PTU_JSON"])
        if (ERR) exit 3
        guard = obj_ensure_obj(root, "\"agents-md-guard\"")
        if (ERR) exit 3
        for (k = 1; k <= NC[guard_node]; k++) {
          arr = obj_ensure_arr(guard, OK[guard_node, k])
          if (ERR) exit 3
          arr_remove_managed(arr, tag)
          replacements = OV[guard_node, k]
          for (j = 1; j <= NC[replacements]; j++) arr_push(arr, AV[replacements, j])
        }
      } else if (mode == "claude" || mode == "codex") {
        hooks_obj = obj_ensure_obj(root, "\"hooks\"")
        if (ERR) exit 3
        pre_arr = obj_ensure_arr(hooks_obj, "\"PreToolUse\"")
        ptu_arr = obj_ensure_arr(hooks_obj, "\"PostToolUse\"")
        stop_arr = obj_ensure_arr(hooks_obj, "\"Stop\"")
        if (ERR) exit 3
        pre_item = parse_str_doc(ENVIRON["HOOK_PRE_JSON"])
        ptu_item = parse_str_doc(ENVIRON["HOOK_PTU_JSON"])
        stop_item = parse_str_doc(ENVIRON["HOOK_STOP_JSON"])
        if (ERR) exit 3
        arr_replace_managed(pre_arr, tag, pre_item)
        arr_replace_managed(ptu_arr, tag, ptu_item)
        arr_replace_managed(stop_arr, tag, stop_item)
      } else if (mode == "cursor") {
        if (obj_get(root, "\"version\"") == 0) obj_set(root, "\"version\"", new_node("lit", "1"))
        hooks_obj = obj_ensure_obj(root, "\"hooks\"")
        if (ERR) exit 3
        bse_arr = obj_ensure_arr(hooks_obj, "\"beforeShellExecution\"")
        afe_arr = obj_ensure_arr(hooks_obj, "\"afterFileEdit\"")
        stop_arr = obj_ensure_arr(hooks_obj, "\"stop\"")
        if (ERR) exit 3
        bse_item = parse_str_doc(ENVIRON["HOOK_PRE_JSON"])
        afe_item = parse_str_doc(ENVIRON["HOOK_PTU_JSON"])
        stop_item = parse_str_doc(ENVIRON["HOOK_STOP_JSON"])
        if (ERR) exit 3
        arr_replace_managed(bse_arr, tag, bse_item)
        arr_replace_managed(afe_arr, tag, afe_item)
        arr_replace_managed(stop_arr, tag, stop_item)
      } else { exit 4 }

      emit(root, 0); printf "\n"
    }
  ' "$src_file" > "$out_file"
}

write_merged_json() {
  local target_file="$1" mode="$2" ptu_json="$3" stop_json="$4" pre_json="$5"
  local out_tmp="$TMP_WORK/out_${mode}.json"
  if ! merge_json_hook "$target_file" "$mode" "$out_tmp" "$ptu_json" "$stop_json" "$pre_json"; then
    log_warn "WARN: skipped $target_file (invalid JSON or unexpected schema; left untouched)"
    return 1
  fi
  mkdir -p "$(dirname "$target_file")"
  if [ -f "$target_file" ] && [ ! -L "$target_file" ] && cmp -s "$out_tmp" "$target_file"; then
    return 0
  fi
  if [ -L "$target_file" ]; then
    if cmp -s "$out_tmp" "$target_file"; then return 0; fi
    log_warn "WARN: skipped externally linked hook configuration: $target_file"
    return 1
  fi
  local staged
  staged="$(mktemp "${target_file}.tmp.XXXXXX")" || return 1
  if [ -f "$target_file" ] && ! cp -p "$target_file" "$staged"; then
    rm -f "$staged"
    return 1
  fi
  if ! cat "$out_tmp" > "$staged" || ! mv -f "$staged" "$target_file"; then
    rm -f "$staged"
    return 1
  fi
  return 0
}

run_sync_hooks() {
  init_tmp_work
  HOOK_SCRIPT="$TOOL_DIR/hooks/agents-md-hook.sh"
  if [ ! -f "$HOOK_SCRIPT" ]; then
    echo "ERROR: $HOOK_SCRIPT not found" >&2
    exit 1
  fi

  local agy_pre agy_ptu agy_stop agy_preinv agy_sstart agy_guard agy_hooks agy_status="skipped"
  agy_pre="$(json_escape_str "$(build_hook_cmd pre-tool-use agy)")"
  agy_ptu="$(json_escape_str "$(build_hook_cmd post-tool-use agy)")"
  agy_stop="$(json_escape_str "$(build_hook_cmd stop agy)")"
  agy_preinv="$(json_escape_str "$(build_hook_cmd pre-invocation agy)")"
  agy_sstart="$(json_escape_str "$(build_hook_cmd session-start agy)")"
  agy_guard="$(printf '{"SessionStart":[{"type":"command","command":"%s","timeout":10}],"PreToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"%s","timeout":10}]},{"matcher":"write_file|edit_file|replace_file_content|multi_replace_file_content|write_to_file","hooks":[{"type":"command","command":"%s","timeout":10}]}],"PostToolUse":[{"matcher":"write_file|edit_file|replace_file_content|multi_replace_file_content|write_to_file","hooks":[{"type":"command","command":"%s","timeout":15}]},{"matcher":"run_command","hooks":[{"type":"command","command":"%s","timeout":10}]}],"PreInvocation":[{"type":"command","command":"%s","timeout":10}],"Stop":[{"type":"command","command":"%s","timeout":15}]}' \
    "$agy_sstart" "$agy_pre" "$agy_pre" "$agy_ptu" "$agy_ptu" "$agy_preinv" "$agy_stop")"
  agy_hooks="$TARGET_HOME/.gemini/config/hooks.json"
  if write_merged_json "$agy_hooks" "agy" "$agy_guard" "" ""; then agy_status="synced ($agy_hooks)"; fi

  local cc_pre cc_ptu cc_stop cc_pre_j cc_ptu_j cc_stop_j cc_settings cc_status="skipped"
  cc_pre="$(json_escape_str "$(build_hook_cmd pre-tool-use claude)")"
  cc_ptu="$(json_escape_str "$(build_hook_cmd post-tool-use claude)")"
  cc_stop="$(json_escape_str "$(build_hook_cmd stop claude)")"
  cc_pre_j="$(printf '{"matcher":"Bash|Write|Edit|MultiEdit","hooks":[{"type":"command","command":"%s","timeout":10}]}' "$cc_pre")"
  cc_ptu_j="$(printf '{"matcher":"Write|Edit|MultiEdit","hooks":[{"type":"command","command":"%s","timeout":15}]}' "$cc_ptu")"
  cc_stop_j="$(printf '{"hooks":[{"type":"command","command":"%s","timeout":15}]}' "$cc_stop")"
  cc_settings="$TARGET_HOME/.claude/settings.json"
  if write_merged_json "$cc_settings" "claude" "$cc_ptu_j" "$cc_stop_j" "$cc_pre_j"; then cc_status="merged ($cc_settings)"; fi

  local cx_pre cx_ptu cx_stop cx_pre_j cx_ptu_j cx_stop_j cx_hooks cx_status="skipped"
  cx_pre="$(json_escape_str "$(build_hook_cmd pre-tool-use codex)")"
  cx_ptu="$(json_escape_str "$(build_hook_cmd post-tool-use codex)")"
  cx_stop="$(json_escape_str "$(build_hook_cmd stop codex)")"
  cx_pre_j="$(printf '{"matcher":"Bash","hooks":[{"type":"command","command":"%s","timeout":10}]}' "$cx_pre")"
  cx_ptu_j="$(printf '{"matcher":"apply_patch|file_write|Write|Edit|MultiEdit","hooks":[{"type":"command","command":"%s","timeout":15}]}' "$cx_ptu")"
  cx_stop_j="$(printf '{"hooks":[{"type":"command","command":"%s","timeout":15}]}' "$cx_stop")"
  cx_hooks="$TARGET_HOME/.codex/hooks.json"
  if write_merged_json "$cx_hooks" "codex" "$cx_ptu_j" "$cx_stop_j" "$cx_pre_j"; then cx_status="synced ($cx_hooks)"; fi

  local cu_bse cu_afe cu_stop cu_matcher cu_bse_j cu_afe_j cu_stop_j cu_hooks cu_status="skipped"
  cu_bse="$(json_escape_str "$(build_hook_cmd pre-tool-use cursor)")"
  cu_afe="$(json_escape_str "$(build_hook_cmd post-tool-use cursor)")"
  cu_stop="$(json_escape_str "$(build_hook_cmd stop cursor)")"
  cu_matcher='(AGENTS|CLAUDE|GEMINI|SKILL)\\.md$|/global/(claude/)?instructions\\.md$|/rules/[^/]+\\.mdc?$|/agents/[^/]+\\.md$|skills-exclude\\.md$|/scripts/sync-agent-links\\.sh$|/hooks/[^/]+\\.(sh|js)$'
  cu_bse_j="$(printf '{"command":"%s","timeout":10}' "$cu_bse")"
  cu_afe_j="$(printf '{"command":"%s","matcher":"%s","timeout":15}' "$cu_afe" "$cu_matcher")"
  cu_stop_j="$(printf '{"command":"%s","timeout":15}' "$cu_stop")"
  cu_hooks="$TARGET_HOME/.cursor/hooks.json"
  if write_merged_json "$cu_hooks" "cursor" "$cu_afe_j" "$cu_stop_j" "$cu_bse_j"; then cu_status="synced ($cu_hooks)"; fi

  local oc_plugin_src="$TOOL_DIR/hooks/opencode-plugin.js"
  local oc_plugin_dst="$TARGET_HOME/.config/opencode/plugins/agents-md-guard.js"
  local oc_status="skipped"
  if { [ -e "$oc_plugin_dst" ] || [ -L "$oc_plugin_dst" ]; } &&
     ! is_same_file_link "$oc_plugin_src" "$oc_plugin_dst" &&
     ! grep -Fq 'Zero-dependency OpenCode plugin bridge for agent-sync' "$oc_plugin_dst" 2>/dev/null &&
     ! grep -Fq 'Managed by agent-sync (Windows non-symlink ESM bridge)' "$oc_plugin_dst" 2>/dev/null; then
    log_warn "OpenCode plugin path is occupied; left untouched: $oc_plugin_dst"
  elif [ -f "$oc_plugin_src" ]; then
    local oc_bridge_marker="Managed by agent-sync (Windows non-symlink ESM bridge)"
    if [ "$IS_WINDOWS" = true ] && command -v cygpath >/dev/null 2>&1; then
      local oc_src_m oc_bridge_tmp
      oc_src_m="$(cygpath -m "$oc_plugin_src" | sed 's/ /%20/g')"
      oc_bridge_tmp="$TMP_WORK/opencode-bridge.js"
      printf '// %s\nexport { AgentsMdGuardPlugin } from "file:///%s";\n' "$oc_bridge_marker" "$oc_src_m" > "$oc_bridge_tmp"
      if [ -f "$oc_plugin_dst" ] && [ ! -L "$oc_plugin_dst" ] && grep -Fq "$oc_bridge_marker" "$oc_plugin_dst" 2>/dev/null; then
        if ! cmp -s "$oc_bridge_tmp" "$oc_plugin_dst"; then
          cp "$oc_bridge_tmp" "$oc_plugin_dst"
        fi
        oc_status="bridged ($oc_plugin_dst)"
      else
        safe_file_link "$oc_plugin_src" "$oc_plugin_dst" "$RUN_TS"
        if [ ! -L "$oc_plugin_dst" ]; then
          rm -f "$oc_plugin_dst"
          cp "$oc_bridge_tmp" "$oc_plugin_dst"
          oc_status="bridged ($oc_plugin_dst)"
        else
          oc_status="linked ($oc_plugin_dst)"
        fi
      fi
    else
      safe_file_link "$oc_plugin_src" "$oc_plugin_dst" "$RUN_TS"
      oc_status="linked ($oc_plugin_dst)"
    fi
  fi

  log_summary "OK — lifecycle hooks synced:"
  log_summary "  AGY:         ${agy_status}"
  log_summary "  Claude Code: ${cc_status}"
  log_summary "  Codex:       ${cx_status}"
  log_summary "  Cursor:      ${cu_status}"
  log_summary "  OpenCode:    ${oc_status}"
}

# ==============================================================================
# WATCHER MANAGER: Silent OS File Watcher (macOS launchd WatchPaths / Linux systemd .path)
# ==============================================================================

watch_paths_list() {
  printf '%s\n' \
    "$SRC_AGENTS" \
    "$SRC_CLAUDE_MD" \
    "$SRC_SKILLS_EXCLUDE" \
    "$SRC_RULES" \
    "$SRC_SKILLS" \
    "$SRC_SUBAGENTS" \
    "$TARGET_HOME/.gemini/config/rules" \
    "$TARGET_HOME/.claude/rules" \
    "$TARGET_HOME/.cursor/rules" \
    "$TARGET_HOME/.config/opencode/plugins"
}

macos_watch_plist() {
  printf '%s/Library/LaunchAgents/%s.plist' "$TARGET_HOME" "$WATCH_LABEL"
}

run_watch_macos() {
  local plist_path self_script
  plist_path="$(macos_watch_plist)"
  self_script="$TOOL_DIR/lib/sync.sh"

  case "$WATCH_ACTION" in
    install)
      mkdir -p "$(dirname "$plist_path")" "$AGENTS_DIR/.generated" \
        "$AGENTS_DIR/global" "$AGENTS_DIR/rules" "$AGENTS_DIR/skills" "$AGENTS_DIR/agents" \
        "$TARGET_HOME/.agents/skills" \
        "$TARGET_HOME/.gemini/config/rules" "$TARGET_HOME/.gemini/config/skills" \
        "$TARGET_HOME/.claude/rules" "$TARGET_HOME/.claude/skills" \
        "$TARGET_HOME/.cursor/rules" "$TARGET_HOME/.config/opencode/plugins"
      init_tmp_work
      local tmp_plist="$TMP_WORK/${WATCH_LABEL}.plist"
      local esc_home esc_script esc_log esc_adir wp
      esc_home="$(xml_escape "$TARGET_HOME")"
      esc_script="$(xml_escape "$self_script")"
      esc_adir="$(xml_escape "$AGENTS_DIR")"
      esc_log="$(xml_escape "$AGENTS_DIR/.generated/sync-launchd.log")"
      {
        cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${WATCH_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${esc_script}</string>
    <string>--triggered</string>
    <string>--agents-dir</string>
    <string>${esc_adir}</string>
    <string>--home</string>
    <string>${esc_home}</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>HOME</key>
    <string>${esc_home}</string>
    <key>AGENTS_DIR</key>
    <string>${esc_adir}</string>
    <key>PATH</key>
    <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key>
  <false/>
  <key>ThrottleInterval</key>
  <integer>5</integer>
  <key>WatchPaths</key>
  <array>
EOF
        while IFS= read -r wp; do
          [ -n "$wp" ] || continue
          printf '    <string>%s</string>\n' "$(xml_escape "$wp")"
        done < <(watch_paths_list)
        cat <<EOF
  </array>
  <key>StandardOutPath</key>
  <string>${esc_log}</string>
  <key>StandardErrorPath</key>
  <string>${esc_log}</string>
</dict>
</plist>
EOF
      } > "$tmp_plist"

      local changed=true
      if [ -f "$plist_path" ] && cmp -s "$tmp_plist" "$plist_path"; then
        changed=false
      else
        cp "$tmp_plist" "$plist_path"
      fi

      local load_note="not loaded (--no-load or isolated HOME)"
      if should_activate_live; then
        local uid
        uid="$(id -u)"
        if launchctl print "gui/$uid" >/dev/null 2>&1; then
          if [ "$changed" = true ] || ! launchctl print "gui/$uid/$WATCH_LABEL" >/dev/null 2>&1; then
            launchctl bootout "gui/$uid/$WATCH_LABEL" 2>/dev/null || true
            launchctl bootstrap "gui/$uid" "$plist_path"
            load_note="loaded (gui/$uid/$WATCH_LABEL)"
          else
            load_note="already loaded (gui/$uid/$WATCH_LABEL)"
          fi
        else
          load_note="plist written; no active GUI launchd session"
        fi
      fi
      printf 'OK — silent auto-sync watcher installed (macOS launchd WatchPaths):\n'
      printf '  Plist:  %s\n' "$plist_path"
      printf '  Status: %s\n' "$load_note"
      ;;
    uninstall)
      if should_activate_live; then
        local uid
        uid="$(id -u)"
        launchctl bootout "gui/$uid/$WATCH_LABEL" 2>/dev/null || true
      fi
      if [ -f "$plist_path" ]; then
        rm -f "$plist_path"
        echo "OK — removed macOS auto-sync watcher: $plist_path"
      else
        echo "OK — macOS auto-sync watcher was not installed."
      fi
      ;;
    status)
      local loaded="no"
      echo "=== Silent Auto-Sync Watcher Status (macOS launchd WatchPaths) ==="
      if [ -f "$plist_path" ]; then
        echo "  Plist:    $plist_path (present)"
      else
        echo "  Plist:    $plist_path (missing)"
      fi
      if should_activate_live; then
        local uid
        uid="$(id -u)"
        launchctl print "gui/$uid/$WATCH_LABEL" >/dev/null 2>&1 && loaded="yes (gui/$uid/$WATCH_LABEL)"
      else
        loaded="skipped (isolated HOME / --no-load)"
      fi
      echo "  Loaded:   $loaded"
      echo "  Log file: $AGENTS_DIR/.generated/sync.log"
      if [ -s "$AGENTS_DIR/.generated/sync.log" ]; then
        echo "  Recent warnings/errors:"
        tail -n 5 "$AGENTS_DIR/.generated/sync.log" | sed 's/^/    /'
      else
        echo "  Recent warnings/errors: (none)"
      fi
      ;;
  esac
}

run_watch_linux() {
  local unit_dir="$TARGET_HOME/.config/systemd/user"
  local self_script="$TOOL_DIR/lib/sync.sh"
  case "$WATCH_ACTION" in
    install)
      mkdir -p "$unit_dir" "$AGENTS_DIR/.generated"
      cat > "$unit_dir/agent-sync.service" <<EOF
[Unit]
Description=Silent cross-agent sync for agent-sync

[Service]
Type=oneshot
ExecStart=/bin/bash "${self_script}" --triggered --agents-dir "${AGENTS_DIR}" --home "${TARGET_HOME}"
EOF
      {
        echo "[Unit]"
        echo "Description=Watch agent config data and agent rule/plugin dirs for silent sync"
        echo ""
        echo "[Path]"
        local wp
        while IFS= read -r wp; do
          [ -n "$wp" ] || continue
          printf 'PathChanged=%s\n' "$wp"
        done < <(watch_paths_list)
        echo ""
        echo "[Install]"
        echo "WantedBy=default.target"
      } > "$unit_dir/agent-sync.path"

      local note="unit files written (--no-load or isolated HOME)"
      if should_activate_live && command -v systemctl >/dev/null 2>&1; then
        if systemctl --user daemon-reload >/dev/null 2>&1 && systemctl --user enable --now agent-sync.path >/dev/null 2>&1; then
          note="enabled & active (agent-sync.path)"
        else
          note="unit files written; enable with 'systemctl --user enable --now agent-sync.path' (PostToolUse hooks remain active)"
        fi
      fi
      printf 'OK — silent auto-sync watcher configured (Linux systemd --user .path):\n'
      printf '  Units:  %s/agent-sync.{path,service}\n' "$unit_dir"
      printf '  Status: %s\n' "$note"
      ;;
    uninstall)
      if should_activate_live && command -v systemctl >/dev/null 2>&1; then
        systemctl --user disable --now agent-sync.path 2>/dev/null || true
      fi
      rm -f "$unit_dir/agent-sync.path" "$unit_dir/agent-sync.service"
      echo "OK — removed Linux auto-sync watcher."
      ;;
    status)
      echo "=== Silent Auto-Sync Watcher Status (Linux) ==="
      if [ -f "$unit_dir/agent-sync.path" ]; then
        echo "  Unit:     $unit_dir/agent-sync.path (present)"
      else
        echo "  Unit:     not installed (agent PostToolUse hooks still active)"
      fi
      echo "  Log file: $AGENTS_DIR/.generated/sync.log"
      ;;
  esac
}

run_watch_cmd() {
  case "$(uname -s 2>/dev/null || true)" in
    Darwin) run_watch_macos ;;
    MINGW*|MSYS*|CYGWIN*)
      echo "OK — Windows uses silent agent PostToolUse hooks for automatic sync (no separate OS file watcher needed)."
      ;;
    *) run_watch_linux ;;
  esac
}

refresh_installed_watcher_if_stale() {
  should_activate_live || return 0
  local prev_action="$WATCH_ACTION"
  local self_script="$TOOL_DIR/lib/sync.sh"
  case "$(uname -s 2>/dev/null || true)" in
    Darwin)
      local plist_path
      plist_path="$(macos_watch_plist)"
      if [ -f "$plist_path" ] && {
        ! grep -Fq "$self_script" "$plist_path" 2>/dev/null ||
        ! grep -Fq "$SRC_AGENTS" "$plist_path" 2>/dev/null ||
        ! grep -Fq "$SRC_CLAUDE_MD" "$plist_path" 2>/dev/null ||
        ! grep -Fq "$SRC_SKILLS_EXCLUDE" "$plist_path" 2>/dev/null ||
        ! grep -Fq "$SRC_SUBAGENTS" "$plist_path" 2>/dev/null
      }; then
        WATCH_ACTION="install"
        run_watch_macos >/dev/null 2>&1 || true
        WATCH_ACTION="$prev_action"
        log_info "refreshed stale macOS auto-sync watcher"
      fi
      ;;
    MINGW*|MSYS*|CYGWIN*) ;;
    *)
      local path_unit="$TARGET_HOME/.config/systemd/user/agent-sync.path"
      local svc_unit="$TARGET_HOME/.config/systemd/user/agent-sync.service"
      if [ -f "$path_unit" ] && {
        ! grep -Fq "$self_script" "$svc_unit" 2>/dev/null ||
        ! grep -Fq "$SRC_AGENTS" "$path_unit" 2>/dev/null ||
        ! grep -Fq "$SRC_CLAUDE_MD" "$path_unit" 2>/dev/null ||
        ! grep -Fq "$SRC_SKILLS_EXCLUDE" "$path_unit" 2>/dev/null ||
        ! grep -Fq "$SRC_SUBAGENTS" "$path_unit" 2>/dev/null
      }; then
        WATCH_ACTION="install"
        run_watch_linux >/dev/null 2>&1 || true
        WATCH_ACTION="$prev_action"
        log_info "refreshed stale Linux auto-sync watcher"
      fi
      ;;
  esac
}

# ==============================================================================
# MAIN DISPATCH
# ==============================================================================

if [ "$MODE" = "watch" ]; then
  run_watch_cmd
  exit 0
fi

execute_sync_phases() {
  case "$ONLY" in
    all)
      run_sync_links
      run_sync_rules
      run_sync_agents
      run_sync_hooks
      print_links_summary
      ;;
    links)
      run_sync_links
      print_links_summary
      ;;
    rules)
      run_sync_rules
      ;;
    agents)
      run_sync_agents
      ;;
    hooks)
      run_sync_hooks
      ;;
  esac
}

if [ "$VERBOSITY" = "triggered" ]; then
  if ! acquire_sync_lock; then
    exit 0
  fi
  init_tmp_work
  err_cap="$TMP_WORK/triggered.err"
  set +e
  (
    trap - EXIT
    LOCK_HELD=false
    TMP_WORK=""
    cleanup_sub() {
      [ -n "$TMP_WORK" ] && [ -d "$TMP_WORK" ] && rm -rf "$TMP_WORK" 2>/dev/null || true
    }
    trap cleanup_sub EXIT
    set -euo pipefail
    execute_sync_phases
  ) >/dev/null 2>"$err_cap"
  rc=$?
  set -e
  if [ -s "$err_cap" ] || [ "$rc" -ne 0 ]; then
    sync_log="$AGENTS_DIR/.generated/sync.log"
    mkdir -p "$AGENTS_DIR/.generated" 2>/dev/null || true
    {
      printf '=== [%s] triggered sync (rc=%d) ===\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$rc"
      cat "$err_cap"
    } >> "$sync_log" 2>/dev/null || true
    if [ -f "$sync_log" ]; then
      tmp_trim="$TMP_WORK/sync.log.trim"
      tail -n 300 "$sync_log" > "$tmp_trim" 2>/dev/null && mv "$tmp_trim" "$sync_log" 2>/dev/null || true
    fi
  fi
  exit "$rc"
fi

execute_sync_phases
