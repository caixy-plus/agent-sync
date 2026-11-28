# CLAUDE.md — Claude Code Global Instructions

Shared cross-agent instructions: @~/.agent-config/global/instructions.md

Everything below is Claude Code–specific. Generic guidance belongs in
`~/.agent-config/global/instructions.md`, not here.

## Claude-Specific Patterns

- Subagents cannot invoke other subagents via bash; use the Agent tool:
  `Agent(subagent_type="...", description="...", prompt="...")`
- Compact at natural task boundaries, not a fixed fill level. Prefer lossless
  alternatives first (offload state to a plan/memory file then `/clear`, or push
  heavy sub-work into a subagent).
- Use `/doctor` for diagnostics.
