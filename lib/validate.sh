#!/bin/bash
# Manual instruction, skill, Markdown, diff and shell command validators.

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
TMP_WORK=""

init_tmp_work() {
  if [ -z "$TMP_WORK" ]; then
    TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/agent-sync-validate.XXXXXX")"
    trap 'rm -rf "${TMP_WORK:-}"' EXIT
  fi
}

is_windows_shell() {
  case "$(uname -s 2>/dev/null || true)" in
    MINGW*|MSYS*|CYGWIN*) return 0 ;;
    *) return 1 ;;
  esac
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

is_always_loaded_instruction_file() {
  local base norm_p real_agents
  base="$(basename "$1")"
  case "$base" in
    AGENTS.md|CLAUDE.md|GEMINI.md) return 0 ;;
  esac
  local norm_p real_agents parent_dir grand_dir
  norm_p="$(normalize_path "$1")"
  case "$norm_p" in
    */.generated/AGENTS.consolidated.md) return 0 ;;
  esac
  real_agents="$(realpath_dir "$AGENTS_DIR")"
  case "$norm_p" in
    "$real_agents/global/instructions.md"|"$real_agents/global/claude/instructions.md") return 0 ;;
    */.agent-config/global/instructions.md|*/.agent-config/global/claude/instructions.md) return 0 ;;
  esac
  case "$norm_p" in
    */global/instructions.md) return 0 ;;
    */global/claude/instructions.md)
      parent_dir="$(dirname "$norm_p")"
      grand_dir="$(dirname "$parent_dir")"
      [ -f "$grand_dir/global/instructions.md" ] && return 0
      ;;
  esac
  return 1
}

is_modular_rule_file() {
  local f="$1"
  local base dir real_agents parent_dir
  base="$(basename "$f")"
  dir="$(dirname "$f")"
  case "$base" in
    README.md|.*|*.bak-*|*.conflict-*) return 1 ;;
    *.md) ;;
    *) return 1 ;;
  esac
  real_agents="$(realpath_dir "$AGENTS_DIR")"
  # Canonical <profile>/rules/*.md or workspace .agents/rules/*.md (not rendered ~/.claude/rules/*.md).
  case "$dir" in
    "$real_agents/rules"|*/.agent-config/rules|*/.agents/rules|*/.agent/rules|*/_agents/rules|*/_agent/rules) return 0 ;;
  esac
  parent_dir="$(dirname "$dir")"
  if [ "$(basename "$dir")" = "rules" ] && [ -f "$parent_dir/global/instructions.md" ]; then
    return 0
  fi
  return 1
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
      in_desc = 0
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
        if (in_desc && ln ~ /^[[:space:]]+[^[:space:]]/) {
          desc = (desc == "" ? st : desc " " st)
          continue
        }
        in_list = 0
        in_desc = 0
        colon = index(ln, ":")
        if (colon == 0) continue
        key = trim(substr(ln, 1, colon - 1))
        val = trim(substr(ln, colon + 1))
        if (key == "trigger") trig = unquote(val)
        else if (key == "description") {
          if (val == ">" || val == ">-" || val == ">+" || val == "|" || val == "|-" || val == "|+") in_desc = 1
          else desc = unquote(val)
        }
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
          if (val == ">" || val == ">-" || val == ">+" || val == "|" || val == "|-" || val == "|+") in_desc = 1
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

usage() {
  cat <<'EOF'
Usage: agent-sync <check|check-skills|check-links|audit-skips|classify> [args...]

Commands:
  check [path ...]                     Validate 3D instruction budgets, rule schemas, and skills.
  check-skills [path ...]              Validate skill frontmatter and helper scripts.
  check-links [path ...]               Validate local relative Markdown links.
  audit-skips [--staged|--base <ref>] [repo]
                                       Scan git diffs for newly added test skip/focus markers.
  classify "<shell command>"           Heuristically classify a shell command string.
EOF
}

run_cmd_check_skills() {
  local targets=()
  for a in "$@"; do
    case "$a" in
      -h|--help) usage; return 0 ;;
    esac
  done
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

run_cmd_check() {
  local targets=()
  for a in "$@"; do
    case "$a" in
      -h|--help) usage; return 0 ;;
    esac
  done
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
      # Budget the rendered document. Relative links are checked at their sources.
      if [ -f "$t/.generated/AGENTS.consolidated.md" ]; then
        normalize_path "$t/.generated/AGENTS.consolidated.md" >> "$tmp_list"
      fi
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
    BEGIN { in_fence = 0; in_comment = 0 }
    {
      line = $0
      sub(/\r$/, "", line)
      if (!in_comment && line ~ /^[[:space:]]*(```|~~~)/) {
        in_fence = !in_fence
        next
      }
      if (in_fence) next
      # Strip HTML comments (<!-- ... -->), including multi-line comments.
      cleaned = ""
      work = line
      while (length(work) > 0) {
        if (in_comment) {
          c_end = index(work, "-->")
          if (c_end == 0) {
            work = ""
          } else {
            work = substr(work, c_end + 3)
            in_comment = 0
          }
        } else {
          # Scan left-to-right for the earlier of inline backtick span or <!--
          # so neither `<!--` nor backticks inside comments corrupt state.
          c_start = index(work, "<!--")
          bt_start = index(work, "`")
          if (bt_start > 0 && (c_start == 0 || bt_start < c_start)) {
            cleaned = cleaned substr(work, 1, bt_start - 1)
            after_bt = substr(work, bt_start + 1)
            bt_end = index(after_bt, "`")
            if (bt_end > 0) {
              work = substr(after_bt, bt_end + 1)
            } else {
              cleaned = cleaned "`" after_bt
              work = ""
            }
          } else if (c_start == 0) {
            cleaned = cleaned work
            work = ""
          } else {
            cleaned = cleaned substr(work, 1, c_start - 1)
            work = substr(work, c_start + 4)
            in_comment = 1
          }
        }
      }
      line = cleaned
      if (line == "") next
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

collect_md_files_for_links() {
  local dir="$1" f b
  [ -d "$dir" ] || return 0
  for f in "$dir"/*.md; do
    [ -f "$f" ] || continue
    b="$(basename "$f")"
    case "$b" in .*|*.bak-*|*.conflict-*) continue ;; esac
    printf '%s\n' "$(normalize_path "$f")"
  done
}

run_cmd_check_links() {
  local targets=()
  for a in "$@"; do
    case "$a" in
      -h|--help) usage; return 0 ;;
    esac
  done
  if [ $# -eq 0 ]; then
    targets+=(".")
  else
    targets=("$@")
  fi

  init_tmp_work
  local tmp_list="$TMP_WORK/links.list"
  : > "$tmp_list"

  local t norm tb
  for t in "${targets[@]}"; do
    if [ -d "$t" ]; then
      collect_dir_targets_cli "$t" >> "$tmp_list"
      [ -f "$t/README.md" ] && printf '%s\n' "$(normalize_path "$t/README.md")" >> "$tmp_list"
      tb="$(basename "$(normalize_path "$t")")"
      case "$tb" in
        experience)
          collect_md_files_for_links "$t" >> "$tmp_list"
          collect_md_files_for_links "$t/entries" >> "$tmp_list"
          ;;
        agents|rules)
          collect_md_files_for_links "$t" >> "$tmp_list"
          ;;
        skills)
          collect_md_files_for_links "$t" >> "$tmp_list"
          ;;
      esac
      if [ -f "$t/global/instructions.md" ]; then
        collect_md_files_for_links "$t/rules" >> "$tmp_list"
        collect_md_files_for_links "$t/agents" >> "$tmp_list"
        collect_md_files_for_links "$t/experience" >> "$tmp_list"
        collect_md_files_for_links "$t/experience/entries" >> "$tmp_list"
        collect_md_files_for_links "$t/skills" >> "$tmp_list"
      fi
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
    classify)
      shift
      case "${1:-}" in
        -h|--help) usage; return 0 ;;
      esac
      classify_shell_command "${1:-}"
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
