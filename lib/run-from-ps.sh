#!/bin/bash
# Invoked from PowerShell wrappers after Push-Location into bin/ or lib/.
# Unpacks UTF-16 environment variables (AGY_PS_TARGET, AGY_PS_ARGC, AGY_PS_ARG_*)
# so zero spaces, quotes, or special characters ever cross Win32 CommandLineToArgvW.
set -euo pipefail

# Ensure Git Bash GNU tools (/usr/bin, /mingw64/bin) precede Windows System32 (WSL bash.exe / find.exe).
case "$(uname -s 2>/dev/null || true)" in
  MINGW*|MSYS*)
    if [ -d /mingw64/bin ]; then
      PATH="/mingw64/bin:$PATH"
    fi
    export PATH="/usr/bin:$PATH"
    ;;
esac

target="${AGY_PS_TARGET:?missing AGY_PS_TARGET}"
argc="${AGY_PS_ARGC:-0}"
unset AGY_PS_TARGET AGY_PS_ARGC

forward=()
i=0
while [ "$i" -lt "$argc" ]; do
  var="AGY_PS_ARG_$i"
  forward+=("${!var-}")
  unset "$var"
  i=$((i + 1))
done

BASH_BIN="${BASH:-/usr/bin/bash}"
if [ ! -x "$BASH_BIN" ]; then
  BASH_BIN="bash"
fi

if [ "${#forward[@]}" -gt 0 ]; then
  exec "$BASH_BIN" "$target" "${forward[@]}"
else
  exec "$BASH_BIN" "$target"
fi
