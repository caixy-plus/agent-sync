# AGENTS.md — `agent-sync` Repository Guide

## Engine and Profile Boundaries

- `bin/` and `lib/` ship with the engine. `desktop/` provides the
  desktop app and packages that same engine. Keep the tool directory and the
  active profile directory independently configurable. Use portable paths and
  placeholders in source, templates and tests.
- `templates/minimal/` and `templates/standard/` are starter payloads copied by
  `agent-sync init`. Keep personal repos, runtime state and credentials outside
  engine source and starter payloads.
- Verify behavior through the normal CLI or desktop entry point. A packaged
  engine change must also work with the files shipped in the installer. Build
  and packaging commands are in the [desktop guide](desktop/README.md).

## Synchronization and Backup

- The desktop file listener owns automatic sync in desktop mode. Use the
  shared sync lock for manual, watched and scheduled operations.
- Preserve agent-native settings, permissions and unmanaged files. Honor
  exclusions and keep existing activation settings, including disabled AGY
  plugins. A skill installed in an agent's own folder stays there until the
  user explicitly adopts it.
- MiniMax Code (MCode) reads shared global instructions from `AGENTS.md` in
  its data directory. Preserve standalone instructions and report content
  drift. Sync shared skills and create custom agents that are missing.
  MCode's modular rule handling is outside Agent Sync's rules phase.
  See [the sync tests](tests/test-cross-platform.sh).
- Surface actionable problems with assets managed by Agent Sync. Name the
  affected item, explain the confirmed cause where available, and give a
  specific next action. Present configuration consistency, CLI availability,
  and runtime plugin loading as independent states. See the
  [overview tests](desktop/test/widget/overview_screen_test.dart).
- Evaluate recurring backup schedules in local time and use the app's
  scheduler for macOS background runs. Preserve the original branch when a
  Git backup encounters upstream divergence. See the
  [backup scheduler tests](desktop/packages/agent_sync_core/test/backup_scheduler_test.dart).

## Cross-Platform Compatibility

- Use Bash 3.2 and POSIX tools in `bin/agent-sync`, `install.sh`, `lib/*.sh` and
  the manual validators. Keep the engine independent of Python, Node.js and jq.
- Keep `install.ps1`, `bin/agent-sync.ps1` and `bin/agent-sync.cmd` in ASCII with
  LF endings. Support PowerShell 5.1 and 7+. Follow `.gitattributes` for LF
  across operating systems.

## Verification

- Run application tests locally. GitHub Actions builds, verifies package
  contents, and uploads installers.
- For local iteration use the [desktop smoke check](desktop/README.md#verify) and run affected test files one at a time. Run test commands sequentially.
- Run CLI and desktop tests in disposable profiles with a temporary `HOME`,
  notifications disabled and live schedulers isolated. Use headless tests,
  an isolated display or app-targeted controls that preserve the user's
  pointer and keyboard focus.
- Preserve the assertions and fixtures that enforce safety and product
  invariants. Use runtime-generated dummy credentials in test fixtures.
- Before proposing a commit, run `bash tests/test-cross-platform.sh` from a
  clean source tree or export that contains the changes. Run the relevant
  Dart/Flutter checks for desktop changes and follow the
  [desktop workflow](.github/workflows/desktop.yml) for installer verification.
- For documentation changes, run `agent-sync check AGENTS.md CLAUDE.md` and
  `agent-sync check-links AGENTS.md CLAUDE.md`.
