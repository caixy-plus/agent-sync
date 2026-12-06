import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/providers/workspace_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/services/home_path_display.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/status_pill.dart';

/// Responsive agent cards plus a trailing `模板与备份概览` card (`NFwxk`).
/// Uses 3 columns for `maxWidth >= 660` (`980x660`) and 2 columns below
/// (`840x560`) so cards never overflow horizontally.
class AgentStatusGrid extends StatelessWidget {
  const AgentStatusGrid({
    required this.snapshot,
    required this.homeDir,
    required this.onTapAgent,
    required this.onTapTemplateQuickCard,
    super.key,
  });

  final WorkspaceSnapshot snapshot;
  final String homeDir;
  final ValueChanged<AgentTargetStatus> onTapAgent;
  final VoidCallback onTapTemplateQuickCard;

  @override
  Widget build(BuildContext context) {
    final agents = snapshot.agentStatuses;

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        final cols = constraints.maxWidth >= 660 ? 3 : 2;
        const gap = AppMetrics.spaceMd - 2;
        final itemWidth = (constraints.maxWidth - gap * (cols - 1)) / cols;

        final cards = <Widget>[
          for (final status in agents)
            SizedBox(
              width: itemWidth,
              child: _AgentCard(
                status: status,
                isSyncing: snapshot.isSyncing,
                homeDir: homeDir,
                onTap: () => onTapAgent(status),
              ),
            ),
          SizedBox(
            width: itemWidth,
            child: _TemplateQuickCard(
              snapshot: snapshot,
              onTap: onTapTemplateQuickCard,
            ),
          ),
        ];

        // Group into rows with IntrinsicHeight so cards in each row share height cleanly.
        final rows = <Widget>[];
        for (var i = 0; i < cards.length; i += cols) {
          final slice = cards.sublist(
            i,
            (i + cols).clamp(0, cards.length),
          );
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (var j = 0; j < slice.length; j++) ...<Widget>[
                    if (j > 0) const SizedBox(width: gap),
                    Expanded(child: slice[j]),
                  ],
                  for (var k = slice.length; k < cols; k++) ...<Widget>[
                    const SizedBox(width: gap),
                    const Expanded(child: SizedBox.shrink()),
                  ],
                ],
              ),
            ),
          );
          if (i + cols < cards.length) {
            rows.add(const SizedBox(height: gap));
          }
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }
}

class _AgentCard extends StatelessWidget {
  const _AgentCard({
    required this.status,
    required this.isSyncing,
    required this.onTap,
    required this.homeDir,
  });

  final AgentTargetStatus status;
  final bool isSyncing;
  final String homeDir;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final s = status;
    final cardTitle = switch (s.agent) {
      AgentKind.agy => 'Antigravity (AGY)',
      AgentKind.claude => 'Claude Code',
      AgentKind.codex => 'Codex',
      AgentKind.cursor => 'Cursor',
      AgentKind.mcode => 'MiniMax Code',
      AgentKind.opencode => 'OpenCode',
    };
    final pathHint = abbreviateHomePath(s.configRoot, homeDir);

    final effectiveSeverity = isSyncing ? HealthSeverity.syncing : s.health;
    final pillLabel = isSyncing
        ? '同步中'
        : switch (s.health) {
            HealthSeverity.healthy => '已同步',
            HealthSeverity.syncing => '同步中',
            HealthSeverity.warning => '待处理',
            HealthSeverity.error => s.instructionState ==
                    InstructionLinkState.missing
                ? '链接缺失'
                : '异常',
          };

    // D5: consistent skills exclusion text
    final skillsMeta = s.excludedSkillsCount > 0
        ? '${s.skillsCount} 技能 (已排除 ${s.excludedSkillsCount})'
        : '${s.skillsCount} 技能';

    final secondaryMeta = switch (s.agent) {
      AgentKind.agy || AgentKind.claude =>
        '${s.rulesCount} Rules · ${s.subagentsCount} Agents',
      AgentKind.codex => s.rulesConsolidated ? '已合并规则' : '直接链接',
      AgentKind.cursor => '${s.rulesCount} .mdc 规则',
      AgentKind.mcode => '${s.subagentsCount} Agents · 不含指令与规则',
      AgentKind.opencode => s.rulesConsolidated ? '已合并规则' : '直接链接',
    };

    return AppCard(
      onTap: onTap,
      hoverBorderColor: t.accentPrimary.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  cardTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.sans(
                    fontSize: AppMetrics.fontLabel,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: AppMetrics.spaceXs),
              StatusPill(
                severity: effectiveSeverity,
                label: pillLabel,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Tooltip(
            message: s.configRoot,
            child: Text(
              pathHint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.tabularMono(
                fontSize: AppMetrics.fontCaption,
                color: t.textMuted,
              ),
            ),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: 4,
            children: <Widget>[
              Text(
                skillsMeta,
                style: t.tabularMono(
                  fontSize: AppMetrics.fontCaption,
                  color: t.textSecondary,
                ),
              ),
              Text(
                secondaryMeta,
                style: t.tabularMono(
                  fontSize: AppMetrics.fontCaption,
                  color: t.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TemplateQuickCard extends StatelessWidget {
  const _TemplateQuickCard({
    required this.snapshot,
    required this.onTap,
  });

  final WorkspaceSnapshot snapshot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final active = snapshot.activeProfile;
    final templateName = active?.templateSource ?? 'custom';
    final gitSummary = snapshot.activeGitStatus?.isGitRepo == true
        ? (snapshot.activeGitStatus!.hasOriginRemote
            ? 'Git origin 已连接'
            : '本地 Git 仓库')
        : '本地模式（可导出 .zip）';

    return AppCard(
      color: t.accentTint,
      onTap: onTap,
      hoverBorderColor: t.accentPrimary.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(
            '模板与备份概览',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.sans(
              fontSize: AppMetrics.fontLabel,
              fontWeight: FontWeight.w600,
              color: t.textPrimary,
            ),
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            '模板: $templateName · $gitSummary',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.sans(
              fontSize: AppMetrics.fontCaption,
              color: t.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            '切换配置套 / 分支 →',
            style: t.sans(
              fontSize: AppMetrics.fontCaption,
              fontWeight: FontWeight.w600,
              color: t.accentPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
