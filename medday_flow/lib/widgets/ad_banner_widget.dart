import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:medday_flow/main.dart' show appRouteObserver;
import 'package:medday_flow/services/ad_service.dart';

/// Reusable Google Mobile Ads banner widget with route-aware ownership.
/// - Subscribes to [appRouteObserver] via [RouteAware] so only the topmost visible
///   route attaches and displays an active [BannerAd] (eliminating offstage route contention).
/// - Uses [LayoutBuilder] + [MediaQuery] to compute available width and reload cleanly
///   when orientation or viewport width changes.
/// - Zero-jump [AnimatedSize] (`220ms`) + [AnimatedOpacity] (`200ms`) entrance.
/// - `1px` top hairline border, subtle upward ambient shadow, `10pt` accidental-tap buffer,
///   and `SafeArea(top: false, bottom: true)` inside a theme-aware full-width dock.
/// - Collapses cleanly to [SizedBox.shrink] when keyboard is active (`viewInsets.bottom > 80`).
class AdBannerWidget extends StatefulWidget {
  const AdBannerWidget({super.key});

  @override
  State<AdBannerWidget> createState() => _AdBannerWidgetState();
}

class _AdBannerWidgetState extends State<AdBannerWidget> with RouteAware {
  BannerAd? _bannerAd;
  bool _isLoaded = false;
  bool _isCurrentRoute = true;
  int _lastWidth = 0;
  Orientation? _lastOrientation;
  ModalRoute<void>? _subscribedRoute;

  @override
  void initState() {
    super.initState();
    AdService.instance.addListener(_onAdServiceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
      final width = MediaQuery.of(context).size.width.truncate();
      final orientation = MediaQuery.of(context).orientation;
      _attachOrReloadForViewport(width, orientation);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && route != _subscribedRoute) {
      if (_subscribedRoute != null) {
        appRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      appRouteObserver.subscribe(this, route);
    }
    _isCurrentRoute = route?.isCurrent ?? true;
  }

  @override
  void didPush() {
    if (!mounted) return;
    _isCurrentRoute = true;
    final width = _lastWidth > 0 ? _lastWidth : MediaQuery.of(context).size.width.truncate();
    final orientation = _lastOrientation ?? MediaQuery.of(context).orientation;
    _attachOrReloadForViewport(width, orientation);
  }

  @override
  void didPushNext() {
    if (!mounted) return;
    setState(() {
      _isCurrentRoute = false;
      _detachBanner();
    });
  }

  @override
  void didPopNext() {
    if (!mounted) return;
    _isCurrentRoute = true;
    final width = _lastWidth > 0 ? _lastWidth : MediaQuery.of(context).size.width.truncate();
    final orientation = _lastOrientation ?? MediaQuery.of(context).orientation;
    _attachOrReloadForViewport(width, orientation);
  }

  @override
  void didPop() {
    if (!mounted) return;
    _isCurrentRoute = false;
    _detachBanner();
  }

  void _detachBanner() {
    _bannerAd?.dispose();
    _bannerAd = null;
    _isLoaded = false;
  }

  void _onAdServiceChanged() {
    if (!mounted || _isLoaded || !_isCurrentRoute) return;
    final width = _lastWidth > 0 ? _lastWidth : MediaQuery.of(context).size.width.truncate();
    final orientation = _lastOrientation ?? MediaQuery.of(context).orientation;
    _attachOrReloadForViewport(width, orientation);
  }

  void _attachOrReloadForViewport(int width, Orientation orientation) {
    if (kIsWeb || !mounted || width <= 0 || !_isCurrentRoute) return;

    final viewportChanged =
        (_lastWidth > 0 && (_lastWidth - width).abs() > 8) ||
        (_lastOrientation != null && _lastOrientation != orientation);

    _lastWidth = width;
    _lastOrientation = orientation;

    if (viewportChanged && _isLoaded) {
      _detachBanner();
    }

    if (_isLoaded) return;

    final ad = AdService.instance.acquirePrewarmedBanner(width: width);
    if (ad != null) {
      setState(() {
        _bannerAd = ad;
        _isLoaded = true;
      });
    }
  }

  @override
  void dispose() {
    AdService.instance.removeListener(_onAdServiceChanged);
    if (_subscribedRoute != null) {
      appRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    _detachBanner();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final isKeyboardOpen = media.viewInsets.bottom > 80;
    final routeIsCurrent = ModalRoute.of(context)?.isCurrent ?? _isCurrentRoute;

    if (isKeyboardOpen || !routeIsCurrent || !_isCurrentRoute) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = (constraints.hasBoundedWidth && constraints.maxWidth > 0)
            ? constraints.maxWidth.truncate()
            : media.size.width.truncate();

        if ((_lastWidth > 0 && (_lastWidth - availableWidth).abs() > 8) ||
            (_lastOrientation != null && _lastOrientation != media.orientation)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _attachOrReloadForViewport(availableWidth, media.orientation);
            }
          });
        }

        final showBanner = _isLoaded && _bannerAd != null;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final dockBg = isDark ? const Color(0xFF1E1E1E) : Colors.white;
        final borderColor =
            isDark ? const Color(0xFF2E2E2E) : const Color(0xFFE5E7EB);

        return AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: !showBanner
              ? const SizedBox.shrink()
              : AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: showBanner ? 1.0 : 0.0,
                  child: Container(
                    width: double.infinity,
                    clipBehavior: Clip.hardEdge,
                    decoration: BoxDecoration(
                      color: dockBg,
                      border: Border(
                        top: BorderSide(
                          color: borderColor,
                          width: 1.0,
                        ),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
                          offset: const Offset(0, -3),
                          blurRadius: 6,
                        ),
                      ],
                    ),
                    child: SafeArea(
                      top: false,
                      bottom: true,
                      child: Padding(
                        // 10pt top accidental-tap buffer above the ad creative
                        padding: const EdgeInsets.only(top: 10.0, bottom: 4.0),
                        child: Align(
                          alignment: Alignment.center,
                          heightFactor: 1.0,
                          child: SizedBox(
                            width: _bannerAd!.size.width.toDouble(),
                            height: _bannerAd!.size.height.toDouble(),
                            child: AdWidget(ad: _bannerAd!),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}
