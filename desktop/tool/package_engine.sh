#!/bin/bash
# Copy the checkout's engine and starter templates into a native build's resource directory.
set -euo pipefail

resource_dir="${1:?expected native resources directory}"
# Visual Studio can start Git Bash with Windows System32 ahead of Git's tools.
export PATH="/usr/bin:$PATH"
repo_dir="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
mkdir -p "$resource_dir"
resource_dir="$(cd -P "$resource_dir" && pwd)"
stage="$(mktemp -d "$resource_dir/.agent-sync.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

cd "$repo_dir"
export COPYFILE_DISABLE=1
git ls-files -z -- bin lib hooks templates LICENSE THIRD_PARTY_NOTICES.md |
  tar -cf - --null -T - | tar -xf - -C "$stage"
test -f "$stage/bin/agent-sync"
chmod 755 "$stage"
rm -rf "$resource_dir/agent-sync"
mv "$stage" "$resource_dir/agent-sync"
# Keep the mode beside the engine so the packaged engine remains byte-identical
# to the checkout and standalone CLI installs retain their hook behavior.
touch "$resource_dir/agent-sync-desktop-mode"
