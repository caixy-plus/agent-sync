# 桌面端技能管理、下拉菜单与更新检查执行计划

> 开发获用户确认后，使用 [executing-plans](../../templates/standard/skills/executing-plans/SKILL.md) 按任务执行。本批需求已获确认，按勾选项实施与验证。

**目标**　让用户从显眼的入口管理共享技能，用统一的下拉菜单进行操作与选择，并查询 Agent Sync 的最新正式版。

**架构**　技能管理复用当前配置的共享技能清单、交互式终端和删除流程。应用更新检查独立于配置和引擎，使用桌面应用包的版本号与 GitHub Releases 的正式版标签比较。

**技术栈**　Flutter、Riverpod、现有桌面组件和 GitHub Releases API。后续实现可使用 `package_info_plus`、`pub_semver`、`http` 和 `url_launcher`，以仓库的 Flutter 版本和锁文件为准。

**需求来源**　用户提供的 Skills 页面、技能行菜单和配置下拉截图，以及[下方验收口径](#需求与验收)。当前本机与发布基线为 `v0.1.1`。

## 需求与验收

| 需求 | 验收口径 |
| --- | --- |
| 技能管理入口 | 「Skills 与规则」页头以「管理技能」作为新增、修改和删除的统一入口。移除排除矩阵列表中每行技能名旁的「⋯」。 |
| 新增和修改 | 选择智能体后启动交互式终端，由用户在对话中完成。修改需要明确当前配置与选中的技能。 |
| 单个技能删除 | 「管理技能」为每个共享技能显示带文字的「删除技能」入口，一次操作只处理选中的一个技能。 |
| 下拉菜单样式统一 | 桌面端同类操作菜单和选项下拉统一采用图二侧栏配置下拉的样式。目前已定位设置「默认终端」和定时备份的每周执行日。使用主题面板底色、细边框、小圆角、轻阴影和紧凑的选项行。 |
| 删除确认 | 确认框显示技能名和配置，并提示「同步后，此共享技能会从所有已同步的智能体中移除。请谨慎操作。」确认后保留可恢复备份并同步。通过 `agent-sync-cli` 操作的智能体须先征得用户确认，再调用 CLI 删除。 |
| 版本与检查更新 | 全局左侧栏底部、实时监听卡片下方显示当前应用版本和「检查更新」。各页面共用该入口。点击后显示检查进度和版本比较；发现新版本时可打开发布页，失败时可重试。 |
| 收起侧栏 | 顶部同一个按钮切换展开与收起，当前页与配置保持原位。收起后使用图标导航，左下角仍显示版本号与更新入口，悬停或键盘聚焦可看到操作名称。 |
| 后续需求 | 用户继续提出需求时，补充到本文件，分别记录场景、行为与验收条件。收齐后由用户确认本批执行范围。 |

## 执行约束

- 删除仅面向当前配置中的共享技能。新增和修改调用现有终端流程，命令仍由用户通过对话确认。
- 更新检查由用户主动触发。安装包通过正式发布页获取，由用户选择适合当前系统的包。
- 在临时 HOME 和配置中串行运行相关测试。桌面端原生依赖随安装包验证。

## 验收关注点

- 仅有排除规则、没有共享目录的技能名，只显示在排除矩阵。
- 管理窗口打开后切换配置，必须重新选择才能修改或删除。
- 取消删除后共享技能、备份目录和受管链接保持原状。确认后使用已有删除和同步逻辑。
- 菜单靠近窗口边缘或文字放大时，动作和选项仍完整可辨、可滚动访问，可通过键盘选择和关闭。
- 本机版本高于正式版或仅构建编号不同，提示当前没有可用更新。
- GitHub 请求超时、非成功响应或返回异常标签时，提示检查失败并允许重试。

## Task 1 · 将技能操作汇总到「管理技能」

**文件**

- 修改 [skills_screen.dart](../../desktop/lib/features/skills/skills_screen.dart) 中排除矩阵的页头动作。
- 在 [skills_exclusion_tab.dart](../../desktop/lib/features/skills/widgets/skills_exclusion_tab.dart) 移除技能行「⋯」。
- 新建 `desktop/lib/features/skills/widgets/skill_management_dialog.dart`，显示当前配置中的共享技能和操作。
- 复用 [skill_actions.dart](../../desktop/lib/features/skills/widgets/skill_actions.dart) 的终端选择与删除确认，以及 [skills_controller.dart](../../desktop/lib/features/skills/skills_controller.dart) 的配置检查。
- 扩展 [skills_screen_test.dart](../../desktop/test/widget/skills_screen_test.dart)，交付时更新[桌面使用说明](../../desktop/README.md)。

**接口**　`Future<void> showSkillManagement(BuildContext context, WidgetRef ref)` 从 `SkillsPageState.skills` 读取实际共享技能。选择动作后校验打开时的配置仍为当前配置，并确认技能仍存在。新增和修改交给 `showSkillConversation`，删除交给 `confirmSkillRemoval`。

- [x] 测试页头「管理技能」入口和排除矩阵中行菜单的移除。点「管理技能」能选择「新增技能」，并能对共享条目 `code-review` 看见「用智能体修改」和「删除技能」。只有排除规则的条目在管理窗口没有删除按钮。
- [x] 先运行 `cd desktop && flutter test --no-pub --concurrency=1 test/widget/skills_screen_test.dart`。新增用例预期因管理入口缺失或行菜单仍出现而失败。
- [x] 实现管理对话框并接入现有动作，移除排除矩阵中的行菜单和对应回调。管理窗口展示实际目录名，取消时不调用 CLI。配置切换后，旧窗口的选择提示用户重新打开管理入口。
- [x] 从「管理技能」验证原有修改和删除流程。新增和修改分别启动交互式终端。删除需检查确认文案，取消时没有删除调用，确认时只对选中的配置及技能调用一次删除并同步。
- [x] 按同一命令复跑 Skills 页面测试。在 `840×560` 的窄窗口和放大文字下验证入口、管理列表和确认框可见。删除引擎行为使用 `bash tests/test-skill-commands.sh "$PWD/bin/agent-sync"` 在仓库根目录验证。

## Task 2 · 将桌面端同类下拉菜单统一为图二样式

**已定位入口**

- 侧栏配置切换菜单是样式基准，包括右侧的当前项勾选标记。[app_shell.dart](../../desktop/lib/shared/widgets/app_shell.dart)
- 「设置与日志」中的「默认终端」。[residency_settings_card.dart](../../desktop/lib/features/settings/widgets/residency_settings_card.dart)
- 「备份与导出」中，定时备份设为每周时显示的执行日选择。[scheduled_backup_card.dart](../../desktop/lib/features/backup/widgets/scheduled_backup_card.dart)

**共用样式**　沿用各入口的触发方式、选择状态和业务回调。共用菜单面板与选项行的主题样式，菜单宽度按触发器、内容和可用空间确定。选项下拉用勾选标记显示当前值，操作项按用途显示左侧图标。

- [x] 执行前复查 `desktop/lib` 中的操作菜单、选项下拉和自定义弹层，把同类入口补进上面的清单。
- [x] 补用例，检查默认终端和每周执行日的当前值标记与选中后的保存行为。先运行涉及的页面测试，确认样式或选中标记尚未对齐时用例失败。
- [x] 对齐配置下拉的面板参数，使用 `bgSurface`、`borderSubtle`、9 像素圆角、4 级阴影和 4 像素菜单内边距，配合透明色调叠层。各入口使用相同的悬停、键盘焦点和减少动态效果设置。
- [x] 按清单查看亮色和暗色主题截图，在默认大小和 `840×560` 放大文字时核对面板、锚点、可读性与滚动。用键盘验证选中、确认和 Esc 关闭。
- [x] 在 `desktop/` 用 `flutter test --no-pub --concurrency=1` 逐个运行 `test/widget/app_shell_and_navigation_test.dart`、`test/widget/settings_screen_test.dart` 和 `test/widget/backup_screen_test.dart`。核对配置切换、终端选择及备份星期设置仍按对应入口生效。

## Task 3 · 在左下角显示版本并检查正式版更新

**文件**

- 在 [app_shell.dart](../../desktop/lib/shared/widgets/app_shell.dart) 的侧栏底部接入版本和更新入口。
- 新建 `desktop/lib/features/settings/update_check.dart` 处理 HTTP 和版本比较，`desktop/lib/features/settings/widgets/update_check_dialog.dart` 展示结果。
- 调整 [桌面依赖声明](../../desktop/pubspec.yaml) 和锁文件，更新 Flutter 生成的桌面插件注册。
- 新建 `desktop/test/update_check_test.dart`，扩展 [app_shell_and_navigation_test.dart](../../desktop/test/widget/app_shell_and_navigation_test.dart)。

**接口**　`Future<UpdateCheckResult> UpdateChecker.check(String installedVersion)` 返回当前版本、最新正式版和可选的发布页地址。应用壳读取应用包版本供侧栏显示，点击更新入口后调用检查接口。

- [x] 增加回环 HTTP 测试。以 `0.1.9` 对比 GitHub 标签 `v0.1.10` 时应提供正确的发布页。以 `0.1.10+42` 或 `0.2.0` 对比同一标签时应无更新。异常状态码、超时和无效标签应返回检查失败。
- [x] 增加应用壳用例，验证切换页面时左下角仍显示当前版本和检查入口，进入页面时尚未发起请求。点击后显示进度，失败后可重试，新版结果显示版本号和「打开发布页」。先运行用例，确认缺少入口和检查行为时用例失败。
- [x] 从应用包读取版本，访问 GitHub 的 `repos/caixy-plus/agent-sync/releases/latest`，将单次查询限制在 10 秒内。比较时忽略构建编号，对稳定标签构造官方 GitHub 发布页地址。界面在检查期间限制重复请求，允许关闭窗口。
- [x] 在 `desktop/` 顺序运行 `flutter test --no-pub --concurrency=1 test/update_check_test.dart` 和 `flutter test --no-pub --concurrency=1 test/widget/app_shell_and_navigation_test.dart`。配合 `flutter analyze --no-pub` 检查相关文件。
- [x] 用实际 GitHub 正式版验证版本查询，核对 macOS Release 应用包的版本字段，并通过平台通道模拟验证浏览器调用和失败回退。
- [ ] 按[安装包说明](../../desktop/README.md#package-installers)验收 Windows 和 Linux 的原生安装包，并在目标平台手动验证系统浏览器跳转。

## Task 4 · 统一侧栏展开与收起

**文件**　复用 [app_shell.dart](../../desktop/lib/shared/widgets/app_shell.dart) 的侧栏、顶部切换按钮和平台快捷键。在 [app_shell_and_navigation_test.dart](../../desktop/test/widget/app_shell_and_navigation_test.dart) 验证两种状态。

- [x] 补展开与收起用例，从同一个顶部按钮来回切换，验证当前页面、活动配置、左下角版本和更新入口仍可用。用现有快捷键走同一条切换路径。
- [x] 收起时沿用现有的 72 像素图标栏，保留当前导航项高亮。配置与监听状态显示为图标，底部显示紧凑版本号和带「检查更新」提示的按钮。监听与更新使用同为 `48×37` 像素的外框和 `16×16` 像素的图标，沿图标栏中线居中对齐。展开与收起共用更新动作和对话框。
- [x] 验证最小窗口 `840×560`、放大文字和减少动态效果时，顶部按钮、导航和底部更新入口都可访问。顺序运行 `flutter test --no-pub --concurrency=1 test/widget/app_shell_and_navigation_test.dart`，并在亮暗主题分别检查布局。

## 本地验证结果

- 桌面组件与单元测试共 176 项通过，端到端测试共 240 项通过。
- macOS ARM64 Release 构建、签名校验和内置 CLI 版本校验通过。
- 更新检查通过匿名请求 GitHub 验证了当前正式版。静态分析、指令预算和文档链接检查通过。

## 后续需求收集

收到新需求后，在此追加「用户场景、期望操作、验收条件、任务依赖」。可独立验收的需求新增任务，并在开始开发前核对任务顺序和本批范围。
