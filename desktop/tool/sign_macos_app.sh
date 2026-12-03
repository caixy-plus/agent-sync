#!/bin/bash
# Sign the native frameworks first, then seal the application bundle.
set -euo pipefail

app="${1:?expected path to the macOS .app}"
identity="${2:?expected code-signing identity}"
repo_dir="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

sign_args=(--force --sign "$identity")
if [ "$identity" != "-" ]; then
  sign_args+=(--options runtime --timestamp)
  if [ -n "${MAC_SIGNING_KEYCHAIN:-}" ]; then
    sign_args+=(--keychain "$MAC_SIGNING_KEYCHAIN")
  fi
fi

for framework in "$app/Contents/Frameworks/"*.framework; do
  codesign "${sign_args[@]}" "$framework/Versions/Current"
done
codesign "${sign_args[@]}" --entitlements "$repo_dir/desktop/macos/Runner/Release.entitlements" "$app"
codesign --verify --strict --deep "$app"

if [ "$identity" != "-" ]; then
  codesign --verify -R='anchor apple generic and identifier "com.agentsync.agentSyncDesktop" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
fi
