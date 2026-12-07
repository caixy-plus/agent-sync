import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';

/// Quick launcher bar (`Qmyyb`) for `AGY`, `Claude Code`, `OpenCode`, `Codex`
/// launching in `cwd = activeProfile.path`.
class CliQuickLauncherBar extends StatelessWidget {
  const CliQuickLauncherBar({
    required this.cliStatuses,
    required this.onLaunch,
    this.onConfigureMissing,
    super.key,
  });

  final List<CliProbeStatus> cliStatuses;
  final ValueChanged<AgentKind> onLaunch;
  final VoidCallback? onConfigureMissing;

  static const List<AgentKind> _barAgents = <AgentKind>[
    AgentKind.agy,
    AgentKind.claude,
    AgentKind.opencode,
    AgentKind.codex,
    AgentKind.mcode,
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final statusByAgent = <AgentKind, CliProbeStatus>{
      for (final s in cliStatuses) s.agent: s,
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: t.borderSubtle),
      ),
      child: LayoutBuilder(
        builder: (BuildContext ctx, BoxConstraints constraints) {
          final titleRow = Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.terminal, size: 15, color: t.accentPrimary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '一键调用智能体管理当前配置目录',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.sans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary,
                  ),
                ),
              ),
            ],
          );

          final pills = Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              for (final agent in _barAgents)
                _CliPillButton(
                  agent: agent,
                  status: statusByAgent[agent],
                  onTap: () {
                    final available = statusByAgent[agent]?.isAvailable ?? false;
                    if (!available && onConfigureMissing != null) {
                      onConfigureMissing!();
                    } else {
                      onLaunch(agent);
                    }
                  },
                ),
            ],
          );

          if (constraints.maxWidth >= 600) {
            return Row(
              children: <Widget>[
                Expanded(child: titleRow),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.72,
                  ),
                  child: pills,
                ),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              titleRow,
              const SizedBox(height: 8),
              pills,
            ],
          );
        },
      ),
    );
  }
}

class _CliPillButton extends StatefulWidget {
  const _CliPillButton({
    required this.agent,
    required this.status,
    required this.onTap,
  });

  final AgentKind agent;
  final CliProbeStatus? status;
  final VoidCallback onTap;

  @override
  State<_CliPillButton> createState() => _CliPillButtonState();
}

class _CliPillButtonState extends State<_CliPillButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final available = widget.status?.isAvailable ?? false;
    final label = switch (widget.agent) {
      AgentKind.agy => 'AGY',
      AgentKind.claude => 'Claude Code',
      AgentKind.opencode => 'OpenCode',
      AgentKind.codex => 'Codex',
      AgentKind.cursor => 'Cursor',
      AgentKind.mcode => 'MiniMax Code',
    };
    final tooltip = available
        ? '在当前配置目录打开 $label (${widget.status?.resolvedPath ?? widget.agent.cliCommand})'
        : '未检测到 ${widget.agent.cliCommand} CLI。若已安装 CLI，请在「设置与日志」指定路径。';

    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(7),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: _hovered ? t.bgMuted : t.bgCanvas,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: t.borderSubtle),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: available ? t.statusHealthy : t.textMuted,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: t.sans(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: available ? t.textPrimary : t.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
