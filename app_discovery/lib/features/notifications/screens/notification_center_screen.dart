import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/routing/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/boriif_colors.dart';
import '../../../models/notification_record.dart';
import '../../../providers/notification_provider.dart';
import '../widgets/notification_tile.dart';

/// Full-screen in-app Notification Center, opened from the bell in the app bar.
///
/// Unread notifications are listed first under a "New" header, followed by the
/// already-read ones under "Earlier". Older notifications are paged in as the
/// user scrolls. Every colour comes from [BoriifColors], so the screen renders
/// correctly in both light and dark mode.
class NotificationCenterScreen extends StatefulWidget {
  const NotificationCenterScreen({super.key});

  @override
  State<NotificationCenterScreen> createState() =>
      _NotificationCenterScreenState();
}

class _NotificationCenterScreenState extends State<NotificationCenterScreen> {
  static const double _loadMoreThreshold = 320;

  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final provider = context.read<NotificationProvider>();
      // The provider loads on app start; re-fetch if that never happened.
      if (!provider.isLoading && provider.isEmpty) {
        provider.refresh();
      }
    });
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - _loadMoreThreshold) {
      context.read<NotificationProvider>().loadMore();
    }
  }

  Future<void> _openPost(NotificationRecord record) async {
    final provider = context.read<NotificationProvider>();
    await provider.markRead(record.postId);
    if (!mounted) return;
    Navigator.of(context).pushNamed(
      AppRouter.postDetails,
      arguments: record.postId,
    );
  }

  Future<void> _markAllRead(NotificationProvider provider) async {
    final colors = BoriifColors.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final hadUnread = provider.unreadCount;

    await provider.markAllRead();
    if (!mounted || hadUnread == 0) return;

    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: colors.surfaceElevated,
        content: Text(
          'All notifications marked as read',
          style: TextStyle(color: colors.textPrimary),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = BoriifColors.of(context);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Consumer<NotificationProvider>(
          builder: (context, provider, _) {
            final unread = provider.unreadCount;
            return Row(
              children: [
                const Text('Notifications'),
                if (unread > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.cyan.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$unread',
                      style: const TextStyle(
                        color: AppColors.cyan,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        actions: [
          Consumer<NotificationProvider>(
            builder: (context, provider, _) {
              final canMark = provider.unreadCount > 0;
              return TextButton(
                onPressed: canMark ? () => _markAllRead(provider) : null,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.cyan,
                  disabledForegroundColor: colors.textMuted,
                ),
                child: const Text('Mark all read'),
              );
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Consumer<NotificationProvider>(
              builder: (context, provider, _) => RefreshIndicator(
                color: AppColors.cyan,
                backgroundColor: colors.surfaceElevated,
                onRefresh: provider.refresh,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: _buildState(context, provider),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildState(BuildContext context, NotificationProvider provider) {
    if (provider.isLoading && provider.isEmpty) {
      return const _StatusView(
        key: ValueKey('notifications-loading'),
        title: 'Loading notifications…',
      );
    }

    final error = provider.errorMessage;
    if (error != null && provider.isEmpty) {
      return _StatusView(
        key: const ValueKey('notifications-error'),
        icon: Icons.cloud_off_rounded,
        title: 'Could not load notifications',
        subtitle: error,
        actionLabel: 'Retry',
        onAction: provider.refresh,
      );
    }

    if (provider.isEmpty) {
      return const _StatusView(
        key: ValueKey('notifications-empty'),
        icon: Icons.notifications_none_rounded,
        title: 'No notifications yet',
        subtitle: 'When a new post is published it will appear here.',
      );
    }

    return _buildList(context, provider);
  }

  Widget _buildList(BuildContext context, NotificationProvider provider) {
    final unread = provider.unreadNotifications;
    final earlier = provider.earlierNotifications;

    return CustomScrollView(
      key: const ValueKey('notifications-list'),
      controller: _scrollController,
      physics:
          const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      slivers: [
        if (unread.isNotEmpty) ...[
          _buildSectionHeader(context, 'New', count: unread.length),
          _buildSection(unread, isRead: false, startIndex: 0),
        ],
        if (earlier.isNotEmpty) ...[
          _buildSectionHeader(context, 'Earlier'),
          _buildSection(earlier, isRead: true, startIndex: unread.length),
        ],
        SliverToBoxAdapter(child: _buildTrailing(context, provider)),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title, {int? count}) {
    final colors = BoriifColors.of(context);
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
        child: Semantics(
          header: true,
          child: Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.3,
                ),
              ),
              if (count != null && count > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.cyan.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '$count',
                    style: const TextStyle(
                      color: AppColors.cyan,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSection(
    List<NotificationRecord> records, {
    required bool isRead,
    required int startIndex,
  }) {
    return SliverList.builder(
      itemCount: records.length,
      itemBuilder: (context, index) {
        final record = records[index];
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: NotificationTile(
            notification: record,
            isRead: isRead,
            animationIndex: startIndex + index,
            onTap: () => _openPost(record),
          ),
        );
      },
    );
  }

  Widget _buildTrailing(BuildContext context, NotificationProvider provider) {
    final colors = BoriifColors.of(context);

    if (provider.isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 22),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(AppColors.cyan),
            ),
          ),
        ),
      );
    }

    if (provider.hasMore) {
      return const SizedBox(height: 4);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 22),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline, size: 15, color: colors.textMuted),
            const SizedBox(width: 6),
            Text(
              "You're all caught up",
              style: TextStyle(color: colors.textMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

/// Centred status panel used for the loading, empty and error states.
///
/// Rendered inside a scrollable so pull-to-refresh keeps working even when
/// there is nothing to list.
class _StatusView extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final Future<void> Function()? onAction;

  const _StatusView({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final colors = BoriifColors.of(context);

    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null)
                    Icon(icon, size: 52, color: colors.textMuted)
                  else
                    const SizedBox(
                      width: 30,
                      height: 30,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        valueColor:
                            AlwaysStoppedAnimation<Color>(AppColors.cyan),
                      ),
                    ),
                  const SizedBox(height: 18),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      subtitle!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 13,
                        height: 1.45,
                      ),
                    ),
                  ],
                  if (actionLabel != null && onAction != null) ...[
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      onPressed: () => onAction!(),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(actionLabel!),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
