#!/bin/bash
# Exercise recoverable removal through an installed or source CLI.
set -euo pipefail

CLI="${1:-$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/agent-sync}"
trial="$(mktemp -d "${TMPDIR:-/tmp}/agent-sync-skills.XXXXXX")"
trap 'rm -rf "$trial"' EXIT
export HOME="$trial/home" AGENTS_NO_NOTIFY=1 AGENTS_NO_SCHEDULE_LOAD=1
unset AGENTS_DIR MINIMAX_DATA_DIR MAVIS_DATA_DIR
mkdir -p "$HOME"
profile="$trial/custom profile"
# Older profiles can contain names that a newer skill creator would reject.
name="legacy--skill"
skill="$profile/skills/$name"
native="$HOME/.claude/skills/$name"
bash "$CLI" init --template minimal --agents-dir "$profile" >/dev/null
mkdir -p "$skill/references" "$native"
printf '%s\n' --- "name: $name" 'description: Use when testing skill removal.' --- 'Shared skill' > "$skill/SKILL.md"
printf 'Reference\n' > "$skill/references/context.md"
printf 'Agent-local copy\n' > "$native/SKILL.md"
bash "$CLI" sync --agents-dir "$profile" >/dev/null
cmp "$skill/SKILL.md" "$HOME/.agents/skills/$name/SKILL.md"

remove_skill() { bash "$CLI" skill remove "$1" --agents-dir "$profile"; }
expect_failure() {
  if "$@" >"$trial/failure.log" 2>&1; then
    printf 'FAIL: expected command to fail: %s\n' "$*" >&2
    exit 1
  fi
}

cp "$skill/SKILL.md" "$trial/original.md"
mkdir "$profile/.generated/sync.lock"
expect_failure remove_skill "$name"
grep -Fq 'sync lock' "$trial/failure.log"
cmp "$trial/original.md" "$skill/SKILL.md"
rmdir "$profile/.generated/sync.lock"
expect_failure remove_skill '../global'
cmp "$trial/original.md" "$skill/SKILL.md"

removal="$(remove_skill "$name")"
[ ! -e "$skill" ]
backup="$(printf '%s\n' "$removal" | sed -n 's/^Backup: //p')"
case "$backup" in "$profile"/*) exit 1 ;; esac
cmp "$trial/original.md" "$backup/SKILL.md"
grep -Fxq 'Reference' "$backup/references/context.md"
bash "$CLI" sync --agents-dir "$profile" >/dev/null
[ ! -L "$HOME/.agents/skills/$name" ]
grep -Fxq 'Agent-local copy' "$native/SKILL.md"

mv "$backup" "$profile/skills/"
bash "$CLI" sync --agents-dir "$profile" >/dev/null
cmp "$trial/original.md" "$HOME/.agents/skills/$name/SKILL.md"
printf 'PASS: skill removal is scoped to the shared profile, reversible and synchronized\n'
