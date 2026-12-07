import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// The compact, anchored menu surface used by desktop action menus and selectors.
class DesktopPopupMenuButton<T> extends StatelessWidget {
  const DesktopPopupMenuButton({
    required this.tooltip,
    required this.itemBuilder,
    required this.onSelected,
    required this.child,
    this.enabled = true,
    this.constraints,
    super.key,
  });

  final String tooltip;
  final PopupMenuItemBuilder<T> itemBuilder;
  final PopupMenuItemSelected<T> onSelected;
  final Widget child;
  final bool enabled;
  final BoxConstraints? constraints;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.tokens;

    return Material(
      type: MaterialType.transparency,
      child: Theme(
        data: theme.copyWith(focusColor: t.accentTint, hoverColor: t.bgMuted),
        child: PopupMenuButton<T>(
          tooltip: tooltip,
          enabled: enabled,
          itemBuilder: itemBuilder,
          onSelected: onSelected,
          position: PopupMenuPosition.under,
          offset: const Offset(0, 6),
          menuPadding: const EdgeInsets.all(4),
          constraints: constraints,
          color: t.bgSurface,
          surfaceTintColor: Colors.transparent,
          elevation: 4,
          shadowColor: const Color(0x40000000),
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
            side: BorderSide(color: t.borderSubtle),
          ),
          requestFocus: true,
          popUpAnimationStyle: MediaQuery.disableAnimationsOf(context)
              ? AnimationStyle.noAnimation
              : const AnimationStyle(
                  duration: Duration(milliseconds: 140),
                  reverseDuration: Duration(milliseconds: 95),
                  curve: Curves.easeOutCubic,
                ),
          child: child,
        ),
      ),
    );
  }
}

/// An anchored, single-value selector with a trailing check on the current item.
class DesktopSelect<T> extends StatelessWidget {
  const DesktopSelect({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    super.key,
  });

  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final selectedLabel = options[value]!;

    return DesktopPopupMenuButton<T>(
      tooltip: label,
      constraints: const BoxConstraints(minWidth: 144, maxWidth: 280),
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final option in options.entries)
          PopupMenuItem<T>(
            value: option.key,
            height: 32,
            padding: EdgeInsets.zero,
            child: Semantics(
              selected: option.key == value,
              child: Ink(
                decoration: BoxDecoration(
                  color: option.key == value ? t.accentTint : null,
                  borderRadius: BorderRadius.circular(6),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        option.value,
                        style: t.sans(
                          fontSize: 12,
                          fontWeight: option.key == value
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: t.textPrimary,
                        ),
                      ),
                    ),
                    if (option.key == value) ...[
                      const SizedBox(width: 8),
                      Icon(
                        Icons.check_rounded,
                        size: 15,
                        color: t.accentPrimary,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
      child: Ink(
        decoration: BoxDecoration(
          color: t.bgSurface,
          borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
          border: Border.all(color: t.borderSubtle),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                selectedLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.sans(fontSize: 12, color: t.textPrimary),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: t.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}
