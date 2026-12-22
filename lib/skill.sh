#!/bin/bash
# Remove a shared skill with a recoverable backup.
set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=platform.sh
. "$SCRIPT_DIR/platform.sh"

usage() {
  cat <<'EOF'
Usage: agent-sync skill remove <name> [--agents-dir <dir>] [--home <dir>]

Move a shared skill to a backup beside the profile and print its path.
Syncing afterward removes the shared skill from every agent it was synced to.
The default profile is <home>/.agent-config. For names starting with '-',
use '--' before the name. Run 'agent-sync sync' to reconcile managed links.
EOF
}

fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
require_real_dir() {
  [ -d "$1" ] && ! is_link_or_junction "$1" || fail "Expected a real directory: $1"
}

case "${1:-help}" in
  remove) shift ;;
  help|-h|--help) usage; exit 0 ;;
  *) fail "Unknown skill command: $1. See 'agent-sync skill --help'." ;;
esac

AGENTS_DIR=""
target_home="$HOME"
name=""
while [ $# -gt 0 ]; do
  case "$1" in
    --agents-dir|--home)
      [ -n "${2:-}" ] || fail "$1 requires a directory."
      if [ "$1" = --agents-dir ]; then AGENTS_DIR="$2"; else target_home="$2"; fi
      shift 2
      ;;
    -h|--help) usage; exit 0 ;;
    --)
      shift
      [ -z "$name" ] && [ "$#" -eq 1 ] || fail "Specify one skill name."
      name="$1"
      break
      ;;
    -*) fail "Unknown argument: $1" ;;
    *)
      [ -z "$name" ] || fail "Specify one skill name."
      name="$1"
      shift
      ;;
  esac
done
case "$name" in
  ''|.*|*/*|*\\*|*:*|*.bak-*|*.conflict-*|*$'\n'*|*$'\r'*) fail "Specify the directory name of one shared skill." ;;
esac

AGENTS_DIR="${AGENTS_DIR:-$target_home/.agent-config}"
[ -f "$AGENTS_DIR/global/instructions.md" ] || fail "Profile is missing global/instructions.md: $AGENTS_DIR"
AGENTS_DIR="$(cd -P -- "$AGENTS_DIR" >/dev/null && pwd)"
skills_dir="$AGENTS_DIR/skills"
if [ -e "$AGENTS_DIR/.generated" ] || is_link_or_junction "$AGENTS_DIR/.generated"; then
  require_real_dir "$AGENTS_DIR/.generated"
fi

# shellcheck source=sync-lock.sh
. "$SCRIPT_DIR/sync-lock.sh"
trap release_sync_lock EXIT
trap 'trap - EXIT; release_sync_lock; trap - INT; exit 130' INT
trap 'trap - EXIT; release_sync_lock; trap - TERM; exit 143' TERM
trap 'trap - EXIT; release_sync_lock; trap - HUP; exit 129' HUP
acquire_sync_lock || fail "Could not acquire the sync lock: $LOCK_DIR. Retry after the current operation."
require_real_dir "$skills_dir"

# Match the actual directory entry to avoid aliases on case-insensitive filesystems.
skill=""
for entry in "$skills_dir"/*; do
  if [ "${entry##*/}" = "$name" ]; then
    skill="$entry"
    break
  fi
done
[ -n "$skill" ] && [ -f "$skill/SKILL.md" ] || fail "Shared skill not found: $name"
require_real_dir "$skill"

# Keep archived skills outside the profile so a Git or ZIP backup does not include them.
backup_root="$(dirname "$AGENTS_DIR")/.agent-sync-skill-backups"
(umask 077; mkdir -p "$backup_root")
require_real_dir "$backup_root"
backup="$(mktemp -d "$backup_root/skill.XXXXXX")"
mv "$skill" "$backup/"
backup_path="$backup/$name"
if [ "$IS_WINDOWS" = true ] && command -v cygpath >/dev/null 2>&1; then
  backup_path="$(cygpath -am "$backup_path")" || backup_path="$backup/$name"
fi
printf 'Removed skill: %s\nBackup: %s\n' "$name" "$backup_path"
