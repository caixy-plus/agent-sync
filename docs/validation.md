# Configuration Validators

Agent Sync provides explicit commands for validating a profile or project.

- `agent-sync check [path ...]` checks instruction budgets and modular rule schemas.
- `agent-sync check-skills [path ...]` checks skill frontmatter and script syntax.
- `agent-sync check-links [path ...]` checks local Markdown links.
- `agent-sync audit-skips [repo-dir] [--staged | --base <ref>]` reports newly added skip and focus markers.
- `agent-sync classify '<shell command>'` reports the command's risk classification.

## Upgrading an installation with lifecycle hooks

Older agent settings can reference `hooks/agents-md-hook.sh` by absolute path.
The installed compatibility script returns an empty event response. Existing
skills can also use it to run the manual validators. The old OpenCode plugin
export loads with no event handlers. New syncs do not register these hooks.

To stop launching the compatibility script, remove only command entries that
invoke your Agent Sync installation's `hooks/agents-md-hook.sh` from the agent's
hook settings. Keep other commands, matchers and preferences. An old OpenCode
`agents-md-guard.js` link or generated bridge can also be removed after checking
that its target is the Agent Sync installation. If you moved the engine to a
different path, remove its obsolete registrations in the same way.
