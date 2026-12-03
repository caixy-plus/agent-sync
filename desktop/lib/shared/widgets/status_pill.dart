import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// Semantic status pill matching `.pen` `n826xn` variants (`healthy`, `warning`,
/// `error`, `syncing`).
class StatusPill extends StatelessWidget {
  const StatusPill({
    required this.severity,
    this.label,
    this.compact = false,
    super.key,
  });

  final HealthSeverity severity;
  final String? label;
  final bool compact;

  String get _resolvedLabel =>
      label ??
      switch (severity) {
        HealthSeverity.healthy => '已一致',
        HealthSeverity.warning => '待处理',
        HealthSeverity.error => '异常',
        HealthSeverity.syncing => '同步中',
      };

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final (Color bg, Color fg) = switch (severity) {
      HealthSeverity.healthy => (t.statusHealthyTint, t.statusHealthy),
      HealthSeverity.warning => (t.statusWarningTint, t.statusWarning),
      HealthSeverity.error => (t.statusErrorTint, t.statusError),
      HealthSeverity.syncing => (t.accentTint, t.statusSyncing),
    };

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 8,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppMetrics.pillRadius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: fg,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              _resolvedLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.sans(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
