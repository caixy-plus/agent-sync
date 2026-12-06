import 'package:flutter/material.dart';

import '../../../app/providers/workspace_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/page_header.dart';
import '../../../shared/widgets/status_pill.dart';

/// Header bar for `01-Overview-Light` / `08a-Overview-Dark` with responsive
/// fallback below `620px` usable width.
class OverviewHeaderBanner extends StatelessWidget {
  const OverviewHeaderBanner({
    required this.snapshot,
    required this.onRunDoctor,
    required this.onSyncNow,
    super.key,
  });

  final WorkspaceSnapshot snapshot;
  final VoidCallback onRunDoctor;
  final VoidCallback onSyncNow;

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

    return PageHeader(
      title: '多智能体配置总览',
      breakpoint: 620,
      subtitleWidget: Tooltip(
        message: subtitleText,
        child: Text(
          subtitleText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.sans(
            fontSize: AppMetrics.fontBody,
            color: t.textSecondary,
          ),
        ),
      ),
      actions: <Widget>[
        StatusPill(
          severity: snapshot.overallHealth,
          label: snapshot.statusLabel,
          compact: true,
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
