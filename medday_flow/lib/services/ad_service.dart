import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:app_tracking_transparency/app_tracking_transparency.dart';
import 'package:medday_flow/services/native_connectivity_service.dart';

class _PooledBannerAd {
  final BannerAd ad;
  final DateTime loadedAt;

  const _PooledBannerAd({
    required this.ad,
    required this.loadedAt,
  });
}

class _PooledNativeAd {
  final NativeAd ad;
  final TemplateType templateType;
  final bool isDark;
  final DateTime loadedAt;

  const _PooledNativeAd({
    required this.ad,
    required this.templateType,
    required this.isDark,
    required this.loadedAt,
  });
}

/// Central Ad Service managing Google Mobile Ads initialization,
/// UMP consent info update, RequestConfiguration, concurrent ATT authorization,
/// pixel-exact single-slot standby pools with 45-minute creative TTL,
/// exponential backoff retries, and ConnectivityService + lifecycle awareness.
class AdService extends ChangeNotifier with WidgetsBindingObserver {
  AdService._();
  static final AdService instance = AdService._();

  /// Strict single-slot standby pool so background inventory never depresses Show Rate.
  static const int maxPoolSize = 1;
  static const int maxNativePoolSize = 1;
  static const Duration creativeTtl = Duration(minutes: 45);
  static const int maxConsecutiveRetries = 3;
  static const List<Duration> retryBackoffSchedule = [
    Duration(seconds: 3),
    Duration(seconds: 8),
    Duration(seconds: 20),
  ];

  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;
  Completer<void>? _initCompleter;
  bool _observerRegistered = false;
  StreamSubscription<CustomConnectivityResult>? _connectivitySub;

  // Single-slot standby pools with TTL tracking
  final List<_PooledBannerAd> _readyBanners = [];
  int _inFlightLoads = 0;
  int _preferredBannerWidth = 375;
  AdSize? _cachedAdaptiveSize;

  final List<_PooledNativeAd> _readyNativeAds = [];
  int _inFlightNativeLoads = 0;

  // Exponential backoff, telemetry, connectivity & lifecycle state
  int _consecutiveFailures = 0;
  Timer? _retryTimer;
  bool _isAppPaused = false;
  bool _isOffline = false;
  bool _isAdOpened = false;

  int get prewarmedPoolCount => _readyBanners.length;
  int get prewarmedNativePoolCount => _readyNativeAds.length;
  int get consecutiveFailures => _consecutiveFailures;
  bool get isAppPaused => _isAppPaused;
  bool get isOffline => _isOffline;
  bool get isAdOpened => _isAdOpened;
  bool get hasPendingRetry => _retryTimer?.isActive ?? false;
  int get preferredBannerWidth => _preferredBannerWidth;
  AdSize? get cachedAdaptiveSize => _cachedAdaptiveSize;

  /// Production & Test Banner Unit IDs
  static const String _productionIosBannerId =
      'ca-app-pub-9402443776639153/8317724625';
  static const String _testIosBannerId =
      'ca-app-pub-3940256099942544/2934735716';
  static const String _testAndroidBannerId =
      'ca-app-pub-3940256099942544/6300978111';

  /// Production & Test Native Advanced Unit IDs
  static const String _productionIosNativeId =
      'ca-app-pub-9402443776639153/6006115386';
  static const String _testIosNativeId =
      'ca-app-pub-3940256099942544/3986624511';
  static const String _testAndroidNativeId =
      'ca-app-pub-3940256099942544/2247696110';

  /// Returns official Google test banner ID in debug mode,
  /// and configured production AdMob banner ID in release builds.
  String get bannerAdUnitId {
    if (kDebugMode) {
      return (!kIsWeb && Platform.isAndroid)
          ? _testAndroidBannerId
          : _testIosBannerId;
    }

    if (!kIsWeb && Platform.isIOS) {
      return _productionIosBannerId;
    }

    return _testAndroidBannerId;
  }

  /// Returns official Google test Native Advanced ID in debug mode,
  /// and configured production AdMob Native Advanced ID in release builds.
  String get nativeAdUnitId {
    if (kDebugMode) {
      return (!kIsWeb && Platform.isAndroid)
          ? _testAndroidNativeId
          : _testIosNativeId;
    }

    if (!kIsWeb && Platform.isIOS) {
      return _productionIosNativeId;
    }

    return _testAndroidNativeId;
  }

  /// Computes the exponential backoff delay for retry attempt [attempt] (1-indexed).
  /// Returns null once [maxConsecutiveRetries] is exceeded.
  static Duration? backoffDelayForAttempt(int attempt) {
    if (attempt <= 0 || attempt > maxConsecutiveRetries) return null;
    final index = math.min(attempt - 1, retryBackoffSchedule.length - 1);
    return retryBackoffSchedule[index];
  }

  /// Returns true if a creative loaded at [loadedAt] has exceeded the 45-minute TTL.
  static bool isCreativeExpired(DateTime loadedAt, {DateTime? now}) {
    final current = now ?? DateTime.now();
    return current.difference(loadedAt) >= creativeTtl;
  }

  /// Computes exact device logical width from the primary FlutterView.
  int _resolveStartupLogicalWidth() {
    try {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      if (views.isNotEmpty) {
        final view = views.first;
        if (view.devicePixelRatio > 0 && view.physicalSize.width > 0) {
          return (view.physicalSize.width / view.devicePixelRatio).truncate();
        }
      }
    } catch (_) {}
    return _preferredBannerWidth;
  }

  /// Updates the viewport width used for anchored adaptive banner sizing.
  void updateViewportWidth(int width) {
    if (width > 0 && width != _preferredBannerWidth) {
      _preferredBannerWidth = width;
      _cachedAdaptiveSize = null;
    }
  }

  /// Resolves an anchored adaptive banner AdSize for [width], falling back to AdSize.banner.
  Future<AdSize> resolveBannerSize(int width) async {
    if (kIsWeb || width <= 0) return AdSize.banner;
    if (_cachedAdaptiveSize != null && width == _preferredBannerWidth) {
      return _cachedAdaptiveSize!;
    }
    try {
      final adaptive = await AdSize.getLargeAnchoredAdaptiveBannerAdSize(width);
      final resolved = adaptive ?? AdSize.banner;
      if (width == _preferredBannerWidth) {
        _cachedAdaptiveSize = resolved;
      }
      return resolved;
    } catch (_) {
      return AdSize.banner;
    }
  }

  /// Initializes AdMob immediately on the first post-frame callback, configures
  /// auction RequestConfiguration, runs UMP consent update, subscribes to
  /// ConnectivityService, and requests ATT authorization concurrently on iOS.
  Future<void> initialize({bool deferPastFirstFrame = false}) async {
    if (kIsWeb) return;
    if (_isInitialized) return;
    if (_initCompleter != null) return _initCompleter!.future;

    _initCompleter = Completer<void>();
    try {
      _ensureLifecycleObserver();
      _subscribeConnectivity();

      if (deferPastFirstFrame) {
        final postFrameCompleter = Completer<void>();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!postFrameCompleter.isCompleted) {
            postFrameCompleter.complete();
          }
        });
        await postFrameCompleter.future;
      }

      // Compute pixel-exact logical viewport width up front
      final exactWidth = _resolveStartupLogicalWidth();
      if (exactWidth > 0) {
        _preferredBannerWidth = exactWidth;
      }

      // Configure general-audience auction request parameters
      try {
        await MobileAds.instance.updateRequestConfiguration(
          RequestConfiguration(
            ageRestrictedTreatment: AgeRestrictedTreatment.unspecified,
            maxAdContentRating: MaxAdContentRating.g,
          ),
        );
      } catch (e) {
        debugPrint('AdService: RequestConfiguration non-fatal error: $e');
      }

      // Initialize MobileAds immediately so banner & native pre-warming starts right away
      await MobileAds.instance.initialize();
      _isInitialized = true;
      debugPrint('✅ AdService: MobileAds initialized successfully (width=${_preferredBannerWidth}pt)');

      // Resolve adaptive banner size once up front
      await resolveBannerSize(_preferredBannerWidth);

      // Run UMP consent update asynchronously without blocking startup UI frames
      unawaited(_requestUmpConsentAsync());

      // Start pre-warming single-slot standby pools immediately
      unawaited(warmBannerPool());
      unawaited(warmNativePool());

      // Request ATT authorization concurrently without blocking MobileAds initialization
      if (Platform.isIOS) {
        unawaited(_requestAttConcurrently());
      }
    } catch (e) {
      debugPrint('❌ AdService: Initialization failed: $e');
    } finally {
      if (_initCompleter != null && !_initCompleter!.isCompleted) {
        _initCompleter!.complete();
      }
    }
  }

  void _ensureLifecycleObserver() {
    if (_observerRegistered) return;
    try {
      WidgetsBinding.instance.addObserver(this);
      _observerRegistered = true;
    } catch (_) {}
  }

  void _subscribeConnectivity() {
    if (_connectivitySub != null) return;
    try {
      _connectivitySub = NativeConnectivityService.onConnectivityChanged.listen(
        _handleConnectivityChange,
      );
    } catch (_) {}
  }

  void _handleConnectivityChange(CustomConnectivityResult status) {
    if (status == CustomConnectivityResult.none) {
      _isOffline = true;
      _retryTimer?.cancel();
      _retryTimer = null;
    } else {
      final wasOffline = _isOffline;
      _isOffline = false;
      if (wasOffline) {
        _consecutiveFailures = 0;
        if (_isInitialized && !_isAppPaused && !_isAdOpened) {
          unawaited(warmBannerPool());
          unawaited(warmNativePool());
        }
      }
    }
  }

  Future<void> _requestUmpConsentAsync() async {
    try {
      ConsentInformation.instance.requestConsentInfoUpdate(
        ConsentRequestParameters(),
        () {
          debugPrint('AdService: UMP consent info updated');
        },
        (FormError error) {
          debugPrint('AdService: UMP consent info note: ${error.message}');
        },
      );
    } catch (e) {
      debugPrint('AdService: UMP consent update skipped: $e');
    }
  }

  Future<void> _requestAttConcurrently() async {
    try {
      final status = await AppTrackingTransparency.trackingAuthorizationStatus;
      if (status == TrackingStatus.notDetermined) {
        final newStatus =
            await AppTrackingTransparency.requestTrackingAuthorization();
        debugPrint('AdService: ATT authorization result: $newStatus');
        if (newStatus == TrackingStatus.authorized) {
          _clearPool();
          _consecutiveFailures = 0;
          await warmBannerPool();
          await warmNativePool();
        }
      } else {
        debugPrint('AdService: ATT status already determined: $status');
      }
    } catch (e) {
      debugPrint('AdService: ATT check non-fatal error: $e');
    }
  }

  /// Evicts any pooled creatives that have exceeded the 45-minute TTL.
  void _evictExpiredCreatives({DateTime? now}) {
    _readyBanners.removeWhere((entry) {
      if (isCreativeExpired(entry.loadedAt, now: now)) {
        entry.ad.dispose();
        return true;
      }
      return false;
    });

    _readyNativeAds.removeWhere((entry) {
      if (isCreativeExpired(entry.loadedAt, now: now)) {
        entry.ad.dispose();
        return true;
      }
      return false;
    });
  }

  /// Acquires a pre-warmed BannerAd immediately (0ms wait) if valid within TTL,
  /// and replenishes the single-slot pool in the background.
  BannerAd? acquirePrewarmedBanner({int? width}) {
    if (width != null) {
      updateViewportWidth(width);
    }
    _evictExpiredCreatives();

    if (_readyBanners.isNotEmpty) {
      final entry = _readyBanners.removeAt(0);
      unawaited(warmBannerPool());
      return entry.ad;
    }
    unawaited(warmBannerPool());
    return null;
  }

  /// Pre-warms up to [maxPoolSize] (1) anchored adaptive BannerAd in memory.
  Future<void> warmBannerPool({int? width}) async {
    if (kIsWeb || _isAppPaused || _isOffline || _isAdOpened) return;
    if (width != null) {
      updateViewportWidth(width);
    }
    if (!_isInitialized) {
      await initialize();
    }
    if (!_isInitialized || _isAppPaused || _isOffline || _isAdOpened) return;

    _evictExpiredCreatives();
    if (_readyBanners.length + _inFlightLoads < maxPoolSize) {
      _inFlightLoads++;
      unawaited(_loadSingleBannerIntoPool());
    }
  }

  Future<void> _loadSingleBannerIntoPool() async {
    try {
      final size = await resolveBannerSize(_preferredBannerWidth);
      if (_isAppPaused || _isOffline || _isAdOpened) {
        _inFlightLoads = math.max(0, _inFlightLoads - 1);
        return;
      }

      final ad = BannerAd(
        adUnitId: bannerAdUnitId,
        size: size,
        request: const AdRequest(),
        listener: BannerAdListener(
          onAdLoaded: (loadedAd) {
            _inFlightLoads = math.max(0, _inFlightLoads - 1);
            _consecutiveFailures = 0;
            _retryTimer?.cancel();
            _retryTimer = null;

            if (_readyBanners.length >= maxPoolSize) {
              loadedAd.dispose();
            } else {
              _readyBanners.add(_PooledBannerAd(
                ad: loadedAd as BannerAd,
                loadedAt: DateTime.now(),
              ));
              notifyListeners();
            }
          },
          onAdFailedToLoad: (failedAd, error) {
            _inFlightLoads = math.max(0, _inFlightLoads - 1);
            debugPrint('AdService: Failed to pre-warm banner ad: $error');
            failedAd.dispose();
            _scheduleBackoffRetry();
          },
          onAdImpression: (_) => debugPrint('AdService: Banner impression logged'),
          onAdClicked: (_) => debugPrint('AdService: Banner clicked'),
          onAdOpened: (_) {
            _isAdOpened = true;
          },
          onAdClosed: (_) {
            _isAdOpened = false;
            unawaited(warmBannerPool());
          },
          onAdWillDismissScreen: (_) {
            _isAdOpened = false;
          },
        ),
      );

      await ad.load();
    } catch (e) {
      _inFlightLoads = math.max(0, _inFlightLoads - 1);
      debugPrint('AdService: Error loading banner into pool: $e');
      _scheduleBackoffRetry();
    }
  }

  /// Builds default theme-matched NativeTemplateStyle for pre-warming.
  static NativeTemplateStyle buildDefaultNativeTemplateStyle({
    required TemplateType templateType,
    required bool isDark,
  }) {
    final bgColor = isDark ? const Color(0xFF1E1E1E) : Colors.white;
    final primaryText = isDark ? Colors.white : const Color(0xFF111827);
    final secondaryText = isDark ? const Color(0xFF9CA3AF) : const Color(0xFF4B5563);
    const accentColor = Color(0xFF2563EB);

    return NativeTemplateStyle(
      templateType: templateType,
      mainBackgroundColor: bgColor,
      cornerRadius: 16.0,
      callToActionTextStyle: NativeTemplateTextStyle(
        textColor: Colors.white,
        backgroundColor: accentColor,
        style: NativeTemplateFontStyle.bold,
        size: 14.0,
      ),
      primaryTextStyle: NativeTemplateTextStyle(
        textColor: primaryText,
        backgroundColor: bgColor,
        style: NativeTemplateFontStyle.bold,
        size: 15.0,
      ),
      secondaryTextStyle: NativeTemplateTextStyle(
        textColor: secondaryText,
        backgroundColor: bgColor,
        style: NativeTemplateFontStyle.normal,
        size: 13.0,
      ),
      tertiaryTextStyle: NativeTemplateTextStyle(
        textColor: secondaryText,
        backgroundColor: bgColor,
        style: NativeTemplateFontStyle.normal,
        size: 12.0,
      ),
    );
  }

  /// Acquires a pre-warmed NativeAd matching [templateType] and [isDark] within TTL,
  /// or triggers background loading so the caller snaps in as soon as ready.
  NativeAd? acquirePrewarmedNativeAd({
    required TemplateType templateType,
    required NativeTemplateStyle templateStyle,
    required bool isDark,
  }) {
    _evictExpiredCreatives();

    final idx = _readyNativeAds.indexWhere(
      (entry) => entry.templateType == templateType && entry.isDark == isDark,
    );
    if (idx >= 0) {
      final entry = _readyNativeAds.removeAt(idx);
      unawaited(warmNativePool(
        templateType: templateType,
        templateStyle: templateStyle,
        isDark: isDark,
      ));
      return entry.ad;
    }

    unawaited(warmNativePool(
      templateType: templateType,
      templateStyle: templateStyle,
      isDark: isDark,
    ));
    return null;
  }

  /// Pre-warms up to [maxNativePoolSize] (1) NativeAd in memory.
  Future<void> warmNativePool({
    TemplateType templateType = TemplateType.small,
    NativeTemplateStyle? templateStyle,
    bool isDark = false,
  }) async {
    if (kIsWeb || _isAppPaused || _isOffline || _isAdOpened) return;
    if (!_isInitialized) {
      await initialize();
    }
    if (!_isInitialized || _isAppPaused || _isOffline || _isAdOpened) return;

    _evictExpiredCreatives();
    if (_readyNativeAds.length + _inFlightNativeLoads >= maxNativePoolSize) {
      return;
    }

    _inFlightNativeLoads++;
    final style = templateStyle ??
        buildDefaultNativeTemplateStyle(
          templateType: templateType,
          isDark: isDark,
        );

    unawaited(_loadSingleNativeAdIntoPool(
      templateType: templateType,
      templateStyle: style,
      isDark: isDark,
    ));
  }

  Future<void> _loadSingleNativeAdIntoPool({
    required TemplateType templateType,
    required NativeTemplateStyle templateStyle,
    required bool isDark,
  }) async {
    try {
      if (_isAppPaused || _isOffline || _isAdOpened) {
        _inFlightNativeLoads = math.max(0, _inFlightNativeLoads - 1);
        return;
      }

      final ad = NativeAd(
        adUnitId: nativeAdUnitId,
        request: const AdRequest(),
        nativeTemplateStyle: templateStyle,
        listener: NativeAdListener(
          onAdLoaded: (loadedAd) {
            _inFlightNativeLoads = math.max(0, _inFlightNativeLoads - 1);
            _consecutiveFailures = 0;
            _retryTimer?.cancel();
            _retryTimer = null;

            if (_readyNativeAds.length >= maxNativePoolSize) {
              loadedAd.dispose();
            } else {
              _readyNativeAds.add(_PooledNativeAd(
                ad: loadedAd as NativeAd,
                templateType: templateType,
                isDark: isDark,
                loadedAt: DateTime.now(),
              ));
              notifyListeners();
            }
          },
          onAdFailedToLoad: (failedAd, error) {
            _inFlightNativeLoads = math.max(0, _inFlightNativeLoads - 1);
            debugPrint('AdService: Failed to pre-warm native ad: $error');
            failedAd.dispose();
            _scheduleBackoffRetry();
          },
          onAdImpression: (_) => debugPrint('AdService: Native impression logged'),
          onAdClicked: (_) => debugPrint('AdService: Native ad clicked'),
          onAdOpened: (_) {
            _isAdOpened = true;
          },
          onAdClosed: (_) {
            _isAdOpened = false;
            unawaited(warmNativePool(
              templateType: templateType,
              templateStyle: templateStyle,
              isDark: isDark,
            ));
          },
          onAdWillDismissScreen: (_) {
            _isAdOpened = false;
          },
        ),
      );

      await ad.load();
    } catch (e) {
      _inFlightNativeLoads = math.max(0, _inFlightNativeLoads - 1);
      debugPrint('AdService: Error loading native ad into pool: $e');
      _scheduleBackoffRetry();
    }
  }

  void _scheduleBackoffRetry() {
    if (_isAppPaused || _isOffline) return;
    _consecutiveFailures++;
    final delay = backoffDelayForAttempt(_consecutiveFailures);
    if (delay == null) {
      debugPrint(
        'AdService: Max consecutive retries ($maxConsecutiveRetries) reached; pausing until resume',
      );
      return;
    }

    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      if (!_isAppPaused && !_isOffline && !_isAdOpened) {
        if (_readyBanners.isEmpty) {
          unawaited(warmBannerPool());
        }
        if (_readyNativeAds.isEmpty) {
          unawaited(warmNativePool());
        }
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _isAppPaused = true;
      _retryTimer?.cancel();
      _retryTimer = null;
    } else if (state == AppLifecycleState.resumed) {
      _isAppPaused = false;
      _consecutiveFailures = 0;
      if (_isInitialized && !_isOffline && !_isAdOpened) {
        unawaited(warmBannerPool());
        unawaited(warmNativePool());
      }
    }
  }

  void _clearPool() {
    for (final entry in _readyBanners) {
      entry.ad.dispose();
    }
    _readyBanners.clear();

    for (final entry in _readyNativeAds) {
      entry.ad.dispose();
    }
    _readyNativeAds.clear();
  }

  @visibleForTesting
  void recordAdFailureForTesting() {
    _scheduleBackoffRetry();
  }

  @visibleForTesting
  void handleConnectivityChangeForTesting(CustomConnectivityResult status) {
    _handleConnectivityChange(status);
  }

  @visibleForTesting
  void seedPooledAdsForTesting({
    BannerAd? bannerAd,
    NativeAd? nativeAd,
    DateTime? loadedAt,
    bool isDark = false,
  }) {
    final ts = loadedAt ?? DateTime.now();
    if (bannerAd != null && _readyBanners.length < maxPoolSize) {
      _readyBanners.add(_PooledBannerAd(ad: bannerAd, loadedAt: ts));
    }
    if (nativeAd != null && _readyNativeAds.length < maxNativePoolSize) {
      _readyNativeAds.add(_PooledNativeAd(
        ad: nativeAd,
        templateType: TemplateType.small,
        isDark: isDark,
        loadedAt: ts,
      ));
    }
  }

  @visibleForTesting
  void evictExpiredCreativesForTesting({DateTime? now}) {
    _evictExpiredCreatives(now: now);
  }

  @visibleForTesting
  void resetForTesting() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _connectivitySub?.cancel();
    _connectivitySub = null;
    _clearPool();
    _inFlightLoads = 0;
    _inFlightNativeLoads = 0;
    _consecutiveFailures = 0;
    _isAppPaused = false;
    _isOffline = false;
    _isAdOpened = false;
    _isInitialized = false;
    _initCompleter = null;
    _cachedAdaptiveSize = null;
    _preferredBannerWidth = 375;
  }
}
