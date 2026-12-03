import 'package:agent_sync_desktop/app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppTheme & AppThemeTokens', () {
    test('light tokens match all 18 color tokens + accentHover from .pen', () {
      final t = AppThemeTokens.lightTokens(isMacOSOverride: true);

      expect(t.bgCanvas, const Color(0xFFF7F8FA));
      expect(t.bgSurface, const Color(0xFFFFFFFF));
      expect(t.bgSidebar, const Color(0xFFF1F3F7));
      expect(t.bgMuted, const Color(0xFFEEF0F5));
      expect(t.borderSubtle, const Color(0xFFE6E8EE));
      expect(t.accentPrimary, const Color(0xFF2563EB));
      expect(t.accentHover, const Color(0xFF1D4ED8));
      expect(t.accentTint, const Color(0xFFEFF6FF));
      expect(t.textPrimary, const Color(0xFF111827));
      expect(t.textSecondary, const Color(0xFF4B5563));
      expect(t.textMuted, const Color(0xFF9CA3AF));
      expect(t.statusHealthy, const Color(0xFF10B981));
      expect(t.statusHealthyTint, const Color(0xFFECFDF5));
      expect(t.statusSyncing, const Color(0xFF0EA5E9));
      expect(t.statusWarning, const Color(0xFFF59E0B));
      expect(t.statusWarningTint, const Color(0xFFFFFBEB));
      expect(t.statusError, const Color(0xFFEF4444));
      expect(t.statusErrorTint, const Color(0xFFFEF2F2));
    });

    test('dark tokens match all 18 color tokens + accentHover from .pen', () {
      final t = AppThemeTokens.darkTokens(isMacOSOverride: false);

      expect(t.bgCanvas, const Color(0xFF14161A));
      expect(t.bgSurface, const Color(0xFF1C1F26));
      expect(t.bgSidebar, const Color(0xFF181B22));
      expect(t.bgMuted, const Color(0xFF242933));
      expect(t.borderSubtle, const Color(0xFF2A2F3A));
      expect(t.accentPrimary, const Color(0xFF3B82F6));
      expect(t.accentHover, const Color(0xFF2563EB));
      expect(t.accentTint, const Color(0xFF1E293B));
      expect(t.textPrimary, const Color(0xFFF3F4F6));
      expect(t.textSecondary, const Color(0xFF9CA3AF));
      expect(t.textMuted, const Color(0xFF6B7280));
      expect(t.statusHealthy, const Color(0xFF34D399));
      expect(t.statusHealthyTint, const Color(0xFF064E3B));
      expect(t.statusSyncing, const Color(0xFF38BDF8));
      expect(t.statusWarning, const Color(0xFFFBBF24));
      expect(t.statusWarningTint, const Color(0xFF451A03));
      expect(t.statusError, const Color(0xFFF87171));
      expect(t.statusErrorTint, const Color(0xFF450A0A));
    });

    test('resolves platform typography stacks and tabularFigures mono style', () {
      final mac = AppThemeTokens.lightTokens(isMacOSOverride: true);
      expect(mac.sansFontFamily, 'SF Pro Text');
      expect(mac.sansFontFallback, contains('Inter'));
      expect(mac.monoFontFamily, 'SF Mono');
      expect(mac.monoFontFallback, contains('JetBrains Mono'));

      final monoStyle = mac.tabularMono();
      expect(monoStyle.fontFeatures, contains(const FontFeature.tabularFigures()));

      final win = AppThemeTokens.lightTokens(isMacOSOverride: false);
      expect(win.sansFontFamily, 'Segoe UI Variable');
      expect(win.monoFontFamily, 'Cascadia Mono');
    });

    test('AppMetrics matches design spec dimensions', () {
      expect(AppMetrics.sidebarWidth, 216.0);
      expect(AppMetrics.outerPadding, 24.0);
      expect(AppMetrics.defaultWindowSize, const Size(980, 660));
      expect(AppMetrics.minWindowSize, const Size(840, 560));
    });

    test('lerp interpolates color tokens smoothly', () {
      final light = AppThemeTokens.lightTokens(isMacOSOverride: true);
      final dark = AppThemeTokens.darkTokens(isMacOSOverride: true);
      final mid = light.lerp(dark, 0.5);
      expect(mid.bgCanvas, Color.lerp(light.bgCanvas, dark.bgCanvas, 0.5));
      expect(mid.accentHover, Color.lerp(light.accentHover, dark.accentHover, 0.5));
    });

    testWidgets('AppTheme.light and dark expose AppThemeTokens via context', (
      WidgetTester tester,
    ) async {
      AppThemeTokens? resolvedLight;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(isMacOSOverride: true),
          home: Builder(
            builder: (BuildContext context) {
              resolvedLight = Theme.of(context).extension<AppThemeTokens>();
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(resolvedLight, isNotNull);
      expect(resolvedLight!.bgCanvas, const Color(0xFFF7F8FA));

      AppThemeTokens? resolvedDark;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(isMacOSOverride: true),
          themeAnimationDuration: Duration.zero,
          home: Builder(
            builder: (BuildContext context) {
              resolvedDark = Theme.of(context).extension<AppThemeTokens>();
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pump();
      expect(resolvedDark, isNotNull);
      expect(resolvedDark!.bgCanvas, const Color(0xFF14161A));
    });
  });
}
