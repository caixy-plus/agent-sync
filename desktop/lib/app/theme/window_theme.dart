import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';

const _channel = OptionalMethodChannel('agent_sync/window_theme');

Future<void> applyWindowTheme(ThemeMode mode, Brightness systemBrightness) {
  final dark =
      mode == ThemeMode.dark ||
      (mode == ThemeMode.system && systemBrightness == Brightness.dark);
  final tokens = dark
      ? AppThemeTokens.darkTokens()
      : AppThemeTokens.lightTokens();
  return _channel.invokeMethod<void>('apply', <String, Object>{
    'dark': dark,
    'system': mode == ThemeMode.system,
    'background': tokens.bgCanvas.toARGB32() & 0xffffff,
    'foreground': tokens.textPrimary.toARGB32() & 0xffffff,
  });
}

/// Synchronize native controls when the preference or system appearance changes.
class WindowTheme extends StatefulWidget {
  const WindowTheme({required this.mode, required this.child, super.key});

  final ThemeMode mode;
  final Widget child;

  @override
  State<WindowTheme> createState() => _WindowThemeState();
}

class _WindowThemeState extends State<WindowTheme> {
  (ThemeMode, Brightness)? _applied;

  @override
  Widget build(BuildContext context) {
    final brightness = MediaQuery.platformBrightnessOf(context);
    final next = (widget.mode, brightness);
    if (_applied != next) {
      _applied = next;
      unawaited(applyWindowTheme(widget.mode, brightness));
    }
    return widget.child;
  }
}
