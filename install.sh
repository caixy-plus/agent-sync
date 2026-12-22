#!/bin/bash
# Cross-platform installer for agent-sync (macOS, Linux, Windows Git Bash / WSL2).
# Installs the tool engine into ~/.local/share/agent-sync and links ~/.local/bin/agent-sync.
# Does NOT touch ~/.agent-config/ — run `agent-sync init` afterward to scaffold user config.
set -euo pipefail

PREFIX="${AGENT_SYNC_HOME:-$HOME/.local/share/agent-sync}"
BIN_DIR="${AGENT_SYNC_BIN_DIR:-$HOME/.local/bin}"
FROM_LOCAL=""
REPO_URL=""

usage() {
  cat <<'EOF'
Usage: install.sh [OPTIONS]

Install the agent-sync CLI engine (without modifying ~/.agent-config/).

Options:
  --from-local <path>  Copy/link from a local agent-sync clone (default: auto-detect script dir)
  --repo <url>         Git repository URL to clone/pull into install prefix
  --prefix <dir>       Install engine directory (default: ~/.local/share/agent-sync)
  --bin-dir <dir>      Directory for `agent-sync` symlink (default: ~/.local/bin)
  -h, --help           Show this help message and exit
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --from-local) FROM_LOCAL="${2:-}"; shift 2 ;;
    --repo) REPO_URL="${2:-}"; shift 2 ;;
    --prefix) PREFIX="${2:-}"; shift 2 ;;
    --bin-dir) BIN_DIR="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -z "$FROM_LOCAL" ] && [ -z "$REPO_URL" ] && [ -f "$SCRIPT_DIR/bin/agent-sync" ]; then
  FROM_LOCAL="$SCRIPT_DIR"
fi

mkdir -p "$(dirname "$PREFIX")" "$BIN_DIR"

if [ -n "$FROM_LOCAL" ]; then
  FROM_LOCAL="$(cd -P "$FROM_LOCAL" && pwd)"
  [ -f "$FROM_LOCAL/bin/agent-sync" ] || { echo "ERROR: invalid local source (missing bin/agent-sync): $FROM_LOCAL" >&2; exit 1; }
  PREFIX_REAL=""
  if [ -d "$PREFIX" ]; then
    PREFIX_REAL="$(cd -P "$PREFIX" && pwd)"
  fi
  if [ -n "$PREFIX_REAL" ] && [ "$FROM_LOCAL" = "$PREFIX_REAL" ]; then
    PREFIX="$PREFIX_REAL"
  else
    if [ -n "$PREFIX_REAL" ]; then
      case "$FROM_LOCAL" in
        "$PREFIX_REAL"/*)
          echo "ERROR: --prefix cannot be a parent directory of source $FROM_LOCAL" >&2
          exit 1
          ;;
      esac
    fi
    rm -rf "$PREFIX"
    mkdir -p "$PREFIX"
    for item in bin lib hooks templates docs LICENSE THIRD_PARTY_NOTICES.md README.md README.zh-CN.md; do
      [ -e "$FROM_LOCAL/$item" ] && cp -R "$FROM_LOCAL/$item" "$PREFIX/"
    done
  fi
elif [ -n "$REPO_URL" ]; then
  command -v git >/dev/null 2>&1 || { echo "ERROR: git is required for --repo install" >&2; exit 1; }
  if [ -d "$PREFIX/.git" ]; then
    git -C "$PREFIX" pull --ff-only
  else
    rm -rf "$PREFIX"
    git clone --depth 1 "$REPO_URL" "$PREFIX"
  fi
else
  echo "ERROR: run install.sh from an agent-sync checkout or pass --from-local / --repo <url>." >&2
  exit 1
fi

chmod +x "$PREFIX/bin/agent-sync" "$PREFIX/lib/"*.sh 2>/dev/null || true
PREFIX="$(cd -P "$PREFIX" && pwd)"
MSYS="winsymlinks:nativestrict" ln -sfn "$PREFIX/bin/agent-sync" "$BIN_DIR/agent-sync" 2>/dev/null || true
if [ ! -L "$BIN_DIR/agent-sync" ]; then
  rm -f "$BIN_DIR/agent-sync"
  esc_prefix="$(printf '%s' "$PREFIX" | sed 's/[\\"$`]/\\&/g')"
  cat > "$BIN_DIR/agent-sync" <<EOF
#!/bin/bash
exec "$esc_prefix/bin/agent-sync" "\$@"
EOF
  chmod +x "$BIN_DIR/agent-sync"
fi

echo "OK — installed agent-sync into $PREFIX"
echo "  CLI: $BIN_DIR/agent-sync -> $PREFIX/bin/agent-sync"
case ":${PATH:-}:" in
  *":$BIN_DIR:"*) ;;
  *)
    echo ""
    echo "Add $BIN_DIR to your PATH (e.g. ~/.zshrc or ~/.bashrc):"
    echo "  export PATH=\"$BIN_DIR:\$PATH\""
    ;;
esac
echo ""
echo "Next: run 'agent-sync init' (or 'agent-sync init --template minimal') then 'agent-sync sync'."
