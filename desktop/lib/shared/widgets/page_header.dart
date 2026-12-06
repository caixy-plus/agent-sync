import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// Title + subtitle + actions header shared by every screen.
///
/// Screens used to hand-roll this block five times; one component keeps the
/// type scale, spacing and responsive breakpoint identical everywhere.
class PageHeader extends StatelessWidget {
  const PageHeader({
    required this.title,
    this.subtitle,
    this.subtitleWidget,
    this.actions = const <Widget>[],
    this.breakpoint = 560,
    super.key,
  });

  final String title;
  final String? subtitle;

  /// Replaces [subtitle] when the subtitle needs a tooltip or custom layout.
  final Widget? subtitleWidget;
  final List<Widget> actions;

  /// Width below which the actions stack under the title instead of sitting
  /// beside it.
  final double breakpoint;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final titleColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          style: t.sans(
            fontSize: AppMetrics.fontHeadline,
            fontWeight: FontWeight.w700,
            color: t.textPrimary,
          ),
        ),
        if (subtitleWidget != null) ...<Widget>[
          const SizedBox(height: 3),
          subtitleWidget!,
        ] else if (subtitle != null && subtitle!.isNotEmpty) ...<Widget>[
          const SizedBox(height: 3),
          Text(
            subtitle!,
            style: t.sans(
              fontSize: AppMetrics.fontBody,
              color: t.textSecondary,
            ),
          ),
        ],
      ],
    );

    if (actions.isEmpty) return titleColumn;

    final actionWrap = Wrap(
      spacing: AppMetrics.spaceSm,
      runSpacing: AppMetrics.spaceSm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: actions,
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (constraints.maxWidth >= breakpoint) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(child: titleColumn),
              const SizedBox(width: AppMetrics.spaceMd),
              actionWrap,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            titleColumn,
            const SizedBox(height: 10),
            actionWrap,
          ],
        );
      },
    );
  }
}
