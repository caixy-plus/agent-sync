#!/bin/bash
# Exercise the scripts installed by the standard template or a personal profile.
set -euo pipefail
skills="${1:-$(cd -P "$(dirname "$0")/.." && pwd)/templates/standard/skills}"
scripts="$skills/executing-plans/scripts"
fixture="${2:-$(cd -P "$(dirname "$0")/.." && pwd)}"
trial="$(mktemp -d "${TMPDIR:-/tmp}/plan-tests.XXXXXX")"
trap 'rm -rf "$trial"' EXIT
export HOME="$trial/home" AGENTS_NO_NOTIFY=1 AGENTS_NO_SCHEDULE_LOAD=1
unset AGENTS_DIR MINIMAX_DATA_DIR MAVIS_DATA_DIR
mkdir -p "$HOME" "$trial/new repo"
cd "$trial/new repo"
git init -q
cat > plan.md <<'PLAN'
# 示例
### 任务 1：校验输入
#### Task 1a: nested
```
### 任务 9: example
```
### Task 2: publish
### 任务3：收尾
PLAN

bash "$scripts/task-brief" plan.md 1 first.md
sed -n '2,6p' plan.md > expected.md
cmp expected.md first.md
bash "$scripts/task-brief" plan.md 2 second.md
sed -n '7p' plan.md > expected.md
cmp expected.md second.md
bash "$scripts/task-brief" plan.md 3 third.md
sed -n '8p' plan.md > expected.md
cmp expected.md third.md
printf '## Task 1\n```\n### 任务 2\n' > broken.md
rc=0
bash "$scripts/task-brief" broken.md 1 partial.md 2>error.log || rc=$?
[ "$rc" = 4 ] && [ ! -e partial.md ] || exit 1

bash "$scripts/task-start" plan.md 1 > start.log
base="$(sed -n 's/^base: //p' start.log)"
[ "$base" = UNBORN ]
brief="$(sed -n 's/^brief: //p' start.log)"
cmp first.md "$brief"
ledger="$(dirname "$brief")/progress.md"
rc=0
bash "$scripts/task-done" plan.md 1 "$base" -- bash -c 'exit 7' 2>error.log || rc=$?
[ "$rc" = 7 ] && [ ! -e "$ledger" ] || exit 1
bash "$scripts/task-done" plan.md 1 "$base" -- test -s first.md
grep -Fq 'Task 1: complete (working tree before first commit,' "$ledger"
if git rev-parse --verify --quiet HEAD >/dev/null ||
   bash "$scripts/review-package" plan.md "$base" HEAD 2>error.log; then
  echo 'An unborn branch must keep its history empty and reject commit reviews' >&2
  exit 1
fi
if bash "$scripts/task-done" plan.md 2 invalid-ref -- true 2>error.log; then
  echo 'Invalid base accepted' >&2
  exit 1
fi
# Switching branches must leave the task open, even with identical baselines.
original=$(git symbolic-ref HEAD)
cp "$ledger" prior.md
rc=0
bash "$scripts/task-done" plan.md 2 "$base" -- git symbolic-ref HEAD "$original-other" 2>error.log || rc=$?
cmp prior.md "$ledger"
[ "$rc" = 2 ]
git symbolic-ref HEAD "$original"
# Reuse a local commit object. Only the disposable repository changes HEAD.
git fetch -q --no-tags "$fixture" HEAD
saved="$(git rev-parse FETCH_HEAD)"
cp "$ledger" prior.md
rc=0
bash "$scripts/task-done" plan.md 2 "$base" -- git update-ref HEAD "$saved" 2>error.log || rc=$?
cmp prior.md "$ledger"
[ "$rc" = 2 ]
bash "$scripts/task-start" plan.md 2 > start.log
base="$(sed -n 's/^base: //p' start.log)"
[ "$base" = "$saved" ]
bash "$scripts/task-done" plan.md 2 "$base" -- test -s second.md
short="$(git rev-parse --short=7 HEAD)"
grep -Fq "Task 2: complete (commits $short..$short," "$ledger"
cp "$ledger" prior.md
git update-ref "$original-other" "$saved"
rc=0
bash "$scripts/task-done" plan.md 3 "$base" -- git symbolic-ref HEAD "$original-other" 2>error.log || rc=$?
cmp prior.md "$ledger"
[ "$rc" = 2 ]
git symbolic-ref HEAD "$original"
rc=0
bash "$scripts/task-done" plan.md 3 "$base" -- git symbolic-ref HEAD refs/heads/empty 2>error.log || rc=$?
cmp prior.md "$ledger"
[ "$rc" = 2 ]
cd "$trial"
if bash "$scripts/task-start" 'new repo/plan.md' 1 2>error.log; then
  echo 'Plan location incorrectly selected the working tree' >&2
  exit 1
fi
echo 'PASS: mixed-language briefs and task checks with and without a stable HEAD'
