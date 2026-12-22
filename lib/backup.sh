#!/bin/bash
# Minimal, safe backup helper for ~/.agent-config/ to the user's own git origin.
# No hardcoded remotes, no OS scheduler installation, no AI auto-merge, no force push.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL_DIR="${AGENT_SYNC_TOOL_DIR:-$(cd -P "$SCRIPT_DIR/.." && pwd)}"

TARGET_HOME="$HOME"
AGENTS_DIR=""
COMMIT_MSG=""
AUTO_YES=false
DRY_RUN=false
NO_SYNC=false
NO_VERIFY=false

usage() {
  cat <<'EOF'
Usage: agent-sync backup [OPTIONS]

Optionally sync, validate, commit, and push ~/.agent-config/ to your own git origin.

Options:
  -m, --message <msg>   Commit message (default: chore(agent-config): backup YYYY-MM-DD HH:MM)
  -y, --yes             Skip interactive confirmation prompt
  -n, --dry-run         Show pending changes and unpushed commits without modifying git
      --no-sync         Skip running `agent-sync sync` before backing up
      --no-verify       Skip `check` / `check-skills` / `check-links` before backing up
      --agents-dir <dir>  Config directory (default: <home>/.agent-config)
      --home <dir>      Target home directory (default: $HOME)
  -h, --help            Show this help message and exit
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -m|--message)
      [ -n "${2:-}" ] || { echo "ERROR: $1 requires a commit message" >&2; exit 1; }
      COMMIT_MSG="$2"; shift 2 ;;
    --message=*)
      COMMIT_MSG="${1#*=}"
      [ -n "$COMMIT_MSG" ] || { echo "ERROR: --message requires a commit message" >&2; exit 1; }
      shift ;;
    -y|--yes) AUTO_YES=true; shift ;;
    -n|--dry-run) DRY_RUN=true; shift ;;
    --no-sync) NO_SYNC=true; shift ;;
    --no-verify) NO_VERIFY=true; shift ;;
    --agents-dir) AGENTS_DIR="${2:-}"; shift 2 ;;
    --home) TARGET_HOME="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
done

mkdir -p "$TARGET_HOME"
TARGET_HOME="$(cd -P "$TARGET_HOME" && pwd)"
[ -n "$AGENTS_DIR" ] || AGENTS_DIR="$TARGET_HOME/.agent-config"
if [ ! -d "$AGENTS_DIR" ]; then
  echo "ERROR: config directory not found: $AGENTS_DIR (run 'agent-sync init' first)" >&2
  exit 1
fi
AGENTS_DIR="$(cd -P "$AGENTS_DIR" && pwd)"

if [ ! -e "$AGENTS_DIR/.git" ]; then
  cat >&2 <<EOF
ERROR: $AGENTS_DIR is not a git repository.
To enable private backup, run:
  git -C "$AGENTS_DIR" init -b main
  git -C "$AGENTS_DIR" remote add origin <your-private-repo-url>
EOF
  exit 1
fi
GIT_DIR_RAW="$(git -C "$AGENTS_DIR" rev-parse --git-dir 2>/dev/null || true)"
if [ -z "$GIT_DIR_RAW" ]; then
  cat >&2 <<EOF
ERROR: $AGENTS_DIR is not a git repository.
To enable private backup, run:
  git -C "$AGENTS_DIR" init -b main
  git -C "$AGENTS_DIR" remote add origin <your-private-repo-url>
EOF
  exit 1
fi
case "$GIT_DIR_RAW" in
  /*|[A-Za-z]:/*|[A-Za-z]:\\*) GIT_DIR_PATH="$GIT_DIR_RAW" ;;
  *) GIT_DIR_PATH="$AGENTS_DIR/$GIT_DIR_RAW" ;;
esac

if ! git -C "$AGENTS_DIR" remote get-url origin >/dev/null 2>&1; then
  cat >&2 <<EOF
ERROR: no 'origin' git remote configured in $AGENTS_DIR.
Bind your own private repository first (never push personal configs to a public template):
  git -C "$AGENTS_DIR" remote add origin <your-private-repo-url>
EOF
  exit 1
fi

check_no_git_conflicts() {
  local unmerged=""
  unmerged="$(git -C "$AGENTS_DIR" ls-files -u 2>/dev/null || true)"
  if [ -n "$unmerged" ] ||
     [ -e "$GIT_DIR_PATH/MERGE_HEAD" ] ||
     [ -e "$GIT_DIR_PATH/CHERRY_PICK_HEAD" ] ||
     [ -e "$GIT_DIR_PATH/REVERT_HEAD" ] ||
     [ -d "$GIT_DIR_PATH/rebase-merge" ] ||
     [ -d "$GIT_DIR_PATH/rebase-apply" ]; then
    echo "ERROR: unresolved git conflict or in-progress merge/rebase in $AGENTS_DIR; resolve conflicts before backing up." >&2
    exit 1
  fi
}

check_no_git_conflicts

if [ "$DRY_RUN" = false ] && [ "${AGENT_SYNC_LOCK_HELD:-0}" != "1" ]; then
  # shellcheck source=sync-lock.sh
  . "$SCRIPT_DIR/sync-lock.sh"
  cleanup_backup_lock() {
    release_sync_lock
  }
  trap cleanup_backup_lock EXIT
  trap 'trap - EXIT; cleanup_backup_lock; trap - INT; exit 130' INT
  trap 'trap - EXIT; cleanup_backup_lock; trap - TERM; exit 143' TERM
  trap 'trap - EXIT; cleanup_backup_lock; trap - HUP; exit 129' HUP
  acquire_sync_lock || {
    echo "ERROR: Could not acquire the sync lock: $LOCK_DIR. Retry after the current operation." >&2
    exit 1
  }
fi

if [ "$DRY_RUN" = false ] && [ "$NO_SYNC" = false ]; then
  AGENT_SYNC_LOCK_HELD=1 "${BASH:-bash}" "$TOOL_DIR/lib/sync.sh" --agents-dir "$AGENTS_DIR" --home "$TARGET_HOME" -q
fi

validate_before_backup() {
  local report rc
  report="$("${BASH:-bash}" "$TOOL_DIR/lib/validate.sh" "$@" 2>&1)" || {
    rc=$?
    printf 'ERROR: pre-backup validation failed (%s)\n%s\n' "$1" "$report" >&2
    exit "$rc"
  }
}

if [ "$NO_VERIFY" = false ]; then
  validate_before_backup check "$AGENTS_DIR"
  if [ -d "$AGENTS_DIR/skills" ]; then
    validate_before_backup check-skills "$AGENTS_DIR/skills"
  fi
  link_targets=()
  for p in "$AGENTS_DIR/global/instructions.md" "$AGENTS_DIR/global/claude/instructions.md" \
    "$AGENTS_DIR/README.md" "$AGENTS_DIR/rules" "$AGENTS_DIR/skills" "$AGENTS_DIR/experience" "$AGENTS_DIR/agents"; do
    [ -e "$p" ] && link_targets+=("$p")
  done
  if [ "${#link_targets[@]}" -gt 0 ]; then
    validate_before_backup check-links "${link_targets[@]}"
  fi
fi

BRANCH="$(git -C "$AGENTS_DIR" symbolic-ref --short HEAD 2>/dev/null || true)"
[ -n "$BRANCH" ] || { echo "ERROR: detached HEAD in $AGENTS_DIR; checkout a branch first." >&2; exit 1; }

STATUS="$(git -C "$AGENTS_DIR" status --short)"
UNPUSHED=""
BEHIND_COMMITS=""
if git -C "$AGENTS_DIR" rev-parse --verify "refs/remotes/origin/$BRANCH" >/dev/null 2>&1; then
  UNPUSHED="$(git -C "$AGENTS_DIR" log --oneline "origin/$BRANCH..HEAD" 2>/dev/null || true)"
  BEHIND_COMMITS="$(git -C "$AGENTS_DIR" log --oneline "HEAD..origin/$BRANCH" 2>/dev/null || true)"
elif git -C "$AGENTS_DIR" rev-parse --verify HEAD >/dev/null 2>&1; then
  UNPUSHED="$(git -C "$AGENTS_DIR" log --oneline -n 20 HEAD 2>/dev/null || true)"
fi

if [ -z "$STATUS" ] && [ -z "$UNPUSHED" ]; then
  if [ -n "$BEHIND_COMMITS" ]; then
    behind_cnt="$(printf '%s\n' "$BEHIND_COMMITS" | wc -l | tr -d '[:space:]')"
    cat >&2 <<EOF
ERROR: local $BRANCH is behind origin/$BRANCH by $behind_cnt commit(s) (ahead=0).
Resolve manually before pushing (never force-pushed automatically):
  git -C "$AGENTS_DIR" pull --rebase origin "$BRANCH"
EOF
    exit 1
  fi
  echo "OK — $AGENTS_DIR ($BRANCH) is clean and up to date with origin/$BRANCH."
  exit 0
fi

echo "=== Pending Backup ($AGENTS_DIR on $BRANCH) ==="
[ -n "$STATUS" ] && { echo "-- Uncommitted changes:"; printf '%s\n' "$STATUS"; }
[ -n "$UNPUSHED" ] && { echo "-- Unpushed commits:"; printf '%s\n' "$UNPUSHED"; }

if [ "$DRY_RUN" = true ]; then
  echo "Dry run complete — no changes committed or pushed."
  exit 0
fi

if [ "$AUTO_YES" != true ]; then
  if [ ! -t 0 ]; then
    echo "ERROR: non-interactive stdin without -y/--yes; aborting backup." >&2
    exit 1
  fi
  printf 'Commit and push to origin/%s? [y/N] ' "$BRANCH"
  read -r ans
  case "$ans" in
    y|Y|yes|YES) ;;
    *) echo "Aborted."; exit 1 ;;
  esac
fi

check_no_git_conflicts
if [ -n "$STATUS" ]; then
  [ -n "$COMMIT_MSG" ] || COMMIT_MSG="chore(agent-config): backup $(date '+%Y-%m-%d %H:%M')"
  git -C "$AGENTS_DIR" add -A
  git -C "$AGENTS_DIR" commit -q -m "$COMMIT_MSG"
fi

if git -C "$AGENTS_DIR" fetch --quiet origin "$BRANCH" 2>/dev/null &&
   git -C "$AGENTS_DIR" rev-parse --verify "refs/remotes/origin/$BRANCH" >/dev/null 2>&1; then
  read -r ahead behind < <(git -C "$AGENTS_DIR" rev-list --left-right --count "HEAD...origin/$BRANCH")
  if [ "${behind:-0}" -gt 0 ]; then
    cat >&2 <<EOF
ERROR: local $BRANCH is behind origin/$BRANCH by $behind commit(s) (ahead=$ahead).
Resolve manually before pushing (never force-pushed automatically):
  git -C "$AGENTS_DIR" pull --rebase origin "$BRANCH"
EOF
    exit 1
  fi
fi

if git -C "$AGENTS_DIR" rev-parse --abbrev-ref --symbolic-full-name '@{u}' >/dev/null 2>&1; then
  git -C "$AGENTS_DIR" push origin "$BRANCH"
else
  git -C "$AGENTS_DIR" push -u origin "$BRANCH"
fi

echo "OK — backed up $(git -C "$AGENTS_DIR" rev-parse --short HEAD) to origin/$BRANCH."
