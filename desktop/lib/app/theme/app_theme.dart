import 'dart:io';

import 'package:flutter/material.dart';

/// Design layout metrics matching `design/agent-sync-desktop.pen`.
abstract final class AppMetrics {
  static const double sidebarWidth = 216.0;
  static const double outerPadding = 24.0;
  static const double cardRadius = 12.0;
  static const double controlRadius = 8.0;
  static const double chipRadius = 6.0;
  static const double pillRadius = 99.0;
  static const Size defaultWindowSize = Size(980, 660);
  static const Size minWindowSize = Size(840, 560);

  /// Spacing scale. Screens use these instead of ad-hoc gaps so the rhythm
  /// stays identical on macOS, Windows and Linux.
  static const double spaceXs = 6.0;
  static const double spaceSm = 8.0;
  static const double spaceMd = 12.0;
  static const double spaceLg = 16.0;
  static const double spaceXl = 24.0;

  /// Type scale. Only these sizes appear in the UI.
  static const double fontMicro = 10.0;
  static const double fontCaption = 11.0;
  static const double fontBody = 12.0;
  static const double fontLabel = 13.0;
  static const double fontSubtitle = 14.0;
  static const double fontTitle = 15.0;
  static const double fontHeadline = 18.0;
  static const double fontDisplay = 22.0;
}

OutlineInputBorder _appInputBorder(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
      borderSide: BorderSide(color: color),
    );

/// Complete 20-token semantic design system (`18` colors + `2` typography stacks)
/// matching `design/agent-sync-desktop.pen` Light & Dark modes.
@immutable
class AppThemeTokens extends ThemeExtension<AppThemeTokens> {
  const AppThemeTokens({
    required this.bgCanvas,
    required this.bgSurface,
    required this.bgSidebar,
    required this.bgMuted,
    required this.borderSubtle,
    required this.accentPrimary,
    required this.accentHover,
    required this.accentTint,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.statusHealthy,
    required this.statusHealthyTint,
    required this.statusSyncing,
    required this.statusWarning,
    required this.statusWarningTint,
    required this.statusError,
    required this.statusErrorTint,
    required this.sansFontFamily,
    required this.sansFontFallback,
    required this.monoFontFamily,
    required this.monoFontFallback,
  });

  final Color bgCanvas;
  final Color bgSurface;
  final Color bgSidebar;
  final Color bgMuted;
  final Color borderSubtle;
  final Color accentPrimary;
  final Color accentHover;
  final Color accentTint;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color statusHealthy;
  final Color statusHealthyTint;
  final Color statusSyncing;
  final Color statusWarning;
  final Color statusWarningTint;
  final Color statusError;
  final Color statusErrorTint;
  final String sansFontFamily;
  final List<String> sansFontFallback;
  final String monoFontFamily;
  final List<String> monoFontFallback;

  static String resolveSansFontFamily({bool? isMacOSOverride}) {
    final isMac = isMacOSOverride ?? Platform.isMacOS;
    return isMac ? 'SF Pro Text' : 'Segoe UI Variable';
  }

  static List<String> resolveSansFontFallback({bool? isMacOSOverride}) {
    final isMac = isMacOSOverride ?? Platform.isMacOS;
    return isMac
        ? const <String>['Inter', 'PingFang SC', 'Helvetica Neue']
        : const <String>['Inter', 'Microsoft YaHei UI', 'Segoe UI'];
  }

  static String resolveMonoFontFamily({bool? isMacOSOverride}) {
    final isMac = isMacOSOverride ?? Platform.isMacOS;
    return isMac ? 'SF Mono' : 'Cascadia Mono';
  }

  static List<String> resolveMonoFontFallback({bool? isMacOSOverride}) {
    return const <String>[
      'JetBrains Mono',
      'Menlo',
      'Consolas',
      'monospace',
    ];
  }

  static AppThemeTokens lightTokens({bool? isMacOSOverride}) => AppThemeTokens(
        bgCanvas: const Color(0xFFF7F8FA),
        bgSurface: const Color(0xFFFFFFFF),
        bgSidebar: const Color(0xFFF1F3F7),
        bgMuted: const Color(0xFFEEF0F5),
        borderSubtle: const Color(0xFFE6E8EE),
        accentPrimary: const Color(0xFF2563EB),
        accentHover: const Color(0xFF1D4ED8),
        accentTint: const Color(0xFFEFF6FF),
        textPrimary: const Color(0xFF111827),
        textSecondary: const Color(0xFF4B5563),
        textMuted: const Color(0xFF9CA3AF),
        statusHealthy: const Color(0xFF10B981),
        statusHealthyTint: const Color(0xFFECFDF5),
        statusSyncing: const Color(0xFF0EA5E9),
        statusWarning: const Color(0xFFF59E0B),
        statusWarningTint: const Color(0xFFFFFBEB),
        statusError: const Color(0xFFEF4444),
        statusErrorTint: const Color(0xFFFEF2F2),
        sansFontFamily: resolveSansFontFamily(isMacOSOverride: isMacOSOverride),
        sansFontFallback:
            resolveSansFontFallback(isMacOSOverride: isMacOSOverride),
        monoFontFamily: resolveMonoFontFamily(isMacOSOverride: isMacOSOverride),
        monoFontFallback:
            resolveMonoFontFallback(isMacOSOverride: isMacOSOverride),
      );

  static AppThemeTokens darkTokens({bool? isMacOSOverride}) => AppThemeTokens(
        bgCanvas: const Color(0xFF14161A),
        bgSurface: const Color(0xFF1C1F26),
        bgSidebar: const Color(0xFF181B22),
        bgMuted: const Color(0xFF242933),
        borderSubtle: const Color(0xFF2A2F3A),
        accentPrimary: const Color(0xFF3B82F6),
        accentHover: const Color(0xFF2563EB),
        accentTint: const Color(0xFF1E293B),
        textPrimary: const Color(0xFFF3F4F6),
        textSecondary: const Color(0xFF9CA3AF),
        textMuted: const Color(0xFF6B7280),
        statusHealthy: const Color(0xFF34D399),
        statusHealthyTint: const Color(0xFF064E3B),
        statusSyncing: const Color(0xFF38BDF8),
        statusWarning: const Color(0xFFFBBF24),
        statusWarningTint: const Color(0xFF451A03),
        statusError: const Color(0xFFF87171),
        statusErrorTint: const Color(0xFF450A0A),
        sansFontFamily: resolveSansFontFamily(isMacOSOverride: isMacOSOverride),
        sansFontFallback:
            resolveSansFontFallback(isMacOSOverride: isMacOSOverride),
        monoFontFamily: resolveMonoFontFamily(isMacOSOverride: isMacOSOverride),
        monoFontFallback:
            resolveMonoFontFallback(isMacOSOverride: isMacOSOverride),
      );

  /// Monospace style with `tabular-nums` (`FontFeature.tabularFigures`) so
  /// counters, byte budgets, and timestamps never shift horizontally.
  TextStyle tabularMono({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    double? height,
  }) {
    return TextStyle(
      fontFamily: monoFontFamily,
      fontFamilyFallback: monoFontFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color ?? textPrimary,
      height: height,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
  }

  TextStyle sans({
    double fontSize = 13,
    FontWeight fontWeight = FontWeight.w400,
    Color? color,
    double? height,
  }) {
    return TextStyle(
      fontFamily: sansFontFamily,
      fontFamilyFallback: sansFontFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color ?? textPrimary,
      height: height,
    );
  }

  @override
  AppThemeTokens copyWith({
    Color? bgCanvas,
    Color? bgSurface,
    Color? bgSidebar,
    Color? bgMuted,
    Color? borderSubtle,
    Color? accentPrimary,
    Color? accentHover,
    Color? accentTint,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? statusHealthy,
    Color? statusHealthyTint,
    Color? statusSyncing,
    Color? statusWarning,
    Color? statusWarningTint,
    Color? statusError,
    Color? statusErrorTint,
    String? sansFontFamily,
    List<String>? sansFontFallback,
    String? monoFontFamily,
    List<String>? monoFontFallback,
  }) {
    return AppThemeTokens(
      bgCanvas: bgCanvas ?? this.bgCanvas,
      bgSurface: bgSurface ?? this.bgSurface,
      bgSidebar: bgSidebar ?? this.bgSidebar,
      bgMuted: bgMuted ?? this.bgMuted,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      accentPrimary: accentPrimary ?? this.accentPrimary,
      accentHover: accentHover ?? this.accentHover,
      accentTint: accentTint ?? this.accentTint,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      statusHealthy: statusHealthy ?? this.statusHealthy,
      statusHealthyTint: statusHealthyTint ?? this.statusHealthyTint,
      statusSyncing: statusSyncing ?? this.statusSyncing,
      statusWarning: statusWarning ?? this.statusWarning,
      statusWarningTint: statusWarningTint ?? this.statusWarningTint,
      statusError: statusError ?? this.statusError,
      statusErrorTint: statusErrorTint ?? this.statusErrorTint,
      sansFontFamily: sansFontFamily ?? this.sansFontFamily,
      sansFontFallback: sansFontFallback ?? this.sansFontFallback,
      monoFontFamily: monoFontFamily ?? this.monoFontFamily,
      monoFontFallback: monoFontFallback ?? this.monoFontFallback,
    );
  }

  @override
  AppThemeTokens lerp(ThemeExtension<AppThemeTokens>? other, double t) {
    if (other is! AppThemeTokens) return this;
    return AppThemeTokens(
      bgCanvas: Color.lerp(bgCanvas, other.bgCanvas, t)!,
      bgSurface: Color.lerp(bgSurface, other.bgSurface, t)!,
      bgSidebar: Color.lerp(bgSidebar, other.bgSidebar, t)!,
      bgMuted: Color.lerp(bgMuted, other.bgMuted, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      accentPrimary: Color.lerp(accentPrimary, other.accentPrimary, t)!,
      accentHover: Color.lerp(accentHover, other.accentHover, t)!,
      accentTint: Color.lerp(accentTint, other.accentTint, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      statusHealthy: Color.lerp(statusHealthy, other.statusHealthy, t)!,
      statusHealthyTint:
          Color.lerp(statusHealthyTint, other.statusHealthyTint, t)!,
      statusSyncing: Color.lerp(statusSyncing, other.statusSyncing, t)!,
      statusWarning: Color.lerp(statusWarning, other.statusWarning, t)!,
      statusWarningTint:
          Color.lerp(statusWarningTint, other.statusWarningTint, t)!,
      statusError: Color.lerp(statusError, other.statusError, t)!,
      statusErrorTint: Color.lerp(statusErrorTint, other.statusErrorTint, t)!,
      sansFontFamily: t < 0.5 ? sansFontFamily : other.sansFontFamily,
      sansFontFallback: t < 0.5 ? sansFontFallback : other.sansFontFallback,
      monoFontFamily: t < 0.5 ? monoFontFamily : other.monoFontFamily,
      monoFontFallback: t < 0.5 ? monoFontFallback : other.monoFontFallback,
    );
  }
}

/// Application ThemeData factory for Light and Dark modes.
abstract final class AppTheme {
  static ThemeData light({bool? isMacOSOverride}) {
    final tokens = AppThemeTokens.lightTokens(isMacOSOverride: isMacOSOverride);
    return _buildTheme(Brightness.light, tokens);
  }

  static ThemeData dark({bool? isMacOSOverride}) {
    final tokens = AppThemeTokens.darkTokens(isMacOSOverride: isMacOSOverride);
    return _buildTheme(Brightness.dark, tokens);
  }

  static ThemeData _buildTheme(Brightness brightness, AppThemeTokens tokens) {
    final baseScheme = ColorScheme.fromSeed(
      seedColor: tokens.accentPrimary,
      brightness: brightness,
      surface: tokens.bgSurface,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: tokens.sansFontFamily,
      fontFamilyFallback: tokens.sansFontFallback,
      scaffoldBackgroundColor: tokens.bgCanvas,
      dividerColor: tokens.borderSubtle,
      colorScheme: baseScheme.copyWith(
        primary: tokens.accentPrimary,
        surface: tokens.bgSurface,
        error: tokens.statusError,
        onSurface: tokens.textPrimary,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: tokens.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
          side: BorderSide(color: tokens.borderSubtle),
        ),
      ),
      // Component themes below keep every platform on the same rendering.
      // Without them macOS, Windows and Linux each fall back to their own
      // Material defaults for inputs, snack bars, dialogs and scrollbars.
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.bgCanvas,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceMd - 2,
          vertical: 9,
        ),
        hintStyle: tokens.sans(
          fontSize: AppMetrics.fontBody,
          color: tokens.textMuted,
        ),
        labelStyle: tokens.sans(
          fontSize: AppMetrics.fontCaption,
          color: tokens.textSecondary,
        ),
        floatingLabelStyle: tokens.sans(
          fontSize: AppMetrics.fontCaption,
          color: tokens.accentPrimary,
        ),
        border: _appInputBorder(tokens.borderSubtle),
        enabledBorder: _appInputBorder(tokens.borderSubtle),
        focusedBorder: _appInputBorder(tokens.accentPrimary),
        errorBorder: _appInputBorder(tokens.statusError),
        focusedErrorBorder: _appInputBorder(tokens.statusError),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: tokens.textPrimary,
        elevation: 0,
        contentTextStyle: tokens.sans(
          fontSize: AppMetrics.fontBody,
          color: tokens.bgSurface,
        ),
        actionTextColor: tokens.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
        ),
        insetPadding: const EdgeInsets.all(AppMetrics.spaceLg),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        titleTextStyle: tokens.sans(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: tokens.textPrimary,
        ),
        contentTextStyle: tokens.sans(
          fontSize: AppMetrics.fontBody,
          color: tokens.textSecondary,
          height: 1.5,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.disabled)
                  ? tokens.textMuted
                  : tokens.accentPrimary),
          textStyle: WidgetStatePropertyAll<TextStyle>(
            tokens.sans(
              fontSize: AppMetrics.fontBody,
              fontWeight: FontWeight.w600,
            ),
          ),
          padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
            EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceMd - 2,
              vertical: AppMetrics.spaceXs,
            ),
          ),
          minimumSize: const WidgetStatePropertyAll<Size>(Size.zero),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          overlayColor: WidgetStatePropertyAll<Color>(tokens.accentTint),
          shape: WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
            ),
          ),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? tokens.accentPrimary
                : Colors.transparent),
        checkColor: const WidgetStatePropertyAll<Color>(Colors.white),
        side: BorderSide(color: tokens.borderSubtle, width: 1.2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
        ),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      dividerTheme: DividerThemeData(
        color: tokens.borderSubtle,
        thickness: 1,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: tokens.textPrimary,
          borderRadius: BorderRadius.circular(AppMetrics.chipRadius),
        ),
        textStyle: tokens.sans(
          fontSize: AppMetrics.fontCaption,
          color: tokens.bgSurface,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceSm,
          vertical: 5,
        ),
        waitDuration: const Duration(milliseconds: 400),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shadowColor: const Color(0x40000000),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        textStyle: tokens.sans(
          fontSize: AppMetrics.fontBody,
          color: tokens.textPrimary,
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll<double>(6),
        radius: const Radius.circular(AppMetrics.pillRadius),
        thumbColor: WidgetStatePropertyAll<Color>(
          tokens.textMuted.withValues(alpha: 0.45),
        ),
        trackColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: tokens.accentPrimary,
        selectionColor: tokens.accentTint,
        selectionHandleColor: tokens.accentPrimary,
      ),
      iconTheme: IconThemeData(color: tokens.textSecondary),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: tokens.accentPrimary,
        linearTrackColor: tokens.bgMuted,
        circularTrackColor: Colors.transparent,
      ),
      extensions: <ThemeExtension<dynamic>>[tokens],
    );
  }
}

extension AppThemeContextX on BuildContext {
  AppThemeTokens get tokens =>
      Theme.of(this).extension<AppThemeTokens>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? AppThemeTokens.darkTokens()
          : AppThemeTokens.lightTokens());
}
