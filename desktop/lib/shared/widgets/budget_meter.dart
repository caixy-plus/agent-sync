import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

enum BudgetMeterDensity {
  compact,
  card,
}

/// 3D instruction budget progress bar matching `.pen` `TgF7k` (compact) and
/// `cICFB` (card) with `tabular-nums` and semantic threshold colors.
class BudgetMeter extends StatelessWidget {
  const BudgetMeter({
    required this.label,
    required this.valueText,
    required this.value,
    required this.max,
    this.statusOverride,
    this.density = BudgetMeterDensity.compact,
    super.key,
  });

  final String label;
  final String valueText;
  final int value;
  final int max;
  final BudgetStatus? statusOverride;
  final BudgetMeterDensity density;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final status = statusOverride ?? BudgetCalculator.classifyRatio(value, max);
    final barColor = switch (status) {
      BudgetStatus.healthy => t.statusHealthy,
      BudgetStatus.warning => t.statusWarning,
      BudgetStatus.error => t.statusError,
    };
    final ratio = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    final isCard = density == BudgetMeterDensity.card;
    final fontSize = isCard ? 10.0 : 11.0;

    final inner = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.sans(
                  fontSize: fontSize,
                  color: t.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  valueText,
                  maxLines: 1,
                  style: t.tabularMono(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w600,
                    color: status == BudgetStatus.error
                        ? t.statusError
                        : t.textPrimary,
                  ),
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: isCard ? 5 : 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppMetrics.pillRadius),
          child: Container(
            height: 5,
            width: double.infinity,
            color: t.bgMuted,
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: ratio,
              child: Container(
                height: 5,
                decoration: BoxDecoration(
                  color: barColor,
                  borderRadius: BorderRadius.circular(AppMetrics.pillRadius),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    if (!isCard) return inner;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: t.bgCanvas,
        borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: inner,
    );
  }
}
