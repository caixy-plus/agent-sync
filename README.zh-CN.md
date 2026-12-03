# agent-sync

[English](README.md) · [简体中文](README.zh-CN.md)

面向 **Antigravity (AGY)**、**Claude Code**、**Codex**、**Cursor** 和 **OpenCode** 的单源跨平台同步与护栏工具：一份配置同步 5 个编码助手的全局指令、模块化规则、Skills、只读子代理与生命周期 Hooks。支持 **macOS / Linux / WSL2 / Windows**，核心同步与校验**零 Python / Node.js / jq 依赖**。

macOS、Windows 和 Linux 桌面端提供同步面板、配置切换和备份。详见[桌面端运行与验证指南](desktop/README.md)。

## 核心设计：工具引擎与个人数据解耦

- **工具引擎（`agent-sync`）**：安装在 `~/.local/share/agent-sync`，只包含 CLI、同步脚本、Hook 引擎与可选模板；升级引擎零冲突。
- **个人数据（`~/.agent-config/`）**：完全属于用户自己的纯配置目录（`global/`、`rules/`、`skills/`、`agents/`），绝不绑定任何第三方远端仓库；可按需绑定到**你自己的**私有 Git 仓库备份。

## 五端映射总览

| Agent | 全局指令 | 模块化规则 | 全局 Skills | 自定义子代理 | 生命周期 Hooks |
|---|---|---|---|---|---|
| **AGY** | `~/.gemini/config/AGENTS.md` & `~/.gemini/GEMINI.md` | `~/.gemini/config/rules/*.md` | `~/.gemini/config/skills/<name>` + `~/.agents/skills/`（`## agy` 写入 `skills.json` 隐藏） | `~/.gemini/config/plugins/agent-config-subagents/agents/*.md` | `~/.gemini/config/hooks.json` |
| **Claude Code** | `~/.claude/CLAUDE.md`（`@` 引入） | `~/.claude/rules/*.md` | `~/.claude/skills/<name>` | `~/.claude/agents/*.md` | `~/.claude/settings.json` |
| **Codex** | `~/.codex/AGENTS.md`（合并渲染） | 内联 / 索引 | 原生读取 `~/.agents/skills/`（`## codex` 写入 `config.toml`） | — | `~/.codex/hooks.json` |
| **Cursor** | `~/.cursor/AGENTS.md` | `~/.cursor/rules/*.mdc` | 原生读取 `~/.agents/skills/` | — | `~/.cursor/hooks.json` |
| **OpenCode** | `~/.config/opencode/AGENTS.md`（合并渲染） | 内联 / 索引 | 原生读取 `~/.agents/skills/` | — | `~/.config/opencode/plugins/agents-md-guard.js` |

详见 [docs/architecture.md](docs/architecture.md) 与 [docs/hooks.md](docs/hooks.md)。

## 快速上手

### macOS / Linux / WSL2

```bash
git clone https://github.com/caixy-plus/agent-sync.git ~/.local/share/agent-sync
bash ~/.local/share/agent-sync/install.sh
export PATH="$HOME/.local/bin:$PATH"   # 写入 ~/.zshrc 或 ~/.bashrc

# 1. 初始化 ~/.agent-config/（可选 minimal 或 standard 模板）
agent-sync init --template standard

# 2. 同步到 5 个 agent 并体检
agent-sync sync --verbose
agent-sync doctor

# 3. （可选）安装静默文件监听（launchd / systemd）
agent-sync watch install
```

### Windows（PowerShell 5.1+ / Git for Windows）

```powershell
git clone https://github.com/caixy-plus/agent-sync.git "$env:LOCALAPPDATA\agent-sync"
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\agent-sync\install.ps1"
# 将 %LOCALAPPDATA%\agent-sync\bin 加入用户 PATH 后执行：
agent-sync init --template standard
agent-sync sync --verbose
```

## 常用命令

| 命令 | 说明 |
|---|---|
| `agent-sync init [--template minimal\|standard] [--git] [--force]` | 非破坏式初始化 `~/.agent-config/` |
| `agent-sync sync [--only all\|links\|rules\|hooks\|agents] [--adopt] [-v\|-q]` | 同步指令、Skills、双向规则、子代理与 Hooks |
| `agent-sync watch <install\|uninstall\|status> [--no-load]` | 管理静默 OS 文件监听 |
| `agent-sync doctor` | 检查 5 端软链、Hook 注册、并执行预算与链接校验 |
| `agent-sync check / check-skills / check-links / audit-skips` | 独立运行 3D 预算、Skill 格式、相对链接与测试跳过标记检查 |
| `agent-sync backup [--dry-run] [-m "<msg>"] [-y]` | 可选备份：校验后提交并推送到**你自己配置的**私有 `origin` |

## 模板说明与私有备份

- **`minimal`**：精简通用全局指令 + `tool-guidance` 规则 + 空白排除与经验目录骨架。
- **`standard`**：在 `minimal` 基础上包含 `frontend-ui` / `rust` 规则、3 个只读子代理（`diff-auditor`、`docs-fact-checker`、`log-triage`）及 14 个通用工程 Skill（`setup-agents`、`update-agents`、三角色代码审查、`test-driven-development`、`verification-before-completion`、`diagnosing-bugs`、`writing-plans`、`executing-plans`、`using-git-worktrees`、`finishing-a-development-branch`、`harness-reflect`、`agent-config-ops`）。
- **私有备份指南**：见 [docs/backup-guide.md](docs/backup-guide.md)。

## 开源协议

[MIT](LICENSE) · 第三方适应技能声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
