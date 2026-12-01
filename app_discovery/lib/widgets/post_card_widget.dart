import 'package:flutter/material.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/boriif_colors.dart';
import '../models/post_model.dart';
import 'cached_app_image.dart';

/// Full-width edge-to-edge post card widget.
/// Utilizes the full device screen width with clean typography and spacing.
class PostCardWidget extends StatelessWidget {
  final Post post;
  final bool isFavorite;
  final VoidCallback? onTap;
  final VoidCallback? onFavoritePressed;

  const PostCardWidget({
    super.key,
    required this.post,
    this.isFavorite = false,
    this.onTap,
    this.onFavoritePressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = BoriifColors.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          top: BorderSide(
            color: colors.border,
            width: 0.8,
          ),
          bottom: BorderSide(
            color: colors.border,
            width: 1,
          ),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Full-width edge-to-edge image section
              _buildImageSection(context),

              // Content section with comfortable internal padding
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Title and favorite button
                    _buildTitleSection(context),
                    const SizedBox(height: 8),

                    // Short description
                    if (post.shortDescription.isNotEmpty) ...[
                      _buildDescription(context),
                      const SizedBox(height: 12),
                    ],

                    // Meta information row
                    _buildMetaSection(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildImageSection(BuildContext context) {
    if (post.imageUrl == null || post.imageUrl!.isEmpty) {
      return const SizedBox.shrink();
    }

    final colors = BoriifColors.of(context);
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 160, maxHeight: 230),
      color: colors.surfaceElevated,
      child: CachedAppImage(
        imageUrl: post.imageUrl,
        width: double.infinity,
        fit: BoxFit.cover,
        placeholderIcon: _getTypeIcon(post.postType),
      ),
    );
  }

  Widget _buildTitleSection(BuildContext context) {
    final colors = BoriifColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            post.title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                  height: 1.3,
                  color: colors.textPrimary,
                ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        IconButton(
          icon: Icon(
            isFavorite ? Icons.favorite : Icons.favorite_border,
            color: isFavorite ? AppColors.error : colors.textSecondary,
            size: 22,
          ),
          onPressed: onFavoritePressed,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  Widget _buildDescription(BuildContext context) {
    final colors = BoriifColors.of(context);
    return Text(
      post.shortDescription,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: colors.textSecondary,
            fontSize: 13,
            height: 1.4,
          ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _buildMetaSection(BuildContext context) {
    final colors = BoriifColors.of(context);
    final typeColor = _getTypeColor(post.postType, colors);
    return Row(
      children: [
        // Post code badge
        if (post.code.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.cyan.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: AppColors.cyan.withValues(alpha: 0.35),
                width: 0.8,
              ),
            ),
            child: Text(
              '#${post.code}',
              style: const TextStyle(
                color: AppColors.cyan,
                fontSize: 10,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.5,
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],

        // Post type badge
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: typeColor.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _getTypeIcon(post.postType),
                size: 13,
                color: typeColor,
              ),
              const SizedBox(width: 4),
              Text(
                post.postType.toUpperCase(),
                style: TextStyle(
                  color: typeColor,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        const Spacer(),

        // Views count
        Row(
          children: [
            Icon(
              Icons.visibility_outlined,
              size: 14,
              color: colors.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              '${post.viewsCount}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                    fontSize: 12,
                  ),
            ),
          ],
        ),
        const SizedBox(width: 12),

        // Likes count
        Row(
          children: [
            Icon(
              isFavorite ? Icons.favorite : Icons.favorite_border,
              size: 14,
              color: isFavorite ? AppColors.error : colors.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              '${post.likesCount}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: isFavorite ? AppColors.error : colors.textSecondary,
                    fontSize: 12,
                    fontWeight: isFavorite ? FontWeight.bold : FontWeight.normal,
                  ),
            ),
          ],
        ),
        const SizedBox(width: 12),

        // Date
        Row(
          children: [
            Icon(
              Icons.access_time,
              size: 14,
              color: colors.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              _formatDate(post.publishedAt ?? post.createdAt),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                    fontSize: 12,
                  ),
            ),
          ],
        ),
      ],
    );
  }

  Color _getTypeColor(String type, BoriifColors colors) {
    switch (type.toLowerCase()) {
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

  IconData _getTypeIcon(String type) {
    switch (type.toLowerCase()) {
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

  String _formatDate(DateTime date) {
    final now = DateTime.now();
    final difference = now.difference(date);

    if (difference.inDays > 365) {
      return '${(difference.inDays / 365).floor()}y ago';
    } else if (difference.inDays > 30) {
      return '${(difference.inDays / 30).floor()}mo ago';
    } else if (difference.inDays > 0) {
      return '${difference.inDays}d ago';
    } else if (difference.inHours > 0) {
      return '${difference.inHours}h ago';
    } else if (difference.inMinutes > 0) {
      return '${difference.inMinutes}m ago';
    } else {
      return 'just now';
    }
  }
}
