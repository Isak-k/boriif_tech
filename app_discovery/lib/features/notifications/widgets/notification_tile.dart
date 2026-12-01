import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/boriif_colors.dart';
import '../../../models/notification_record.dart';
import '../../../widgets/cached_app_image.dart';

/// A single row in the Notification Center.
///
/// Shows a thumbnail (or a post-type icon when the post has no image), the post
/// title, a short description, when it was published and whether it is unread.
class NotificationTile extends StatelessWidget {
  final NotificationRecord notification;
  final bool isRead;
  final VoidCallback onTap;

  /// Position in the list; drives the staggered entry animation.
  final int animationIndex;

  const NotificationTile({
    super.key,
    required this.notification,
    required this.isRead,
    required this.onTap,
    this.animationIndex = 0,
  });

  static const Color _unreadAccent = AppColors.cyan;
  static const double _thumbSize = 54;

  @override
  Widget build(BuildContext context) {
    final colors = BoriifColors.of(context);
    final accent = typeColorFor(notification.postType, colors);
    final entryDelay = Duration(
      milliseconds: 200 + (animationIndex.clamp(0, 5) * 35),
    );

    return Semantics(
      button: true,
      label:
          '${isRead ? 'Read' : 'Unread'} notification. ${notification.displayTitle}',
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: 1),
        duration: entryDelay,
        curve: Curves.easeOutCubic,
        builder: (context, value, child) => Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, (1 - value) * 14),
            child: child,
          ),
        ),
        child: Material(
          color: isRead ? colors.surface : colors.surfaceElevated,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isRead
                      ? colors.border
                      : _unreadAccent.withValues(alpha: 0.4),
                  width: isRead ? 1 : 1.3,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildThumbnail(accent),
                  const SizedBox(width: 12),
                  Expanded(child: _buildBody(colors, accent)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildThumbnail(Color accent) {
    final imageUrl = notification.imageUrl;

    if (imageUrl != null) {
      return SizedBox(
        width: _thumbSize,
        height: _thumbSize,
        child: CachedAppImage(
          imageUrl: imageUrl,
          width: _thumbSize,
          height: _thumbSize,
          fit: BoxFit.cover,
          borderRadius: BorderRadius.circular(12),
          placeholderIcon: typeIconFor(notification.postType),
        ),
      );
    }

    return Container(
      width: _thumbSize,
      height: _thumbSize,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Icon(typeIconFor(notification.postType), color: accent, size: 24),
    );
  }

  Widget _buildBody(BoriifColors colors, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                notification.displayTitle,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 15,
                  height: 1.3,
                  fontWeight: isRead ? FontWeight.w600 : FontWeight.bold,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!isRead) ...[
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: const BoxDecoration(
                    color: _unreadAccent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Text(
          notification.displayDescription,
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: 13,
            height: 1.4,
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(Icons.schedule, size: 13, color: colors.textMuted),
            const SizedBox(width: 4),
            Text(
              formatNotificationTime(notification.publishedAt),
              style: TextStyle(color: colors.textMuted, fontSize: 11.5),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                typeLabelFor(notification.postType),
                style: TextStyle(
                  color: accent,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Compact relative timestamp: "Just now", "12m ago", "3d ago", then a date.
String formatNotificationTime(DateTime time) {
  final difference = DateTime.now().difference(time);
  if (difference.isNegative || difference.inMinutes < 1) return 'Just now';
  if (difference.inMinutes < 60) return '${difference.inMinutes}m ago';
  if (difference.inHours < 24) return '${difference.inHours}h ago';
  if (difference.inDays < 7) return '${difference.inDays}d ago';

  final sameYear = time.year == DateTime.now().year;
  return DateFormat(sameYear ? 'd MMM' : 'd MMM yyyy').format(time);
}

/// Accent colour for a post type — mirrors the feed's post cards.
Color typeColorFor(String postType, BoriifColors colors) {
  switch (postType.toLowerCase()) {
    case 'app':
      return AppColors.cyan;
    case 'article':
      return AppColors.purple;
    case 'job':
      return AppColors.accent;
    default:
      return colors.textSecondary;
  }
}

/// Icon representing a post type.
IconData typeIconFor(String postType) {
  switch (postType.toLowerCase()) {
    case 'app':
      return Icons.apps;
    case 'article':
      return Icons.article;
    case 'job':
      return Icons.work;
    default:
      return Icons.insert_drive_file;
  }
}

/// Human label for a post type.
String typeLabelFor(String postType) {
  switch (postType.toLowerCase()) {
    case 'app':
      return 'APP';
    case 'article':
      return 'ARTICLE';
    case 'job':
      return 'JOB';
    default:
      return 'POST';
  }
}
