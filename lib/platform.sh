#!/bin/bash
# Shared OS detection and cross-platform link helpers (macOS, Linux, Windows Git Bash).
# Sourced by agent-sync CLI libraries (lib/sync.sh, lib/init.sh, etc.).

IS_WINDOWS=false
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)
    IS_WINDOWS=true
    # Force Git Bash `ln -s` to create real NTFS symlinks (or fail fast instead of
    # silently deep-copying files/directories when Developer Mode is off).
    export MSYS="winsymlinks:nativestrict"
    ;;
esac

timestamp() {
  date +%Y%m%d%H%M%S
}

# MiniMax Code reads user data from the newer override, the legacy override,
# or the default location under the selected home.
resolve_mcode_data_dir() {
  local primary="${MINIMAX_DATA_DIR:-}" legacy="${MAVIS_DATA_DIR:-}" d
  primary="${primary#"${primary%%[![:space:]]*}"}"
  primary="${primary%"${primary##*[![:space:]]}"}"
  legacy="${legacy#"${legacy%%[![:space:]]*}"}"
  legacy="${legacy%"${legacy##*[![:space:]]}"}"
  d="${primary:-${legacy:-$1/.minimax}}"
  if [ -d "$d" ]; then
    d="$(cd -P "$d" 2>/dev/null && pwd || printf '%s' "$d")"
  else
    case "$d" in /*|[A-Za-z]:*) ;; *) d="$(pwd -P)/$d" ;; esac
  fi
  printf '%s' "$d"
}

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum < "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 < "$1" | awk '{print $1}'
  else
    openssl dgst -sha256 < "$1" | awk '{print $NF}'
  fi
}

_WIN_SYMLINKS_SUPPORTED=""

can_try_symlink() {
  [ "${AGENTS_FORCE_NO_SYMLINK:-0}" != "1" ] || return 1
  if [ "$IS_WINDOWS" = true ] && [ "$_WIN_SYMLINKS_SUPPORTED" = "0" ]; then
    return 1
  fi
  return 0
}

# Return 0 if $1 is a symbolic link or a Windows NTFS directory junction.
# On Git Bash / MSYS2, `[ -L ]` natively detects both NTFS symlinks and valid/dangling
# junctions (without spawning cmd.exe or false-positiving on OneDrive cloud reparse points).
is_link_or_junction() {
  local p="${1%/}"
  [ -L "$p" ]
}

# Safely remove a symlink or NTFS directory junction without traversing into a target dir.
remove_link() {
  local p="${1%/}"
  if [ -L "$p" ]; then
    rm "$p" 2>/dev/null && return 0
  fi
  if [ "$IS_WINDOWS" = true ] && [ -d "$p" ] && command -v cygpath >/dev/null 2>&1; then
    local win_p
    win_p="$(cygpath -w "$p")"
    MSYS2_ARG_CONV_EXCL="*" cmd.exe /c rmdir "$win_p" >/dev/null 2>&1 || rm -f "$p"
  else
    rm -f "$p"
  fi
}

# Check whether $2 already points to file $1 (via symlink or NTFS/POSIX hardlink).
is_same_file_link() {
  local src="$1"
  local dst="$2"
  if [ -L "$dst" ]; then
    if can_try_symlink; then
      [ "$(readlink "$dst" 2>/dev/null || true)" = "$src" ] && return 0
      if [ -e "$src" ] && [ -e "$dst" ] && [ "$dst" -ef "$src" ]; then
        return 0
      fi
    fi
    return 1
  fi
  if [ "$IS_WINDOWS" = true ] && [ -f "$src" ] && [ -f "$dst" ] && [ "$dst" -ef "$src" ]; then
    return 0
  fi
  return 1
}

# Check whether directory $2 already resolves to canonical directory $1 (symlink or junction).
is_same_dir_link() {
  local src="${1%/}"
  local dst="${2%/}"
  is_link_or_junction "$dst" || return 1
  if [ "$(readlink "$dst" 2>/dev/null || true)" = "$src" ]; then
    return 0
  fi
  if [ -d "$src" ] && [ -d "$dst" ]; then
    local real_src real_dst
    real_src="$(cd -P "$src" 2>/dev/null && pwd || true)"
    real_dst="$(cd -P "$dst" 2>/dev/null && pwd || true)"
    [ -n "$real_src" ] && [ "$real_src" = "$real_dst" ] && return 0
  fi
  return 1
}

# Recognized headers of files managed by agent-sync (avoids spurious .bak-* on Windows hardlink/copy fallback).
is_known_managed_instruction_file() {
  local f="$1"
  [ -f "$f" ] || return 1
  grep -Fq "# AGENTS.md — Shared Global Instructions" "$f" 2>/dev/null && return 0
  grep -Fq "# CLAUDE.md — Claude Code Global Instructions" "$f" 2>/dev/null && return 0
  grep -Fq "## Consolidated Modular Rules (Auto-Generated)" "$f" 2>/dev/null && return 0
  return 1
}

# Create or update a file link ($1 -> $2).
# Prefers native symlink; on Windows without Developer Mode falls back to NTFS hardlink (then copy).
safe_file_link() {
  local src="$1"
  local dst="$2"
  local ts="${3:-$(timestamp)}"
  local parent="${dst%/*}"
  if [ -n "$parent" ] && [ "$parent" != "$dst" ] && [ ! -d "$parent" ]; then
    mkdir -p "$parent"
  fi

  if is_same_file_link "$src" "$dst"; then
    return 0
  fi

  if [ -L "$dst" ]; then
    remove_link "$dst"
  elif [ -e "$dst" ]; then
    if [ "$IS_WINDOWS" = true ] && { cmp -s "$src" "$dst" 2>/dev/null || is_known_managed_instruction_file "$dst"; }; then
      rm -f "$dst"
    else
      local bak="${dst}.bak-${ts}"
      mv "$dst" "$bak"
      echo "backed up existing path: $dst -> $bak"
    fi
  fi

  if can_try_symlink; then
    if ln -sfn "$src" "$dst" 2>/dev/null; then
      [ "$IS_WINDOWS" = true ] && _WIN_SYMLINKS_SUPPORTED=1
      return 0
    fi
    [ "$IS_WINDOWS" = true ] && _WIN_SYMLINKS_SUPPORTED=0
  fi

  if [ "$IS_WINDOWS" = true ]; then
    if ln -f "$src" "$dst" 2>/dev/null; then
      return 0
    fi
    if command -v cygpath >/dev/null 2>&1; then
      local win_dst win_src
      win_dst="$(cygpath -w "$dst")"
      win_src="$(cygpath -w "$src")"
      if MSYS2_ARG_CONV_EXCL="*" cmd.exe /c mklink /H "$win_dst" "$win_src" >/dev/null 2>&1; then
        return 0
      fi
    fi
    cp -f "$src" "$dst"
    return 0
  fi

  ln -sfn "$src" "$dst"
}

# Create or update a directory link ($1 -> $2).
# Prefers native symlink; on Windows without Developer Mode falls back to NTFS junction (`mklink /J`).
safe_dir_link() {
  local src="${1%/}"
  local dst="${2%/}"
  local ts="${3:-$(timestamp)}"
  local parent="${dst%/*}"
  if [ -n "$parent" ] && [ "$parent" != "$dst" ] && [ ! -d "$parent" ]; then
    mkdir -p "$parent"
  fi

  if is_same_dir_link "$src" "$dst"; then
    return 0
  fi

  if is_link_or_junction "$dst"; then
    remove_link "$dst"
  elif [ -e "$dst" ]; then
    local bak="${dst}.bak-${ts}"
    mv "$dst" "$bak"
    echo "backed up existing path: $dst -> $bak"
  fi

  if can_try_symlink; then
    if ln -sfn "$src" "$dst" 2>/dev/null; then
      [ "$IS_WINDOWS" = true ] && _WIN_SYMLINKS_SUPPORTED=1
      return 0
    fi
    [ "$IS_WINDOWS" = true ] && _WIN_SYMLINKS_SUPPORTED=0
  fi

  if [ "$IS_WINDOWS" = true ] && command -v cygpath >/dev/null 2>&1; then
    local win_dst win_src
    win_dst="$(cygpath -w "$dst")"
    win_src="$(cygpath -w "$src")"
    MSYS2_ARG_CONV_EXCL="*" cmd.exe /c mklink /J "$win_dst" "$win_src" >/dev/null
    return 0
  fi

  ln -sfn "$src" "$dst"
}

# Human-readable link target description (safe under `set -euo pipefail` even for hardlinks/copies).
describe_file_link() {
  local dst="$1"
  shift
  if [ -L "$dst" ]; then
    readlink "$dst"
    return 0
  fi
  local cand
  for cand in "$@"; do
    if [ -e "$cand" ] && [ -e "$dst" ] && [ "$dst" -ef "$cand" ]; then
      printf '%s (hardlink)\n' "$cand"
      return 0
    fi
  done
  if [ -e "$dst" ]; then
    printf '(copied file)\n'
  else
    printf '(missing)\n'
  fi
}
