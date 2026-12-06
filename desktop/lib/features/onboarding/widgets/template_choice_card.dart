import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';

/// Template option card for `08b-Onboarding-Empty`.
class TemplateChoiceCard extends StatelessWidget {
  const TemplateChoiceCard({
    required this.title,
    required this.badgeLabel,
    required this.description,
    required this.selected,
    required this.onTap,
    this.recommended = false,
    super.key,
  });

  final String title;
  final String badgeLabel;
  final String description;
  final bool selected;
  final bool recommended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: selected ? t.accentTint : t.bgCanvas,
            borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
            border: Border.all(
              color: selected ? t.accentPrimary : t.borderSubtle,
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      title,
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
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: recommended ? t.accentPrimary : t.bgMuted,
                      borderRadius:
                          BorderRadius.circular(AppMetrics.pillRadius),
                    ),
                    child: Text(
                      badgeLabel,
                      style: t.sans(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: recommended ? Colors.white : t.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                description,
                style: t.sans(
                  fontSize: 11,
                  color: t.textSecondary,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
