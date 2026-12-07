# agent-sync

[English](README.md) · [简体中文](README.zh-CN.md)

面向 **Antigravity (AGY)**、**Claude Code**、**Codex**、**Cursor**、**OpenCode** 和 **MiniMax Code (MCode)** 的单源跨平台同步与护栏工具：一份配置同步各编码助手的全局指令、模块化规则、Skills 与只读子代理。支持 **macOS / Linux / WSL2 / Windows**，核心同步与校验**零 Python / Node.js / jq 依赖**。

macOS、Windows 和 Linux 桌面端提供同步面板、配置切换和备份。详见[桌面端运行与验证指南](desktop/README.md)。

## 核心设计：工具引擎与个人数据解耦

- **工具引擎（`agent-sync`）**：安装在 `~/.local/share/agent-sync`，只包含 CLI、同步脚本、校验器与可选模板；升级引擎零冲突。
- **个人数据（`~/.agent-config/`）**：完全属于用户自己的纯配置目录（`global/`、`rules/`、`skills/`、`agents/`），绝不绑定任何第三方远端仓库；可按需绑定到**你自己的**私有 Git 仓库备份。

## 五端映射总览

| Agent | 全局指令 | 模块化规则 | 全局 Skills | 自定义子代理 |
|---|---|---|---|---|---|
| **AGY** | `~/.gemini/config/AGENTS.md` & `~/.gemini/GEMINI.md` | `~/.gemini/config/rules/*.md` | `~/.gemini/config/skills/<name>` + `~/.agents/skills/`（`## agy` 写入 `skills.json` 隐藏） | `~/.gemini/config/plugins/agent-config-subagents/agents/*.md` |
| **Claude Code** | `~/.claude/CLAUDE.md`（`@` 引入） | `~/.claude/rules/*.md` | `~/.claude/skills/<name>` | `~/.claude/agents/*.md` |
| **Codex** | `~/.codex/AGENTS.md`（合并渲染） | 内联 / 索引 | 原生读取 `~/.agents/skills/`（`## codex` 写入 `config.toml`） | — |
| **Cursor** | `~/.cursor/AGENTS.md` | `~/.cursor/rules/*.mdc` | 原生读取 `~/.agents/skills/` | — |
| **OpenCode** | `~/.config/opencode/AGENTS.md`（合并渲染） | 内联 / 索引 | 原生读取 `~/.agents/skills/` | — |
| **MiniMax Code (MCode)** | —（无可验证的用户级全局指令文件） | —（无模块化规则目录） | `~/.minimax/skills/<name>` | `~/.minimax/agents/<name>/agent.md`（仅创建） |

> **MiniMax Code (MCode) 仅同步 Skills 与自定义 Agent。** 全局指令与模块化规则**不会**同步到 MCode：它没有模块化规则目录，且无法验证其用户级全局指令文件，因此 agent-sync 只会写入 MCode 数据目录下的 `skills/` 与 `agents/`。MCode 的自定义 Agent 为**仅创建**语义——已存在的 `agents/<name>/` 目录（含其中的 `x-mavis` 元数据）绝不会被修改、替换或删除。

详见 [docs/architecture.md](docs/architecture.md) 与 [校验器文档](docs/validation.md)。

## 快速上手

### macOS / Linux / WSL2

```bash
git clone https://github.com/caixy-plus/agent-sync.git ~/.local/share/agent-sync
bash ~/.local/share/agent-sync/install.sh
export PATH="$HOME/.local/bin:$PATH"   # 写入 ~/.zshrc 或 ~/.bashrc

# 1. 初始化 ~/.agent-config/（可选 minimal 或 standard 模板）
agent-sync init --template standard

# 2. 同步到各 agent 并体检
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
| `agent-sync sync [--only all\|links\|rules\|agents] [--adopt] [-v\|-q]` | 同步指令、Skills、双向规则、子代理 |
| `agent-sync skill remove <名称>` | 移除一个共享技能并保留可恢复的备份 |
| `agent-sync watch <install\|uninstall\|status> [--no-load]` | 管理静默 OS 文件监听 |
| `agent-sync doctor` | 检查各端软链、MCode Skills/Agent 并执行预算与链接校验 |
| `agent-sync check / check-skills / check-links / audit-skips` | 独立运行 3D 预算、Skill 格式、相对链接与测试跳过标记检查 |
| `agent-sync backup [--dry-run] [-m "<msg>"] [-y]` | 可选备份：校验后提交并推送到**你自己配置的**私有 `origin` |

## 智能体技能

在桌面端 Skills 页点击「新增技能」，或从技能行菜单选择「用智能体修改」。
选好智能体后，Agent Sync 会打开终端，你可以在对话中说明需求、确认并完成修改。
行菜单也提供「删除技能」，确认后桌面端会保留可恢复的备份并同步配置。

`agent-sync skill remove <名称>` 会打印备份目录。需要恢复时，可在名称空出后
把该目录移回配置的 `skills/` 下。移除或恢复技能后，运行
`agent-sync sync` 更新受管链接。使用自定义配置时，两条命令
都传入相同的 `--agents-dir`。

标准模板内置 [`agent-sync-cli`](templates/standard/skills/agent-sync-cli/SKILL.md)，
接替原来的 `agent-config-ops`，供智能体通过 CLI 执行同步、诊断、校验和备份等操作。已有配置可将
`agent-sync-cli` 整个目录复制到配置的 `skills/` 下，再运行
`agent-sync sync --only links`。自定义配置路径请通过 `--agents-dir` 指定。
如果指令或工作流显式引用旧技能名，请将引用更新为 `agent-sync-cli`。
模板初始化会保留已有的旧技能。

## 模板说明与私有备份

- **`minimal`**：精简通用全局指令 + `tool-guidance` 规则 + 空白排除与经验目录骨架。
- **`standard`**：在 `minimal` 基础上包含 `frontend-ui` / `rust` 规则、3 个只读子代理（`diff-auditor`、`docs-fact-checker`、`log-triage`）及 14 个 Skill（`setup-agents`、`update-agents`、三角色代码审查、`test-driven-development`、`verification-before-completion`、`diagnosing-bugs`、`writing-plans`、`executing-plans`、`using-git-worktrees`、`finishing-a-development-branch`、`harness-reflect`、`agent-sync-cli`）。
- **私有备份指南**：见 [docs/backup-guide.md](docs/backup-guide.md)。

## 开源协议

[MIT](LICENSE) · 第三方适应技能声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
