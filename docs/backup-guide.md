# Private Backup Guide

`agent-sync` never binds any shared or upstream remote URL for your personal config directory (`~/.agent-config/`).

## Setting Up Your Own Private Git Backup

1. Create an **empty private repository** on GitHub, GitLab, or Gitea.
2. Initialize git in `~/.agent-config/` and bind your private `origin`:
   ```bash
   git -C ~/.agent-config init -b main
   git -C ~/.agent-config remote add origin git@github.com:<your-user>/<your-private-repo>.git
   ```
3. Preview and push with `agent-sync backup`:
   ```bash
   agent-sync backup --dry-run
   agent-sync backup -m "chore(agent-config): initial backup"
   ```

## Design Principles

- **`agent-sync backup` stays intentionally minimal**: it runs `sync` + `check` + `git commit` + `git push` to your `origin`.
- **No silent overwrites or force pushes**: if your branch is behind or diverged from `origin`, `agent-sync backup` aborts with instructions to run `git -C ~/.agent-config pull --rebase` manually.
- **No intrusive CLI background jobs**: the CLI never registers OS cron/launchd backup tasks automatically. The Desktop app provides opt-in local-time scheduled Git backups (using an opt-in `launchd` wake agent on macOS when enabled).
