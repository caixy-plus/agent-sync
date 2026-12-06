import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/core_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/empty_state_view.dart';
import '../../../shared/widgets/status_pill.dart';
import '../skills_controller.dart';

/// Tab 2 (`03c-Skills-Subagents`, `p5h7v`): `agents/*.md` table/cards showing
/// model, description, AGY/Claude mapped tools, and frontmatter validation.
///
/// MiniMax Code creates each agent once and preserves subsequent local edits.
class SubagentsTab extends ConsumerWidget {
  const SubagentsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final state = ref.watch(skillsControllerProvider);
    final opener = ref.read(desktopOpenerProvider);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Info Bar (`A9Gvg`) — D2 reconciled copy
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: t.accentTint,
              borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
              border: Border.all(color: t.borderSubtle),
            ),
            child: Row(
              children: <Widget>[
                Icon(Icons.info_outline, size: 15, color: t.accentPrimary),
                const SizedBox(width: AppMetrics.spaceSm),
                Expanded(
                  child: Text(
                    '自定义 Subagents (agents/*.md) 自动分发至 AGY 与 Claude Code；MiniMax Code 仅首次创建；工具权限与只读约束按各智能体格式渲染。',
                    style: t.sans(
                      fontSize: AppMetrics.fontBody,
                      color: t.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),

          if (state.subagents.isEmpty)
            const EmptyStateView(
              icon: Icons.smart_toy_outlined,
              title: '暂无自定义 Subagent (agents/*.md)',
              subtitle:
                  '在配置目录 agents/ 下创建带 frontmatter 的 Subagent 定义文件后，同步时将自动分发至 AGY 与 Claude Code；MiniMax Code 仅首次创建。',
            )
          else
            Column(
              children: <Widget>[
                for (var i = 0; i < state.subagents.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: AppMetrics.spaceMd),
                  _SubagentCard(
                    subagent: state.subagents[i],
                    onOpen: () => opener.openFile(state.subagents[i].path),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _SubagentCard extends StatelessWidget {
  const _SubagentCard({required this.subagent, required this.onOpen});

  final SubagentFile subagent;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final valid = subagent.isValid;
    final mappedTools = <String>{
      ...subagent.mappedAgyTools,
      ...subagent.mappedClaudeTools,
      ...subagent.mappedMcodeTools,
    }.toList();

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints constraints) {
              final left = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(
                        subagent.fileName,
                        style: t.tabularMono(
                          fontSize: AppMetrics.fontLabel,
                          fontWeight: FontWeight.w600,
                          color: t.textPrimary,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: t.bgMuted,
                          borderRadius: BorderRadius.circular(
                            AppMetrics.chipRadius,
                          ),
                        ),
                        child: Text(
                          'model: ${subagent.model ?? 'inherit'}',
                          style: t.tabularMono(
                            fontSize: AppMetrics.fontMicro,
                            color: t.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (subagent.description.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      subagent.description,
                      style: t.sans(
                        fontSize: AppMetrics.fontCaption,
                        color: t.textSecondary,
                      ),
                    ),
                  ],
                ],
              );

              final right = Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Tooltip(
                    message: subagent.validationErrors.isEmpty
                        ? 'Frontmatter 校验通过'
                        : subagent.validationErrors.join('\n'),
                    child: StatusPill(
                      severity: valid
                          ? HealthSeverity.healthy
                          : HealthSeverity.error,
                      label: valid ? '格式有效' : 'YAML 错误',
                      compact: true,
                    ),
                  ),
                  AppButton.secondary(
                    label: '打开文件',
                    compact: true,
                    onPressed: onOpen,
                  ),
                ],
              );

              if (constraints.maxWidth >= 560) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(child: left),
                    const SizedBox(width: AppMetrics.spaceMd),
                    right,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  left,
                  const SizedBox(height: AppMetrics.spaceSm),
                  right,
                ],
              );
            },
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '工具权限:',
                style: t.sans(
                  fontSize: AppMetrics.fontCaption,
                  color: t.textMuted,
                ),
              ),
              if (mappedTools.isEmpty)
                Text(
                  '默认继承',
                  style: t.tabularMono(
                    fontSize: AppMetrics.fontMicro,
                    color: t.textSecondary,
                  ),
                )
              else
                for (final tool in mappedTools)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: t.bgCanvas,
                      borderRadius: BorderRadius.circular(
                        AppMetrics.chipRadius,
                      ),
                      border: Border.all(color: t.borderSubtle),
                    ),
                    child: Text(
                      tool,
                      style: t.tabularMono(
                        fontSize: AppMetrics.fontMicro,
                        color: t.textPrimary,
                      ),
                    ),
                  ),
              const SizedBox(width: AppMetrics.spaceXs),
              Text(
                '分发目标: AGY · Claude · MCode（仅创建）',
                style: t.sans(
                  fontSize: AppMetrics.fontCaption,
                  color: t.textMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
