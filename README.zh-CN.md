<div align="center">

<h1>Agent Sync</h1>

<p><strong>面向 AI 编程助手的单一真源同步引擎、护栏检查器与跨平台桌面端</strong></p>

<p>只需维护一套 ~/.agent-config/ 配置，即可跨 Antigravity、Claude Code、Codex、Cursor、OpenCode 与 MiniMax Code 同步指令、规则、Skills 与子代理 —— 核心引擎零第三方运行时依赖。</p>

<p>
  <a href="https://github.com/caixy-plus/agent-sync/releases/latest"><img src="https://img.shields.io/github/v/release/caixy-plus/agent-sync?style=flat-square&label=Release&color=blue" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Platforms-macOS%20%7C%20Windows%20%7C%20Linux%20%7C%20WSL2-555555?style=flat-square" alt="Platforms" />
  <img src="https://img.shields.io/badge/Core-Zero--Dep_Shell_%2B_Flutter_Desktop-7c3aed?style=flat-square" alt="Zero-Dep Shell + Flutter Desktop" />
  <a href="LICENSE"><img src="https://img.shields.io/github/license/caixy-plus/agent-sync?style=flat-square&label=License" alt="MIT License" /></a>
</p>

<p>
  <a href="README.md">English</a> ·
  <strong>简体中文</strong>
</p>

<p>
  <a href="#核心亮点">核心亮点</a> ·
  <a href="#下载与安装">下载与安装</a> ·
  <a href="#快速上手">快速上手</a> ·
  <a href="#安全与护栏">安全与护栏</a> ·
  <a href="#开发者参考">开发者参考</a>
</p>

</div>

---

## 核心亮点

- **六端 AI 助手单一真源同步** — 在 `~/.agent-config/` 中维护全局指令、模块化规则、Skills 与自定义子代理，一键同步至 **Antigravity (AGY)**、**Claude Code**、**Codex**、**Cursor**、**OpenCode** 与 **MiniMax Code (MCode)**。
- **核心同步零运行时依赖** — 底层同步、软链管理、OS 文件监听与质量校验完全基于 POSIX Shell / PowerShell 实现，**无需 Python、Node.js 或 `jq`**。
- **工具引擎与个人数据彻底解耦** — 引擎目录（`~/.local/share/agent-sync`）与个人配置目录（`~/.agent-config/`）完全分离，升级引擎零冲突。
- **原生跨平台桌面端应用** — 提供基于 Flutter 的 **macOS、Windows 与 Linux** 桌面应用，支持状态总览、多配置切换、备份以及调用本地智能体创建或修改技能（详见[桌面端指南](desktop/README.md)）。
- **内置护栏与健康体检** — 提供 `doctor`、`check`（校验 `≤200` 行、`≤12 KB`、单行 `≤300` 字符预算）、`check-skills`、`check-links` 与 `audit-skips` 防止规则膨胀与跳过测试。
- **开箱即用模板与可恢复技能管理** — 提供 `minimal` 极简骨架与 `standard` 标准套件（含 14 个工程技能、3 个只读子代理与语言规则），删除共享技能时自动保留可恢复备份。

---

## 下载与安装

预编译桌面客户端发布在 [GitHub Releases](https://github.com/caixy-plus/agent-sync/releases)：

| 平台 | 安装包格式 | 下载入口 |
| :--- | :--- | :--- |
| **macOS**（Apple Silicon） | `.dmg`（`Agent-Sync-macOS-arm64.dmg`） | [Latest Release](https://github.com/caixy-plus/agent-sync/releases/latest) |
| **Windows**（x64） | `.exe`（`Agent-Sync-Windows-x64.exe`） | [Latest Release](https://github.com/caixy-plus/agent-sync/releases/latest) |
| **Linux**（x64） | `.tar.gz`（`Agent-Sync-Linux-x64.tar.gz`） | [Latest Release](https://github.com/caixy-plus/agent-sync/releases/latest) |
| **纯命令行安装** | `install.sh` / `install.ps1` | [快速上手](#快速上手) |

---

## 快速上手

### macOS / Linux / WSL2

```bash
git clone https://github.com/caixy-plus/agent-sync.git ~/.local/share/agent-sync
bash ~/.local/share/agent-sync/install.sh
export PATH="$HOME/.local/bin:$PATH"   # 写入 ~/.zshrc 或 ~/.bashrc

# 1. 初始化 ~/.agent-config/（可选 minimal 或 standard 模板）
agent-sync init --template standard

# 2. 同步到各编码助手并体检
agent-sync sync --verbose
agent-sync doctor

# 3. （可选）安装静默文件监听（launchd / systemd）
agent-sync watch install
```

### Windows（`PowerShell 5.1+` / Git for Windows）

```powershell
git clone https://github.com/caixy-plus/agent-sync.git "$env:LOCALAPPDATA\agent-sync"
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\agent-sync\install.ps1"
# 将 %LOCALAPPDATA%\agent-sync\bin 加入用户 PATH 后执行：
agent-sync init --template standard
agent-sync sync --verbose
```

> [!TIP]
> 在桌面端 **Skills** 页面打开「**管理技能**」，可点击「**新增技能**」或「**用智能体修改**」调起本地已安装的编程助手在终端中直接编写技能。

---

## 安全与护栏

- **个人配置永不绑定第三方远端** — `agent-sync` 绝不主动关联任何外部仓库或后台推送；需要云端备份时，请按 [docs/backup-guide.md](docs/backup-guide.md) 绑定到**你自己的**私有 Git 仓库。
- **非破坏式同步与 MCode 隔离** — 已有独立 `AGENTS.md` 或 MCode 自定义智能体目录会原位保留，并在 `doctor` 中报告差异。
- **可恢复的技能移除机制** — `agent-sync skill remove <名称>` 与桌面端「**删除技能**」都会先生成可恢复备份目录，再清理受管软链。
- **规则预算与测试防跳过审计** — 自动拦截超长规则、失效 Markdown 相对链接以及 diff 中新增的 `.skip` / `.only` / `#[ignore]` 标记。

---

## 开发者参考

完整架构与校验器说明请查阅 [docs/architecture.md](docs/architecture.md)、[docs/validation.md](docs/validation.md) 与 [desktop/README.md](desktop/README.md)。

<details>
<summary><b>工具引擎与个人数据目录结构</b></summary>

```text
agent-sync (安装到 ~/.local/share/agent-sync)
  ├── bin/agent-sync       统一 CLI（init / sync / watch / check / doctor / backup）
  ├── lib/                 跨平台同步、初始化、诊断与备份逻辑
  └── templates/           内置模板：minimal | standard
          │
          ▼  （init 首次拷贝模板；sync 负责建链与渲染）
~/.agent-config/（你的个人配置数据 —— 可选绑定个人私有 Git 仓库）
  ├── global/instructions.md
  ├── rules/*.md
  ├── skills/<name>/SKILL.md  (+ skills-exclude.md)
  ├── agents/*.md
  └── experience/
```

</details>

<details>
<summary><b>六端映射总览</b></summary>

| Agent | 全局指令 | 模块化规则 | 全局 Skills | 自定义子代理 |
| :--- | :--- | :--- | :--- | :--- |
| **AGY** | `~/.gemini/config/AGENTS.md` & `~/.gemini/GEMINI.md` | `~/.gemini/config/rules/*.md` | `~/.gemini/config/skills/<name>` + `~/.agents/skills/`（`## agy` 写入 `skills.json` 隐藏） | `~/.gemini/config/plugins/agent-config-subagents/agents/*.md` |
| **Claude Code** | `~/.claude/CLAUDE.md`（`@` 引入） | `~/.claude/rules/*.md` | `~/.claude/skills/<name>` | `~/.claude/agents/*.md` |
| **Codex** | `~/.codex/AGENTS.md`（合并渲染） | 内联 / 索引 | 原生 `~/.agents/skills/`（`## codex` 写入 `config.toml`） | — |
| **Cursor** | `~/.cursor/AGENTS.md` | `~/.cursor/rules/*.mdc` | 原生 `~/.agents/skills/` | — |
| **OpenCode** | `~/.config/opencode/AGENTS.md`（合并渲染） | 内联 / 索引 | 原生 `~/.agents/skills/` | — |
| **MiniMax Code (MCode)** | `~/.minimax/AGENTS.md` | — | `~/.minimax/skills/<name>` | `~/.minimax/agents/<name>/agent.md`（仅创建） |

</details>

<details>
<summary><b>CLI 命令与内置模板说明</b></summary>

| 命令 | 说明 |
| :--- | :--- |
| `agent-sync init [--template minimal\|standard] [--git] [--force]` | 非破坏式初始化 `~/.agent-config/` |
| `agent-sync sync [--only all\|links\|rules\|agents] [--adopt] [-v\|-q]` | 同步指令、Skills、双向规则与子代理 |
| `agent-sync skill remove <名称>` | 移除一个共享技能并保留可恢复备份 |
| `agent-sync watch <install\|uninstall\|status> [--no-load]` | 管理静默 OS 文件监听（`launchd` / `systemd`） |
| `agent-sync doctor` | 检查各端软链、MCode Skills/Agent、文档链接与预算 |
| `agent-sync check [path...]` | 检查规则 YAML 与指令预算（`≤200` 行、`≤12 KB`、`≤300` 字符/行） |
| `agent-sync check-skills [path...]` | 校验 Skill frontmatter（`name`、`description`）与辅助脚本 |
| `agent-sync check-links [path...]` | 检查本地相对 Markdown 链接有效性 |
| `agent-sync audit-skips [repo]` | 检查 git diff 中新增的 `.skip` / `.only` / `#[ignore]` 跳过标记 |
| `agent-sync backup [--dry-run] [-m "<msg>"] [-y]` | 可选备份：校验后提交并推送到你自己的私有 `origin` |

- **`minimal`**：精简跨端通用指令、`tool-guidance.md` 规则以及空白排除/经验目录骨架。
- **`standard`**：在 `minimal` 基础上包含 `frontend-ui` / `rust` 规则、3 个只读子代理（`diff-auditor`、`docs-fact-checker`、`log-triage`）及 14 个技能（含 [`agent-sync-cli`](templates/standard/skills/agent-sync-cli/SKILL.md)）。

</details>

---

## 社区与开源协议

- 问题反馈与功能建议：[GitHub Issues](https://github.com/caixy-plus/agent-sync/issues) · [Releases](https://github.com/caixy-plus/agent-sync/releases)
- 欢迎通过 Issue 和 Pull Request 参与贡献；提交前请确认 `agent-sync check`、`agent-sync check-links` 与 `tests/` 测试通过。

基于 [MIT License](LICENSE) 开源 · 第三方适配技能声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
