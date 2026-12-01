import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../widgets/app_bar_widget.dart';
import '../../../widgets/bottom_navigation_widget.dart';
import '../../../widgets/post_card_widget.dart';
import '../../../widgets/ads/native_ad_card.dart';
import '../../../widgets/loading_indicator_widget.dart';
import '../../../widgets/empty_state_widget.dart';
import '../../../widgets/recent_posts_marquee_widget.dart';
import '../../../core/routing/app_router.dart';
import '../../../core/ads/ad_frequency_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/boriif_colors.dart';
import '../../../core/localization/app_strings.dart';
import '../../../models/post_model.dart';
import '../../../providers/post_provider.dart';
import '../../../providers/category_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../providers/notification_provider.dart';

class HomeScreen extends StatefulWidget {
  final bool showBottomNav;
  final ValueChanged<int>? onTabSelect;

  const HomeScreen({
    super.key,
    this.showBottomNav = true,
    this.onTabSelect,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedCategoryId = 'all';

  NotificationProvider? _notificationProvider;
  int _lastUnreadCount = 0;

  @override
  void initState() {
    super.initState();
    _notificationProvider = context.read<NotificationProvider>();
    _lastUnreadCount = _notificationProvider!.unreadCount;
    _notificationProvider!.addListener(_onNotificationsChanged);

    // Initialize and fetch posts & categories when screen loads.
    // Start the real-time post stream FIRST so the sync begins immediately,
    // then initialize favorites in the background.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final postProvider = context.read<PostProvider>();
      final categoryProvider = context.read<CategoryProvider>();

      postProvider.listenToPublishedPosts(); // Start real-time listening & offline caching
      categoryProvider.fetchCategories(); // Fetch categories including 'All'
      await postProvider.init(); // Initialize favorites (does not block the stream)
    });
  }

  @override
  void dispose() {
    _notificationProvider?.removeListener(_onNotificationsChanged);
    _searchController.dispose();
    super.dispose();
  }

  /// Surfaces an in-app alert whenever a newly published post arrives.
  void _onNotificationsChanged() {
    final provider = _notificationProvider;
    if (provider == null || !mounted) return;

    final count = provider.unreadCount;
    if (count > _lastUnreadCount && provider.notifications.isNotEmpty) {
      final latest = provider.notifications.first;
      final colors = BoriifColors.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: colors.surfaceElevated,
          behavior: SnackBarBehavior.floating,
          content: Row(
            children: [
              const Icon(Icons.notifications_active, color: AppColors.cyan, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'New post: ${latest.displayTitle}',
                  style: TextStyle(color: colors.textPrimary),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          action: SnackBarAction(
            label: 'View',
            textColor: AppColors.cyan,
            onPressed: () {
              if (mounted) _openNotificationCenter(context);
            },
          ),
        ),
      );
    }
    _lastUnreadCount = count;
  }

  /// Opens the full-screen Notification Center.
  void _openNotificationCenter(BuildContext context) {
    Navigator.pushNamed(context, AppRouter.notificationCenter);
  }

  List<Post> _filterPosts(List<Post> allPosts, CategoryProvider categoryProvider) {
    var result = allPosts;

    // Filter by Category if not 'all'
    if (_selectedCategoryId != 'all' && _selectedCategoryId.isNotEmpty) {
      final selectedCat = categoryProvider.categories.where((c) => c.id == _selectedCategoryId).firstOrNull;
      final queryId = _selectedCategoryId.trim().toLowerCase();
      final queryName = selectedCat?.name.trim().toLowerCase() ?? '';

      result = result.where((p) {
        final pCat = p.categoryId.trim().toLowerCase();
        return pCat == queryId || (queryName.isNotEmpty && pCat == queryName);
      }).toList();
    }

    // Filter by Title or Code
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      result = result.where((post) {
        final matchesTitle = post.title.toLowerCase().contains(q);
        final matchesCode = post.code.toLowerCase().contains(q);
        final matchesDesc = post.shortDescription.toLowerCase().contains(q);
        return matchesTitle || matchesCode || matchesDesc;
      }).toList();
    }

    return result;
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SettingsProvider>(
      builder: (context, settings, _) {
        final lang = settings.language;

        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBarWidget(
            title: AppStrings.get('home', 'recent', lang),
            onNotificationPressed: () => _openNotificationCenter(context),
            notificationCount:
                context.select((NotificationProvider n) => n.unreadCount),
            onProfilePressed: () {
              Navigator.pushNamed(context, AppRouter.profile);
            },
          ),
          body: Consumer2<PostProvider, CategoryProvider>(
            builder: (context, postProvider, categoryProvider, _) {
              if (postProvider.isLoading && postProvider.posts.isEmpty) {
                return LoadingIndicatorWidget(
                  message: AppStrings.get('common', 'loading', lang),
                );
              }

              if (postProvider.errorMessage != null && postProvider.posts.isEmpty) {
                return EmptyStateWidget(
                  icon: Icons.error_outline,
                  title: AppStrings.get('common', 'error', lang),
                  subtitle: postProvider.errorMessage ?? AppStrings.get('common', 'error', lang),
                  actionLabel: AppStrings.get('common', 'retry', lang),
                  onActionPressed: () {
                    postProvider.fetchPublishedPosts();
                    categoryProvider.fetchCategories();
                  },
                );
              }

              final displayedPosts = _filterPosts(postProvider.posts, categoryProvider);

              return RefreshIndicator(
                onRefresh: () async {
                  await postProvider.fetchPublishedPosts();
                  await categoryProvider.fetchCategories();
                },
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  slivers: [
                    // Search Bar at Top of Home Screen
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                        child: _buildSearchBar(),
                      ),
                    ),

                    // Recent Posts Marquee (continuous horizontal auto-scroll)
                    // Visible when not searching
                    if (_searchQuery.isEmpty && postProvider.posts.isNotEmpty)
                      SliverToBoxAdapter(
                        child: RecentPostsMarqueeWidget(posts: postProvider.posts),
                      ),

                    // Category Filter Pills (includes 'All' by default)
                    if (categoryProvider.categories.isNotEmpty)
                      SliverToBoxAdapter(
                        child: _buildCategoryChips(categoryProvider),
                      ),

                    // Results Header
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _searchQuery.isNotEmpty
                                  ? 'Search Results (${displayedPosts.length})'
                                  : (_selectedCategoryId == 'all'
                                      ? 'All Posts (${displayedPosts.length})'
                                      : 'Filtered Posts (${displayedPosts.length})'),
                              style: TextStyle(
                                color: BoriifColors.of(context).textPrimary,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            if (_searchQuery.isNotEmpty || _selectedCategoryId != 'all')
                              TextButton(
                                onPressed: () {
                                  setState(() {
                                    _searchController.clear();
                                    _searchQuery = '';
                                    _selectedCategoryId = 'all';
                                  });
                                },
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(50, 30),
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text(
                                  'Reset',
                                  style: TextStyle(color: AppColors.cyan, fontSize: 12),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),

                    // Empty Search Results
                    if (displayedPosts.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24.0),
                            child: EmptyStateWidget(
                              icon: Icons.search_off_rounded,
                              title: 'No Posts Found',
                              subtitle: _searchQuery.isNotEmpty
                                  ? 'No posts matching "$_searchQuery". Try searching by a different title or post code.'
                                  : (_selectedCategoryId != 'all'
                                      ? 'No posts available in this category yet.'
                                      : 'Posts are still loading. Tap Refresh to try again.'),
                              actionLabel:
                                  (_searchQuery.isNotEmpty || _selectedCategoryId != 'all')
                                      ? 'Clear Filter'
                                      : 'Refresh',
                              onActionPressed: () {
                                if (_searchQuery.isNotEmpty || _selectedCategoryId != 'all') {
                                  setState(() {
                                    _searchController.clear();
                                    _searchQuery = '';
                                    _selectedCategoryId = 'all';
                                  });
                                } else {
                                  postProvider.fetchPublishedPosts();
                                  categoryProvider.fetchCategories();
                                }
                              },
                            ),
                          ),
                        ),
                      )
                    else
                      // Posts List (Edge-to-edge full width)
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            // Sponsored native ad slot: after every 3rd post.
                            if (AdFrequencyController.isAdSlot(index)) {
                              return NativeAdCard(
                                slotId: 'home_feed_ad_'
                                    '${AdFrequencyController.adIndexFor(index)}',
                              );
                            }

                            final post = displayedPosts[
                                AdFrequencyController.organicIndexFor(index)];
                            final isFav = postProvider.isFavorite(post.id);

                            return PostCardWidget(
                              post: post,
                              isFavorite: isFav,
                              onFavoritePressed: () async {
                                if (isFav) {
                                  await postProvider.removeFromFavorites(post.id);
                                } else {
                                  await postProvider.addToFavorites(post);
                                }
                              },
                              onTap: () {
                                Navigator.pushNamed(
                                  context,
                                  AppRouter.postDetails,
                                  arguments: post,
                                );
                              },
                            );
                          },
                          childCount: AdFrequencyController.combinedLengthFor(
                            displayedPosts.length,
                          ),
                        ),
                      ),

                    const SliverToBoxAdapter(
                      child: SizedBox(height: 80),
                    ),
                  ],
                ),
              );
            },
          ),
          bottomNavigationBar: widget.showBottomNav
              ? BottomNavigationWidget(
                  currentIndex: 0,
                  onTap: (index) {
                    if (widget.onTabSelect != null) {
                      widget.onTabSelect!(index);
                    }
                  },
                )
              : null,
        );
      },
    );
  }

  Widget _buildSearchBar() {
    final colors = BoriifColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _searchQuery.isNotEmpty
              ? AppColors.cyan
              : AppColors.cyan.withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: TextField(
        controller: _searchController,
        style: TextStyle(color: colors.textPrimary, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search by title or #code (e.g. #APP-01)...',
          hintStyle: TextStyle(
            color: colors.textSecondary.withValues(alpha: 0.7),
            fontSize: 13,
          ),
          prefixIcon: const Icon(Icons.search, color: AppColors.cyan, size: 20),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: Icon(Icons.clear, color: colors.textSecondary, size: 18),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _searchQuery = '';
                    });
                  },
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        ),
        onChanged: (value) {
          setState(() {
            _searchQuery = value.trim();
          });
        },
      ),
    );
  }

  Widget _buildCategoryChips(CategoryProvider categoryProvider) {
    final colors = BoriifColors.of(context);
    return Container(
      height: 40,
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        itemCount: categoryProvider.categories.length,
        itemBuilder: (context, index) {
          final cat = categoryProvider.categories[index];
          final isSelected = _selectedCategoryId == cat.id;

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ChoiceChip(
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (cat.id == 'all') ...[
                    Icon(
                      Icons.grid_view_rounded,
                      size: 14,
                      color: isSelected ? Colors.black : AppColors.cyan,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    cat.id == 'all' ? 'All' : cat.name,
                    style: TextStyle(
                      color: isSelected ? Colors.black : colors.textSecondary,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              selected: isSelected,
              selectedColor: AppColors.cyan,
              backgroundColor: colors.surface,
              side: BorderSide(
                color: isSelected
                    ? AppColors.cyan
                    : AppColors.cyan.withValues(alpha: 0.25),
                width: 1,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              onSelected: (selected) {
                if (selected) {
                  setState(() {
                    _selectedCategoryId = cat.id;
                  });
                }
              },
            ),
          );
        },
      ),
    );
  }
}
