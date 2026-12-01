import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../core/ads/ad_config.dart';
import '../../core/ads/ad_manager.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/boriif_colors.dart';

/// A reusable, theme-aware native advertisement card.
///
/// The native ad is rendered through the platform factory registered as
/// [AdConfig.nativeAdFactoryId] and wrapped in a card that matches
/// `PostCardWidget`'s dark surface styling, so sponsored content stays visually
/// consistent with the rest of Boriif Tech while remaining clearly
/// distinguishable (accent top border + "Sponsored" attribution rendered by the
/// native layout).
///
/// When ads are unavailable — disabled build, unsupported platform, or a failed
/// load — this widget collapses to [SizedBox.shrink] and reserves **no** space,
/// so the feed layout is never broken by a missing ad.
class NativeAdCard extends StatefulWidget {
  /// Stable identifier for this ad slot (e.g. `home_feed_ad_0`).
  ///
  /// The same id always resolves to the same cached [NativeAd], which prevents
  /// duplicate advertisements and repeated network requests while scrolling.
  final String slotId;

  /// Height of the rendered native ad. Platform views cannot be unbounded.
  final double height;

  const NativeAdCard({
    super.key,
    required this.slotId,
    this.height = AdConfig.nativeAdHeight,
  });

  @override
  State<NativeAdCard> createState() => _NativeAdCardState();
}

class _NativeAdCardState extends State<NativeAdCard> {
  NativeAd? _nativeAd;
  bool _requested = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_requested || !AdManager.instance.isSupported) return;
    _requested = true;

    final ad = await AdManager.instance.nativeAdForSlot(widget.slotId);
    if (!mounted || ad == null) return;

    setState(() => _nativeAd = ad);
  }

  @override
  void dispose() {
    // The NativeAd is owned and cached by [AdManager] so the same ad can be
    // re-rendered when this slot is rebuilt during scrolling. It is
    // intentionally NOT disposed here — disposing it would break reuse and
    // cause "ad already disposed" errors.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _nativeAd;
    if (ad == null) return const SizedBox.shrink();

    final colors = BoriifColors.of(context);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          top: BorderSide(
            color: AppColors.cyan.withValues(alpha: 0.35),
            width: 1,
          ),
          bottom: BorderSide(
            color: colors.border,
            width: 1,
          ),
        ),
      ),
      child: Padding(
        // A 1px gap keeps the accent top border visible above the platform view.
        padding: const EdgeInsets.only(top: 1),
        child: SizedBox(
          width: double.infinity,
          height: widget.height,
          child: AdWidget(ad: ad),
        ),
      ),
    );
  }
}
