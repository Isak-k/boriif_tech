import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'package:app_discovery/core/ads/ad_config.dart';
import 'package:app_discovery/widgets/ads/banner_ad_widget.dart';

void main() {
  group('AdConfig banner unit selection', () {
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    test('uses Google test ads and the test banner unit by default', () {
      expect(AdConfig.useTestAds, true);
      // flutter_test defaults to TargetPlatform.android.
      expect(
        AdConfig.bannerAdUnitId,
        'ca-app-pub-3940256099942544/9214589741',
      );
    });

    test('selects the Android production banner unit only when not testing', () {
      // While useTestAds stays true the production id must never be returned.
      expect(
        AdConfig.bannerAdUnitId,
        isNot('ca-app-pub-9477433818491364/4074993178'),
      );
    });

    test('resolves the iOS test banner unit on iOS', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(
        AdConfig.bannerAdUnitId,
        'ca-app-pub-3940256099942544/2934735716',
      );
    });

    test('leaves the native ad unit selection unchanged', () {
      expect(
        AdConfig.nativeAdUnitId,
        'ca-app-pub-3940256099942544/2247696110',
      );
    });
  });

  group('BannerAdWidget', () {
    testWidgets('reserves no space when the ad cannot load', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BannerAdWidget())),
      );
      // No platform ad is available in the test environment, so the widget
      // must collapse instead of leaving a blank band on screen.
      await tester.pumpAndSettle();

      expect(find.byType(AdWidget), findsNothing);
      expect(tester.getSize(find.byType(BannerAdWidget)), Size.zero);
    });
  });
}
