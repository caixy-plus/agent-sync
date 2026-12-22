#!/bin/bash
# Initialize a user's ~/.agent-config/ directory from a starter template.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL_DIR="${AGENT_SYNC_TOOL_DIR:-$(cd -P "$SCRIPT_DIR/.." && pwd)}"

TEMPLATE="standard"
TARGET_HOME="$HOME"
AGENTS_DIR=""
INIT_GIT=false
FORCE=false

usage() {
  cat <<'EOF'
Usage: agent-sync init [OPTIONS]

Initialize ~/.agent-config/ from a starter template (non-destructive by default).

Options:
  --template <minimal|standard>  Starter template to copy (default: standard)
  --agents-dir <dir>             Target config directory (default: <home>/.agent-config)
  --home <dir>                   Target home directory (default: $HOME)
  --git                          Initialize a local git repo (main branch) if missing
  --force                        Overwrite existing files in target directory
  -h, --help                     Show this help message and exit
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --template) TEMPLATE="${2:-}"; shift 2 ;;
    --template=*) TEMPLATE="${1#*=}"; shift ;;
    --agents-dir) AGENTS_DIR="${2:-}"; shift 2 ;;
    --home) TARGET_HOME="${2:-}"; shift 2 ;;
    --git) INIT_GIT=true; shift ;;
    --force) FORCE=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
done

case "$TEMPLATE" in
  minimal|standard) ;;
  *) echo "ERROR: invalid --template '$TEMPLATE' (expected minimal or standard)" >&2; exit 1 ;;
esac

TPL_DIR="$TOOL_DIR/templates/$TEMPLATE"
if [ ! -d "$TPL_DIR" ]; then
  echo "ERROR: template directory not found: $TPL_DIR" >&2
  exit 1
fi

mkdir -p "$TARGET_HOME"
TARGET_HOME="$(cd -P "$TARGET_HOME" && pwd)"
if [ -z "$AGENTS_DIR" ]; then
  AGENTS_DIR="$TARGET_HOME/.agent-config"
fi
mkdir -p "$AGENTS_DIR"
AGENTS_DIR="$(cd -P "$AGENTS_DIR" && pwd)"

created=0
skipped=0

# Copy template files non-destructively (preserving permissions, handling dotfiles).
while IFS= read -r src_file; do
  [ -n "$src_file" ] || continue
  rel="${src_file#"$TPL_DIR"/}"
  dst_file="$AGENTS_DIR/$rel"
  # Refuse to traverse symlinked destination directories inside AGENTS_DIR.
  rel_dir="$(dirname "$rel")"
  symlink_parent=false
  if [ "$rel_dir" != "." ]; then
    check_dir="$AGENTS_DIR"
    rem="$rel_dir/"
    while [ -n "$rem" ]; do
      seg="${rem%%/*}"
      rem="${rem#*/}"
      [ -n "$seg" ] || continue
      check_dir="$check_dir/$seg"
      if [ -L "$check_dir" ]; then
        symlink_parent=true
        break
      fi
    done
  fi
  if [ "$symlink_parent" = true ]; then
    echo "WARN: skipped symlinked destination directory under $AGENTS_DIR: $rel_dir" >&2
    skipped=$((skipped + 1))
    continue
  fi
  mkdir -p "$(dirname "$dst_file")"
  if { [ -e "$dst_file" ] || [ -L "$dst_file" ]; } && [ "$FORCE" != true ]; then
    skipped=$((skipped + 1))
    continue
  fi
  if [ "$FORCE" = true ] && [ -L "$dst_file" ]; then
    rm -f "$dst_file"
  fi
  cp -p "$src_file" "$dst_file"
  created=$((created + 1))
done < <(find "$TPL_DIR" \( -type f -o -type l \) | sort)

if [ "$INIT_GIT" = true ] && [ ! -d "$AGENTS_DIR/.git" ]; then
  if command -v git >/dev/null 2>&1; then
    git -C "$AGENTS_DIR" init -q -b main 2>/dev/null || git -C "$AGENTS_DIR" init -q
    echo "Initialized empty git repository in $AGENTS_DIR (no remote configured)."
  else
    echo "WARN: git not found; skipped --git initialization." >&2
  fi
fi

printf 'OK — initialized %s (template: %s; %d file(s) written, %d existing skipped).\n' \
  "$AGENTS_DIR" "$TEMPLATE" "$created" "$skipped"
cat <<EOF

Next steps:
  1. Sync to your coding agents:
     agent-sync sync --verbose --agents-dir "$AGENTS_DIR" --home "$TARGET_HOME"
  2. Verify health:
     agent-sync doctor --agents-dir "$AGENTS_DIR" --home "$TARGET_HOME"
  3. (Optional) Back up to your own private git repo:
     git -C "$AGENTS_DIR" init -b main && git -C "$AGENTS_DIR" remote add origin <your-private-repo-url>
EOF
