import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// Surface container shared by every card in the app.
///
/// Keeping the radius, border and fill in one place is what makes cards look
/// identical on macOS, Windows and Linux.
class AppCard extends StatefulWidget {
  const AppCard({
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.color,
    this.borderColor,
    this.hoverBorderColor,
    this.radius,
    this.onTap,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Color? borderColor;

  /// Border color while the pointer is over a tappable card.
  final Color? hoverBorderColor;
  final double? radius;
  final VoidCallback? onTap;

  @override
  State<AppCard> createState() => _AppCardState();
}

class _AppCardState extends State<AppCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final radius = widget.radius ?? AppMetrics.cardRadius;
    final borderColor = _hovered && widget.hoverBorderColor != null
        ? widget.hoverBorderColor!
        : (widget.borderColor ?? t.borderSubtle);

    Widget content = Container(
      padding: widget.padding,
      decoration: BoxDecoration(
        color: widget.color ?? t.bgSurface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor),
      ),
      child: widget.child,
    );

    if (widget.onTap == null) return content;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(radius),
          hoverColor: t.bgMuted,
          focusColor: t.accentTint,
          child: content,
        ),
      ),
    );
  }
}
