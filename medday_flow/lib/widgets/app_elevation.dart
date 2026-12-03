import 'package:flutter/material.dart';

/// 4-tier visual elevation hierarchy for MedDay Flow.
enum ElevationTier {
  /// Tier 0: Flat / inset surfaces (completed tasks, taken pillbox slots, canvas).
  recessed,

  /// Tier 1: Standard content cards (pending task rows, charts, settings groups).
  card,

  /// Tier 2: Focal & actionable hero surfaces (Due Next, Overview, 3D Pill Studio, Safety).
  hero,

  /// Tier 3: Floating navigation, bottom docks, FABs, and modal sheets.
  floating,
}

/// Theme-aware surface, border, and shadow tokens for the 4-tier elevation system.
/// Uses tonal surface steps + top-edge specular borders in Dark Mode, and
/// soft single/dual-layer shadows in Light Mode (zero BackdropFilter blurs).
class AppElevation {
  static double defaultRadius(ElevationTier tier) {
    switch (tier) {
      case ElevationTier.recessed:
        return 16.0;
      case ElevationTier.card:
        return 18.0;
      case ElevationTier.hero:
      case ElevationTier.floating:
        return 20.0;
    }
  }

  static Color surfaceColor(
    BuildContext context,
    ElevationTier tier, {
    Color? accentColor,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (isDark) {
      switch (tier) {
        case ElevationTier.recessed:
          return const Color(0xFF13161B);
        case ElevationTier.card:
          return const Color(0xFF181C23);
        case ElevationTier.hero:
          return accentColor != null
              ? Color.alphaBlend(
                  accentColor.withValues(alpha: 0.06),
                  const Color(0xFF1F242E),
                )
              : const Color(0xFF1F242E);
        case ElevationTier.floating:
          return const Color(0xFF252B37);
      }
    }

    switch (tier) {
      case ElevationTier.recessed:
        return const Color(0xFFEEF2F6);
      case ElevationTier.card:
        return Colors.white;
      case ElevationTier.hero:
        return accentColor != null
            ? Color.alphaBlend(
                accentColor.withValues(alpha: 0.03),
                Colors.white,
              )
            : Colors.white;
      case ElevationTier.floating:
        return Colors.white;
    }
  }

  static Border border(
    BuildContext context,
    ElevationTier tier, {
    Color? accentColor,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (isDark) {
      switch (tier) {
        case ElevationTier.recessed:
          return Border.all(
            color: Colors.white.withValues(alpha: 0.04),
            width: 1.0,
          );
        case ElevationTier.card:
          return Border.all(
            color: Colors.white.withValues(alpha: 0.06),
            width: 1.0,
          );
        case ElevationTier.hero:
        case ElevationTier.floating:
          return Border.all(
            color: accentColor != null
                ? accentColor.withValues(alpha: 0.25)
                : Colors.white.withValues(alpha: 0.09),
            width: 1.0,
          );
      }
    }

    switch (tier) {
      case ElevationTier.recessed:
        return Border.all(color: const Color(0xFFE2E8F0), width: 1.0);
      case ElevationTier.card:
        return Border.all(color: const Color(0xFFE5E7EB), width: 1.0);
      case ElevationTier.hero:
        return Border.all(
          color: accentColor != null
              ? accentColor.withValues(alpha: 0.22)
              : const Color(0xFFE5E7EB),
          width: 1.0,
        );
      case ElevationTier.floating:
        return Border.all(color: const Color(0xFFE5E7EB), width: 1.0);
    }
  }

  static List<BoxShadow> shadows(
    BuildContext context,
    ElevationTier tier, {
    Color? accentColor,
    bool isBottomDock = false,
    double pressProgress = 0.0,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final factor = (1.0 - (pressProgress.clamp(0.0, 1.0) * 0.45));

    if (isDark) {
      switch (tier) {
        case ElevationTier.recessed:
          return const [];
        case ElevationTier.card:
          return [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.22),
              blurRadius: 8 * factor,
              offset: Offset(0, 2 * factor),
            ),
          ];
        case ElevationTier.hero:
          return [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 20 * factor,
              offset: Offset(0, 8 * factor),
            ),
            if (accentColor != null)
              BoxShadow(
                color: accentColor.withValues(alpha: 0.10),
                blurRadius: 18 * factor,
                offset: Offset(0, 6 * factor),
              ),
          ];
        case ElevationTier.floating:
          return [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 20 * factor,
              offset: Offset(0, (isBottomDock ? -4 : 8) * factor),
            ),
          ];
      }
    }

    switch (tier) {
      case ElevationTier.recessed:
        return const [];
      case ElevationTier.card:
        return [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8 * factor,
            offset: Offset(0, 2 * factor),
          ),
        ];
      case ElevationTier.hero:
        return [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 6 * factor,
            offset: Offset(0, 2 * factor),
          ),
          BoxShadow(
            color: (accentColor ?? Colors.black).withValues(
              alpha: accentColor != null ? 0.10 : 0.07,
            ),
            blurRadius: 24 * factor,
            offset: Offset(0, 10 * factor),
          ),
        ];
      case ElevationTier.floating:
        return [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 20 * factor,
            offset: Offset(0, (isBottomDock ? -4 : 8) * factor),
          ),
        ];
    }
  }

  static BoxDecoration decoration(
    BuildContext context,
    ElevationTier tier, {
    BorderRadius? borderRadius,
    Color? accentColor,
    bool isBottomDock = false,
    Gradient? gradient,
    double pressProgress = 0.0,
  }) {
    final radius = borderRadius ?? BorderRadius.circular(defaultRadius(tier));
    return BoxDecoration(
      color: gradient == null
          ? surfaceColor(context, tier, accentColor: accentColor)
          : null,
      gradient: gradient,
      borderRadius: radius,
      border: border(context, tier, accentColor: accentColor),
      boxShadow: shadows(
        context,
        tier,
        accentColor: accentColor,
        isBottomDock: isBottomDock,
        pressProgress: pressProgress,
      ),
    );
  }
}

/// Reusable elevated container applying [AppElevation] tokens.
class ElevatedSurface extends StatelessWidget {
  final Widget child;
  final ElevationTier tier;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final BorderRadius? borderRadius;
  final Color? accentColor;
  final bool isBottomDock;
  final Gradient? gradient;

  const ElevatedSurface({
    super.key,
    required this.child,
    this.tier = ElevationTier.card,
    this.padding,
    this.margin,
    this.borderRadius,
    this.accentColor,
    this.isBottomDock = false,
    this.gradient,
  });

  @override
  Widget build(BuildContext context) {
    final content = padding != null
        ? Padding(padding: padding!, child: child)
        : child;
    return Container(
      margin: margin,
      decoration: AppElevation.decoration(
        context,
        tier,
        borderRadius: borderRadius,
        accentColor: accentColor,
        isBottomDock: isBottomDock,
        gradient: gradient,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: content,
      ),
    );
  }
}
