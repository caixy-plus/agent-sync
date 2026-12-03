# agent-sync 桌面端（Flutter + Pencil）执行计划

> 目标：将 `agent-sync` 从纯 CLI 工具升级为支持 **macOS 与 Windows** 的跨平台桌面应用，采用 **Pencil (`.pen`)** 完成「简约清爽」风格界面设计，以 **Flutter Desktop** 实现状态栏图标/菜单、后台常驻与开机自启，并在保持现有 CLI 引擎零回归的前提下演进至纯 Dart 核心。

---

## 1. 项目背景与已锁定决策

### 1.1 现有架构基线

`agent-sync` 采用**工具引擎 (`TOOL_DIR`) 与个人配置数据 (`AGENTS_DIR`，默认 `~/.agent-config/`) 分离**的架构（详见 [架构说明](../architecture.md) 与 [项目总览](../../README.md)）：

- **同步范围**：覆盖 **Antigravity (AGY)**、**Claude Code**、**Codex**、**Cursor**、**OpenCode** 共 5 个编码 Agent。
- **核心能力**：全局指令软链/硬链/Junction 同步、Skills 分发与按 Agent 排除（`skills/skills-exclude.md`）、双向模块化规则转换（`rules/*.md` 与 `.mdc`、SHA-256 漂移检测）、自定义 Subagents 分发、生命周期 Hooks 合并（详见 [Hooks 与校验器文档](../hooks.md)）、3D 指令预算检查（`<=200` 行、`<=12 KB`、`<=300` 字符/行）、健康自检（`doctor`）以及私有 Git 仓库安全备份（详见 [私有备份指南](../backup-guide.md)）。
- **本地验证环境**：已检测 **Flutter 3.41.7** / **Dart 3.11.5**（`macos_arm64`）；**Pencil** 桌面端已运行并接入 MCP。

### 1.2 核心产品功能需求（7 大支柱）

1. **模版套用一键同步多智能体**：内置官方模板（`minimal` / `standard`）与自定义模板库，支持一键套用并同步分发至全部 5 个智能体（AGY / Claude Code / Codex / Cursor / OpenCode）。
2. **可选 Git 备份与无 Git 本地配置导出**：Git 云端备份为可选项；当未初始化 Git 或未配置 `origin` 远端时，优雅提示“未启用云端备份”而不阻断核心同步，同时始终提供本地配置包导出/导入（`.zip` / `.tar.gz`，自动排除 `.generated/` 与锁文件）。
3. **智能体技能排除规则**：可视化管理 `skills/skills-exclude.md`，按目标（`all` / `agy` / `claude` / `codex` / `public`）勾选排除开关并填写排除原因，保存后一键同步生效。
4. **定时 Git 备份**：支持在后台托盘常驻期间按周期自动执行安全备份（每小时 / 每日定时 / 每周 / 自定义 Cron），备份前强制执行 3D 预算与链接校验；若远端分叉则通过系统托盘与告警中心提醒人工处理，绝不自动强推。
5. **多配置目录 / 多套模板自由切换、复制、修改与 Git 分支切换**：支持维护多个独立配置套（Profile，如 `work`、`personal`、`experiment`），随时切换当前生效配置目录并重同步；支持基于模板新建、克隆复制、重命名/编辑、以及在支持 Git 的配置目录内一键切换或新建 Git 分支。
6. **一键调用 AGY / Claude Code / OpenCode / Codex 管理配置目录**：自动探测本机已安装的智能体 CLI（`agy`、`claude`、`opencode`、`codex`、`cursor`），一键以当前生效配置目录作为工作区拉起交互会话或预置任务（如“精简 3D 预算”“排查同步差异”“生成新 Skill/Rule”）。
7. **自动探测新安装技能与跨 Agent 配置 Diff 只读检查 + 一键转交智能体**：持续扫描各智能体真实目录（`~/.agents/skills`、`~/.claude/skills`、`~/.gemini/config/skills` 等），自动探测未纳管的新安装技能与跨 Agent 配置漂移 Diff。**软件本身严格只做只读差异检查，不做任何自动合并、覆盖或写回操作**；而是自动生成**精简、高信噪比、直奔主题的提示词**（附带当前配置目录与差异文件清单），支持一键复制或直接转交给 **AGY / Claude Code / OpenCode / Codex** 执行合入与统一同步，减少冗余问答。

### 1.3 已锁定技术决策

| 决策维度 | 最终选定方案 | 核心考量 |
|---|---|---|
| **引擎演进路线** | **Phase 1 MVP 封装现有 CLI + Dart 直读文件与进程内监听 → Phase 2 核心逻辑纯 Dart 化** | 兼顾快速上线与全功能一致性；二期通过 `agent_sync_core` 彻底消除 Windows 对 Git Bash 的依赖 |
| **仓库目录结构** | **Monorepo 保留在当前仓库**（新增 `docs/plans/`、`design/`、`desktop/`） | CLI、模板、文档与桌面端同仓协同，共享 CI 与版本基线；现有 `bin/`、`lib/`、`hooks/` 零侵入 |
| **功能定位与范围** | **均衡管理端**（状态栏图标与菜单 + 简约清爽主窗口） | 覆盖 5-Agent 总览、多配置套/分支切换、模板套用、一致性 Diff 与技能探测、Skills 排除、定时 Git 备份/本地导出、AI CLI 启动器、后台常驻与开机自启 |
| **执行推进顺序** | **执行计划定稿 → Pencil (`.pen`) 界面设计与评审 → Flutter 工程开发** | 先对齐信息架构与视觉规范，再高保真落码，避免桌面端 UI 返工 |

---

## 2. Monorepo 目录规划与边界约束

### 2.1 目标目录结构

```text
agent-sync/
├── bin/                          # [保持不变] 纯 Bash CLI 与 Windows PowerShell 封装
├── lib/                          # [保持不变] 现有同步、初始化、自检、备份脚本
├── hooks/                        # [保持不变] 生命周期守护与预算/链接校验脚本
├── templates/                    # [保持不变] minimal / standard 模板载荷
├── tests/                        # [保持不变] 跨平台 E2E 测试套件
├── docs/
│   ├── architecture.md
│   ├── backup-guide.md
│   ├── hooks.md
│   └── plans/
│       └── 2026-12-02-desktop-flutter-plan.md   # 本文档
├── design/
│   ├── agent-sync-desktop.pen    # Pencil 主设计文件（8 张核心画板）
│   └── exports/                  # 评审导出的参考切片与图标资源
└── desktop/                      # Flutter Desktop 桌面端工程（Phase 2 初始化）
    ├── pubspec.yaml
    ├── macos/                    # Runner、MenuBar 模板图标、非沙盒 Entitlements
    ├── windows/                  # Runner、多尺寸 .ico 托盘图标、安装包配置
    ├── assets/
    │   └── icons/                # 状态栏 / 托盘 4 态图标资源
    ├── packages/
    │   └── agent_sync_core/      # Phase 2 纯 Dart 核心引擎包（含独立单测）
    └── lib/
        ├── main.dart
        ├── app/                  # 主题、路由、窗体/托盘生命周期协调
        ├── core/
        │   ├── engine/           # AgentSyncEngine 抽象契约与 CliEngineAdapter
        │   ├── watcher/          # 跨平台统一 DirectoryWatcher（防抖 + 锁协同）
        │   ├── launcher/         # AgentCliLauncher & HandoffPromptBuilder（精简提示词一键转交 AI）
        │   ├── scheduler/        # BackupScheduler（定时 Git 备份调度与并发锁）
        │   ├── archive/          # LocalArchiveExporter（无 Git 场景本地配置导入导出）
        │   ├── system/           # 托盘、开机自启、单实例、外部编辑器打开
        │   └── parser/           # Dart 直读：skills-exclude.md、YAML frontmatter、3D 预算、只读 Diff 计算
        ├── features/
        │   ├── overview/         # 总览页（5 Agent 状态 + AI 一键管理 + 一键同步/自检）
        │   ├── profiles/         # 多配置套管理、模板套用、复制编辑与 Git 分支切换
        │   ├── skills/           # Skills 排除矩阵 + Rules/3D 预算/Subagents/Hooks 查看
        │   ├── diff/             # 只读技能探测与跨 Agent Diff 检查 + 一键转交 AI 处理
        │   ├── backup/           # 可选 Git 备份、定时备份调度与本地配置导出
        │   └── settings/         # 开机自启、托盘常驻、CLI 路径探测、主题与实时日志
        └── shared/               # 通用清爽卡片、状态点、进度条、Diff 视图与按钮组件
```

### 2.2 仓库红线与约束延续

严格遵守 [开发约束规范](../../AGENTS.md) 中的核心不变量：

1. **CLI 零依赖与向后兼容**：`bin/agent-sync`、`lib/*.sh`、`hooks/agents-md-hook.sh` 必须保持纯 Bash 3.2+ 与 POSIX 工具实现，不得引入 Python、`jq` 或 Node.js 依赖；`install.ps1` 与 `bin/agent-sync.ps1` 保持纯 ASCII 与 LF 行尾。
2. **引擎与个人数据隔离**：桌面端同样严格区分 `TOOL_DIR` 与 `AGENTS_DIR`（默认 `~/.agent-config/`，以及多配置套注册表指向的其他本地配置目录），不得在代码或默认配置中硬编码个人仓库 URL、用户名或本机绝对路径。
3. **跨平台行尾与安全红线**：`.gitattributes` 统一维护 LF；仓库与测试不得出现真实密钥或静态秘钥字面量格式。

---

## 3. 「简约清爽」视觉规范与 Pencil (`.pen`) 设计蓝图（Phase 1）

### 3.1 视觉原则

- **高留白、低噪点**：克制装饰元素，以 `1px` 细边框与浅灰底色区分层次，替代厚重阴影或高饱和渐变。
- **语义化状态点**：用小圆点 + 简洁文字表达健康/同步中/待归并/警告/异常，一眼定位哪个 Agent 或文件存在漂移。
- **控件风格统一**：同一工具栏或卡片内的动作按钮保持形态统一（例如统一为描边文本胶囊按钮，避免图标按钮与文本按钮混排导致视觉失衡）。

### 3.2 Design Tokens

| Token 类别 | Light 模式（主视觉） | Dark 模式 | 用途说明 |
|---|---|---|---|
| `bg.canvas` | `#F7F8FA` | `#14161A` | 主内容区画布底色 |
| `bg.surface` | `#FFFFFF` | `#1C1F26` | 卡片、横幅、表单容器 |
| `bg.sidebar` | `#F1F3F7` | `#181B22` | 左侧固定导航栏（宽度 `216px`） |
| `border.subtle` | `#E6E8EE` | `#2A2F3A` | 卡片与分割线 `1px` 描边 |
| `accent.primary` | `#2563EB` | `#3B82F6` | 主操作按钮、当前导航激活指示 |
| `accent.hover` | `#1D4ED8` | `#2563EB` | 主按钮悬停态 |
| `accent.tint` | `#EFF6FF` | `#1E293B` | 轻量提示条、选中标签底色 |
| `text.primary` | `#111827` | `#F3F4F6` | 标题、主要数值 |
| `text.secondary` | `#4B5563` | `#9CA3AF` | 副标题、说明文案 |
| `text.muted` | `#9CA3AF` | `#6B7280` | 次要路径、时间戳 |
| `status.healthy` | `#10B981` | `#34D399` | 同步一致 / 校验通过 |
| `status.syncing` | `#0EA5E9` | `#38BDF8` | 正在同步 / 监听触发中 |
| `status.warning` | `#F59E0B` | `#FBBF24` | 发现未纳管新技能 / 配置存在 Diff / 接近预算 |
| `status.error` | `#EF4444` | `#F87171` | 链接缺失 / 校验失败 |

### 3.3 排版与布局参数

- **字体族**：macOS 优先 `SF Pro Text` + `PingFang SC`；Windows 优先 `Segoe UI Variable` + `Microsoft YaHei UI`；路径、Diff 行、日志、3D 预算数字使用等宽字体（`SF Mono` / `JetBrains Mono` / `Cascadia Mono`）并开启 `tabular-nums`。
- **窗口与网格**：主窗口默认 `980×660`（最小 `840×560`）；8pt 基准间距网格；卡片圆角 `12px`，按钮与输入框圆角 `8px`。

### 3.4 Pencil (`design/agent-sync-desktop.pen`) 8 张核心画板

1. **`01-Overview-Light`（总览 · 浅色主视图）**
   - 左侧导航栏顶部置入 **「当前配置套 · Git 分支」快捷切换器**（如 `default-config · main ▾`），下方依次为：总览、配置与模板、Skills 与规则、差异中心（带角标）、备份与导出、设置与日志；底部常驻监听与下次定时备份状态。
   - 顶部状态横幅：一致性摘要、主按钮「一键同步全部」、次按钮「健康检查」。
   - **AI 智能体一键管理栏**：直接提供 `AGY`、`Claude Code`、`OpenCode`、`Codex` 四个统一胶囊按钮，一键在当前配置目录打开对应 Agent 会话。
   - **5 个 Agent 状态卡片网格**（AGY / Claude Code / Codex / Cursor / OpenCode）：展示指令链接、Skills、Rules、Hooks 状态点。
   - 底部双栏摘要：左侧「新技能 & 差异快捷提示」，右侧「3D 指令预算概览」。
2. **`02-Profiles-Templates`（多配置目录与模板中心）**
   - 上半区 **多套配置目录列表**：展示 `default`、`work-rust`、`frontend-clean` 等配置套卡片，包含路径、当前 Git 分支下拉切换/新建分支按钮、以及统一操作按钮「设为当前并同步」「复制」「编辑」「打开目录」。
   - 下半区 **模板库一键套用**：展示官方 `minimal`、`standard` 与用户自建模板，提供「套用到当前配置并同步多智能体」或「基于此模板创建新配置套」。
3. **`03-Skills-Exclusion`（智能体技能排除规则与规则校验）**
   - 顶部分段控制器：`Skills 排除矩阵` | `全局指令 & Rules (3D 预算)` | `Subagents` | `Hooks`。
   - 主画板聚焦 **Skills 排除矩阵**：搜索框 + 按目标筛选 + 表格矩阵（`all` / `agy` / `claude` / `codex` / `public` 五列开关，直接映射 `skills/skills-exclude.md`）+ 排除原因行内备注 + 底部浮动「放弃更改 / 保存并同步」。
4. **`04-Consistency-Diff`（技能探测与跨 Agent Diff 只读检查）**
   - 上半区 **自动探测新安装技能（只读）**：列出在 `~/.agents/skills`、`~/.claude/skills` 等目录中发现但尚未纳入统一配置目录的独立技能（标明来源路径与文件大小），仅提供「查看目录」快捷定位，不直接修改文件。
   - 中间区 **配置 Diff 只读对比**：展示发生 SHA-256 漂移或链接不一致的文件清单与右侧只读 Unified Diff 视图，不提供任何合并或覆盖写回按钮。
   - 下半区 **一键转交智能体处理（精简提示词）**：自动汇总当前配置目录、未纳管技能列表与 Diff 路径，生成简短清晰的默认提示词预览，提供「复制精简提示词」及一键转交 `AGY` / `Claude Code` / `OpenCode` / `Codex` 按钮，避免智能体反复无效追问。
5. **`05-Backup-Export`（可选 Git 备份、定时备份与本地导出）**
   - 左栏 **Git 云端备份（可选）**：
     - 已配置 Git 远端时：展示分支、`--dry-run` 待提交文件与未推送数、Commit 输入框与「立即备份」；下方设置 **定时 Git 备份**（开启开关、频率：每小时/每天指定时间/每周/Cron、跳过无变更、下次执行时间）。
     - 未配置 Git 远端时：展示柔和提示卡「当前未配置 Git 远端，云端备份未启用（不影响本地多智能体同步）」，并提供「初始化 Git 并绑定私有仓库」可选引导。
   - 右栏 **本地配置导出 / 导入（始终可用）**：一键打包导出完整配置（`.zip`，自动剔除 `.generated/` 与锁文件）或从压缩包导入恢复为新配置套。
6. **`06-Settings-Logs`（后台常驻、CLI 探测与实时日志）**
   - 上半区设置表单：开机自启、开机静默启动到托盘、关闭主窗口最小化到托盘、文件监听防抖与 `launchd` 协同、已探测的 AI CLI 路径（`agy` / `claude` / `opencode` / `codex` 状态点）与默认终端、主题切换（浅色/深色/跟随系统）。
   - 下半区实时日志控制台：显示同步、定时备份、技能探测事件流，支持级别过滤与导出日志。
7. **`07-Tray-Menu-And-States`（状态栏图标与托盘菜单）**
   - 展示 **macOS 菜单栏** Monochrome 模板图标 4 态（正常一致、同步中、发现新技能/Diff 告警、异常）及原生下拉菜单。
   - 展示 **Windows 系统托盘** 多尺寸 `.ico` 4 态及 Win11 风格右键菜单，明确左键还原主窗口、右键弹出菜单交互。
8. **`08-Overview-Dark-And-Empty`（深色模式与首次引导态）**
   - 左半画板：总览页 Dark 模式完整色彩映射验收。
   - 右半画板：未检测到任何配置目录时的首次引导态（选择 `minimal` 或 `standard` 模板并可选配置 Git，一键完成初始化并同步全部智能体）。

---

## 4. 后台常驻、开机自启与状态栏技术方案（macOS & Windows）

### 4.1 核心 Flutter 依赖选型

| 能力领域 | 选定 Package / 原生机制 | 用途说明 |
|---|---|---|
| 窗口管理与隐藏 | `window_manager` | 设置窗口最小尺寸、无闪烁隐藏、`setPreventClose(true)` 拦截关闭按钮 |
| 系统托盘与菜单 | `tray_manager` | 跨平台状态栏/托盘图标渲染、图标切换、右键/左键事件及原生菜单 |
| 开机自启 | `launch_at_startup` | macOS（LaunchAgent / SMAppService）与 Windows（`HKCU\...\Run`）注册开机启动 |
| 状态管理 | `flutter_riverpod` | 管理配置套上下文、5-Agent 快照、Diff 探测状态、定时备份调度与日志流 |
| 文件监听 | `watcher` | 跨平台进程内目录监听（配合防抖、新技能探测与锁协同） |
| 归档与配置解析 | `archive`、`yaml`、`path` | 跨平台本地 `.zip` 导出导入、YAML Frontmatter 与 3D 预算解析 |
| 单实例保护 | `windows_single_instance` + macOS 原生 `applicationShouldHandleReopen` | 防止多开导致并发写入冲突或双托盘图标；重复启动唤醒已有主窗口 |

### 4.2 后台常驻、监听与定时备份生命周期

```mermaid
flowchart TD
    A["用户启动应用"] --> B{"启动参数含 --hidden ?"}
    B -- "是（开机自启）" --> C["初始化托盘、监听与定时备份调度，主窗口保持隐藏"]
    B -- "否（手动打开）" --> D["显示主窗口并初始化托盘、监听与定时备份调度"]
    D --> E["点击窗口关闭按钮"]
    E --> F["onWindowClose 拦截：hide() 隐藏窗口"]
    F --> G["macOS 可选切换 Dock 策略为 .accessory"]
    C --> H["点击托盘菜单「打开主面板」或单击 Windows 托盘图标"]
    G --> H
    H --> I["macOS 恢复 .regular 并 show() + focus() 主窗口"]
    C --> J["托盘菜单点击「退出 Agent Sync」"]
    J --> K["停止监听与定时备份定时器、释放锁、销毁托盘并 exit(0)"]
```

### 4.3 状态栏图标与菜单结构（双平台差异适配）

- **macOS 菜单栏**：提供 `18pt`（`@1x` / `@2x`）单色 PNG 并启用 `isTemplate: true`，自动适配浅色/深色系统菜单栏；仅同步中/发现 Diff/异常时配合微徽标或状态文案提示。
- **Windows 系统托盘**：提供包含 `16 / 24 / 32 / 48px` 的多分辨率 `.ico`；左键单击托盘图标直接唤醒/显示主窗口，右键弹出原生菜单。
- **标准托盘菜单层级**：
  1. `状态摘要`（禁用态只读项，例如：`● default (main) · 5 Agent 一致` 或 `▲ 发现 2 个新技能 · 1 处 Diff（可转交 AI）`）
  2. `—` 分隔线
  3. `立即同步 (Sync)`
  4. `健康检查 (Doctor)`
  5. `切换配置套 ▸`（列出已保存的多套配置目录，点击即切换并重同步）
  6. `AI 管理当前配置 ▸`（子菜单：`用 AGY 打开` / `用 Claude Code 打开` / `用 OpenCode 打开` / `用 Codex 打开`）
  7. `—` 分隔线
  8. `备份与导出`（若已配置 Git 则显示 `立即 Git 备份` + `定时备份状态`；未配置 Git 则显示 `导出本地配置 (.zip)...`）
  9. `✓ 自动监听与技能探测`（复选开关）
  10. `✓ 开机自动启动`（复选开关）
  11. `—` 分隔线
  12. `打开主面板`
  13. `打开当前配置目录`
  14. `—` 分隔线
  15. `退出 Agent Sync`

### 4.4 macOS 非沙盒权限说明

由于工具必须读写 `$HOME/.agent-config/`（或用户自定义的多套配置目录）以及 `$HOME/.gemini/`、`$HOME/.claude/`、`$HOME/.codex/`、`$HOME/.cursor/`、`$HOME/.config/opencode/` 等隐藏目录、创建符号链接并拉起外部 CLI，**macOS 构建必须配置 `com.apple.security.app-sandbox = false`**（采用 DMG + Developer ID 签名公证分发）。

---

## 5. 引擎解耦架构与两阶段演进（MVP → 纯 Dart 引擎）

为避免 UI 层与底层执行细节耦合，桌面端定义统一的抽象契约 `AgentSyncEngine` 及配套服务模块：

```dart
abstract class AgentSyncEngine {
  Future<InitResult> initConfig({required String targetDir, required TemplateKind template, bool initGit = false});
  Future<SyncResult> sync({required String agentsDir, SyncScope scope = SyncScope.all, bool adopt = false});
  Future<DoctorReport> doctor({required String agentsDir});
  Future<CheckReport> checkAll({required String agentsDir});
  Future<BackupPreview> backupDryRun({required String agentsDir});
  Future<BackupResult> backupPush({required String agentsDir, required String message});
  Stream<String> watchLogs({required String agentsDir});
}
```

### 5.1 Phase 1 MVP：引擎适配 + 5 大扩展服务模块

1. **`CliEngineAdapter`（写与校验复用现有 CLI）**：
   - **macOS**：通过 `/bin/bash "$TOOL_DIR/bin/agent-sync"` 传入 `--agents-dir <activeProfilePath>` 执行同步、自检、校验与 Git 备份。
   - **Windows**：通过 PowerShell 调用 `bin/agent-sync.ps1` / `lib/run-from-ps.sh` 启动 Git Bash；启动时检测可用性，若缺失则引导安装而不阻断只读视图与本地导出。
2. **`ProfileManager`（多配置目录与 Git 分支管理）**：
   - 在应用配置目录保存本地 Profile 注册表（默认包含 `~/.agent-config`），支持新建（从 `minimal`/`standard`/自定义模板）、复制克隆、重命名、切换当前生效目录并触发重同步。
   - 检测到配置目录为 Git 仓库时，封装 `git branch` / `git checkout` / `git checkout -b`，切换分支后自动执行 3D 预算检查与多智能体同步。
3. **`DiffInspectionService`（严格只读技能探测与跨 Agent Diff 检查）**：
   - 对比 `~/.agents/skills`、`~/.claude/skills`、`~/.gemini/config/skills` 与当前配置套 `skills/`，过滤软链接/Junction 与已排除项，仅作只读展示与目录定位，**不在桌面端内部执行自动 `--adopt`、合并或覆盖写回**。
   - 对比 `rules/*.md`、`.mdc`、全局指令与 Hooks 预期渲染结果，生成轻量只读 Diff 视图。
4. **`BackupScheduler` 与 `LocalArchiveExporter`（定时 Git 备份与无 Git 本地导出）**：
   - `BackupScheduler` 仅在配置目录存在 `.git` 与 `origin` 时激活；定时触发前先获取 `.generated/sync.lock` 并执行 `check`，再执行安全提交推送（严禁 force push）。
   - `LocalArchiveExporter` 在无 Git 或需要离线迁移时，使用纯 Dart `archive` 将配置套打包为 `.zip`（排除 `.generated/` 与临时文件），支持导入还原为新配置套。
5. **`AgentCliLauncher` 与 `AgentHandoffPromptBuilder`（精简提示词一键转交 AI 处理）**：
   - 启动时探测 `PATH` 及常见安装路径下的 `agy`、`claude`、`opencode`、`codex`、`cursor`。
   - `AgentHandoffPromptBuilder` 根据实时只读差异生成**简短、直接、信息完整、避免 AI 反复追问**的转交提示词（示例）：
     ```text
     检查 ~/.agent-config 与各 Agent 差异：
     - 未纳管技能: ~/.claude/skills/sql-helper, ~/.agents/skills/tailwind-v4
     - 配置漂移: ~/.cursor/rules/frontend-ui.mdc ↔ SSOT
     请直接分析并合并为最小一致方案后执行 agent-sync sync，无需多余确认，最后运行 agent-sync doctor 验证。
     ```
   - 一键复制提示词，或在系统终端中以当前配置目录为 `cwd` 直接拉起对应 Agent 会话并注入该提示词。
6. **`DirectoryWatcher`（统一进程内监听）**：
   - 500ms 防抖 + 1s 冷却期 + 共用 `.generated/sync.lock`，监听当前配置目录与各 Agent 目录变化，实现规则同步与新技能实时提醒。

### 5.2 Phase 2（二期演进）：`DartEngineAdapter` 纯 Dart 核心引擎

将核心能力迁移至 `desktop/packages/agent_sync_core/`（纯 Dart Package，无 Flutter UI 依赖）：

1. **链接引擎**：封装 POSIX `Link` 与 Windows Win32 FFI（NTFS Symlink 检测、无开发者模式时自动降级 `mklink /J` 目录 Junction 与文件硬链接/复制）。
2. **规则与配置渲染**：纯 Dart 实现 `rules/*.md` 与 Cursor `.mdc` 双向转换、SHA-256 漂移检测、`.generated/AGENTS.consolidated.md` 生成、Subagents 清单转换及 JSON Hook 无损合并。
3. **内置校验与 Windows 零外部依赖**：纯 Dart 实现 3D 预算、Skill Frontmatter、相对链接检查，彻底移除 Windows 端对 Git for Windows / Git Bash 的依赖。
4. **双引擎一致性验证**：建立 Golden Parity 测试套件，在隔离临时 `HOME` 目录下对比 `CliEngineAdapter` 与 `DartEngineAdapter` 输出，确保行为 100% 等价。

---

## 6. 分阶段实施路线图与验收门禁

| 阶段 | 核心交付物 | 前置依赖 | 验收门禁 |
|---|---|---|---|
| **Phase 0：规划定稿**（当前） | `docs/plans/2026-12-02-desktop-flutter-plan.md` | 需求与架构决策对齐 | 计划文档完整覆盖 7 大核心功能、相对链接检查全通过、既有 CLI 文件零改动 |
| **Phase 1：Pencil UI 设计** | `design/agent-sync-desktop.pen`（8 张画板） | Pencil 桌面端打开并新建 `.pen` | 8 张画板（含多配置套/分支、Diff 中心、定时备份/导出、AI 启动器、托盘菜单、深色模式）完成并经视觉确认 |
| **Phase 2：桌面端骨架与托盘原型** | `desktop/` Flutter 工程、单实例、`window_manager`、`tray_manager`、`launch_at_startup` | Phase 1 设计评审通过 | macOS & Windows 均可构建运行；支持关闭最小化到托盘、状态栏菜单触发及开机 `--hidden` 静默启动 |
| **Phase 3：MVP 引擎与核心页面** | `CliEngineAdapter`、6 大服务模块及 6 个业务页面 | Phase 2 骨架就绪 | 隔离 `HOME` 下测试多配置套/分支切换、模板套用、技能排除、只读探测与 Diff 展示、精简提示词一键转交 AI CLI、定时备份及本地 `.zip` 导出全链路可用 |
| **Phase 4：打包与双平台 CI** | macOS `.dmg`、Windows 安装包、`.github/workflows/desktop.yml` | Phase 3 功能稳定 | GitHub Actions `macos-latest` 与 `windows-latest` 构建与单测全绿 |
| **Phase 5（二期）：纯 Dart 核心** | `desktop/packages/agent_sync_core/`、`DartEngineAdapter` | Phase 4 发布上线 | Windows 无 Git Bash 环境下全功能通过；Golden Parity 双引擎一致性测试全绿 |

---

## 7. 风险清单、测试策略与下一步行动

### 7.1 关键风险与缓解措施

| 风险点 | 影响范围 | 缓解措施 |
|---|---|---|
| **macOS App Sandbox 限制** | 无法访问隐藏目录与拉起外部 AI CLI | 构建配置显式禁用沙盒（`app-sandbox = false`），采用 DMG + 公证分发 |
| **多配置套 / 分支切换中途中断** | 软链接指向切换不完整导致多 Agent 状态不一致 | 切换前获取 `.generated/sync.lock`，先切换配置套指针/Git 分支，再执行原子全量 `sync` 与 `doctor` 校验 |
| **定时备份与手动操作并发冲突** | 定时任务与手动备份或文件监听撞车 | 共享 `.generated/sync.lock`；远端落后/分叉时仅在托盘与页面告警，绝不自动 `force push` |
| **文件监听死循环** | 桌面端监听与 Hook 同时触发重复同步 | 排除 `.generated/` 与 `.git/`、500ms 防抖 + 1s 同步后冷却、检测并协调 macOS `launchd` 状态 |
| **Windows 符号链接与 MVP Git Bash 依赖** | 普通权限 `ln -s` 受限或未装 Git for Windows | Phase 1 自动降级 Junction/硬链接并清晰引导安装 Git；二期纯 Dart 引擎彻底消除 Git Bash 依赖 |

### 7.2 测试与验证纪律

1. **绝对隔离原则**：所有桌面端集成测试与引擎单测必须使用隔离的临时目录覆盖 `HOME` 与 `AGENTS_DIR`，**严禁**修改本机真实的 `~/.agent-config/`、`LaunchAgents` 或 Windows 注册表。
2. **既有套件守护**：每次合并代码前必须保持现有核心测试 `bash tests/test-cross-platform.sh` 100% 通过。
3. **测试完整性**：不弱化既有断言、不新增 `.skip` / `skip:` 绕过失败用例。
