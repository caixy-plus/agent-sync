import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// Text input that relies on [InputDecorationTheme] for borders, fill and
/// padding, so no screen has to restyle a field by hand.
class AppTextField extends StatelessWidget {
  const AppTextField({
    this.controller,
    this.hintText,
    this.labelText,
    this.prefixIcon,
    this.suffix,
    this.mono = false,
    this.enabled = true,
    this.autofocus = false,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    super.key,
  });

  final TextEditingController? controller;
  final String? hintText;
  final String? labelText;
  final IconData? prefixIcon;
  final Widget? suffix;

  /// Use the tabular monospace stack for paths, commands and numbers.
  final bool mono;
  final bool enabled;
  final bool autofocus;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      autofocus: autofocus,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      style: mono
          ? t.tabularMono(
              fontSize: AppMetrics.fontBody,
              color: t.textPrimary,
            )
          : t.sans(
              fontSize: AppMetrics.fontBody,
              color: t.textPrimary,
            ),
      decoration: InputDecoration(
        hintText: hintText,
        labelText: labelText,
        prefixIcon: prefixIcon == null
            ? null
            : Icon(prefixIcon, size: 15, color: t.textMuted),
        suffixIcon: suffix,
      ),
    );
  }
}
