import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// Compact selectable choice chip shared across Diff Center (preset tasks),
/// Backup (schedule cadence), and Settings & Logs (theme & log filters).
class AppChoiceChip extends StatelessWidget {
  const AppChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.dotColor,
    this.selectedBackground,
    this.selectedBorderColor,
    this.selectedTextColor,
    this.compact = false,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Color? dotColor;
  final Color? selectedBackground;
  final Color? selectedBorderColor;
  final Color? selectedTextColor;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bg = selected
        ? (selectedBackground ?? t.accentTint)
        : t.bgCanvas;
    final border = selected
        ? (selectedBorderColor ?? t.accentPrimary)
        : t.borderSubtle;
    final fg = selected
        ? (selectedTextColor ?? t.accentPrimary)
        : t.textSecondary;

    return MouseRegion(
      cursor: onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppMetrics.pillRadius),
        hoverColor: t.bgMuted,
        focusColor: t.accentTint,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: compact ? 4 : 5,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppMetrics.pillRadius),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (dotColor != null) ...<Widget>[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: t.sans(
                  fontSize: compact ? 10.5 : 11,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
