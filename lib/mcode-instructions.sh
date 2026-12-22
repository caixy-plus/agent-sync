#!/bin/bash
# Publish MCode's global instructions while preserving saves from its editor.

mcode_deployed_instruction_snapshot() {
  local marker="$1/.agent-sync-AGENTS.sha256" snapshot
  [ -f "$marker" ] && [ ! -L "$marker" ] || return 1
  IFS= read -r snapshot < "$marker" || return 1
  [ -n "$snapshot" ] || return 1
  printf '%s' "$snapshot"
}

mcode_instruction_snapshot() {
  local identity hash
  identity="$(stat -c '%d:%i' "$1" 2>/dev/null)" ||
    identity="$(stat -f '%d:%i' "$1" 2>/dev/null)" || return 1
  hash="$(sha256_file "$1")" || return 1
  printf '%s %s' "$identity" "$hash"
}

# Unlike mv -n on some hosts, link creation fails atomically on an existing
# entry. Use a no-replace same-volume move on Windows without hardlinks.
publish_mcode_instruction() {
  local candidate="$1" data_dir="$2" target="$2/AGENTS.md"
  if ln -P "$candidate" "$data_dir/" 2>/dev/null; then return 0; fi
  [ ! -e "$target" ] && [ ! -L "$target" ] || return 1
  if [ -L "$candidate" ]; then
    ln -sn "$(readlink "$candidate")" "$target"
  elif [ "$IS_WINDOWS" = true ] && [ -f "$candidate" ]; then
    local win_candidate win_target
    win_candidate="$(cygpath -w "$candidate")" || return 1
    win_target="$(cygpath -w "$target")" || return 1
    AGENT_SYNC_MCODE_FROM="$win_candidate" AGENT_SYNC_MCODE_TO="$win_target" \
      powershell.exe -NoProfile -NonInteractive -Command \
        '$ErrorActionPreference = "Stop"; [System.IO.File]::Move($env:AGENT_SYNC_MCODE_FROM, $env:AGENT_SYNC_MCODE_TO)'
  else
    return 1
  fi
}

sync_mcode_instructions() (
  local source="$1" data_dir="$2" ts="$3"
  local target="$data_dir/AGENTS.md" fingerprint="$data_dir/.agent-sync-AGENTS.sha256"
  local old_link="" old_snapshot="" deployed_snapshot=""

  if [ -L "$target" ]; then
    if is_same_file_link "$source" "$target"; then return 0; fi
    old_link="$(readlink "$target")" || return 0
  elif [ -e "$target" ]; then
    if [ "$IS_WINDOWS" = true ] && [ -f "$target" ]; then
      deployed_snapshot="$(mcode_deployed_instruction_snapshot "$data_dir" || true)"
      old_snapshot="$(mcode_instruction_snapshot "$target")"
      # Recognize an earlier managed Windows hardlink/copy by identity and content.
      # MCode's own editor replaces the file, so leave differing content in use.
      if [ "$target" -ef "$source" ]; then
        if [ "$deployed_snapshot" != "$old_snapshot" ]; then
          local stamp
          stamp="$(mktemp "$data_dir/.agent-sync-AGENTS.XXXXXX")"
          printf '%s\n' "$old_snapshot" > "$stamp"
          mv -f "$stamp" "$fingerprint"
        fi
        return 0
      fi
      if [ "$old_snapshot" != "$deployed_snapshot" ]; then old_snapshot=""; fi
      if [ -n "$old_snapshot" ] && cmp -s "$source" "$target"; then return 0; fi
    fi
    if [ -z "$old_snapshot" ]; then
      if ! [ -f "$target" ] || ! cmp -s "$source" "$target"; then
        log_warn "MiniMax Code local instructions left untouched: $target. Review or merge them, then move the local file aside before syncing."
      fi
      return 0
    fi
  fi

  mkdir -p "$data_dir"
  local stage previous=""
  stage="$(mktemp -d "$data_dir/.agent-sync-instructions.XXXXXX")"
  # Restore an entry displaced by a concurrent MCode save or failed deployment.
  # If another save has already filled the path, keep the displaced entry here.
  cleanup_mcode_stage() {
    if [ -n "$previous" ] && { [ -e "$previous" ] || [ -L "$previous" ]; }; then
      if publish_mcode_instruction "$previous" "$data_dir"; then rm -f "$previous"; fi
      if [ -e "$previous" ] || [ -L "$previous" ]; then
        log_warn "MiniMax Code previous instructions preserved at: $previous"
      fi
    fi
    rm -f "$stage/AGENTS.md" "$stage/fingerprint"
    rmdir "$stage/previous" "$stage" 2>/dev/null || true
  }
  trap cleanup_mcode_stage EXIT
  trap 'trap - EXIT; cleanup_mcode_stage; trap - INT; exit 130' INT
  trap 'trap - EXIT; cleanup_mcode_stage; trap - TERM; exit 143' TERM
  trap 'trap - EXIT; cleanup_mcode_stage; trap - HUP; exit 129' HUP

  safe_file_link "$source" "$stage/AGENTS.md" "$ts"
  if [ ! -L "$stage/AGENTS.md" ]; then
    mcode_instruction_snapshot "$stage/AGENTS.md" > "$stage/fingerprint"
    printf '\n' >> "$stage/fingerprint"
  fi
  if [ -n "$old_link$old_snapshot" ]; then
    mkdir "$stage/previous"
    previous="$stage/previous/AGENTS.md"
    mv "$target" "$stage/previous/" || return 1
    if [ -n "$old_link" ]; then
      [ -L "$previous" ] && [ "$(readlink "$previous")" = "$old_link" ] || return 0
    else
      [ -f "$previous" ] && [ ! -L "$previous" ] &&
        [ "$(mcode_instruction_snapshot "$previous")" = "$old_snapshot" ] || return 0
    fi
  fi

  # A native save can happen at any time. Publish only into an absent slot.
  if ! publish_mcode_instruction "$stage/AGENTS.md" "$data_dir"; then
    if [ -e "$target" ] || [ -L "$target" ]; then
      log_warn "MiniMax Code instructions changed during sync and were left untouched: $target"
      return 0
    fi
    log_warn "Could not link MiniMax Code instructions: $target"
    return 1
  fi
  if [ -n "$previous" ]; then rm -f "$previous"; fi
  if [ -f "$stage/fingerprint" ]; then
    mv -f "$stage/fingerprint" "$fingerprint"
  elif [ -f "$fingerprint" ] && [ ! -L "$fingerprint" ]; then
    rm -f "$fingerprint"
  fi
)
