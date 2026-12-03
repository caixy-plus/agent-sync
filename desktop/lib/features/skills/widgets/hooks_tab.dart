import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/core_providers.dart';
import '../../../app/providers/workspace_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/status_pill.dart';
import '../skills_controller.dart';

/// Tab 3 (`03d-Skills-Hooks`, `J9q4kK`): Live 5-agent `AgentTargetStatus.hookStatus`
/// matrix (`configPath`, `events`, `registered`) + `立即修复同步`.
///
/// Reconciled per D3: renders live `HookStatus` from `AgentTargetParser`.
class HooksTab extends ConsumerWidget {
  const HooksTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final snapshot = ref.watch(workspaceControllerProvider);
    final opener = ref.read(desktopOpenerProvider);
    final agents = snapshot.agentStatuses;
    final missingCount =
        agents.where((AgentTargetStatus a) => !a.hookStatus.registered).length;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Summary Card (`OlcEK`)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: t.bgSurface,
              borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
              border: Border.all(color: t.borderSubtle),
            ),
            child: LayoutBuilder(
              builder: (BuildContext ctx, BoxConstraints constraints) {
                final textWidget = Text(
                  '生命周期守护脚本: hooks/agents-md-hook.sh & hooks/opencode-plugin.js',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.tabularMono(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: t.textPrimary,
                  ),
                );
                final actions = Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    StatusPill(
                      severity: missingCount == 0
                          ? HealthSeverity.healthy
                          : HealthSeverity.warning,
                      label: missingCount == 0
                          ? '${agents.length} 个智能体均已挂载'
                          : '$missingCount 个待修复',
                      compact: true,
                    ),
                    if (missingCount > 0)
                      AppButton.primary(
                        label: '立即修复同步',
                        icon: Icons.build_outlined,
                        compact: true,
                        isLoading: snapshot.isSyncing,
                        onPressed: () => ref
                            .read(skillsControllerProvider.notifier)
                            .repairHooksSync(),
                      ),
                  ],
                );
                if (constraints.maxWidth >= 600) {
                  return Row(
                    children: <Widget>[
                      Expanded(child: textWidget),
                      const SizedBox(width: 12),
                      actions,
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    textWidget,
                    const SizedBox(height: 8),
                    actions,
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 12),

          // Matrix Card (`w3Mnoj`)
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: t.bgSurface,
              borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
              border: Border.all(color: t.borderSubtle),
            ),
            child: LayoutBuilder(
              builder: (BuildContext ctx, BoxConstraints box) {
                final tableWidth = box.maxWidth < 660 ? 660.0 : box.maxWidth;
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: tableWidth,
                    child: Column(
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: t.bgSidebar,
                            border: Border(
                              bottom: BorderSide(color: t.borderSubtle),
                            ),
                          ),
                          child: Row(
                            children: <Widget>[
                              _hdr(t, '智能体', 130),
                              Expanded(
                                child: Text(
                                  '配置文件路径',
                                  style: t.sans(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: t.textSecondary,
                                  ),
                                ),
                              ),
                              _hdr(t, '挂载事件', 160),
                              _hdr(t, '状态', 86),
                              _hdr(t, '操作', 110),
                            ],
                          ),
                        ),
                        for (final agent in agents)
                          _HookRow(
                            status: agent,
                            isSyncing: snapshot.isSyncing,
                            onOpenConfig: () =>
                                opener.openFile(agent.hookStatus.configPath),
                            onRepair: () => ref
                                .read(skillsControllerProvider.notifier)
                                .repairHooksSync(),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  static Widget _hdr(AppThemeTokens t, String label, double width) {
    return SizedBox(
      width: width,
      child: Text(
        label,
        style: t.sans(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: t.textSecondary,
        ),
      ),
    );
  }
}

class _HookRow extends StatelessWidget {
  const _HookRow({
    required this.status,
    required this.isSyncing,
    required this.onOpenConfig,
    required this.onRepair,
  });

  final AgentTargetStatus status;
  final bool isSyncing;
  final VoidCallback onOpenConfig;
  final VoidCallback onRepair;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hook = status.hookStatus;
    final eventsLabel =
        hook.events.isEmpty ? '未配置事件' : hook.events.join(' / ');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.borderSubtle)),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 130,
            child: Text(
              status.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.sans(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: t.textPrimary,
              ),
            ),
          ),
          Expanded(
            child: Tooltip(
              message: hook.configPath,
              child: Text(
                hook.configPath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.tabularMono(fontSize: 10, color: t.textSecondary),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 160,
            child: Tooltip(
              message: eventsLabel,
              child: Text(
                eventsLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.tabularMono(fontSize: 10, color: t.textSecondary),
              ),
            ),
          ),
          SizedBox(
            width: 86,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: hook.error ?? (hook.registered ? '已挂载' : '未挂载'),
                child: StatusPill(
                  severity: hook.registered
                      ? HealthSeverity.healthy
                      : HealthSeverity.warning,
                  label: hook.registered ? '已挂载' : '缺失',
                  compact: true,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 110,
            child: Wrap(
              spacing: 6,
              children: <Widget>[
                AppButton.secondary(
                  label: '打开',
                  compact: true,
                  onPressed: onOpenConfig,
                ),
                if (!hook.registered)
                  AppButton.accentSoft(
                    label: '修复',
                    compact: true,
                    isLoading: isSyncing,
                    onPressed: onRepair,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
