import 'dart:async';
import 'package:flutter/material.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/boriif_colors.dart';
import '../models/post_model.dart';
import '../core/routing/app_router.dart';
import 'cached_app_image.dart';

/// Horizontal widget displaying recent posts that advances one card at a time.
/// Every 3 seconds the list slides horizontally by exactly one card, then the
/// next card takes its position, and so on. The list wraps seamlessly so it
/// loops forever without visible jumps or blank space.
/// Pauses while the user touches/interacts and resumes automatically.
class RecentPostsMarqueeWidget extends StatefulWidget {
  final List<Post> posts;

  const RecentPostsMarqueeWidget({
    super.key,
    required this.posts,
  });

  @override
  State<RecentPostsMarqueeWidget> createState() => _RecentPostsMarqueeWidgetState();
}

class _RecentPostsMarqueeWidgetState extends State<RecentPostsMarqueeWidget> {
  late final ScrollController _scrollController;

  Timer? _stepTimer;
  Timer? _resumeTimer;
  bool _isUserInteracting = false;
  bool _isAnimating = false;
  int _currentIndex = 0;
  String _contentSignature = '';

  // 30% larger than the previous 220 x 182 card layout.
  static const double _cardWidth = 286.0; // 220 * 1.3
  static const double _cardHeight = 237.0; // 182 * 1.3
  static const double _imageHeight = 130.0; // 100 * 1.3
  static const double _cardMarginHorizontal = 6.0; // 6px each side = 12px between cards
  static const double _itemExtent = _cardWidth + (_cardMarginHorizontal * 2); // 298.0 px
  static const Duration _stepInterval = Duration(seconds: 3);
  static const Duration _stepDuration = Duration(milliseconds: 700);
  static const int _repeats = 8;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _contentSignature = _signatureOf(widget.posts);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.posts.isNotEmpty) {
        _startAutoStep();
      }
    });
  }

  @override
  void didUpdateWidget(covariant RecentPostsMarqueeWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.posts.isEmpty) {
      _stepTimer?.cancel();
      _stepTimer = null;
      return;
    }

    final newSignature = _signatureOf(widget.posts);
    if (newSignature != _contentSignature) {
      // Content changed (new post added / removed): restart from the beginning.
      _contentSignature = newSignature;
      _currentIndex = 0;
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    }

    if (_stepTimer == null || !_stepTimer!.isActive) {
      _startAutoStep();
    }
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    _resumeTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  String _signatureOf(List<Post> posts) =>
      posts.take(10).map((p) => p.id).join(',');

  void _startAutoStep() {
    _stepTimer?.cancel();
    _stepTimer = Timer.periodic(_stepInterval, (_) => _stepForward());
  }

  /// Advance the list horizontally by exactly one card.
  Future<void> _stepForward() async {
    if (!mounted || _isUserInteracting || _isAnimating) return;
    if (!_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return;
    }

    final recentCount = widget.posts.take(10).length;
    if (recentCount <= 1) return;

    _isAnimating = true;
    _currentIndex += 1;
    final targetOffset = _currentIndex * _itemExtent;

    try {
      await _scrollController.animateTo(
        targetOffset,
        duration: _stepDuration,
        curve: Curves.easeInOut,
      );
    } catch (_) {
      _isAnimating = false;
      return;
    }

    if (!mounted) {
      _isAnimating = false;
      return;
    }

    // Seamless wrap: the repeated list is identical, so shifting back by one
    // full cycle shows the exact same pixels — an invisible reset.
    if (_currentIndex >= recentCount) {
      _currentIndex -= recentCount;
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_currentIndex * _itemExtent);
      }
    }

    _isAnimating = false;
  }

  void _onUserInteractionStart() {
    _resumeTimer?.cancel();
    if (!_isUserInteracting) {
      setState(() {
        _isUserInteracting = true;
      });
    }
  }

  void _onUserInteractionEnd() {
    _resumeTimer?.cancel();
    _resumeTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted) return;

      // Re-sync the step index with where the user left the list.
      final recentCount = widget.posts.take(10).length;
      if (_scrollController.hasClients && recentCount > 0) {
        final idx = (_scrollController.offset / _itemExtent).round();
        _currentIndex = idx % recentCount;
        _scrollController.jumpTo(_currentIndex * _itemExtent);
      }

      setState(() {
        _isUserInteracting = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.posts.isEmpty) {
      return const SizedBox.shrink();
    }

    final recentPosts = widget.posts.take(10).toList();
    // Replicate the list to provide an endless buffer for seamless looping.
    final displayList = recentPosts.length > 1
        ? [
            for (var i = 0; i < _repeats; i++) ...recentPosts,
          ]
        : recentPosts;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Section Header
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: AppColors.cyan,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.cyan,
                      blurRadius: 6,
                      spreadRadius: 1,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Recent Posts',
                style: TextStyle(
                  color: BoriifColors.of(context).textPrimary,
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  letterSpacing: 0.3,
                ),
              ),
              const Spacer(),
              Text(
                'New every 3s',
                style: TextStyle(
                  color: AppColors.cyan.withValues(alpha: 0.7),
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),

        // Stepped horizontal carousel with pause on interaction
        SizedBox(
          height: _cardHeight,
          child: Listener(
            onPointerDown: (_) => _onUserInteractionStart(),
            onPointerUp: (_) => _onUserInteractionEnd(),
            onPointerCancel: (_) => _onUserInteractionEnd(),
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollStartNotification) {
                  _onUserInteractionStart();
                } else if (notification is ScrollEndNotification) {
                  _onUserInteractionEnd();
                }
                return false;
              },
              child: ScrollConfiguration(
                behavior: const ScrollBehavior().copyWith(
                  scrollbars: false,
                  overscroll: false,
                ),
                child: ListView.builder(
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  itemCount: displayList.length,
                  itemBuilder: (context, index) {
                    final post = displayList[index];
                    return _buildRecentCard(context, post);
                  },
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _buildRecentCard(BuildContext context, Post post) {
    final colors = BoriifColors.of(context);
    return Container(
      width: _cardWidth,
      margin: const EdgeInsets.symmetric(
        horizontal: _cardMarginHorizontal,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.cyan.withValues(alpha: 0.25),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 6,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            // Pass the entire Post object directly for 0ms instantaneous opening
            Navigator.pushNamed(
              context,
              AppRouter.postDetails,
              arguments: post,
            );
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Image container with overlays
              Stack(
                children: [
                  Container(
                    height: _imageHeight,
                    width: double.infinity,
                    decoration: const BoxDecoration(
                      borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
                    ),
                    child: CachedAppImage(
                      imageUrl: post.imageUrl,
                      width: double.infinity,
                      height: _imageHeight,
                      fit: BoxFit.cover,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
                      placeholderIcon: Icons.image_outlined,
                    ),
                  ),

                  // Post Code Badge (Top-left)
                  if (post.code.isNotEmpty)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: const Color(0xDD000000),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: AppColors.cyan,
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          '#${post.code}',
                          style: const TextStyle(
                            color: AppColors.cyan,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              ),

              // Title and metrics
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        post.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.visibility_outlined,
                                size: 13,
                                color: AppColors.cyan,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '${post.viewsCount}',
                                style: const TextStyle(
                                  color: AppColors.cyan,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              const Icon(
                                Icons.favorite,
                                size: 13,
                                color: AppColors.error,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '${post.likesCount}',
                                style: const TextStyle(
                                  color: AppColors.error,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
