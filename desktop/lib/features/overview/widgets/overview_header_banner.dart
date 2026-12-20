import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/providers/workspace_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/status_pill.dart';

/// Header bar for `01-Overview-Light` / `08a-Overview-Dark` with responsive
/// `Wrap` fallback below `620px` usable width.
class OverviewHeaderBanner extends StatelessWidget {
  const OverviewHeaderBanner({
    required this.snapshot,
    required this.onRunDoctor,
    required this.onSyncNow,
    this.onTapStatus,
    super.key,
  });

  final WorkspaceSnapshot snapshot;
  final VoidCallback onRunDoctor;
  final VoidCallback onSyncNow;
  final VoidCallback? onTapStatus;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final active = snapshot.activeProfile;
    final branch = snapshot.activeGitStatus?.isGitRepo == true
        ? (snapshot.activeGitStatus!.detachedHead
            ? 'detached'
            : (snapshot.activeGitStatus!.currentBranch ?? 'main'))
        : '本地模式';
    final syncRelative = _formatRelativeSync(snapshot.lastSyncedAt);
    final subtitleText = active == null
        ? '未激活配置目录'
        : '当前配置套 ${active.path} ($branch) · $syncRelative';

    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '多智能体配置总览',
          style: t.sans(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: t.textPrimary,
          ),
        ),
        const SizedBox(height: 3),
        Tooltip(
          message: subtitleText,
          child: Text(
            subtitleText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.sans(
              fontSize: 12,
              color: t.textSecondary,
            ),
          ),
        ),
      ],
    );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Tooltip(
          message: snapshot.statusTooltip,
          child: InkWell(
            onTap: onTapStatus != null &&
                    snapshot.overallHealth != HealthSeverity.healthy &&
                    snapshot.overallHealth != HealthSeverity.syncing
                ? onTapStatus
                : null,
            borderRadius: BorderRadius.circular(AppMetrics.pillRadius),
            child: StatusPill(
              severity: snapshot.overallHealth,
              label: snapshot.statusLabel,
              compact: true,
            ),
          ),
        ),
        AppButton.secondary(
          label: '健康检查',
          icon: Icons.health_and_safety_outlined,
          tooltip: '运行 agent-sync doctor',
          isLoading: snapshot.isDoctorRunning,
          onPressed: snapshot.isSyncing || snapshot.needsOnboarding
              ? null
              : onRunDoctor,
        ),
        AppButton.primary(
          label: '立即同步',
          icon: Icons.sync,
          isLoading: snapshot.isSyncing,
          onPressed: snapshot.needsOnboarding ? null : onSyncNow,
        ),
      ],
    );

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        if (constraints.maxWidth >= 620) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(child: left),
              const SizedBox(width: 12),
              actions,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            left,
            const SizedBox(height: 10),
            actions,
          ],
        );
      },
    );
  }

  static String _formatRelativeSync(DateTime? lastSyncedAt) {
    if (lastSyncedAt == null) return '尚未同步';
    final diff = DateTime.now().difference(lastSyncedAt);
    if (diff.inSeconds < 60) return '刚刚同步';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前同步';
    if (diff.inHours < 24) return '${diff.inHours} 小时前同步';
    return '${diff.inDays} 天前同步';
  }
}
