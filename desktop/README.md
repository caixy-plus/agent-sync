# Agent Sync

Agent Sync manages agent-sync profiles on macOS, Windows, and Linux. Use the overview to run sync and doctor, inspect differences before handing them to an agent, and use the backup screen to preview a Git backup or export a profile as a ZIP.

The desktop file listener owns automatic synchronization. Skills installed
into an agent’s own directory appear in the diff view for review before sharing.

On the Skills page, open **管理技能** to find shared skills in the active
profile. **新增技能** and **用智能体修改** open a terminal with the chosen
agent so the user can author the skill in conversation. **删除技能** asks
for confirmation, removes the selected shared skill, keeps a recoverable
backup, and syncs the profile.

The sidebar footer shows the installed Agent Sync version. Use **检查更新**
there to compare it with the latest stable release and open the release page.
The update action is also available from the collapsed sidebar.

## Run from source

Use the Flutter SDK selected in the [desktop workflow](../.github/workflows/desktop.yml), with Xcode 26 or later and CocoaPods on macOS Visual Studio with the C++ desktop workload on Windows, or the GTK and AppIndicator development libraries on Linux. Windows sync operations also require Git for Windows.

From the desktop directory, run `flutter pub get`, then `flutter run -d macos` `flutter run -d windows`, or `flutter run -d linux`. To build the native application, run `flutter build macos --release` `flutter build windows --release`, or `flutter build linux --release`.

The default profile is `~/.agent-config`. To try the macOS app in a disposable home, run the following from the desktop directory after fetching dependencies.

```bash
trial_dir="$(mktemp -d)"
mkdir -p "$trial_dir/home"
PUB_CACHE="${PUB_CACHE:-$HOME/.pub-cache}" HOME="$trial_dir/home" \
  AGENTS_DIR="$trial_dir/home/.agent-config" \
  AGENT_SYNC_DESKTOP_STATE_DIR="$trial_dir/state" \
  AGENT_SYNC_TOOL_DIR="$(cd .. && pwd)" \
  AGENTS_NO_NOTIFY=1 AGENTS_NO_SCHEDULE_LOAD=1 \
  flutter run --no-pub -d macos
```

## Verify

From the desktop directory, run `bash test/e2e/run_e2e.sh` for a daily smoke check. It initializes one temporary standard profile, synchronizes it, runs doctor and removes the temporary home. It requires only the CLI.

For a UI or Dart change, run the affected test file separately. For example, use `flutter test --no-pub test/widget/overview_screen_test.dart` after fetching dependencies. Flutter and core Dart tests default to one worker.

Use `bash test/e2e/run_e2e.sh --feature=F05` for profile integration tests, or `--tier=all` to run all five tiers locally. Explicit Flutter E2E runs also compare host snapshots. A bare `flutter test` discovers the whole desktop test tree, including E2E tests.

## Package installers

Desktop CI builds release bundles, checks the packaged files, and uploads each installer as a workflow artifact. Run it manually with `platforms=all` for macOS, Windows, and Linux or use the default `windows` option to build Windows only.

Pushing an annotated `vX.Y.Z` tag builds all three platforms and publishes the
installers to GitHub Releases after verification. Match the tag to the desktop
version in `pubspec.yaml` and use
`git tag -a --cleanup=verbatim vX.Y.Z -F release-notes.md` to keep Markdown in the tag annotation. The
release requires the macOS signing secrets and the App Store Connect credentials
`MAC_NOTARY_API_KEY`, `MAC_NOTARY_KEY_ID`, and `MAC_NOTARY_ISSUER_ID` in GitHub
Actions secrets. The macOS installer is notarized and stapled before publication.

The macOS DMG contains a single-architecture app and an Applications shortcut. The Windows x64 installer installs per user and includes the Visual C++ runtime DLLs. Git for Windows is required for sync. Branch pushes and tagged releases use the Developer ID Application identity when the repository has both `MAC_CSC_LINK` (base64-encoded PKCS#12) and `MAC_CSC_KEY_PASSWORD`. Pull request and manual branch builds use an ad hoc signature.

To reproduce the macOS CI build in the desktop directory, select the host architecture explicitly. This also works with Xcode versions that reject Flutter's universal binary verification command.

```bash
config="$(mktemp)"
printf 'ARCHS = %s\nONLY_ACTIVE_ARCH = YES\n' "$(uname -m)" > "$config"
XCODE_XCCONFIG_FILE="$config" flutter build macos --release
rm -f "$config"
```

The workflow packages the resulting app with `hdiutil`. For Windows, install Inno Setup 6.4 or later in the 6.x series, build the release bundle, then run `.\windows\package_installer.ps1` from the desktop directory in PowerShell. The result is `build\installers\Agent-Sync-Windows-x64.exe`.


### Linux

The GitHub Actions artifact contains a relocatable x64 bundle built on Ubuntu 24.04.
Install GTK 3, the Ayatana AppIndicator runtime, Git, and Zenity. On Ubuntu 24.04 run
`sudo apt install libgtk-3-0t64 libayatana-appindicator3-1 git zenity`.

Extract the archive and launch `Agent-Sync-Linux-x64/agent_sync_desktop`. The complete
directory contains the engine and Flutter libraries. The tray menu requires a
desktop panel with AppIndicator support. On GNOME, enable the AppIndicator extension
before using close-to-tray or hidden startup.

The AI launcher uses `xdg-terminal-exec` or `x-terminal-emulator` for interactive sessions.

Building from source also requires `clang cmake ninja-build pkg-config libgtk-3-dev
libayatana-appindicator3-dev`.
