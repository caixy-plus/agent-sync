#!/bin/bash
# Run the normal sync and doctor commands in an isolated home.
set -euo pipefail
cli="${1:-$(cd -P "$(dirname "$0")/.." && pwd)/bin/agent-sync}"
trial="$(mktemp -d "${TMPDIR:-/tmp}/budget-tests.XXXXXX")"
trap 'rm -rf "$trial"' EXIT
export HOME="$trial/home" AGENTS_NO_NOTIFY=1 AGENTS_NO_SCHEDULE_LOAD=1
unset AGENTS_DIR MINIMAX_DATA_DIR MAVIS_DATA_DIR
mkdir -p "$HOME"
profile="$HOME/.agent-config"
bash "$cli" init --template minimal >/dev/null
printf 'See [extra notes](notes.md)\n' >> "$profile/global/instructions.md"
printf 'Extra notes\n' > "$profile/global/notes.md"
rule="$profile/rules/schema-migrations.md"
{
  printf '%s\n' --- 'trigger: glob' 'description: Check migration safety' 'paths:'
  for i in 1 2 3 4 5 6 7 8 9; do
    printf '  - "**/schema-%s/**/*.sql"\n' "$i"
  done
  printf '%s\n' --- 'Inspect migrations.'
} > "$rule"
bash "$cli" sync >/dev/null
generated="$profile/.generated/AGENTS.consolidated.md"
grep -Fq 'schema-migrations.md' "$generated"
grep -Fq 'Check migration safety' "$generated"
grep -Fq '**/schema-9/**/*.sql' "$generated"
bash "$cli" check "$HOME/.codex/AGENTS.md"
bash "$cli" check-links "$profile"
bash "$cli" doctor >/dev/null
# Each source is valid individually but always-on text crosses the aggregate cap.
{
  printf '%s\n' --- 'trigger: always_on' ---
  awk 'BEGIN {for(i=1; i<=160; i++) printf "%080d\n", i}'
} > "$profile/rules/large.md"
bash "$cli" sync --only rules >/dev/null
bash "$cli" check "$profile/global/instructions.md" "$profile/rules/large.md"
for mode in check doctor; do
  if [ "$mode" = check ]; then set -- "$profile"; else set --; fi
  if bash "$cli" "$mode" "$@" >"$trial/report" 2>&1; then
    echo "$mode accepted oversized consolidated instructions" >&2
    exit 1
  fi
  grep -Fq 'AGENTS.consolidated.md' "$trial/report"
done
git -C "$profile" init -q
git -C "$profile" remote add origin "$trial/backup.git"
if bash "$cli" backup --dry-run >"$trial/report" 2>&1; then
  echo 'Backup accepted oversized consolidated instructions' >&2
  exit 1
fi
grep -Fq 'AGENTS.consolidated.md' "$trial/report" || {
  echo 'Backup did not identify the oversized file' >&2
  cat "$trial/report" >&2
  exit 1
}
echo 'PASS: consolidated instruction budget and conditional index'
