import 'package:flutter/material.dart';

import '../core/theme/boriif_colors.dart';

/// Reusable wrapper that renders the shared geometric obsidian starry wallpaper
/// behind every screen.
///
/// The wallpaper asset itself is never changed. The translucent tint overlay on
/// top of it is theme-aware: a dark obsidian veil in dark mode and a light
/// frosted veil in light mode, so text stays readable in both themes while the
/// background image remains visible.
class AppBackground extends StatelessWidget {
  final Widget child;

  /// Optional override for the overlay opacity. Defaults to the active theme's
  /// [BoriifColors.overlayOpacity].
  final double? overlayOpacity;

  const AppBackground({
    super.key,
    required this.child,
    this.overlayOpacity,
  });

  @override
  Widget build(BuildContext context) {
    final colors = BoriifColors.of(context);
    final base = (overlayOpacity ?? colors.overlayOpacity).clamp(0.0, 1.0);
    final tint = colors.overlayTint;

    Color veil(double factor) =>
        tint.withValues(alpha: (base * factor).clamp(0.0, 1.0));

    return Stack(
      fit: StackFit.expand,
      children: [
        // Geometric Low-Poly Starry Wallpaper (unchanged asset).
        Image.asset(
          'assets/images/app_bg.jpg',
          fit: BoxFit.cover,
          alignment: Alignment.center,
        ),

        // Theme-aware gradient tint overlay for contrast & readability.
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                veil(1.0),
                veil(0.7),
                veil(1.15),
              ],
            ),
          ),
        ),

        // Screen content
        child,
      ],
    );
  }
}
