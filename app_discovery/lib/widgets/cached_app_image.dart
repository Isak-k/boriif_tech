import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/boriif_colors.dart';

/// Reusable image widget that handles Cloudinary / network images with local disk caching,
/// Base64 data URIs, placeholders, and error fallbacks.
class CachedAppImage extends StatelessWidget {
  final String? imageUrl;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final IconData placeholderIcon;

  const CachedAppImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.placeholderIcon = Icons.image_outlined,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveRadius = borderRadius ?? BorderRadius.zero;

    Widget content;
    final url = imageUrl?.trim();

    if (url == null || url.isEmpty) {
      content = _buildPlaceholder(context);
    } else if (url.startsWith('data:image')) {
      // Base64 Data URI
      try {
        final base64Data = url.split(',').last;
        final bytes = base64Decode(base64Data);
        content = Image.memory(
          bytes,
          width: width,
          height: height,
          fit: fit,
          errorBuilder: (context, error, stackTrace) => _buildPlaceholder(context),
        );
      } catch (_) {
        content = _buildPlaceholder(context);
      }
    } else {
      // Bound the decoded bitmap to the space this widget actually occupies,
      // falling back to the screen width for full-width images.
      final media = MediaQuery.maybeOf(context);
      final dpr = media?.devicePixelRatio ?? 1.0;
      final logicalWidth = (width != null && width!.isFinite && width! > 0)
          ? width
          : media?.size.width;
      final memCacheWidth =
          (logicalWidth != null && logicalWidth.isFinite && logicalWidth > 0)
              ? (logicalWidth * dpr).round()
              : null;

      // Remote URL (Cloudinary or Firebase) with local device caching.
      content = CachedNetworkImage(
        imageUrl: _optimizedCloudinaryUrl(url, logicalWidth, dpr),
        width: width,
        height: height,
        fit: fit,
        memCacheWidth: memCacheWidth,
        placeholder: (context, url) => Container(
          width: width,
          height: height,
          color: BoriifColors.of(context).surfaceElevated,
          child: const Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(AppColors.cyan),
              ),
            ),
          ),
        ),
        errorWidget: (context, url, error) => _buildPlaceholder(context),
      );
    }

    if (borderRadius != null) {
      return ClipRRect(
        borderRadius: effectiveRadius,
        child: content,
      );
    }

    return content;
  }

  /// Returns a smaller, auto-optimised Cloudinary variant of [url] when the URL
  /// points at a Cloudinary `/image/upload/` resource, sized for roughly
  /// [logicalWidth] logical pixels.
  ///
  /// URLs that are not Cloudinary, or that already carry a transformation, are
  /// returned unchanged — so external, Firebase and Base64 image URLs are never
  /// altered and full-resolution fallbacks always still work.
  static String _optimizedCloudinaryUrl(
    String url,
    double? logicalWidth,
    double devicePixelRatio,
  ) {
    if (logicalWidth == null || !logicalWidth.isFinite || logicalWidth <= 0) {
      return url;
    }
    if (!url.contains('res.cloudinary.com')) return url;

    const marker = '/image/upload/';
    final idx = url.indexOf(marker);
    if (idx == -1) return url;

    final head = url.substring(0, idx + marker.length);
    final tail = url.substring(idx + marker.length);
    // Already transformed (e.g. "w_800,h_600" or "c_auto,g_auto" or "q_auto").
    if (RegExp(r'(^|,)(w_|h_|c_|g_|q_|f_|ar_|dpr_|e_)').hasMatch(tail.split('/').first)) {
      return url;
    }

    final width = (logicalWidth * devicePixelRatio).round().clamp(64, 1600);
    return '$head${'w_$width,c_limit,q_auto,f_auto'}/$tail';
  }

  Widget _buildPlaceholder(BuildContext context) {
    final colors = BoriifColors.of(context);
    return Container(
      width: width,
      height: height,
      color: colors.surfaceElevated,
      child: Center(
        child: Icon(
          placeholderIcon,
          size: (height != null && height! < 60) ? 24 : 36,
          color: colors.textSecondary.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}
