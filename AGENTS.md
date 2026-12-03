# AGENTS.md — `agent-sync` Repository Guide

Development constraints for maintaining `agent-sync` itself.

## Engine vs. User Data Separation

- `bin/`, `lib/`, and `hooks/` are the **tool engine** (`TOOL_DIR`). They must never assume `TOOL_DIR == AGENTS_DIR` and must never hardcode personal repo URLs, usernames, or machine-local paths.
- `templates/minimal/` and `templates/standard/` are starter payloads copied by `agent-sync init` into a user's `AGENTS_DIR` (default `~/.agent-config/`).

## Cross-OS & Zero-Dependency Invariants

- **Pure Bash 3.2+ & POSIX tools**: `bin/agent-sync`, `install.sh`, `lib/*.sh`, and `hooks/agents-md-hook.sh` must run with zero Python, `jq`, or Node.js dependencies and avoid Bash 4+ features (`declare -A`, `mapfile`, `local -n`).
- **`hooks/opencode-plugin.js`**: Zero external npm dependencies (Node built-ins only).
- **PowerShell 5.1 & 7+ compatibility**: `install.ps1` and `bin/agent-sync.ps1` must stay pure ASCII with LF line endings.
- **Line endings**: `.gitattributes` enforces LF across OSes.

## Protected Tests & Hygiene Gates

- `tests/test-cross-platform.sh` runs strictly in isolated temporary `HOME` directories (`--no-load`, `AGENTS_NO_NOTIFY=1`), never touching live `~/.agent-config/` or OS schedulers.
- Keep desktop test input off the user's active desktop. Use headless tests, an isolated display, or app-targeted computer-use controls that leave the user's pointer and keyboard focus alone.
- Never commit literal secret patterns (`ghp_...`, `sk-...`, `AIza...`); construct dummy test tokens dynamically in tests.
- Run before proposing commits:
  ```bash
  bash tests/test-cross-platform.sh
  ```
