#!/bin/bash
# Shared deterministic constraint validator and multi-agent lifecycle hook handler.
# Pure Bash 3.2+ & POSIX awk — zero Python, jq, or Node.js dependencies.
# Compatible with macOS, Linux, WSL2, and Windows Git Bash.
#
# Usage:
#   agents-md-hook.sh check          [path ...]
#   agents-md-hook.sh check-skills   [path ...]
#   agents-md-hook.sh check-links    [path ...]
#   agents-md-hook.sh audit-skips    [repo-dir] [--staged | --base <ref>]
#   agents-md-hook.sh pre-tool-use   --agent <agy|claude|codex|cursor|opencode>
#   agents-md-hook.sh post-tool-use  --agent <agy|claude|codex|cursor|opencode>
#   agents-md-hook.sh pre-invocation --agent agy
#   agents-md-hook.sh session-start  --agent agy
#   agents-md-hook.sh stop           --agent <agy|claude|codex|cursor|opencode>
#   agents-md-hook.sh classify       <shell command string>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL_DIR="${AGENT_SYNC_TOOL_DIR:-$(cd "$SCRIPT_DIR/.." && pwd)}"
if [ -z "${AGENTS_DIR:-}" ]; then
  if [ -d "$HOME/.agent-config" ]; then
    AGENTS_DIR="$HOME/.agent-config"
  elif [ -f "$TOOL_DIR/global/instructions.md" ]; then
    AGENTS_DIR="$TOOL_DIR"
  else
    AGENTS_DIR="$HOME/.agent-config"
  fi
fi

MAX_LINES="${AGENTS_BUDGET_MAX_LINES:-200}"
MAX_BYTES="${AGENTS_BUDGET_MAX_BYTES:-12288}"
MAX_LINE_CHARS="${AGENTS_BUDGET_MAX_LINE_CHARS:-300}"
MAX_RULE_BYTES="${AGENTS_RULE_MAX_BYTES:-24000}"
RECENT_SECS="${AGENTS_HOOK_RECENT_SECS:-300}"
STATE_ROOT="${TMPDIR:-/tmp}/agents-md-hook-state"
TMP_WORK=""

init_tmp_work() {
  if [ -z "$TMP_WORK" ]; then
    TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/agents-hook.XXXXXX")"
    trap 'rm -rf "${TMP_WORK:-}"' EXIT
  fi
}

usage() {
  cat <<'EOF'
Usage:
  agents-md-hook.sh check          [path ...]
  agents-md-hook.sh check-skills   [path ...]
  agents-md-hook.sh check-links    [path ...]
  agents-md-hook.sh audit-skips    [repo-dir] [--staged | --base <ref>]
  agents-md-hook.sh pre-tool-use   --agent <agy|claude|codex|cursor|opencode>
  agents-md-hook.sh post-tool-use  --agent <agy|claude|codex|cursor|opencode>
  agents-md-hook.sh pre-invocation --agent agy
  agents-md-hook.sh session-start  --agent agy
  agents-md-hook.sh stop           --agent <agy|claude|codex|cursor|opencode>
  agents-md-hook.sh classify       <shell command string>

Checks always-loaded instruction files (AGENTS.md, CLAUDE.md, GEMINI.md) against
the 3D budget (<200 lines, <12 KB, <300 chars/line), validates modular rules
(rules/*.md) YAML frontmatter, validates skills (SKILL.md frontmatter + scripts),
verifies local Markdown links, and scans git diffs for newly added test
skip/focus markers (.skip, .only, #[ignore], etc.).

pre-tool-use gates shell commands: irreversible (force push, reset --hard,
broad rm -r, DROP TABLE, ...) and ship (git commit/push/tag, gh pr/release,
publish) commands ask for confirmation; tests piped into tail/head/grep
without pipefail are denied. `classify` prints "<tier><TAB><reason>" for debugging.
EOF
}

is_windows_shell() {
  case "$(uname -s 2>/dev/null || true)" in
    MINGW*|MSYS*|CYGWIN*) return 0 ;;
    *) return 1 ;;
  esac
}

file_mtime() {
  local f="$1"
  stat -f %m "$f" 2>/dev/null || stat -c %Y "$f" 2>/dev/null || echo 0
}

is_recent_file() {
  local f="$1"
  [ -f "$f" ] || return 1
  local now mt age
  now="$(date +%s)"
  mt="$(file_mtime "$f")"
  case "$mt" in
    ''|*[!0-9]*) return 1 ;;
  esac
  age=$((now - mt))
  [ "$age" -le "$RECENT_SECS" ]
}

normalize_path() {
  local p="$1"
  local base="${2:-}"
  [ -n "$p" ] || return 0
  case "$p" in
    "~") p="$HOME" ;;
    "~/"*) p="$HOME/${p#~/}" ;;
  esac
  if is_windows_shell && command -v cygpath >/dev/null 2>&1; then
    case "$p" in
      [A-Za-z]:\\*|[A-Za-z]:/*)
        p="$(cygpath -u "$p" 2>/dev/null || printf '%s' "$p")"
        ;;
    esac
  fi
  case "$p" in
    /*) ;;
    *)
      if [ -n "$base" ]; then
        p="${base%/}/$p"
      fi
      ;;
  esac
  # Resolve parent directory if it exists so symlinks and .. normalize cleanly.
  local dir name real_dir
  name="$(basename "$p")"
  dir="$(dirname "$p")"
  if [ -d "$dir" ]; then
    real_dir="$(cd -P "$dir" 2>/dev/null && pwd || printf '%s' "$dir")"
    if [ "$real_dir" = "/" ]; then
      printf '/%s\n' "$name"
    else
      printf '%s/%s\n' "$real_dir" "$name"
    fi
  else
    printf '%s\n' "$p"
  fi
}

realpath_dir() {
  local d="$1"
  if [ -d "$d" ]; then
    (cd -P "$d" 2>/dev/null && pwd) || printf '%s\n' "$d"
  else
    printf '%s\n' "$d"
  fi
}

sanitize_key() {
  printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_' | cut -c1-80
}

json_escape() {
  awk '
    BEGIN { ORS = "" }
    {
      if (NR > 1) printf "\\n"
      s = $0
      gsub(/\\/, "\\\\", s)
      gsub(/"/, "\\\"", s)
      gsub(/\r/, "\\r", s)
      gsub(/\t/, "\\t", s)
      printf "%s", s
    }
  '
}

# Extract top-level / nested fields from a JSON payload file ($1) into shell-safe
# key<TAB>value lines using pure POSIX awk (zero Python/jq/node dependencies).
extract_hook_json() {
  local payload_file="$1"
  awk '
    function skip_ws() {
      while (P <= N) {
        c = substr(S, P, 1)
        if (c == " " || c == "\t" || c == "\r" || c == "\n") P++
        else break
      }
    }
    function unescape_json_str(raw,    i, L, ch, nx, out) {
      out = ""
      L = length(raw)
      i = 1
      while (i <= L) {
        ch = substr(raw, i, 1)
        if (ch == "\\" && i < L) {
          nx = substr(raw, i + 1, 1)
          if (nx == "n") out = out "\n"
          else if (nx == "r") out = out "\r"
          else if (nx == "t") out = out "\t"
          else if (nx == "\\" || nx == "\"" || nx == "/") out = out nx
          else if (nx == "u" && i + 5 <= L) {
            out = out substr(raw, i, 6)
            i += 4
          } else {
            out = out nx
          }
          i += 2
        } else {
          out = out ch
          i++
        }
      }
      return out
    }
    function next_tok(    c, start, esc) {
      skip_ws()
      if (P > N) { TT = "EOF"; TV = ""; return }
      c = substr(S, P, 1)
      if (index("{}[]:,", c) > 0) {
        TT = c; TV = c; P++; return
      }
      if (c == "\"") {
        P++
        start = P
        esc = 0
        while (P <= N) {
          c = substr(S, P, 1)
          if (esc) { esc = 0; P++; continue }
          if (c == "\\") { esc = 1; P++; continue }
          if (c == "\"") {
            TV = unescape_json_str(substr(S, start, P - start))
            TT = "STR"
            P++
            return
          }
          P++
        }
        TT = "ERR"; TV = ""; return
      }
      start = P
      while (P <= N) {
        c = substr(S, P, 1)
        if (index(" \t\r\n{}[]:,", c) > 0) break
        P++
      }
      TV = substr(S, start, P - start)
      TT = "LIT"
    }
    function emit_kv(k, v) {
      gsub(/\r/, "", v)
      gsub(/\t/, " ", v)
      if (k == "patch") {
        n_pl = split(v, pl, "\n")
        for (pi = 1; pi <= n_pl; pi++) {
          line = pl[pi]
          if (line ~ /^\*\*\* (Update|Add|Delete) File:[[:space:]]+/) {
            sub(/^\*\*\* (Update|Add|Delete) File:[[:space:]]+/, "", line)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
            if (line != "") printf "path\t%s\n", line
          }
        }
        return
      }
      if (k == "command" || k == "cmdpart") gsub(/\n/, " ; ", v)
      else gsub(/\n/, " ", v)
      printf "%s\t%s\n", k, v
    }
    function parse_val(ctx_key, depth,    k, v) {
      if (TT == "{") {
        next_tok()
        if (TT == "}") { next_tok(); return }
        while (TT != "EOF" && TT != "ERR") {
          if (TT != "STR") { TT = "ERR"; return }
          k = TV
          next_tok()
          if (TT != ":") { TT = "ERR"; return }
          next_tok()
          parse_val(k, depth + 1)
          if (TT == ",") { next_tok(); continue }
          if (TT == "}") { next_tok(); return }
          TT = "ERR"; return
        }
      } else if (TT == "[") {
        next_tok()
        if (TT == "]") { next_tok(); return }
        while (TT != "EOF" && TT != "ERR") {
          if (ctx_key == "workspacePaths" || ctx_key == "workspace_roots") {
            if (TT == "STR") emit_kv("workspace", TV)
          } else if (ctx_key == "paths" || ctx_key == "files") {
            if (TT == "STR") emit_kv("path", TV)
          } else if (ctx_key == "command" || ctx_key == "CommandLine") {
            if (TT == "STR") emit_kv("cmdpart", TV)
          }
          parse_val((ctx_key == "command" || ctx_key == "CommandLine") ? "" : ctx_key, depth + 1)
          if (TT == ",") { next_tok(); continue }
          if (TT == "]") { next_tok(); return }
          TT = "ERR"; return
        }
      } else if (TT == "STR" || TT == "LIT") {
        v = TV
        if (depth == 1) {
          if (ctx_key == "conversationId" || ctx_key == "conversation_id" || ctx_key == "session_id") emit_kv("session", v)
          else if (ctx_key == "cwd") emit_kv("cwd", v)
          else if (ctx_key == "continuationActive") emit_kv("continuationActive", v)
          else if (ctx_key == "stop_hook_active") emit_kv("stop_hook_active", v)
          else if (ctx_key == "terminationReason") emit_kv("terminationReason", v)
          else if (ctx_key == "status") emit_kv("status", v)
          else if (ctx_key == "loop_count") emit_kv("loop_count", v)
          else if (ctx_key == "file_path" || ctx_key == "filePath") emit_kv("path", v)
          else if (ctx_key == "tool_name" || ctx_key == "toolName") emit_kv("tool", v)
          else if (ctx_key == "error") emit_kv("error", v)
          else if (ctx_key == "invocationNum") emit_kv("invocationNum", v)
          else if (ctx_key == "initialNumSteps") emit_kv("initialNumSteps", v)
          else if (ctx_key == "transcriptPath") emit_kv("transcriptPath", v)
          else if (ctx_key == "command" && TT == "STR") emit_kv("command", v)
        } else {
          if ((ctx_key == "CommandLine" || ctx_key == "command") && TT == "STR") emit_kv("command", v)
          if (ctx_key == "Path" || ctx_key == "TargetFile" || ctx_key == "AbsolutePath" || ctx_key == "file_path" || ctx_key == "filePath" || ctx_key == "path" || ctx_key == "target_file") {
            if (TT == "STR" && v != "") emit_kv("path", v)
          } else if (ctx_key == "patch" || ctx_key == "input") {
            if (TT == "STR" && index(v, "*** ") > 0) emit_kv("patch", v)
          } else if (ctx_key == "name" && depth == 2) {
            if (TT == "STR") emit_kv("tool", v)
          }
        }
        next_tok()
      } else {
        TT = "ERR"
      }
    }
    {
      S = (NR == 1 ? $0 : S "\n" $0)
    }
    END {
      N = length(S)
      P = 1
      next_tok()
      if (TT == "{" || TT == "[") {
        parse_val("", 0)
      }
    }
  ' "$payload_file"
}

is_always_loaded_instruction_file() {
  local base norm_p real_agents
  base="$(basename "$1")"
  case "$base" in
    AGENTS.md|CLAUDE.md|GEMINI.md) return 0 ;;
  esac
  norm_p="$(normalize_path "$1")"
  real_agents="$(realpath_dir "$AGENTS_DIR")"
  case "$norm_p" in
    "$real_agents/global/instructions.md"|"$real_agents/global/claude/instructions.md") return 0 ;;
    */.agent-config/global/instructions.md|*/.agent-config/global/claude/instructions.md) return 0 ;;
    *) return 1 ;;
  esac
}

is_modular_rule_file() {
  local f="$1"
  local base dir
  base="$(basename "$f")"
  dir="$(dirname "$f")"
  case "$base" in
    README.md|.*|*.bak-*|*.conflict-*) return 1 ;;
    *.md) ;;
    *) return 1 ;;
  esac
  # Canonical ~/.agent-config/rules/*.md or workspace .agents/rules/*.md (not rendered ~/.claude/rules/*.md).
  case "$dir" in
    */.agent-config/rules|*/.agents/rules|*/.agent/rules|*/_agents/rules|*/_agent/rules) return 0 ;;
    *) return 1 ;;
  esac
}

is_sync_trigger_path() {
  local p="$1"
  local real_agents real_home
  real_agents="$(realpath_dir "$AGENTS_DIR")"
  real_home="$(realpath_dir "$HOME")"
  case "$p" in
    "$real_agents/.generated/"*|"$real_agents/.git/"*|*.bak-*|*.conflict-*) return 1 ;;
    "$real_agents/global/instructions.md") return 0 ;;
    "$real_agents/global/claude/instructions.md"|"$real_agents/global/claude/reference/"*) return 0 ;;
    "$real_agents/rules/"*|"$real_agents/skills/"*|"$real_agents/agents/"*) return 0 ;;
    "$real_agents/scripts/sync-agent-links.sh"|"$real_agents/hooks/"*) return 0 ;;
    "$real_home/.gemini/config/rules/"*) return 0 ;;
    "$real_home/.claude/rules/"*) return 0 ;;
    "$real_home/.cursor/rules/"*) return 0 ;;
    *) return 1 ;;
  esac
}

# Validate a single always-loaded instruction file ($1). Prints violation lines; returns 1 on failure.
audit_instruction_file() {
  local f="$1"
  [ -f "$f" ] || return 0
  local fail=0
  local bytes lines
  bytes="$(LC_ALL=C wc -c < "$f" | tr -d '[:space:]')"
  lines="$(wc -l < "$f" | tr -d '[:space:]')"
  # Count final non-newline-terminated line if file is non-empty.
  if [ "$bytes" -gt 0 ] && [ "$(tail -c 1 "$f" | wc -l | tr -d '[:space:]')" = "0" ]; then
    lines=$((lines + 1))
  fi

  if [ "$lines" -gt "$MAX_LINES" ]; then
    printf '%s: %s lines exceeds %s-line budget\n' "$f" "$lines" "$MAX_LINES"
    fail=1
  fi
  if [ "$bytes" -gt "$MAX_BYTES" ]; then
    local kb
    kb="$(awk -v b="$bytes" 'BEGIN { printf "%.1f", b / 1024 }')"
    printf '%s: %s bytes (%s KB) exceeds %s-byte (12 KB) budget\n' "$f" "$bytes" "$kb" "$MAX_BYTES"
    fail=1
  fi

  local long_out
  long_out="$(awk -v maxc="$MAX_LINE_CHARS" -v fname="$f" '
    {
      line = $0
      sub(/\r$/, "", line)
      len = length(line)
      if (len > maxc) {
        over++
        if (over <= 5) {
          printf "%s:%d: line length %d exceeds %d chars\n", fname, NR, len, maxc
        }
      }
    }
    END {
      if (over > 5) {
        printf "%s: ... and %d more lines exceeding %d chars\n", fname, over - 5, maxc
      }
    }
  ' "$f")"
  if [ -n "$long_out" ]; then
    printf '%s\n' "$long_out"
    fail=1
  fi

  return "$fail"
}

# Validate a single modular rule file ($1). Prints violation lines; returns 1 on failure.
audit_modular_rule_file() {
  local f="$1"
  [ -f "$f" ] || return 0
  local fail=0
  local bytes
  bytes="$(LC_ALL=C wc -c < "$f" | tr -d '[:space:]')"
  if [ "$bytes" -gt "$MAX_RULE_BYTES" ]; then
    printf '%s: %s bytes exceeds %s-byte per-file rule cap\n' "$f" "$bytes" "$MAX_RULE_BYTES"
    fail=1
  fi

  local fm_out
  fm_out="$(awk -v fname="$f" '
    function trim(s) {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
      return s
    }
    function unquote(s,    fc, lc) {
      s = trim(s)
      if (length(s) >= 2) {
        fc = substr(s, 1, 1)
        lc = substr(s, length(s), 1)
        if ((fc == "\"" && lc == "\"") || (fc == "\047" && lc == "\047")) {
          s = substr(s, 2, length(s) - 2)
        }
      }
      return s
    }
    {
      line = $0
      sub(/\r$/, "", line)
      lines[++n] = line
    }
    END {
      end_fm = 0
      if (n >= 2 && lines[1] == "---") {
        for (i = 2; i <= n; i++) {
          if (lines[i] == "---") {
            end_fm = i
            break
          }
        }
      }
      if (end_fm == 0) {
        printf "%s: missing YAML frontmatter (--- ... ---) required for modular rules\n", fname
        exit 0
      }

      trig = ""
      desc = ""
      pcount = 0
      in_list = 0
      for (i = 2; i < end_fm; i++) {
        ln = lines[i]
        st = trim(ln)
        if (st == "" || substr(st, 1, 1) == "#") continue
        if (in_list && ln ~ /^[[:space:]]*-[[:space:]]+/) {
          item = ln
          sub(/^[[:space:]]*-[[:space:]]+/, "", item)
          if (unquote(item) != "") pcount++
          continue
        }
        in_list = 0
        colon = index(ln, ":")
        if (colon == 0) continue
        key = trim(substr(ln, 1, colon - 1))
        val = trim(substr(ln, colon + 1))
        if (key == "trigger") trig = unquote(val)
        else if (key == "description") desc = unquote(val)
        else if (key == "paths" || key == "globs" || key == "glob") {
          if (val == "") {
            in_list = 1
          } else {
            raw = trim(val)
            if (substr(raw, 1, 1) == "[" && substr(raw, length(raw), 1) == "]") {
              raw = substr(raw, 2, length(raw) - 2)
            }
            if (unquote(raw) != "") pcount++
          }
        }
      }

      if (trig == "") {
        printf "%s: missing required frontmatter key \047trigger\047 (always_on|glob|model_decision|manual)\n", fname
      } else if (trig != "always_on" && trig != "glob" && trig != "model_decision" && trig != "manual") {
        printf "%s: invalid frontmatter trigger \047%s\047 (expected always_on|glob|model_decision|manual)\n", fname, trig
      }
      if (trig == "glob" && pcount == 0) {
        printf "%s: trigger \047glob\047 requires non-empty \047paths\047 or \047globs\047\n", fname
      }
      if (trig == "model_decision" && desc == "") {
        printf "%s: trigger \047model_decision\047 requires non-empty \047description\047\n", fname
      }
    }
  ' "$f")"
  if [ -n "$fm_out" ]; then
    printf '%s\n' "$fm_out"
    fail=1
  fi

  return "$fail"
}

audit_file() {
  local f="$1"
  [ -f "$f" ] || return 0
  if is_always_loaded_instruction_file "$f"; then
    audit_instruction_file "$f"
    return $?
  elif is_modular_rule_file "$f"; then
    audit_modular_rule_file "$f"
    return $?
  fi
  return 0
}

is_skill_artifact_file() {
  case "$1" in
    */skills/*/SKILL.md|*/.agents/skills/*/SKILL.md|*/skills/*/scripts/*|*/.agents/skills/*/scripts/*) return 0 ;;
    *) return 1 ;;
  esac
}

skill_dir_from_path() {
  local p="$1" base parent
  base="$(basename "$p")"
  parent="$(dirname "$p")"
  if [ "$base" = "SKILL.md" ]; then
    printf '%s\n' "$parent"
  elif [ "$(basename "$parent")" = "scripts" ]; then
    dirname "$parent"
  fi
}

collect_skill_dirs() {
  local d="$1"
  local s
  if [ -f "$d/SKILL.md" ]; then
    printf '%s\n' "$(realpath_dir "$d")"
  fi
  for s in "$d"/*/SKILL.md "$d/skills"/*/SKILL.md "$d/.agents/skills"/*/SKILL.md; do
    [ -f "$s" ] || continue
    case "$(basename "$(dirname "$s")")" in
      .*|*.bak-*|*.conflict-*) continue ;;
    esac
    printf '%s\n' "$(realpath_dir "$(dirname "$s")")"
  done
}

audit_skill_dir() {
  local sdir="$1"
  [ -d "$sdir" ] || return 0
  local skill_md="$sdir/SKILL.md"
  if [ ! -f "$skill_md" ]; then
    printf '%s: missing required SKILL.md\n' "$sdir"
    return 1
  fi
  local dir_name fail=0
  dir_name="$(basename "$sdir")"

  local fm_out
  fm_out="$(awk -v fname="$skill_md" -v dname="$dir_name" '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    function unquote(s,    fc, lc) {
      s = trim(s)
      if (length(s) >= 2) {
        fc = substr(s, 1, 1); lc = substr(s, length(s), 1)
        if ((fc == "\"" && lc == "\"") || (fc == "\047" && lc == "\047")) s = substr(s, 2, length(s) - 2)
      }
      return s
    }
    { line = $0; sub(/\r$/, "", line); lines[++n] = line }
    END {
      end_fm = 0
      if (n >= 2 && lines[1] == "---") {
        for (i = 2; i <= n; i++) if (lines[i] == "---") { end_fm = i; break }
      }
      if (end_fm == 0) {
        printf "%s: missing YAML frontmatter (--- ... ---)\n", fname
        exit 0
      }
      sname = ""; desc = ""; in_desc = 0
      for (i = 2; i < end_fm; i++) {
        ln = lines[i]; st = trim(ln)
        if (st == "" || substr(st, 1, 1) == "#") continue
        if (in_desc && ln ~ /^[[:space:]]+[^[:space:]]/) {
          desc = (desc == "" ? st : desc " " st)
          continue
        }
        in_desc = 0
        colon = index(ln, ":")
        if (colon == 0) continue
        key = trim(substr(ln, 1, colon - 1))
        val = trim(substr(ln, colon + 1))
        if (key == "name") sname = unquote(val)
        else if (key == "description") {
          if (val == ">" || val == ">-" || val == "|" || val == "|-") in_desc = 1
          else desc = unquote(val)
        }
      }
      if (sname == "") {
        printf "%s: missing required frontmatter \047name\047\n", fname
      } else {
        if (sname !~ /^[a-z0-9-]+$/) printf "%s: invalid skill name \047%s\047 (expected ^[a-z0-9-]+$)\n", fname, sname
        if (sname != dname) printf "%s: skill name \047%s\047 must match directory name \047%s\047\n", fname, sname, dname
      }
      ld = tolower(desc)
      if (desc == "") {
        printf "%s: missing required frontmatter \047description\047\n", fname
      } else if (ld !~ /(use when|use to|use if|use for|when |triggers?[[:space:]]+(on|when)|当|用于)/) {
        printf "%s: frontmatter \047description\047 should state explicit trigger condition (e.g. \"Use when...\")\n", fname
      }
    }
  ' "$skill_md")"
  if [ -n "$fm_out" ]; then
    printf '%s\n' "$fm_out"
    fail=1
  fi

  if [ -d "$sdir/scripts" ]; then
    local sf base first_line is_sh syn_out
    for sf in "$sdir/scripts"/*; do
      [ -f "$sf" ] || continue
      base="$(basename "$sf")"
      case "$base" in .*|*.bak-*|*.conflict-*) continue ;; esac
      if ! is_windows_shell && [ ! -x "$sf" ]; then
        printf '%s: skill script is not executable (run chmod +x)\n' "$sf"
        fail=1
      fi
      is_sh=0
      case "$base" in
        *.sh) is_sh=1 ;;
        *)
          IFS= read -r first_line < "$sf" 2>/dev/null || first_line=""
          if printf '%s' "$first_line" | grep -Eq '^#!.*(/| )(ba)?sh([[:space:]]|$)'; then
            is_sh=1
          fi
          ;;
      esac
      if [ "$is_sh" = "1" ]; then
        if ! syn_out="$(bash -n "$sf" 2>&1)"; then
          printf '%s: bash syntax error: %s\n' "$sf" "$syn_out"
          fail=1
        fi
      fi
    done
  fi
  return "$fail"
}

run_cmd_check_skills() {
  local targets=()
  if [ $# -eq 0 ]; then
    targets+=(".")
  else
    targets=("$@")
  fi

  init_tmp_work
  local tmp_list="$TMP_WORK/skills.list"
  : > "$tmp_list"

  local t
  for t in "${targets[@]}"; do
    if [ -d "$t" ]; then
      collect_skill_dirs "$t" >> "$tmp_list"
    elif [ -f "$t" ] && [ "$(basename "$t")" = "SKILL.md" ]; then
      printf '%s\n' "$(realpath_dir "$(dirname "$t")")" >> "$tmp_list"
    else
      printf 'WARN: skill path not found: %s\n' "$t" >&2
    fi
  done

  local checked=0 failed=0 sd
  while IFS= read -r sd; do
    [ -n "$sd" ] || continue
    checked=$((checked + 1))
    if ! audit_skill_dir "$sd"; then
      failed=$((failed + 1))
    fi
  done < <(awk 'NF && !seen[$0]++' "$tmp_list")

  if [ "$failed" -gt 0 ]; then
    return 1
  fi
  printf 'OK — %d skill(s) passed frontmatter and script checks.\n' "$checked"
  return 0
}

collect_dir_targets_cli() {
  local d="$1"
  local f
  for f in \
    "$d/AGENTS.md" \
    "$d/CLAUDE.md" \
    "$d/GEMINI.md" \
    "$d/global/instructions.md" \
    "$d/global/claude/instructions.md" \
    "$d/.agents/AGENTS.md" \
    "$d/.agents/GEMINI.md"; do
    [ -f "$f" ] && printf '%s\n' "$(normalize_path "$f")"
  done
  local rdir
  for rdir in "$d" "$d/.agents/rules" "$d/rules"; do
    [ -d "$rdir" ] || continue
    for f in "$rdir"/*.md; do
      [ -f "$f" ] || continue
      if is_modular_rule_file "$(normalize_path "$f")"; then
        printf '%s\n' "$(normalize_path "$f")"
      fi
    done
  done
}

# Collect recently modified instruction/rule files inside a workspace or ~/.agents dir.
collect_recent_dir_targets() {
  local d="$1"
  [ -d "$d" ] || return 0
  local real_d
  real_d="$(realpath_dir "$d")"

  local is_git=0
  if git -C "$real_d" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    is_git=1
  fi

  local f rel
  if [ "$is_git" = "1" ]; then
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      # Strip porcelain 2-char status prefix + space; handle renames ("old -> new").
      rel="${rel#???}"
      case "$rel" in
        *" -> "*) rel="${rel##* -> }" ;;
      esac
      rel="${rel#\"}"
      rel="${rel%\"}"
      f="$(normalize_path "$real_d/$rel")"
      [ -f "$f" ] || continue
      if is_always_loaded_instruction_file "$f" || is_modular_rule_file "$f"; then
        if is_recent_file "$f"; then
          printf '%s\n' "$f"
        fi
      fi
    done < <(git -C "$real_d" status --porcelain --untracked-files=all 2>/dev/null || true)
  else
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      if is_recent_file "$f"; then
        printf '%s\n' "$f"
      fi
    done < <(collect_dir_targets_cli "$real_d")
  fi
}

run_cmd_check() {
  local targets=()
  if [ $# -eq 0 ]; then
    targets+=(".")
  else
    targets=("$@")
  fi

  init_tmp_work
  local tmp_list="$TMP_WORK/check.list"
  local tmp_skills="$TMP_WORK/check_skills.list"
  : > "$tmp_list"
  : > "$tmp_skills"

  local t norm
  for t in "${targets[@]}"; do
    if [ -d "$t" ]; then
      collect_dir_targets_cli "$t" >> "$tmp_list"
      collect_skill_dirs "$t" >> "$tmp_skills"
    elif [ -f "$t" ]; then
      norm="$(normalize_path "$t")"
      if [ "$(basename "$norm")" = "SKILL.md" ]; then
        printf '%s\n' "$(realpath_dir "$(dirname "$norm")")" >> "$tmp_skills"
      else
        printf '%s\n' "$norm" >> "$tmp_list"
      fi
    else
      printf 'WARN: path not found: %s\n' "$t" >&2
    fi
  done

  local checked=0 checked_skills=0 failed=0 f sd
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    checked=$((checked + 1))
    if ! audit_file "$f"; then
      failed=$((failed + 1))
    fi
  done < <(awk 'NF && !seen[$0]++' "$tmp_list")

  while IFS= read -r sd; do
    [ -n "$sd" ] || continue
    checked_skills=$((checked_skills + 1))
    if ! audit_skill_dir "$sd"; then
      failed=$((failed + 1))
    fi
  done < <(awk 'NF && !seen[$0]++' "$tmp_skills")

  if [ "$failed" -gt 0 ]; then
    return 1
  fi
  if [ "$checked_skills" -gt 0 ]; then
    printf 'OK — %d instruction/rule file(s) and %d skill(s) passed budget, schema, and script checks.\n' "$checked" "$checked_skills"
  else
    printf 'OK — %d instruction/rule file(s) passed budget and schema checks.\n' "$checked"
  fi
  return 0
}

emit_stop_allow() {
  local agent="$1"
  if [ "$agent" = "agy" ]; then
    printf '{"decision":"allow"}\n'
  else
    printf '{}\n'
  fi
}

emit_stop_block() {
  local agent="$1"
  local reason="$2"
  local esc
  esc="$(printf '%s' "$reason" | json_escape)"
  case "$agent" in
    agy)
      printf '{"decision":"continue","reason":"%s"}\n' "$esc"
      ;;
    claude|codex)
      printf '{"decision":"block","reason":"%s"}\n' "$esc"
      ;;
    cursor)
      printf '{"followup_message":"%s"}\n' "$esc"
      ;;
    *)
      printf '{"decision":"block","reason":"%s"}\n' "$esc"
      ;;
  esac
}

# Per-agent/session state key ($1 agent, $2 session, $3 cwd).
state_key() {
  if [ -n "${2:-}" ]; then
    sanitize_key "${1}_${2}"
  elif [ -n "${3:-}" ]; then
    sanitize_key "${1}_cwd_${3}"
  else
    sanitize_key "${1}_default"
  fi
}

# Classify a shell command string ($1) into "<tier>\t<reason>" where tier is
# deny | irreversible | ship | none. Quote-aware segmenting on ; && || | & ( ),
# strips sudo/env/VAR= prefixes, and recurses into `bash|sh|zsh -c '<script>'`.
# Heuristic guard only (not a sandbox): it catches casual high-risk commands.
classify_shell_command() {
  CMD_TEXT="$1" awk '
    function lvl(t) { return t == "deny" ? 3 : (t == "irreversible" ? 2 : (t == "ship" ? 1 : 0)) }
    function hit(t, r) { if (lvl(t) > lvl(BEST)) { BEST = t; REASON = r } }
    function base(w,    n, a) { n = split(w, a, "/"); return a[n] }
    function is_redir(t) {
      if (t ~ /^([0-9]*|&)(>|>>|<|<<|<<<|>&|<&|>\|)$/) return 2
      if (t ~ /^([0-9]*|&)(>|>>|<|<<|>&|<&)./) return 1
      return 0
    }
    function seg_push(seg, sep, n, buf, cs) {
      if (buf ~ /[^[:space:]]/) { n++; seg[n] = buf; sep[n] = cs }
      return n
    }
    function split_segments(s, seg, sep,    L, i, c, nx, q, buf, n, cs, lc) {
      L = length(s); q = ""; buf = ""; n = 0; cs = ""
      for (i = 1; i <= L; i++) {
        c = substr(s, i, 1)
        if (q == SQ) { buf = buf c; if (c == SQ) q = ""; continue }
        if (c == "\\") { buf = buf c substr(s, i + 1, 1); i++; continue }
        if (q == DQ) { buf = buf c; if (c == DQ) q = ""; continue }
        if (c == SQ || c == DQ) { q = c; buf = buf c; continue }
        nx = substr(s, i + 1, 1)
        if (c == ";" || c == "\n" || c == "(" || c == ")" || c == "`") {
          n = seg_push(seg, sep, n, buf, cs); buf = ""; cs = ";"; continue
        }
        if (c == "&") {
          lc = substr(buf, length(buf), 1)
          if (nx == "&") { n = seg_push(seg, sep, n, buf, cs); buf = ""; cs = ";"; i++; continue }
          if (nx == ">" || lc == ">" || lc == "<") { buf = buf c; continue }
          n = seg_push(seg, sep, n, buf, cs); buf = ""; cs = ";"; continue
        }
        if (c == "|") {
          if (nx == "|") { n = seg_push(seg, sep, n, buf, cs); buf = ""; cs = ";"; i++; continue }
          if (substr(buf, length(buf), 1) == ">") { buf = buf c; continue }
          n = seg_push(seg, sep, n, buf, cs); buf = ""; cs = "|"
          if (nx == "&") i++
          continue
        }
        buf = buf c
      }
      return seg_push(seg, sep, n, buf, cs)
    }
    function tokenize(s, toks,    L, i, c, q, buf, n, inw) {
      L = length(s); q = ""; buf = ""; n = 0; inw = 0
      for (i = 1; i <= L; i++) {
        c = substr(s, i, 1)
        if (q == SQ) { if (c == SQ) q = ""; else buf = buf c; continue }
        if (q == DQ) {
          if (c == DQ) q = ""
          else if (c == "\\") { buf = buf substr(s, i + 1, 1); i++ }
          else buf = buf c
          continue
        }
        if (c == SQ || c == DQ) { q = c; inw = 1; continue }
        if (c == "\\") { buf = buf substr(s, i + 1, 1); i++; inw = 1; continue }
        if (c == " " || c == "\t" || c == "\r" || c == "\n") {
          if (inw) { n++; toks[n] = buf; buf = ""; inw = 0 }
          continue
        }
        buf = buf c; inw = 1
      }
      if (inw) { n++; toks[n] = buf }
      return n
    }
    function strip_prefix(toks, nt,    k, t) {
      k = 1
      while (k <= nt) {
        t = toks[k]
        if (t ~ /^[A-Za-z_][A-Za-z0-9_]*=/) { k++; continue }
        if (t == "sudo" || t == "doas") {
          k++
          while (k <= nt && toks[k] ~ /^-/) { if (toks[k] ~ /^-[ugCDhpRrT]$/) k++; k++ }
          continue
        }
        if (t == "env") {
          k++
          while (k <= nt && (toks[k] ~ /^-/ || toks[k] ~ /^[A-Za-z_][A-Za-z0-9_]*=/)) { if (toks[k] == "-u" || toks[k] == "-C" || toks[k] == "-S") k++; k++ }
          continue
        }
        if (t == "timeout" || t == "gtimeout") {
          k++
          while (k <= nt && toks[k] ~ /^-/) { if (toks[k] ~ /^-[sk]$/) k++; k++ }
          k++
          continue
        }
        if (t ~ /^(command|exec|nohup|builtin|time|noglob|nice|then|do|else|if|while|until|!|\{)$/) { k++; continue }
        break
      }
      return (k <= nt) ? k : 0
    }
    function has(toks, from, nt, re,    m) {
      for (m = from; m <= nt; m++) if (toks[m] ~ re) return 1
      return 0
    }
    function pos(toks, from, nt, idx,    m, c, r) {
      c = 0
      for (m = from; m <= nt; m++) {
        r = is_redir(toks[m])
        if (r == 2) { m++; continue }
        if (r == 1 || toks[m] ~ /^-/) continue
        c++
        if (c == idx) return toks[m]
      }
      return ""
    }
    function dangerous_target(t) {
      if (t ~ /^\/(tmp|var\/tmp|private\/tmp)\/[^\/]/) return 0
      if (t ~ /^(\/|\/\*|~|~\/|~\/\*|\.|\.\/|\.\.|\.\.\/|\*|\.\/\*|\.\*)$/) return 1
      if (t ~ /^(\$HOME|\$\{HOME\})\/?\*?$/) return 1
      if (t ~ /^(~|\$HOME|\$\{HOME\})\/[^\/]+\/?$/) return 1
      if (t ~ /^\/[^\/]+\/?$/ || t ~ /^\/[^\/]+\/[^\/]+\/?$/) return 1
      return 0
    }
    function is_test_script(b) { return (b ~ /^test[^\/]*\.(sh|bats)$/ || b ~ /[-_]tests?\.sh$/) }
    function is_test_cmd(toks, nt, k, w,    a1, a2, j) {
      a1 = (k + 1 <= nt) ? toks[k + 1] : ""
      a2 = (k + 2 <= nt) ? toks[k + 2] : ""
      if (w ~ /^(npm|pnpm|yarn|bun)$/) {
        if (a1 == "t" || a1 ~ /^test([:_-]|$)/) return 1
        if (a1 == "run" && a2 ~ /^test/) return 1
        if ((w == "pnpm" || w == "yarn") && a1 ~ /^(vitest|jest|playwright|mocha)$/) return 1
        if (w == "pnpm" && a1 == "exec" && a2 ~ /^(vitest|jest|playwright|mocha)$/) return 1
      }
      if (w ~ /^(npx|pnpx|bunx)$/) {
        j = k + 1
        while (j <= nt && toks[j] ~ /^-/) j++
        if (j <= nt && base(toks[j]) ~ /^(vitest|jest|mocha|playwright|ava|tap|cypress)$/) return 1
      }
      if (w ~ /^(vitest|jest|mocha|pytest|py\.test|tox|nox|ctest|phpunit|rspec|ava|bats)$/) return 1
      if (w == "playwright" && a1 == "test") return 1
      if (w ~ /^python[0-9.]*$/ && a1 == "-m" && a2 ~ /^(pytest|unittest)$/) return 1
      if (w ~ /^(go|deno|dotnet|swift|flutter|mix)$/ && a1 == "test") return 1
      if (w == "cargo" && (a1 == "test" || a1 == "nextest")) return 1
      if (w ~ /^g?make$/ && has(toks, k + 1, nt, "^(test|check)")) return 1
      if (w ~ /^(mvn|mvnw|gradle|gradlew)$/ && (has(toks, k + 1, nt, "^(test|verify|check)$") || has(toks, k + 1, nt, ":test$"))) return 1
      if (is_test_script(w)) return 1
      if (w ~ /^(bash|sh|zsh)$/) {
        j = k + 1
        while (j <= nt && toks[j] ~ /^-/) j++
        if (j <= nt && is_test_script(base(toks[j]))) return 1
      }
      return 0
    }
    function classify_git(toks, nt, k,    j, sc, s1) {
      j = k + 1
      while (j <= nt && toks[j] ~ /^-/) { if (toks[j] == "-C" || toks[j] == "-c") j++; j++ }
      if (j > nt) return
      sc = toks[j]
      if (sc == "push") {
        if (has(toks, j + 1, nt, "^(--dry-run|-n)$")) return
        if (has(toks, j + 1, nt, "^(--force|--force-with-lease.*|--force-if-includes|--delete|--mirror|--prune)$") || has(toks, j + 1, nt, "^-[A-Za-z]*[fd][A-Za-z]*$") || has(toks, j + 1, nt, "^\\+") || has(toks, j + 1, nt, "^:[^:]")) {
          hit("irreversible", "git push with force/delete/mirror rewrites or removes remote history")
        } else {
          hit("ship", "git push publishes commits to a remote")
        }
      } else if (sc == "commit") {
        if (!has(toks, j + 1, nt, "^--dry-run$")) hit("ship", "git commit creates a commit")
      } else if (sc == "tag") {
        if (has(toks, j + 1, nt, "^(-l|--list|--list=.*|-n[0-9]*|--contains|--no-contains|--points-at|--merged|--no-merged|-v|--verify)$")) return
        if (pos(toks, j + 1, nt, 1) == "" && !has(toks, j + 1, nt, "^-[asmdfuF]")) return
        hit("ship", "git tag creates or changes a release tag")
      } else if (sc == "reset") {
        if (has(toks, j + 1, nt, "^--hard$")) hit("irreversible", "git reset --hard discards uncommitted changes")
      } else if (sc == "clean") {
        if (has(toks, j + 1, nt, "^(--dry-run|-[A-Za-z]*n[A-Za-z]*)$")) return
        if (has(toks, j + 1, nt, "^(--force|-[A-Za-z]*f[A-Za-z]*)$")) hit("irreversible", "git clean -f permanently deletes untracked files")
      } else if (sc == "branch") {
        if (has(toks, j + 1, nt, "^-[A-Za-z]*D[A-Za-z]*$") || (has(toks, j + 1, nt, "^(-d|--delete)$") && has(toks, j + 1, nt, "^(-f|--force)$"))) hit("irreversible", "git branch -D force-deletes a branch")
      } else if (sc == "stash") {
        s1 = pos(toks, j + 1, nt, 1)
        if (s1 == "drop" || s1 == "clear") hit("irreversible", "git stash " s1 " permanently discards stashed changes")
      } else if (sc == "checkout") {
        if ((has(toks, j + 1, nt, "^--$") && pos(toks, j + 1, nt, 1) != "") || has(toks, j + 1, nt, "^(-f|--force)$") || has(toks, j + 1, nt, "^\\.$")) hit("irreversible", "git checkout -- <path> / -f discards uncommitted changes")
      } else if (sc == "restore") {
        if (has(toks, j + 1, nt, "^(--staged|-S)$") && !has(toks, j + 1, nt, "^(--worktree|-W)$")) return
        if (pos(toks, j + 1, nt, 1) != "") hit("irreversible", "git restore discards uncommitted changes")
      } else if (sc == "filter-branch" || sc == "filter-repo") {
        hit("irreversible", "git " sc " rewrites repository history")
      }
    }
    function classify_simple(raw, toks, nt, k, w, depth,    j, p1, p2, m, t, r, rec, ddash, lraw) {
      p1 = pos(toks, k + 1, nt, 1)
      p2 = pos(toks, k + 1, nt, 2)
      if (w ~ /^(bash|sh|zsh|dash|ksh)$/) {
        for (j = k + 1; j < nt; j++) {
          if (toks[j] ~ /^-[A-Za-z]*c[A-Za-z]*$/) { process(toks[j + 1], depth + 1); return }
        }
      }
      if (w == "git") { classify_git(toks, nt, k); return }
      if (w == "gh") {
        if (p1 == "pr" && (p2 == "create" || p2 == "merge")) hit("ship", "gh pr " p2 " acts on a remote pull request")
        else if (p1 == "release" && p2 ~ /^(create|edit|delete|upload)$/) hit("ship", "gh release " p2 " publishes or changes a GitHub Release")
        else if (p1 == "repo" && p2 == "delete") hit("irreversible", "gh repo delete permanently deletes a repository")
        return
      }
      if (w ~ /^(npm|pnpm|yarn|bun)$/) {
        if (has(toks, k + 1, nt, "^--dry-run$")) return
        if (p1 == "publish" || (w == "yarn" && p1 == "npm" && p2 == "publish")) hit("ship", w " publish releases a package")
        else if (w == "npm" && p1 == "version" && p2 != "") hit("ship", "npm version bumps the package version and tags")
        return
      }
      if (w == "cargo" && p1 == "publish" && !has(toks, k + 1, nt, "^--dry-run$")) { hit("ship", "cargo publish releases a crate"); return }
      if (w == "twine" && p1 == "upload") { hit("ship", "twine upload publishes a Python package"); return }
      if (w == "docker" && (p1 == "push" || (p1 == "image" && p2 == "push"))) { hit("ship", "docker push publishes an image"); return }
      if (w == "rm") {
        rec = 0; ddash = 0
        for (m = k + 1; m <= nt; m++) {
          t = toks[m]
          r = is_redir(t)
          if (r == 2) { m++; continue }
          if (r == 1) continue
          if (!ddash && t == "--") { ddash = 1; continue }
          if (!ddash && t ~ /^--/) { if (t == "--recursive") rec = 1; continue }
          if (!ddash && t ~ /^-./) { if (t ~ /[rR]/) rec = 1; continue }
          RMT[++RMN] = t
        }
        if (rec) {
          for (m = 1; m <= RMN; m++) {
            if (dangerous_target(RMT[m])) { hit("irreversible", "recursive rm on a broad path (" RMT[m] ")"); break }
          }
        }
        RMN = 0
        return
      }
      if (w !~ /^(grep|egrep|fgrep|rg|ag|ack|echo|printf|sed|awk|cat|less|head|tail|git)$/) {
        lraw = tolower(raw)
        if (lraw ~ /drop[[:space:]]+(table|database|schema)([[:space:]]|$)/ || lraw ~ /truncate[[:space:]]+table[[:space:]]/) hit("irreversible", "SQL DROP/TRUNCATE permanently deletes data")
      }
    }
    function process(s, depth,    seg, sep, n, i, toks, nt, k, w, chain_test) {
      if (depth > 3) return
      n = split_segments(s, seg, sep)
      chain_test = 0
      for (i = 1; i <= n; i++) {
        if (sep[i] != "|") chain_test = 0
        nt = tokenize(seg[i], toks)
        k = strip_prefix(toks, nt)
        if (k == 0) continue
        w = base(toks[k])
        if (sep[i] == "|" && chain_test && !HAS_PIPEFAIL && w ~ /^(tail|head|grep|egrep|fgrep|rg)$/) {
          hit("deny", "test output piped into `" w "` without `set -o pipefail` masks the test exit code")
        }
        if (is_test_cmd(toks, nt, k, w)) chain_test = 1
        classify_simple(seg[i], toks, nt, k, w, depth)
      }
    }
    BEGIN {
      SQ = "\047"; DQ = "\""
      BEST = "none"; REASON = ""; RMN = 0
      CMD = ENVIRON["CMD_TEXT"]
      HAS_PIPEFAIL = (index(CMD, "pipefail") > 0 || index(CMD, "PIPESTATUS") > 0)
      process(CMD, 0)
      printf "%s\t%s\n", BEST, REASON
    }
  '
}

emit_pre_decision() {
  local agent="$1" tier="$2" reason="$3"
  case "$tier" in
    deny|irreversible|ship) ;;
    *)
      # AGY treats `{}` (missing decision) as deny, so emit nothing for pass-through.
      [ "$agent" = "agy" ] || printf '{}\n'
      return 0
      ;;
  esac
  # Codex PreToolUse has no "ask": downgrade ask-tier gates to pass-through.
  if [ "$agent" = "codex" ] && [ "$tier" != "deny" ]; then
    printf '{}\n'
    return 0
  fi

  local msg esc decision
  case "$tier" in
    deny) msg="Blocked: ${reason} (AGENTS.md > Verify proportionally). Re-run with \`set -o pipefail; \` prefixed, or drop the pipe." ;;
    irreversible) msg="Irreversible: ${reason} (AGENTS.md > Confirm irreversible or external actions). Confirm with the user before running." ;;
    ship) msg="Ship action: ${reason} (AGENTS.md > No autonomous git/release actions). Only proceed if the user explicitly asked for it in this thread." ;;
  esac
  esc="$(printf '%s' "$msg" | json_escape)"

  case "$agent" in
    agy)
      case "$tier" in
        deny) decision="deny" ;;
        irreversible) decision="force_ask" ;;
        *) decision="ask" ;;
      esac
      printf '{"decision":"%s","reason":"%s"}\n' "$decision" "$esc"
      ;;
    cursor)
      [ "$tier" = "deny" ] && decision="deny" || decision="ask"
      printf '{"permission":"%s","user_message":"%s","agent_message":"%s"}\n' "$decision" "$esc" "$esc"
      ;;
    *)
      [ "$tier" = "deny" ] && decision="deny" || decision="ask"
      printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"%s","permissionDecisionReason":"%s"}}\n' "$decision" "$esc"
      ;;
  esac
}

is_write_tool() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    write_file|edit_file|replace_file_content|multi_replace_file_content|write_to_file|write|edit|multiedit|apply_patch|patch) return 0 ;;
    *) return 1 ;;
  esac
}

is_shell_tool() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    run_command|bash|shell) return 0 ;;
    *) return 1 ;;
  esac
}

emit_pre_write_decision() {
  local agent="$1" tier="$2" reason="$3"
  local msg esc decision
  case "$tier" in
    irreversible) msg="Sensitive file: ${reason} (AGENTS.md > Secrets & build artifacts redline). Confirm before writing." ;;
    ship) msg="Protected test: ${reason} (AGENTS.md > Protected test expectations). Confirm before modifying." ;;
    *)
      [ "$agent" = "agy" ] || printf '{}\n'
      return 0
      ;;
  esac
  esc="$(printf '%s' "$msg" | json_escape)"
  case "$agent" in
    agy)
      [ "$tier" = "irreversible" ] && decision="force_ask" || decision="ask"
      printf '{"decision":"%s","reason":"%s"}\n' "$decision" "$esc"
      ;;
    cursor)
      printf '{"permission":"ask","user_message":"%s","agent_message":"%s"}\n' "$esc" "$esc"
      ;;
    *)
      printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$esc"
      ;;
  esac
}

# Classify a target file path ($1, normalized; $2 cwd) for write protection.
# Prints "<tier>\t<reason>" or empty if allowed.
classify_write_path() {
  local np="$1" cwd="${2:-}"
  local base lbase lpath
  base="$(basename "$np")"
  lbase="$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')"
  lpath="$(printf '%s' "$np" | tr '[:upper:]' '[:lower:]')"

  case "$lbase" in
    .env|.env.*)
      case "$lbase" in
        .env.example|.env.sample|.env.template|.env.schema|.env.dist|.env.local.example) ;;
        *)
          printf 'irreversible\twriting sensitive environment file (%s)\n' "$base"
          return 0
          ;;
      esac
      ;;
  esac

  case "$lpath" in
    */test/*|*/tests/*|*/__tests__/*|*/fixtures/*) ;;
    *)
      case "$lbase" in
        *.example|*.example.*|*.sample|*.sample.*|*.template|*.template.*) ;;
        *.pem|*.key|*.p12|*.pfx|id_rsa|id_rsa.*|id_ed25519|id_ed25519.*|.netrc|.npmrc|*credentials*.json|*secret*.json)
          printf 'irreversible\twriting credential or private key file (%s)\n' "$base"
          return 0
          ;;
      esac
      ;;
  esac

  # Optional repository-declared protected test manifest: <repo>/.agents/protected-tests.txt
  local search_dir top manifest rel pat
  search_dir="$(dirname "$np")"
  [ -d "$search_dir" ] || search_dir="$cwd"
  top=""
  if [ -n "$search_dir" ] && [ -d "$search_dir" ]; then
    top="$(git -C "$search_dir" rev-parse --show-toplevel 2>/dev/null || true)"
  fi
  [ -n "$top" ] || top="$cwd"
  if [ -n "$top" ] && [ -f "$top/.agents/protected-tests.txt" ]; then
    top="$(realpath_dir "$top")"
    rel="${np#${top%/}/}"
    manifest="$top/.agents/protected-tests.txt"
    while IFS= read -r pat || [ -n "$pat" ]; do
      pat="$(printf '%s' "$pat" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
      case "$pat" in
        ''|'#'*) continue ;;
      esac
      pat="${pat#./}"
      if [ "$rel" = "$pat" ] || [ "$base" = "$pat" ]; then
        printf 'ship\tediting protected test listed in .agents/protected-tests.txt (%s)\n' "$rel"
        return 0
      fi
      case "$rel" in
        "$pat"/*|*"/$pat")
          printf 'ship\tediting protected test listed in .agents/protected-tests.txt (%s)\n' "$rel"
          return 0
          ;;
      esac
    done < "$manifest"
  fi
}

# Join array-form command parts into one shell string (quote parts with whitespace).
join_cmd_parts() {
  local out="" p q
  for p in "$@"; do
    case "$p" in
      *[[:space:]]*|"")
        q="$(printf '%s' "$p" | sed "s/'/'\\\\''/g")"
        p="'${q}'"
        ;;
    esac
    out="${out:+$out }$p"
  done
  printf '%s' "$out"
}

run_cmd_pre_tool_use() {
  local agent="agy"
  while [ $# -gt 0 ]; do
    case "$1" in
      --agent) agent="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  init_tmp_work
  local tmp_in="$TMP_WORK/pre.in"
  cat > "$tmp_in" 2>/dev/null || true

  local cmd="" tool="" cwd="" k v
  local parts=()
  local raw_paths=()
  while IFS=$'\t' read -r k v; do
    case "$k" in
      tool) [ -z "$tool" ] && tool="$v" ;;
      cwd) [ -z "$cwd" ] && cwd="$v" ;;
      command) [ -z "$cmd" ] && cmd="$v" ;;
      cmdpart) parts+=("$v") ;;
      path) [ -n "$v" ] && raw_paths+=("$v") ;;
    esac
  done < <(extract_hook_json "$tmp_in")
  if [ -z "$cmd" ] && [ "${#parts[@]}" -gt 0 ]; then
    cmd="$(join_cmd_parts "${parts[@]}")"
  fi

  if [ -n "$cmd" ] && { is_shell_tool "$tool" || [ -z "$tool" ]; }; then
    local result tier reason
    result="$(classify_shell_command "$cmd")"
    tier="${result%%$'\t'*}"
    reason="${result#*$'\t'}"
    emit_pre_decision "$agent" "$tier" "$reason"
    return 0
  fi

  if [ "${#raw_paths[@]}" -gt 0 ] && { is_write_tool "$tool" || [ -z "$tool" ]; }; then
    local rp np wres wtier wreason best_tier="" best_reason=""
    for rp in "${raw_paths[@]}"; do
      np="$(normalize_path "$rp" "$cwd")"
      [ -n "$np" ] || continue
      wres="$(classify_write_path "$np" "$cwd" || true)"
      [ -n "$wres" ] || continue
      wtier="${wres%%$'\t'*}"
      wreason="${wres#*$'\t'}"
      if [ "$wtier" = "irreversible" ]; then
        best_tier="irreversible"
        best_reason="$wreason"
        break
      elif [ "$wtier" = "ship" ] && [ -z "$best_tier" ]; then
        best_tier="ship"
        best_reason="$wreason"
      fi
    done
    if [ -n "$best_tier" ]; then
      emit_pre_write_decision "$agent" "$best_tier" "$best_reason"
      return 0
    fi
  fi

  [ "$agent" = "agy" ] || printf '{}\n'
  return 0
}

read_int_file() {
  local f="$1" val="0"
  if [ -f "$f" ]; then
    IFS= read -r val < "$f" 2>/dev/null || val="0"
  fi
  case "$val" in
    ''|*[!0-9]*) val="0" ;;
  esac
  printf '%s' "$val"
}

run_cmd_post_tool_use() {
  local agent="agy"
  while [ $# -gt 0 ]; do
    case "$1" in
      --agent) agent="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  init_tmp_work
  local tmp_in="$TMP_WORK/ptu.in"
  cat > "$tmp_in" 2>/dev/null || true

  local session="" cwd="" tool="" err_val=""
  local raw_paths=()
  local k v
  while IFS=$'\t' read -r k v; do
    case "$k" in
      session) [ -z "$session" ] && session="$v" ;;
      cwd) [ -z "$cwd" ] && cwd="$v" ;;
      tool) [ -z "$tool" ] && tool="$v" ;;
      error) [ -z "$err_val" ] && err_val="$v" ;;
      path) [ -n "$v" ] && raw_paths+=("$v") ;;
    esac
  done < <(extract_hook_json "$tmp_in")

  local skey
  skey="$(state_key "$agent" "$session" "$cwd")"

  if is_shell_tool "$tool"; then
    mkdir -p "$STATE_ROOT" 2>/dev/null || true
    local streak_file="$STATE_ROOT/${skey}.failstreak"
    local nudged_file="$STATE_ROOT/${skey}.failnudged"
    if [ -n "$err_val" ] && [ "$err_val" != "null" ]; then
      local cur_streak
      cur_streak="$(read_int_file "$streak_file")"
      printf '%s\n' "$((cur_streak + 1))" > "$streak_file" 2>/dev/null || true
    else
      printf '0\n' > "$streak_file" 2>/dev/null || true
      rm -f "$nudged_file" 2>/dev/null || true
    fi
  fi

  # The desktop listener owns sync for hooks deployed from an app bundle.
  local hook_sync=true
  if [ -f "$SCRIPT_DIR/../../agent-sync-desktop-mode" ]; then hook_sync=false; fi
  local need_sync=0
  local touched_instruction=()
  local touched_skills=()
  local rp np sdir
  if [ "${#raw_paths[@]}" -gt 0 ]; then
    if is_write_tool "$tool" || ! is_shell_tool "$tool"; then
      mkdir -p "$STATE_ROOT" 2>/dev/null || true
      local edits_file="$STATE_ROOT/${skey}.edits"
      local cur_edits
      cur_edits="$(read_int_file "$edits_file")"
      printf '%s\n' "$((cur_edits + 1))" > "$edits_file" 2>/dev/null || true
    fi
    for rp in "${raw_paths[@]}"; do
      np="$(normalize_path "$rp" "$cwd")"
      [ -n "$np" ] || continue
      if [ "$hook_sync" = true ] && is_sync_trigger_path "$np"; then
        need_sync=1
      fi
      if is_always_loaded_instruction_file "$np" || is_modular_rule_file "$np"; then
        touched_instruction+=("$np")
      fi
      if is_skill_artifact_file "$np"; then
        sdir="$(skill_dir_from_path "$np")"
        [ -n "$sdir" ] && touched_skills+=("$sdir")
      fi
    done
  fi

  # Record touched instruction/rule/skill files so Stop knows exactly what changed this turn.
  if [ "${#touched_instruction[@]}" -gt 0 ]; then
    mkdir -p "$STATE_ROOT" 2>/dev/null || true
    local state_file="$STATE_ROOT/${skey}.list"
    for np in "${touched_instruction[@]}"; do
      printf '%s\n' "$np" >> "$state_file" 2>/dev/null || true
    done
  fi
  if [ "${#touched_skills[@]}" -gt 0 ]; then
    mkdir -p "$STATE_ROOT" 2>/dev/null || true
    local skill_state="$STATE_ROOT/${skey}.skills"
    for sdir in "${touched_skills[@]}"; do
      printf '%s\n' "$sdir" >> "$skill_state" 2>/dev/null || true
    done
  fi

  if [ "$need_sync" = "1" ] && [ "${AGENTS_HOOK_SYNC_RUNNING:-0}" != "1" ]; then
    local sync_cmd=""
    if [ -f "$TOOL_DIR/lib/sync.sh" ]; then
      sync_cmd="$TOOL_DIR/lib/sync.sh"
    elif [ -f "$AGENTS_DIR/scripts/sync-agent-links.sh" ]; then
      sync_cmd="$AGENTS_DIR/scripts/sync-agent-links.sh"
    fi
    if [ -n "$sync_cmd" ]; then
      AGENTS_HOOK_SYNC_RUNNING=1 "${BASH:-bash}" "$sync_cmd" \
        --triggered --agents-dir "$AGENTS_DIR" --home "$HOME" >/dev/null 2>&1 || true
    fi
  fi

  printf '{}\n'
  return 0
}

run_cmd_pre_invocation() {
  local agent="agy"
  while [ $# -gt 0 ]; do
    case "$1" in
      --agent) agent="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  if [ "${AGENTS_HOOK_DISABLE_NUDGE:-0}" = "1" ]; then
    printf '{}\n'
    return 0
  fi

  init_tmp_work
  local tmp_in="$TMP_WORK/preinv.in"
  cat > "$tmp_in" 2>/dev/null || true

  local session="" cwd="" inv_num="" k v
  while IFS=$'\t' read -r k v; do
    case "$k" in
      session) [ -z "$session" ] && session="$v" ;;
      cwd) [ -z "$cwd" ] && cwd="$v" ;;
      invocationNum) [ -z "$inv_num" ] && inv_num="$v" ;;
    esac
  done < <(extract_hook_json "$tmp_in")

  local skey
  skey="$(state_key "$agent" "$session" "$cwd")"

  local fail_thresh="${AGENTS_FAIL_NUDGE_THRESHOLD:-3}"
  local exp_thresh="${AGENTS_EXPLORE_NUDGE_STEP:-12}"
  case "$fail_thresh" in ''|*[!0-9]*) fail_thresh=3 ;; esac
  case "$exp_thresh" in ''|*[!0-9]*) exp_thresh=12 ;; esac

  local streak last_nudged edits nudge_msg=""
  streak="$(read_int_file "$STATE_ROOT/${skey}.failstreak")"
  last_nudged="$(read_int_file "$STATE_ROOT/${skey}.failnudged")"
  edits="$(read_int_file "$STATE_ROOT/${skey}.edits")"

  if [ "$streak" -ge "$fail_thresh" ]; then
    if [ "$last_nudged" -eq 0 ] || [ "$streak" -ge $((last_nudged + fail_thresh)) ]; then
      mkdir -p "$STATE_ROOT" 2>/dev/null || true
      printf '%s\n' "$streak" > "$STATE_ROOT/${skey}.failnudged" 2>/dev/null || true
      nudge_msg="Tool circuit-breaker (${streak} consecutive command failures): stop retrying the same command. Classify the root error per rules/tool-guidance.md (path/args, missing binary, timeout, or guard denial), switch strategy once, or diagnose with diagnosing-bugs / ask the user."
    fi
  fi

  case "$inv_num" in
    ''|*[!0-9]*) inv_num="" ;;
  esac
  if [ -n "$inv_num" ] && [ "$inv_num" -ge "$exp_thresh" ] && [ "$edits" -eq 0 ] && [ ! -f "$STATE_ROOT/${skey}.explorenudged" ]; then
    mkdir -p "$STATE_ROOT" 2>/dev/null || true
    : > "$STATE_ROOT/${skey}.explorenudged" 2>/dev/null || true
    local exp_msg="Checkpoint (step ${inv_num}, 0 file edits so far): if this is an implementation task, converge on concrete edits or outputs; if this is a pure read-only review/research task, ignore this reminder."
    if [ -n "$nudge_msg" ]; then
      nudge_msg="$(printf '%s\n\n%s' "$nudge_msg" "$exp_msg")"
    else
      nudge_msg="$exp_msg"
    fi
  fi

  if [ -n "$nudge_msg" ]; then
    local esc
    esc="$(printf '%s' "$nudge_msg" | json_escape)"
    printf '{"injectSteps":[{"systemMessage":{"systemMessage":"%s"}}],"terminationBehavior":""}\n' "$esc"
    return 0
  fi

  printf '{}\n'
  return 0
}

run_cmd_session_start() {
  local agent="agy"
  while [ $# -gt 0 ]; do
    case "$1" in
      --agent) agent="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  init_tmp_work
  local tmp_in="$TMP_WORK/sstart.in"
  cat > "$tmp_in" 2>/dev/null || true

  local cwd="" k v
  local workspaces=()
  while IFS=$'\t' read -r k v; do
    case "$k" in
      cwd) [ -z "$cwd" ] && cwd="$v" ;;
      workspace) [ -n "$v" ] && workspaces+=("$v") ;;
    esac
  done < <(extract_hook_json "$tmp_in")

  local check_dirs=()
  [ -n "$cwd" ] && check_dirs+=("$cwd")
  if [ "${#workspaces[@]}" -gt 0 ]; then
    local ws
    for ws in "${workspaces[@]}"; do
      check_dirs+=("$ws")
    done
  fi

  local ptrs="" seen_dirs="" d norm_d cand
  for d in "${check_dirs[@]}"; do
    norm_d="$(normalize_path "$d")"
    [ -d "$norm_d" ] || continue
    case "$seen_dirs" in *"|$norm_d|"*) continue ;; esac
    seen_dirs="${seen_dirs}|${norm_d}|"
    for cand in "$norm_d/.agents/memory/INDEX.md" "$norm_d/.agents/EXPERIENCE.md"; do
      if [ -s "$cand" ]; then
        ptrs="${ptrs}${ptrs:+$'\n'}- Project memory index: ${cand}"
      fi
    done
  done

  local global_idx="$AGENTS_DIR/experience/INDEX.md"
  if [ -f "$global_idx" ]; then
    if awk '
      /^[[:space:]]*\|/ {
        if ($0 ~ /^[[:space:]]*\|[[:space:]]*ID[[:space:]]*\|/ || $0 ~ /^[[:space:]]*\|[-:[:space:]|]+\|[[:space:]]*$/) next
        found = 1; exit 0
      }
      END { exit(found ? 0 : 1) }
    ' "$global_idx"; then
      ptrs="${ptrs}${ptrs:+$'\n'}- Global experience index: ${global_idx}"
    fi
  fi

  if [ -n "$ptrs" ]; then
    local msg esc
    msg="$(printf 'Relevant experience/memory indexes detected (read on demand if matching task):\n%s' "$ptrs")"
    esc="$(printf '%s' "$msg" | json_escape)"
    printf '{"injectSteps":[{"systemMessage":{"systemMessage":"%s"}}]}\n' "$esc"
    return 0
  fi

  printf '{}\n'
  return 0
}

run_cmd_stop() {
  local agent="agy"
  while [ $# -gt 0 ]; do
    case "$1" in
      --agent) agent="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  init_tmp_work
  local tmp_in="$TMP_WORK/stop.in"
  local tmp_cands="$TMP_WORK/stop.cands"
  local tmp_skills="$TMP_WORK/stop.skills"
  local tmp_err="$TMP_WORK/stop.err"
  : > "$tmp_cands"
  : > "$tmp_skills"
  : > "$tmp_err"
  cat > "$tmp_in" 2>/dev/null || true

  local session="" cwd="" cont_active="" stop_active="" term_reason="" status="" loop_count=""
  local workspaces=()
  local k v
  while IFS=$'\t' read -r k v; do
    case "$k" in
      session) [ -z "$session" ] && session="$v" ;;
      cwd) [ -z "$cwd" ] && cwd="$v" ;;
      workspace) [ -n "$v" ] && workspaces+=("$v") ;;
      continuationActive) cont_active="$v" ;;
      stop_hook_active) stop_active="$v" ;;
      terminationReason) term_reason="$v" ;;
      status) status="$v" ;;
      loop_count) loop_count="$v" ;;
    esac
  done < <(extract_hook_json "$tmp_in")

  # Anti-infinite-loop and abnormal-termination guards (per harness protocol).
  case "$agent" in
    agy)
      if [ "$cont_active" = "true" ]; then
        emit_stop_allow "$agent"
        return 0
      fi
      if [ -n "$term_reason" ] && [ "$term_reason" != "NO_TOOL_CALL" ]; then
        emit_stop_allow "$agent"
        return 0
      fi
      ;;
    claude|codex)
      if [ "$stop_active" = "true" ]; then
        emit_stop_allow "$agent"
        return 0
      fi
      ;;
    cursor)
      case "$loop_count" in
        ''|0) ;;
        *[!0-9]*) ;;
        *)
          if [ "$loop_count" -gt 0 ]; then
            emit_stop_allow "$agent"
            return 0
          fi
          ;;
      esac
      if [ -n "$status" ] && [ "$status" != "completed" ]; then
        emit_stop_allow "$agent"
        return 0
      fi
      ;;
  esac

  # 1. Pull files recorded by PostToolUse for this session/cwd.
  local state_files=() skill_state_files=()
  if [ -n "$session" ]; then
    state_files+=("$STATE_ROOT/$(sanitize_key "${agent}_${session}").list")
    skill_state_files+=("$STATE_ROOT/$(sanitize_key "${agent}_${session}").skills")
  fi
  if [ -n "$cwd" ]; then
    state_files+=("$STATE_ROOT/$(sanitize_key "${agent}_cwd_${cwd}").list")
    skill_state_files+=("$STATE_ROOT/$(sanitize_key "${agent}_cwd_${cwd}").skills")
  fi
  local sf
  if [ "${#state_files[@]}" -gt 0 ]; then
    for sf in "${state_files[@]}"; do
      if [ -f "$sf" ]; then
        cat "$sf" >> "$tmp_cands"
        rm -f "$sf" 2>/dev/null || true
      fi
    done
  fi
  if [ "${#skill_state_files[@]}" -gt 0 ]; then
    for sf in "${skill_state_files[@]}"; do
      if [ -f "$sf" ]; then
        cat "$sf" >> "$tmp_skills"
        rm -f "$sf" 2>/dev/null || true
      fi
    done
  fi

  # 2. Scan active workspace(s) and global ~/.agent-config/ for recently modified dirty instruction/skill files.
  local scan_dirs=()
  [ -n "$cwd" ] && scan_dirs+=("$cwd")
  if [ "${#workspaces[@]}" -gt 0 ]; then
    local ws
    for ws in "${workspaces[@]}"; do
      scan_dirs+=("$ws")
    done
  fi
  scan_dirs+=("$AGENTS_DIR")

  local sd norm_sd seen_dirs="" rel f_sk sdir_sk
  local scanned=()
  for sd in "${scan_dirs[@]}"; do
    norm_sd="$(normalize_path "$sd")"
    [ -d "$norm_sd" ] || continue
    case "$seen_dirs" in
      *"|$norm_sd|"*) continue ;;
    esac
    seen_dirs="${seen_dirs}|${norm_sd}|"
    scanned+=("$norm_sd")
    collect_recent_dir_targets "$norm_sd" >> "$tmp_cands"
    if git -C "$norm_sd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      while IFS= read -r rel; do
        [ -n "$rel" ] || continue
        rel="${rel#???}"
        case "$rel" in *" -> "*) rel="${rel##* -> }" ;; esac
        rel="${rel#\"}"
        rel="${rel%\"}"
        f_sk="$(normalize_path "$norm_sd/$rel")"
        [ -f "$f_sk" ] || continue
        if is_skill_artifact_file "$f_sk" && is_recent_file "$f_sk"; then
          sdir_sk="$(skill_dir_from_path "$f_sk")"
          [ -n "$sdir_sk" ] && printf '%s\n' "$sdir_sk" >> "$tmp_skills"
        fi
      done < <(git -C "$norm_sd" status --porcelain --untracked-files=all 2>/dev/null || true)
    fi
  done

  # 3. Audit deduplicated candidates (instruction/rule files + edited skills/scripts).
  local f
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$f" ] || continue
    audit_file "$f" >> "$tmp_err" || true
  done < <(awk 'NF && !seen[$0]++' "$tmp_cands")

  while IFS= read -r sdir_sk; do
    [ -n "$sdir_sk" ] && [ -d "$sdir_sk" ] || continue
    audit_skill_dir "$sdir_sk" >> "$tmp_err" || true
  done < <(awk 'NF && !seen[$0]++' "$tmp_skills")

  # 4. Newly added test skip/focus markers in recently edited files (reported once per session).
  local skip_all="" skip_new=""
  if [ "${#scanned[@]}" -gt 0 ]; then
    skip_all="$(collect_recent_skip_findings "${scanned[@]}")"
  fi
  if [ -n "$skip_all" ]; then
    mkdir -p "$STATE_ROOT" 2>/dev/null || true
    local skip_state
    skip_state="$STATE_ROOT/$(state_key "$agent" "$session" "$cwd").skips"
    skip_new="$(printf '%s\n' "$skip_all" | awk -v sf="$skip_state" '
      function fp(s) { sub(/:[0-9]+: /, ": ", s); return s }
      BEGIN { while ((getline l < sf) > 0) seen[fp(l)] = 1 }
      NF && !seen[fp($0)]++
    ')"
    if [ -n "$skip_new" ]; then
      printf '%s\n' "$skip_new" >> "$skip_state" 2>/dev/null || true
    fi
  fi

  local reason=""
  if [ -s "$tmp_err" ]; then
    local details
    details="$(cat "$tmp_err")"
    reason="$(printf 'Instruction budget / schema check failed for edited agent rules:\n%s\n\nFollow the update-agents skill: keep always-loaded AGENTS.md/CLAUDE.md under %s lines, %s bytes (12 KB), and %s chars/line by moving details into modular rules/ or docs/ and linking them (and ensure rules/*.md have valid YAML frontmatter), then finish.' \
      "$details" "$MAX_LINES" "$MAX_BYTES" "$MAX_LINE_CHARS")"
  fi
  if [ -n "$skip_new" ]; then
    local skip_msg
    skip_msg="$(printf 'Newly added test skip/focus markers detected (AGENTS.md > Protected test expectations):\n%s\n\nRevert them unless the user explicitly approved; if approved, call out each one in your final reply. (Reported once per session.)' "$skip_new")"
    if [ -n "$reason" ]; then
      reason="$(printf '%s\n\n%s' "$reason" "$skip_msg")"
    else
      reason="$skip_msg"
    fi
  fi

  if [ -n "$reason" ]; then
    emit_stop_block "$agent" "$reason"
    return 0
  fi

  emit_stop_allow "$agent"
  return 0
}

# Run audit-skips on each distinct git repo among dirs ($@) and print findings
# ("<repo>/<path>:<line>: [cat] code") limited to recently modified files.
collect_recent_skip_findings() {
  local d top seen="" out line rel
  for d in "$@"; do
    top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || continue
    [ -n "$top" ] || continue
    top="$(realpath_dir "$top")"
    case "$seen" in
      *"|$top|"*) continue ;;
    esac
    seen="${seen}|${top}|"
    out="$(run_cmd_audit_skips "$top" 2>/dev/null)" || true
    while IFS= read -r line; do
      case "$line" in
        ''|"OK — "*) continue ;;
      esac
      rel="${line%%:*}"
      is_recent_file "$top/$rel" || continue
      printf '%s/%s\n' "$top" "$line"
    done <<EOF
$out
EOF
  done
}

# Validate local relative Markdown links in a file ($1). Prints broken link lines; returns 1 on failure.
audit_markdown_links() {
  local f="$1"
  [ -f "$f" ] || return 0
  local fdir
  fdir="$(dirname "$f")"
  local broken=0
  local lineno raw_target target resolved

  while IFS=$'\t' read -r lineno raw_target; do
    [ -n "$raw_target" ] || continue
    target="$raw_target"
    # Strip optional title and surrounding angle brackets.
    target="${target%%[[:space:]]*}"
    target="${target#<}"
    target="${target%>}"
    # Strip fragment (#...) and query (?...).
    target="${target%%#*}"
    target="${target%%\?*}"
    [ -n "$target" ] || continue

    # Ignore URLs, schemes, anchors, and template placeholders.
    case "$target" in
      *://*|"mailto:"*|"tel:"*|"javascript:"*|"#"*) continue ;;
      *"<"*|*">"*|*"*"*|*"{"*|*"}"*|*"\$"*) continue ;;
    esac

    case "$target" in
      "~/"*) resolved="$HOME/${target#~/}" ;;
      /*) resolved="$target" ;;
      *) resolved="${fdir%/}/$target" ;;
    esac

    if [ ! -e "$resolved" ]; then
      printf '%s:%s: broken local link target -> %s\n' "$f" "$lineno" "$raw_target"
      broken=1
    fi
  done < <(awk '
    BEGIN { in_fence = 0 }
    {
      line = $0
      sub(/\r$/, "", line)
      if (line ~ /^[[:space:]]*(```|~~~)/) {
        in_fence = !in_fence
        next
      }
      if (in_fence) next
      # Strip inline code spans (`...`) so code examples do not false-positive.
      gsub(/`[^`]*`/, "", line)
      rest = line
      while (match(rest, /\[[^][]*\]\([^()]*\)/)) {
        seg = substr(rest, RSTART, RLENGTH)
        rest = substr(rest, RSTART + RLENGTH)
        p = index(seg, "](")
        if (p > 0) {
          tgt = substr(seg, p + 2, length(seg) - p - 2)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", tgt)
          if (tgt != "") {
            printf "%d\t%s\n", NR, tgt
          }
        }
      }
    }
  ' "$f")

  return "$broken"
}

run_cmd_check_links() {
  local targets=()
  if [ $# -eq 0 ]; then
    targets+=(".")
  else
    targets=("$@")
  fi

  init_tmp_work
  local tmp_list="$TMP_WORK/links.list"
  : > "$tmp_list"

  local t norm
  for t in "${targets[@]}"; do
    if [ -d "$t" ]; then
      collect_dir_targets_cli "$t" >> "$tmp_list"
      [ -f "$t/README.md" ] && printf '%s\n' "$(normalize_path "$t/README.md")" >> "$tmp_list"
      local sf
      for sf in "$t"/*/SKILL.md "$t/skills"/*/SKILL.md "$t/.agents/skills"/*/SKILL.md; do
        [ -f "$sf" ] && printf '%s\n' "$(normalize_path "$sf")" >> "$tmp_list"
      done
    elif [ -f "$t" ]; then
      norm="$(normalize_path "$t")"
      printf '%s\n' "$norm" >> "$tmp_list"
    else
      printf 'WARN: path not found: %s\n' "$t" >&2
    fi
  done

  local checked=0 failed=0 f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    checked=$((checked + 1))
    if ! audit_markdown_links "$f"; then
      failed=$((failed + 1))
    fi
  done < <(awk 'NF && !seen[$0]++' "$tmp_list")

  if [ "$failed" -gt 0 ]; then
    return 1
  fi
  printf 'OK — %d markdown file(s) passed local link checks.\n' "$checked"
  return 0
}

# Scan added lines in git diff for newly introduced test skip/focus/xfail markers.
run_cmd_audit_skips() {
  local repo="."
  local mode="worktree"
  local base_ref=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --staged|--cached)
        mode="staged"
        shift
        ;;
      --base)
        if [ $# -lt 2 ] || [ -z "${2:-}" ]; then
          printf 'ERROR: --base requires a git ref\n' >&2
          return 1
        fi
        mode="base"
        base_ref="$2"
        shift 2
        ;;
      -h|--help)
        usage
        return 0
        ;;
      *)
        repo="$1"
        shift
        ;;
    esac
  done

  if ! git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    printf 'ERROR: not a git repository: %s\n' "$repo" >&2
    return 1
  fi

  init_tmp_work
  local tmp_diff="$TMP_WORK/skips.diff"
  case "$mode" in
    staged)
      git -C "$repo" diff --cached -U0 --no-color > "$tmp_diff"
      ;;
    base)
      git -C "$repo" diff -U0 --no-color "${base_ref}...HEAD" > "$tmp_diff"
      ;;
    worktree)
      {
        git -C "$repo" diff -U0 --no-color
        git -C "$repo" diff --cached -U0 --no-color
        # Include brand-new untracked source/test files (capped) so new .only/.skip files are caught.
        local uf
        git -C "$repo" ls-files --others --exclude-standard 2>/dev/null | head -n 200 | while IFS= read -r uf; do
          case "$uf" in
            *.js|*.jsx|*.ts|*.tsx|*.mjs|*.cjs|*.vue|*.svelte|*.py|*.rs|*.go|*.java|*.kt|*.kts|*.groovy|*.swift|*.cs|*.bats)
              git -C "$repo" diff --no-index -U0 --no-color -- /dev/null "$uf" 2>/dev/null || true
              ;;
          esac
        done || true
      } > "$tmp_diff"
      ;;
  esac

  local findings
  findings="$(awk '
    function ext_of(p,    n, parts) {
      n = split(p, parts, ".")
      if (n < 2) return ""
      return tolower("." parts[n])
    }
    function is_test_path(p,    lp) {
      lp = tolower(p)
      if (lp ~ /(^|\/)(test|tests|__tests__|spec|specs|e2e|cypress)\//) return 1
      if (lp ~ /(\.test\.|\.spec\.|_test\.|test_[^\/]+\.py|_spec\.rb|test\.java|tests\.java|test\.kt|tests\.cs)/) return 1
      return 0
    }
    function is_comment_line(e, s) {
      if (e == ".py" || e == ".rb" || e == ".bats" || e == ".sh") {
        return (s ~ /^[[:space:]]*#/)
      }
      return (s ~ /^[[:space:]]*(\/\/|\/\*|\*)/)
    }
    /^\+\+\+ b\// {
      cur_file = substr($0, 7)
      cur_ext = ext_of(cur_file)
      cur_is_test = is_test_path(cur_file)
      cur_line = 0
      next
    }
    /^\+\+\+ \/dev\/null/ {
      cur_file = ""
      next
    }
    /^@@ / {
      hunk = $0
      sub(/^.*\+/, "", hunk)
      sub(/[^0-9].*$/, "", hunk)
      cur_line = hunk + 0
      next
    }
    /^\+/ && !/^\+\+\+/ {
      if (cur_file == "") next
      code = substr($0, 2)
      ln = cur_line
      cur_line++
      if (is_comment_line(cur_ext, code)) next

      cat = ""
      if (cur_ext == ".js" || cur_ext == ".jsx" || cur_ext == ".ts" || cur_ext == ".tsx" || cur_ext == ".mjs" || cur_ext == ".cjs" || cur_ext == ".vue" || cur_ext == ".svelte") {
        if (code ~ /(^|[^A-Za-z0-9_$.])(describe|it|test|context|suite|test\.describe)\.skip[[:space:]]*\(/ || code ~ /(^|[^A-Za-z0-9_$.])(describe|it|test)\.skipIf[[:space:]]*\(/ || code ~ /(^|[^A-Za-z0-9_$.])test\.fixme[[:space:]]*\(/) {
          cat = "skip"
        } else if (cur_is_test && code ~ /(^|[^A-Za-z0-9_$.])(xdescribe|xit|xtest|xcontext)[[:space:]]*\(/) {
          cat = "skip"
        } else if (code ~ /(^|[^A-Za-z0-9_$.])(describe|it|test|context|suite|test\.describe)\.only[[:space:]]*\(/) {
          cat = "focus"
        } else if (cur_is_test && code ~ /(^|[^A-Za-z0-9_$.])(fdescribe|fit)[[:space:]]*\(/) {
          cat = "focus"
        }
      } else if (cur_ext == ".py") {
        if (code ~ /@(pytest\.mark\.(skip|skipif)|unittest\.(skip|skipIf|skipUnless))([^A-Za-z0-9_]|$)/ || code ~ /(^|[^A-Za-z0-9_$.])pytest\.skip[[:space:]]*\(/ || code ~ /\.skipTest[[:space:]]*\(/ || code ~ /raise[[:space:]]+(unittest\.)?SkipTest([^A-Za-z0-9_]|$)/) {
          cat = "skip"
        } else if (code ~ /@(pytest\.mark\.xfail|unittest\.expectedFailure)([^A-Za-z0-9_]|$)/ || code ~ /(^|[^A-Za-z0-9_$.])pytest\.xfail[[:space:]]*\(/) {
          cat = "expected-failure"
        }
      } else if (cur_ext == ".rs") {
        if (code ~ /#[[:space:]]*\[[[:space:]]*ignore([[:space:]]*[\]=])/) {
          cat = "skip"
        }
      } else if (cur_ext == ".go") {
        if (code ~ /(^|[^A-Za-z0-9_$.])[tbf]\.(Skip|Skipf|SkipNow)[[:space:]]*\(/) {
          cat = "skip"
        }
      } else if (cur_ext == ".java" || cur_ext == ".kt" || cur_ext == ".kts" || cur_ext == ".groovy") {
        if (cur_is_test && (code ~ /@(Disabled[A-Za-z0-9_]*|Ignore)([^A-Za-z0-9_]|$)/ || code ~ /@Test[[:space:]]*\([^)]*enabled[[:space:]]*=[[:space:]]*false/)) {
          cat = "skip"
        }
      } else if (cur_ext == ".swift") {
        if (code ~ /(^|[^A-Za-z0-9_$.])(XCTSkip|XCTSkipIf|XCTSkipUnless)[[:space:]]*\(/) {
          cat = "skip"
        }
      } else if (cur_ext == ".cs") {
        if (code ~ /\[[[:space:]]*Ignore([^A-Za-z0-9_]|$)/ || code ~ /\[[[:space:]]*(Fact|Theory)[[:space:]]*\([^)]*Skip[[:space:]]*=/ || code ~ /Assert\.(Ignore|Inconclusive)[[:space:]]*\(/) {
          cat = "skip"
        }
      } else if (cur_ext == ".bats") {
        if (code ~ /^[[:space:]]*skip([^A-Za-z0-9_]|$)/) {
          cat = "skip"
        }
      }

      if (cat != "") {
        trim = code
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", trim)
        printf "%s:%d: [%s] %s\n", cur_file, ln, cat, trim
      }
      next
    }
    /^ / {
      cur_line++
    }
  ' "$tmp_diff")"

  if [ -n "$findings" ]; then
    printf '%s\n' "$findings"
    return 1
  fi
  printf 'OK — no newly added test skip/focus markers found (%s).\n' "$mode"
  return 0
}

main() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --agents-dir)
        [ $# -ge 2 ] && [ -n "${2:-}" ] || { printf 'ERROR: --agents-dir requires a directory\n' >&2; exit 1; }
        AGENTS_DIR="$2"
        export AGENTS_DIR
        shift 2
        ;;
      --agents-dir=*)
        AGENTS_DIR="${1#*=}"
        [ -n "$AGENTS_DIR" ] || { printf 'ERROR: --agents-dir requires a directory\n' >&2; exit 1; }
        export AGENTS_DIR
        shift
        ;;
      *)
        break
        ;;
    esac
  done
  local subcmd="${1:-}"
  case "$subcmd" in
    check)
      shift
      run_cmd_check "$@"
      ;;
    check-skills)
      shift
      run_cmd_check_skills "$@"
      ;;
    check-links)
      shift
      run_cmd_check_links "$@"
      ;;
    audit-skips)
      shift
      run_cmd_audit_skips "$@"
      ;;
    pre-tool-use)
      shift
      run_cmd_pre_tool_use "$@"
      ;;
    classify)
      shift
      classify_shell_command "${1:-}"
      ;;
    post-tool-use)
      shift
      run_cmd_post_tool_use "$@"
      ;;
    pre-invocation)
      shift
      run_cmd_pre_invocation "$@"
      ;;
    session-start)
      shift
      run_cmd_session_start "$@"
      ;;
    stop)
      shift
      run_cmd_stop "$@"
      ;;
    -h|--help|"")
      usage
      [ -n "$subcmd" ]
      ;;
    *)
      printf 'ERROR: unknown subcommand: %s\n' "$subcmd" >&2
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"
