import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:medday_flow/services/ad_service.dart';

/// Sizing variant for [NativeAdCardWidget].
enum NativeCardVariant {
  /// Automatically selects [TemplateType.medium] on >= 380pt viewports
  /// and [TemplateType.small] on compact (< 380pt) iPhones.
  auto,

  /// Always uses compact [TemplateType.small] (96pt-125pt scaled with Dynamic Type).
  compact,

  /// Uses [TemplateType.medium] (290pt-340pt) when width permits (>= 380pt),
  /// falling back safely to [TemplateType.small] on narrow viewports (< 380pt).
  rich,
}

/// Computed template and height for a given viewport width and text scale.
@immutable
class NativeCardSizeSpec {
  final TemplateType templateType;
  final double height;

  const NativeCardSizeSpec({
    required this.templateType,
    required this.height,
  });
}

/// Intelligent, theme-matched Native Advanced ad card built with pure Dart
/// [NativeTemplateStyle] (no custom Swift/Obj-C factory boilerplate required).
/// - Collapses to [SizedBox.shrink] while loading or unfilled.
/// - Expands smoothly with [AnimatedSize] + [FadeTransition].
class NativeAdCardWidget extends StatefulWidget {
  final NativeCardVariant variant;
  final EdgeInsetsGeometry margin;

  const NativeAdCardWidget({
    super.key,
    this.variant = NativeCardVariant.auto,
    this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
  });

  /// Computes responsive [TemplateType] and height from viewport width and Dynamic Type scale.
  static NativeCardSizeSpec computeCardSpec({
    required NativeCardVariant variant,
    required double availableWidth,
    required double textScale,
  }) {
    final clampedScale = textScale.clamp(1.0, 1.3);
    final isCompactViewport = availableWidth < 380.0;

    if (variant == NativeCardVariant.compact || isCompactViewport) {
      return NativeCardSizeSpec(
        templateType: TemplateType.small,
        height: (96.0 * clampedScale).roundToDouble(),
      );
    }

    // Medium template for rich / auto on >= 380pt viewports (clamped 290..340)
    final proportionalHeight = (availableWidth * 0.78).clamp(290.0, 340.0);
    return NativeCardSizeSpec(
      templateType: TemplateType.medium,
      height: proportionalHeight.roundToDouble(),
    );
  }

  @override
  State<NativeAdCardWidget> createState() => _NativeAdCardWidgetState();
}

class _NativeAdCardWidgetState extends State<NativeAdCardWidget>
    with SingleTickerProviderStateMixin {
  NativeAd? _nativeAd;
  bool _isLoaded = false;
  TemplateType? _loadedTemplateType;
  bool? _loadedIsDark;

  late final AnimationController _fadeController;
  late final Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _fadeController,
      curve: Curves.easeOut,
    );
    AdService.instance.addListener(_onAdServiceChanged);
  }

  void _onAdServiceChanged() {
    if (!mounted || _isLoaded) return;
    if (_loadedTemplateType != null && _loadedIsDark != null) {
      _tryAcquireNativeAd(_loadedTemplateType!, _loadedIsDark!);
    }
  }

  void _tryAcquireNativeAd(TemplateType templateType, bool isDark) {
    if (kIsWeb || _isLoaded || !mounted) return;

    _loadedTemplateType = templateType;
    _loadedIsDark = isDark;

    final style = AdService.buildDefaultNativeTemplateStyle(
      templateType: templateType,
      isDark: isDark,
    );
    final ad = AdService.instance.acquirePrewarmedNativeAd(
      templateType: templateType,
      templateStyle: style,
      isDark: isDark,
    );

    if (ad != null) {
      setState(() {
        _nativeAd = ad;
        _isLoaded = true;
      });
      _fadeController.forward();
    }
  }

  @override
  void dispose() {
    AdService.instance.removeListener(_onAdServiceChanged);
    _fadeController.dispose();
    _nativeAd?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final fallbackWidth = MediaQuery.of(context).size.width;
        final availableWidth =
            (constraints.hasBoundedWidth && constraints.maxWidth > 0)
                ? constraints.maxWidth
                : fallbackWidth;

        final spec = NativeAdCardWidget.computeCardSpec(
          variant: widget.variant,
          availableWidth: availableWidth,
          textScale: textScale,
        );

        if (!_isLoaded &&
            (_loadedTemplateType != spec.templateType ||
                _loadedIsDark != isDark)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _tryAcquireNativeAd(spec.templateType, isDark);
            }
          });
        }

        return AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: (!_isLoaded || _nativeAd == null)
              ? const SizedBox.shrink()
              : FadeTransition(
                  opacity: _fadeAnimation,
                  child: Container(
                    margin: widget.margin,
                    height: spec.height,
                    width: double.infinity,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : const Color(0xFFE5E7EB),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: AdWidget(ad: _nativeAd!),
                  ),
                ),
        );
      },
    );
  }
}
