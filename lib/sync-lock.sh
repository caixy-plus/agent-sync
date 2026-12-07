#!/bin/bash
# Shared with the desktop's SyncLock. The lock directory must remain empty.

LOCK_DIR="$AGENTS_DIR/.generated/sync.lock"
LOCK_HELD=false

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

release_sync_lock() {
  if [ "$LOCK_HELD" = true ]; then
    rmdir "$LOCK_DIR" 2>/dev/null || true
    LOCK_HELD=false
  fi
}
