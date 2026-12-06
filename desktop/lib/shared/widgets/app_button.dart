import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

enum AppButtonTone {
  primary,
  secondary,
  destructive,
  destructiveSolid,
  accentSoft,
}

/// Design-system button matching `.pen` `Rdhuf` (`kM2kb`, `jz0jR`, `guse4`)
/// with anti-CLS inline loading spinner and hover transitions.
class AppButton extends StatefulWidget {
  const AppButton({
    required this.label,
    this.icon,
    this.tone = AppButtonTone.primary,
    this.compact = false,
    this.isLoading = false,
    this.tooltip,
    this.onPressed,
    super.key,
  });

  const AppButton.primary({
    required this.label,
    this.icon,
    this.compact = false,
    this.isLoading = false,
    this.tooltip,
    this.onPressed,
    super.key,
  }) : tone = AppButtonTone.primary;

  const AppButton.secondary({
    required this.label,
    this.icon,
    this.compact = false,
    this.isLoading = false,
    this.tooltip,
    this.onPressed,
    super.key,
  }) : tone = AppButtonTone.secondary;

  const AppButton.destructive({
    required this.label,
    this.icon,
    this.compact = false,
    this.isLoading = false,
    this.tooltip,
    this.onPressed,
    bool solid = false,
    super.key,
  }) : tone = solid
            ? AppButtonTone.destructiveSolid
            : AppButtonTone.destructive;

  const AppButton.accentSoft({
    required this.label,
    this.icon,
    this.compact = false,
    this.isLoading = false,
    this.tooltip,
    this.onPressed,
    super.key,
  }) : tone = AppButtonTone.accentSoft;

  final String label;
  final IconData? icon;
  final AppButtonTone tone;
  final bool compact;
  final bool isLoading;
  final String? tooltip;
  final VoidCallback? onPressed;

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final enabled = widget.onPressed != null && !widget.isLoading;

    final Color bg;
    final Color fg;
    final Border? border;

    switch (widget.tone) {
      case AppButtonTone.primary:
        bg = _hovered && enabled ? t.accentHover : t.accentPrimary;
        fg = Colors.white;
        border = null;
      case AppButtonTone.secondary:
        bg = _hovered && enabled ? t.bgMuted : t.bgSurface;
        fg = t.textPrimary;
        border = Border.all(color: t.borderSubtle);
      case AppButtonTone.destructive:
        bg = _hovered && enabled ? t.statusErrorTint : t.bgSurface;
        fg = t.statusError;
        border = Border.all(
          color: _hovered && enabled
              ? t.statusError.withValues(alpha: 0.45)
              : t.borderSubtle,
        );
      case AppButtonTone.destructiveSolid:
        bg = _hovered && enabled
            ? t.statusError.withValues(alpha: 0.9)
            : t.statusError;
        fg = Colors.white;
        border = null;
      case AppButtonTone.accentSoft:
        bg = _hovered && enabled
            ? t.accentPrimary.withValues(alpha: 0.14)
            : t.accentTint;
        fg = t.accentPrimary;
        border = null;
    }

    final fontSize = widget.compact ? 11.0 : 13.0;
    final iconSize = widget.compact ? 13.0 : 14.0;
    final radius = widget.compact ? AppMetrics.chipRadius : AppMetrics.controlRadius;
    final padding = widget.compact
        ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
        : const EdgeInsets.symmetric(horizontal: 14, vertical: 7);
    final fontWeight = switch (widget.tone) {
      AppButtonTone.primary ||
      AppButtonTone.destructiveSolid ||
      AppButtonTone.accentSoft =>
        FontWeight.w600,
      AppButtonTone.secondary || AppButtonTone.destructive => FontWeight.w500,
    };

    Widget? leading;
    if (widget.isLoading) {
      leading = SizedBox(
        width: iconSize,
        height: iconSize,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          valueColor: AlwaysStoppedAnimation<Color>(fg),
        ),
      );
    } else if (widget.icon != null) {
      leading = Icon(widget.icon, size: iconSize, color: fg);
    }

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final scale = _pressed && !reduceMotion ? 0.985 : 1.0;
    Widget button = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Opacity(
        opacity: widget.onPressed == null && !widget.isLoading ? 0.55 : 1.0,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            hoverColor: Colors.transparent,
            focusColor: t.accentTint,
            highlightColor: Colors.transparent,
            splashFactory: NoSplash.splashFactory,
            onHighlightChanged: (pressed) => setState(() => _pressed = pressed),
            onTap: enabled ? widget.onPressed : null,
            borderRadius: BorderRadius.circular(radius),
            child: AnimatedContainer(
              duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 150),
              curve: Curves.easeOutCubic,
              transformAlignment: Alignment.center,
              transform: Matrix4.diagonal3Values(scale, scale, 1),
              padding: padding,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(radius),
                border: border,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (leading != null) ...<Widget>[
                    leading,
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.sans(
                        fontSize: fontSize,
                        fontWeight: fontWeight,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }

    return button;
  }
}
