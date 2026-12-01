import 'package:flutter/material.dart';

/// Semantic, theme-aware color tokens for Boriif Tech.
///
/// Screens and widgets should read colors from here (via [BoriifColors.of])
/// instead of hardcoding dark literals, so the app renders correctly in **both**
/// light and dark mode while keeping the exact same visual identity in dark mode
/// (the dark token values mirror the original hardcoded palette).
///
/// Registered on both [AppTheme.lightTheme] and [AppTheme.darkTheme].
@immutable
class BoriifColors extends ThemeExtension<BoriifColors> {
  const BoriifColors({
    required this.surface,
    required this.surfaceElevated,
    required this.panel,
    required this.dialogSurface,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.border,
    required this.divider,
    required this.overlayTint,
    required this.overlayOpacity,
  });

  /// Card / feed surface.
  final Color surface;

  /// Chips, inputs and elevated panels.
  final Color surfaceElevated;

  /// App bar / bottom navigation / modal panel background (semi-transparent).
  final Color panel;

  /// Dialog / bottom sheet background.
  final Color dialogSurface;

  /// Primary text and icons.
  final Color textPrimary;

  /// Secondary text and labels.
  final Color textSecondary;

  /// Muted text, disabled icons and faint dividers.
  final Color textMuted;

  /// Outlines and card borders.
  final Color border;

  /// List/section dividers.
  final Color divider;

  /// Tint used by [AppBackground] over the wallpaper.
  final Color overlayTint;

  /// Base opacity of the wallpaper overlay.
  final double overlayOpacity;

  /// Dark theme tokens — identical values to the original obsidian palette.
  static const BoriifColors dark = BoriifColors(
    surface: Color(0xFF101726),
    surfaceElevated: Color(0xFF142534),
    panel: Color(0xEB0E131C),
    dialogSurface: Color(0xFF101F2C),
    textPrimary: Color(0xFFF1F5F9),
    textSecondary: Color(0xFF8EA2B2),
    textMuted: Color(0x8AFFFFFF),
    border: Color(0xFF1E3A4C),
    divider: Color(0xFF0D1F2D),
    overlayTint: Color(0xFF06090E),
    overlayOpacity: 0.25,
  );

  /// Light theme tokens — frosted surfaces over the (still visible) wallpaper.
  static const BoriifColors light = BoriifColors(
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFF1F5F9),
    panel: Color(0xF2FFFFFF),
    dialogSurface: Color(0xFFFFFFFF),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF64748B),
    textMuted: Color(0xFF94A3B8),
    border: Color(0xFFE2E8F0),
    divider: Color(0xFFE2E8F0),
    overlayTint: Color(0xFFF1F5F9),
    overlayOpacity: 0.62,
  );

  /// Resolves the active tokens for [context].
  static BoriifColors of(BuildContext context) =>
      Theme.of(context).extension<BoriifColors>() ?? dark;

  @override
  BoriifColors copyWith({
    Color? surface,
    Color? surfaceElevated,
    Color? panel,
    Color? dialogSurface,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? border,
    Color? divider,
    Color? overlayTint,
    double? overlayOpacity,
  }) {
    return BoriifColors(
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      panel: panel ?? this.panel,
      dialogSurface: dialogSurface ?? this.dialogSurface,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      border: border ?? this.border,
      divider: divider ?? this.divider,
      overlayTint: overlayTint ?? this.overlayTint,
      overlayOpacity: overlayOpacity ?? this.overlayOpacity,
    );
  }

  @override
  BoriifColors lerp(ThemeExtension<BoriifColors>? other, double t) {
    if (other is! BoriifColors) return this;
    return BoriifColors(
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      dialogSurface: Color.lerp(dialogSurface, other.dialogSurface, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      border: Color.lerp(border, other.border, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      overlayTint: Color.lerp(overlayTint, other.overlayTint, t)!,
      overlayOpacity:
          overlayOpacity + (other.overlayOpacity - overlayOpacity) * t,
    );
  }
}
