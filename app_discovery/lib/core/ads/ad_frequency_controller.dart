import 'ad_config.dart';

/// Decides where in-feed ads are inserted.
///
/// An ad appears after every [interval] organic posts — the first after the
/// 3rd post, the next after the 6th, and so on. All calculations are index
/// based (no intermediate list is built) so the controller stays compatible
/// with long lists and infinite scrolling.
class AdFrequencyController {
  const AdFrequencyController._();

  /// Number of organic posts between ads.
  static int get interval => AdConfig.feedAdInterval;

  /// Number of ads that appear in a feed of [organicCount] posts.
  static int adCountFor(int organicCount) => organicCount ~/ interval;

  /// Total number of rows (posts + ads) for a feed of [organicCount] posts.
  static int combinedLengthFor(int organicCount) =>
      organicCount + adCountFor(organicCount);

  /// Whether the combined row at [index] is an ad slot.
  static bool isAdSlot(int index) => (index + 1) % (interval + 1) == 0;

  /// Maps a combined row [index] to the organic post index it holds.
  static int organicIndexFor(int index) => index - (index ~/ (interval + 1));

  /// The 0-based ad number for a combined ad row [index] (used for slot ids).
  static int adIndexFor(int index) => ((index + 1) ~/ (interval + 1)) - 1;
}
