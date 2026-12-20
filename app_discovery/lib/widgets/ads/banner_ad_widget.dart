import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../core/ads/ad_config.dart';
import '../../core/ads/ad_manager.dart';
import '../../core/theme/app_colors.dart';

/// A single, theme-aware Google AdMob anchored adaptive banner advertisement.
///
/// Intended for a fixed position at the bottom of a screen — in Boriif Tech it
/// sits directly above the shared bottom navigation, on the Home tab only. The
/// banner:
///  * sizes itself to a Google-optimised anchored adaptive banner for the
///    current screen width (responsive across phones, foldables and tablets),
///  * reserves **no** space while loading, when ads are disabled/unsupported,
///    or when the request fails — the widget collapses to [SizedBox.shrink] so
///    the surrounding layout is never broken and no blank gap is left behind,
///  * requests the ad exactly once per widget lifetime (rebuilds never trigger
///    duplicate requests) and disposes the [BannerAd] when it is removed,
///  * adapts its chrome to the active light/dark theme.
class BannerAdWidget extends StatefulWidget {
  const BannerAdWidget({super.key});

  @override
  State<BannerAdWidget> createState() => _BannerAdWidgetState();
}

class _BannerAdWidgetState extends State<BannerAdWidget> {
  BannerAd? _bannerAd;
  bool _isLoading = false;
  bool _isLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // MediaQuery (screen width) is available here, unlike in initState. The
    // `_isLoading` / `_isLoaded` guards ensure a single request per lifetime.
    if (!_isLoaded && !_isLoading) {
      _load();
    }
  }

  Future<void> _load() async {
    if (!AdManager.instance.isSupported) return;
    _isLoading = true;

    try {
      // The banner may mount before the post-first-frame SDK initialization
      // runs; awaiting this guarantees the SDK is ready before requesting.
      await AdManager.instance.initialize();
      if (!mounted) {
        _isLoading = false;
        return;
      }

      final screenWidth = MediaQuery.sizeOf(context).width;
      final size = await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(
        screenWidth.truncate(),
      );
      if (!mounted || size == null) {
        _isLoading = false;
        return;
      }

      final ad = BannerAd(
        adUnitId: AdConfig.bannerAdUnitId,
        size: size,
        request: const AdRequest(),
        listener: BannerAdListener(
          onAdLoaded: (Ad loadedAd) {
            if (!mounted) {
              loadedAd.dispose();
              return;
            }
            setState(() {
              _isLoaded = true;
              _isLoading = false;
            });
          },
          onAdFailedToLoad: (Ad failedAd, LoadAdError error) {
            debugPrint('BannerAdWidget: banner failed to load: $error');
            failedAd.dispose();
            if (identical(_bannerAd, failedAd)) _bannerAd = null;
            if (mounted) {
              setState(() {
                _isLoaded = false;
                _isLoading = false;
              });
            }
          },
        ),
      );
      _bannerAd = ad;
      await ad.load();
    } catch (error) {
      debugPrint('BannerAdWidget: banner request error: $error');
      _bannerAd?.dispose();
      _bannerAd = null;
      _isLoading = false;
    }
  }

  @override
  void dispose() {
    _bannerAd?.dispose();
    _bannerAd = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _bannerAd;
    if (!_isLoaded || ad == null) {
      // Loading, unsupported, or failed: reserve zero space.
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final background = isDark ? const Color(0xFF0C1522) : Colors.white;
    final divider = isDark
        ? AppColors.cyan.withValues(alpha: 0.25)
        : Colors.black.withValues(alpha: 0.08);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: background,
        border: Border(top: BorderSide(color: divider, width: 1)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(
        child: SizedBox(
          width: ad.size.width.toDouble(),
          height: ad.size.height.toDouble(),
          child: AdWidget(ad: ad),
        ),
      ),
    );
  }
}
