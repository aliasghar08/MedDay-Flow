import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:medday_flow/main.dart' show appRouteObserver;
import 'package:medday_flow/services/ad_service.dart';
import 'package:medday_flow/services/native_connectivity_service.dart';
import 'package:medday_flow/widgets/ad_banner_widget.dart';
import 'package:medday_flow/widgets/native_ad_card_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AdService.instance.resetForTesting();
  });

  tearDown(() {
    AdService.instance.resetForTesting();
  });

  group('AdService Single-Slot TTL Pool, Connectivity & Backoff Retries', () {
    test('AdService enforces single-slot standby pool cap (1 banner + 1 native) and distinct unit IDs', () {
      expect(AdService.maxPoolSize, equals(1));
      expect(AdService.maxNativePoolSize, equals(1));
      expect(AdService.creativeTtl, equals(const Duration(minutes: 45)));
      expect(AdService.instance.bannerAdUnitId, isNotEmpty);
      expect(AdService.instance.nativeAdUnitId, isNotEmpty);
      expect(
        AdService.instance.bannerAdUnitId,
        isNot(equals(AdService.instance.nativeAdUnitId)),
      );
    });

    test('45-minute creative TTL detects and evicts stale pooled ads', () {
      final now = DateTime(2026, 12, 3, 12, 0);
      final fresh = now.subtract(const Duration(minutes: 44));
      final exactTtl = now.subtract(const Duration(minutes: 45));
      final stale = now.subtract(const Duration(minutes: 60));

      expect(AdService.isCreativeExpired(fresh, now: now), isFalse);
      expect(AdService.isCreativeExpired(exactTtl, now: now), isTrue);
      expect(AdService.isCreativeExpired(stale, now: now), isTrue);

      final banner = BannerAd(
        adUnitId: AdService.instance.bannerAdUnitId,
        size: AdSize.banner,
        request: const AdRequest(),
        listener: const BannerAdListener(),
      );
      AdService.instance.seedPooledAdsForTesting(
        bannerAd: banner,
        loadedAt: stale,
      );
      expect(AdService.instance.prewarmedPoolCount, equals(1));

      // Evicting at `now` should purge the 60-minute-old creative
      AdService.instance.evictExpiredCreativesForTesting(now: now);
      expect(AdService.instance.prewarmedPoolCount, equals(0));
    });

    test('Connectivity offline pauses backoff retries and online immediately resets for warm', () {
      final service = AdService.instance;
      service.recordAdFailureForTesting();
      expect(service.consecutiveFailures, equals(1));
      expect(service.hasPendingRetry, isTrue);

      // Going offline cancels pending retry timers and suppresses new retries
      service.handleConnectivityChangeForTesting(CustomConnectivityResult.none);
      expect(service.isOffline, isTrue);
      expect(service.hasPendingRetry, isFalse);

      service.recordAdFailureForTesting();
      expect(service.hasPendingRetry, isFalse);

      // Returning online resets failure counter and clears offline state
      service.handleConnectivityChangeForTesting(CustomConnectivityResult.wifi);
      expect(service.isOffline, isFalse);
      expect(service.consecutiveFailures, equals(0));
    });

    test('backoffDelayForAttempt follows 3s -> 8s -> 20s and stops after max 3 retries', () {
      expect(AdService.backoffDelayForAttempt(0), isNull);
      expect(AdService.backoffDelayForAttempt(1), equals(const Duration(seconds: 3)));
      expect(AdService.backoffDelayForAttempt(2), equals(const Duration(seconds: 8)));
      expect(AdService.backoffDelayForAttempt(3), equals(const Duration(seconds: 20)));
      expect(AdService.backoffDelayForAttempt(4), isNull);
    });

    test('resolveBannerSize falls back to AdSize.banner when platform channel unavailable or invalid width', () async {
      final invalidSize = await AdService.instance.resolveBannerSize(0);
      expect(invalidSize, equals(AdSize.banner));

      final fallbackSize = await AdService.instance.resolveBannerSize(390);
      expect(fallbackSize, equals(AdSize.banner));
    });

    test('Exponential backoff pauses on AppLifecycleState.paused and resets on resumed', () {
      final service = AdService.instance;
      service.recordAdFailureForTesting();
      expect(service.consecutiveFailures, equals(1));
      expect(service.hasPendingRetry, isTrue);

      service.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(service.isAppPaused, isTrue);
      expect(service.hasPendingRetry, isFalse);

      service.recordAdFailureForTesting();
      expect(service.hasPendingRetry, isFalse);

      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(service.isAppPaused, isFalse);
      expect(service.consecutiveFailures, equals(0));
    });
  });

  group('Route-Aware Banner Ownership & Multi-Viewport Sizing', () {
    testWidgets('AdBannerWidget handles RouteObserver push/pop lifecycle cleanly without assertions', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const Scaffold(
                        body: Text('Second Route'),
                        bottomNavigationBar: AdBannerWidget(),
                      ),
                    ),
                  );
                },
                child: const Text('Push'),
              ),
              bottomNavigationBar: const AdBannerWidget(),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(AdBannerWidget), findsOneWidget);

      // Push second route -> triggers didPushNext on Route 1 & didPush on Route 2
      await tester.tap(find.text('Push'));
      await tester.pumpAndSettle();
      expect(find.text('Second Route'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Pop back -> triggers didPop on Route 2 & didPopNext on Route 1
      Navigator.of(tester.element(find.text('Second Route'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Push'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('computeCardSpec selects small template on <380pt or compact and medium on >=380pt auto/rich', () {
      final se1x = NativeAdCardWidget.computeCardSpec(
        variant: NativeCardVariant.auto,
        availableWidth: 320,
        textScale: 1.0,
      );
      expect(se1x.templateType, equals(TemplateType.small));
      expect(se1x.height, equals(96.0));

      final se13x = NativeAdCardWidget.computeCardSpec(
        variant: NativeCardVariant.auto,
        availableWidth: 320,
        textScale: 1.3,
      );
      expect(se13x.templateType, equals(TemplateType.small));
      expect(se13x.height, equals(125.0));

      final miniRich = NativeAdCardWidget.computeCardSpec(
        variant: NativeCardVariant.rich,
        availableWidth: 375,
        textScale: 1.0,
      );
      expect(miniRich.templateType, equals(TemplateType.small));
      expect(miniRich.height, equals(96.0));

      final stdAuto = NativeAdCardWidget.computeCardSpec(
        variant: NativeCardVariant.auto,
        availableWidth: 393,
        textScale: 1.0,
      );
      expect(stdAuto.templateType, equals(TemplateType.medium));
      expect(stdAuto.height, inInclusiveRange(290.0, 340.0));

      final proCompact = NativeAdCardWidget.computeCardSpec(
        variant: NativeCardVariant.compact,
        availableWidth: 430,
        textScale: 1.3,
      );
      expect(proCompact.templateType, equals(TemplateType.small));
      expect(proCompact.height, equals(125.0));
    });

    final viewports = <Size>[
      const Size(320, 568),
      const Size(375, 812),
      const Size(393, 852),
      const Size(430, 932),
    ];

    for (final size in viewports) {
      for (final scale in [1.0, 1.3]) {
        testWidgets(
          'AdBannerWidget and NativeAdCardWidget render cleanly at ${size.width.toInt()}x${size.height.toInt()} @ ${scale}x',
          (tester) async {
            await tester.binding.setSurfaceSize(size);
            addTearDown(() => tester.binding.setSurfaceSize(null));

            await tester.pumpWidget(
              MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(scale),
                ),
                child: MaterialApp(
                  navigatorObservers: [appRouteObserver],
                  home: const Scaffold(
                    body: SingleChildScrollView(
                      child: Column(
                        children: [
                          NativeAdCardWidget(variant: NativeCardVariant.compact),
                          NativeAdCardWidget(variant: NativeCardVariant.auto),
                        ],
                      ),
                    ),
                    bottomNavigationBar: AdBannerWidget(),
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(tester.takeException(), isNull);
            expect(find.byType(AdBannerWidget), findsOneWidget);
            expect(find.byType(NativeAdCardWidget), findsNWidgets(2));
          },
        );
      }
    }
  });
}
