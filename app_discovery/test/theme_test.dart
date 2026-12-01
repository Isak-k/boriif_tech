import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app_discovery/core/theme/app_theme.dart';
import 'package:app_discovery/core/theme/boriif_colors.dart';
import 'package:app_discovery/providers/settings_provider.dart';
import 'package:app_discovery/widgets/app_background.dart';

/// WCAG relative-luminance contrast ratio between two opaque colors.
double _contrast(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final hi = l1 > l2 ? l1 : l2;
  final lo = l1 > l2 ? l2 : l1;
  return (hi + 0.05) / (lo + 0.05);
}

List<Color> _overlayColors(WidgetTester tester) {
  final container = tester.widget<Container>(
    find
        .descendant(
          of: find.byType(AppBackground),
          matching: find.byType(Container),
        )
        .first,
  );
  final decoration = container.decoration as BoxDecoration;
  final gradient = decoration.gradient as LinearGradient;
  return gradient.colors;
}

void main() {
  group('AppTheme theme registration', () {
    test('light theme exposes the light BoriifColors tokens', () {
      final theme = AppTheme.lightTheme;
      expect(theme.brightness, Brightness.light);

      final colors = theme.extension<BoriifColors>();
      expect(colors, isNotNull);
      expect(colors!.surface, BoriifColors.light.surface);
      expect(colors.textPrimary, BoriifColors.light.textPrimary);
    });

    test('dark theme exposes the dark BoriifColors tokens', () {
      final theme = AppTheme.darkTheme;
      expect(theme.brightness, Brightness.dark);

      final colors = theme.extension<BoriifColors>();
      expect(colors, BoriifColors.dark);
    });

    test('both themes keep a transparent scaffold so the wallpaper shows', () {
      expect(AppTheme.lightTheme.scaffoldBackgroundColor, Colors.transparent);
      expect(AppTheme.darkTheme.scaffoldBackgroundColor, Colors.transparent);
    });

    test('dark tokens still match the original obsidian palette', () {
      expect(BoriifColors.dark.surface, const Color(0xFF101726));
      expect(BoriifColors.dark.textPrimary, const Color(0xFFF1F5F9));
      expect(BoriifColors.dark.textSecondary, const Color(0xFF8EA2B2));
    });
  });

  group('BoriifColors readability', () {
    test('light text stays readable on light surfaces', () {
      expect(
        _contrast(BoriifColors.light.textPrimary, BoriifColors.light.surface),
        greaterThan(4.5),
      );
      expect(
        _contrast(BoriifColors.light.textSecondary, BoriifColors.light.surface),
        greaterThan(4.5),
      );
    });

    test('dark text stays readable on dark surfaces', () {
      expect(
        _contrast(BoriifColors.dark.textPrimary, BoriifColors.dark.surface),
        greaterThan(4.5),
      );
      expect(
        _contrast(BoriifColors.dark.textSecondary, BoriifColors.dark.surface),
        greaterThan(4.5),
      );
    });
  });

  group('AppBackground', () {
    testWidgets('renders the unchanged wallpaper asset', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const AppBackground(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();

      final image = tester.widget<Image>(
        find.descendant(
          of: find.byType(AppBackground),
          matching: find.byType(Image),
        ),
      );
      expect((image.image as AssetImage).assetName, 'assets/images/app_bg.jpg');
    });

    testWidgets('overlay veil is light in light mode and dark in dark mode',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const AppBackground(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      final lightVeil = _overlayColors(tester).first;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const AppBackground(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      final darkVeil = _overlayColors(tester).first;

      expect(lightVeil, isNot(darkVeil));
      expect(lightVeil.computeLuminance(), greaterThan(0.5));
      expect(darkVeil.computeLuminance(), lessThan(0.2));
      // Both veils must stay translucent so the wallpaper remains visible.
      expect(lightVeil.a, lessThan(1.0));
      expect(darkVeil.a, lessThan(1.0));
    });
  });

  group('SettingsProvider theme mode', () {
    test('defaults to dark and persists the selected mode', () async {
      SharedPreferences.setMockInitialValues({});

      final provider = SettingsProvider();
      await provider.init();
      expect(provider.themeMode, ThemeMode.dark);

      await provider.setThemeMode(ThemeMode.light);
      expect(provider.themeMode, ThemeMode.light);

      // A freshly initialised provider restores the persisted choice.
      final restored = SettingsProvider();
      await restored.init();
      expect(restored.themeMode, ThemeMode.light);
    });

    test('system mode is persisted and restored', () async {
      SharedPreferences.setMockInitialValues({});

      final provider = SettingsProvider();
      await provider.init();
      await provider.setThemeMode(ThemeMode.system);

      final restored = SettingsProvider();
      await restored.init();
      expect(restored.themeMode, ThemeMode.system);
    });
  });
}
