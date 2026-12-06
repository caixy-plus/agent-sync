import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/budget_meter.dart';
import '../../../shared/widgets/status_pill.dart';

/// Right bottom summary card (`TgF7k`) displaying 3D instruction budget health
/// evaluated via `BudgetCalculator.evaluateWorkspace(..., includeConsolidatedIfPresent: false)`.
class BudgetHealthCard extends StatelessWidget {
  const BudgetHealthCard({
    required this.budgetMetrics,
    this.onTapRulesTab,
    super.key,
  });

  final BudgetMetrics? budgetMetrics;
  final VoidCallback? onTapRulesTab;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final primary = budgetMetrics?.primaryFile;
    final overall = budgetMetrics?.overallStatus ?? BudgetStatus.healthy;

    final severity = switch (overall) {
      BudgetStatus.healthy => HealthSeverity.healthy,
      BudgetStatus.warning => HealthSeverity.warning,
      BudgetStatus.error => HealthSeverity.error,
    };
    final pillLabel = switch (overall) {
      BudgetStatus.healthy => '达标',
      BudgetStatus.warning => '接近上限',
      BudgetStatus.error => '超限',
    };

    final lines = primary?.lines ?? 0;
    final maxLines = primary?.maxLines ?? BudgetCalculator.defaultMaxLines;
    final bytes = primary?.bytes ?? 0;
    final maxBytes = primary?.maxBytes ?? BudgetCalculator.defaultMaxBytes;
    final maxLineChars = primary?.maxLineChars ?? 0;
    final maxAllowedLineChars =
        primary?.maxAllowedLineChars ?? BudgetCalculator.defaultMaxLineChars;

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
                  '3D 指令预算健康度',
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
          BudgetMeter(
            label: '行数上限',
            valueText: '$lines / $maxLines 行',
            value: lines,
            max: maxLines,
          ),
          const SizedBox(height: 8),
          BudgetMeter(
            label: '体积上限',
            valueText:
                '${(bytes / 1024).toStringAsFixed(1)} / ${(maxBytes / 1024).toStringAsFixed(1)} KB',
            value: bytes,
            max: maxBytes,
          ),
          const SizedBox(height: 8),
          BudgetMeter(
            label: '单行长度',
            valueText: '$maxLineChars / $maxAllowedLineChars 字符',
            value: maxLineChars,
            max: maxAllowedLineChars,
          ),
          if (budgetMetrics != null) ...<Widget>[
            const SizedBox(height: 10),
            InkWell(
              onTap: onTapRulesTab,
              child: Text(
                'Rules: ${budgetMetrics!.ruleFiles.length} 条 · ${(budgetMetrics!.rulesTotalBytes / 1024).toStringAsFixed(1)} / ${(budgetMetrics!.rulesTotalCapBytes / 1024).toStringAsFixed(1)} KB',
                style: t.tabularMono(
                  fontSize: 10,
                  color: onTapRulesTab != null ? t.accentPrimary : t.textMuted,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
