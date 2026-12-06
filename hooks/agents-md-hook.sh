#!/bin/bash
# Legacy settings and installed skills may still reference this script by path.
set -eu
case "${1:-}" in
  --agents-dir) export AGENTS_DIR="${2:?missing directory}"; shift 2 ;;
  --agents-dir=*) export AGENTS_DIR="${1#*=}"; shift ;;
esac
case "${1:-}" in
  pre-tool-use|post-tool-use|pre-invocation|session-start|stop)
    printf '{}\n'
    ;;
  *)
    dir="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    exec bash "$dir/lib/validate.sh" "$@"
    ;;
esac
