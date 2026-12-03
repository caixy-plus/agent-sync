import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/status_pill.dart';

/// Left bottom summary card (`Dakhm`) highlighting read-only unmanaged skills
/// and cross-agent drift detected by `DiffInspectionService`.
class QuickDiffSummaryCard extends StatelessWidget {
  const QuickDiffSummaryCard({
    required this.diffOverview,
    required this.onOpenDiffCenter,
    super.key,
  });

  final DiffOverview? diffOverview;
  final VoidCallback onOpenDiffCenter;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final overview = diffOverview;
    final unmanagedCount = overview?.unmanagedSkills.length ?? 0;
    final driftCount = overview?.driftFiles.length ?? 0;
    final errCount = overview?.agentErrors.length ?? 0;
    final total = unmanagedCount + driftCount;

    final severity = errCount > 0
        ? HealthSeverity.error
        : (total > 0 ? HealthSeverity.warning : HealthSeverity.healthy);
    final pillLabel = total > 0
        ? '$unmanagedCount 新技能 · $driftCount Diff'
        : (errCount > 0 ? '$errCount 项读取异常' : '全部一致');

    final bullets = <String>[];
    if (overview != null) {
      for (final skill in overview.unmanagedSkills.take(2)) {
        bullets.add('${skill.agentLabel} 存在未纳管技能: ${skill.name}');
      }
      for (final diff in overview.driftFiles.take(4 - bullets.length)) {
        bullets.add('${diff.agent.displayName}: ${diff.summary}');
      }
      for (final err in overview.agentErrors.take(4 - bullets.length)) {
        bullets.add('${err.scope}: ${err.message}');
      }
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '一致性探测提醒',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.sans(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              StatusPill(
                severity: severity,
                label: pillLabel,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (bullets.isEmpty)
            Row(
              children: <Widget>[
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: t.statusHealthy,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '5 个智能体配置与技能均已一致，无未纳管目录或文件漂移。',
                    style: t.sans(
                      fontSize: 11,
                      color: t.textSecondary,
                    ),
                  ),
                ),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final line in bullets) ...<Widget>[
                  InkWell(
                    onTap: onOpenDiffCenter,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: errCount > 0 && total == 0
                                  ? t.statusError
                                  : t.statusWarning,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              line,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.sans(
                                fontSize: 11,
                                color: t.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                InkWell(
                  onTap: onOpenDiffCenter,
                  child: Text(
                    '前往差异中心查看详情 →',
                    style: t.sans(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: t.accentPrimary,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
