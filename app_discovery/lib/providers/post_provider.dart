import 'dart:async';

import 'package:flutter/foundation.dart';
import '../models/post_model.dart';
import '../services/post_service.dart';
import '../services/favorites_service.dart';
import '../services/view_counter_service.dart';

/// Provider for managing posts state with real-time updates
class PostProvider extends ChangeNotifier {
  PostProvider() : _postService = PostService();

  /// Testing seam: injects a [PostService] backed by a fake Firestore so
  /// provider-level flows (cache-clear invalidation, cacheCleared flag
  /// lifecycle) can be exercised without Firebase. Production callers keep
  /// the default constructor.
  @visibleForTesting
  PostProvider.forTesting(PostService postService) : _postService = postService;

  final PostService _postService;
  final FavoritesService _favoritesService = FavoritesService();
  final ViewCounterService _viewCounterService = ViewCounterService();

  List<Post> _posts = [];
  Post? _selectedPost;
  bool _isLoading = false;
  String? _errorMessage;
  String? _selectedCategoryId;
  List<Post> _favoritePosts = [];
  List<String> _favoritePostIds = [];
  bool _favoritesInitialized = false;

  /// Holds the real-time posts stream subscription so it can be cancelled
  /// when the temporary cache is cleared, preventing stale cached emissions
  /// from repopulating in-memory post data after the disk cache is wiped.
  StreamSubscription<List<Post>>? _postsSubscription;

  /// Set to true after [refreshAfterCacheClear] wipes the in-memory post
  /// state. While true, stream emissions and [fetchPublishedPosts] results are
  /// suppressed so that Firestore's local persistence cache (which
  /// [CacheService.clearCache] does not touch) cannot resurrect deleted posts
  /// while the device is offline. The flag is cleared automatically when fresh
  /// data is loaded (e.g. after a manual pull-to-refresh once online).
  bool _cacheCleared = false;

  // Getters
  List<Post> get posts => _posts;
  Post? get selectedPost => _selectedPost;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String? get selectedCategoryId => _selectedCategoryId;
  List<Post> get favoritePosts => _favoritePosts;

  /// Whether the temporary post cache was cleared and in-memory posts are
  /// being held empty to prevent resurrection from Firestore's local
  /// persistence cache. Cleared when fresh data is loaded.
  bool get cacheCleared => _cacheCleared;

  /// For testing only: simulate cache-cleared state.
  @visibleForTesting
  set cacheClearedForTesting(bool value) {
    _cacheCleared = value;
  }

  /// Initialize the provider
  Future<void> init() async {
    await _initializeFavorites();
  }

  /// Initialize favorites from local storage
  Future<void> _initializeFavorites() async {
    try {
      await _favoritesService.init();
      _favoritePostIds = await _favoritesService.getFavorites();
      _favoritesInitialized = true;
      // The post stream may already have delivered posts before favorites were
      // ready, so re-evaluate the favorites view now.
      await _updateFavoritesList();
      print('✓ Favorites initialized: ${_favoritePostIds.length} items');
      notifyListeners();
    } catch (e) {
      print('✗ Error initializing favorites: $e');
    }
  }

  /// Refresh state after temporary cache is cleared.
  ///
  /// Cancels the real-time posts stream so stale cached emissions cannot
  /// resurrect in-memory posts after the disk cache is wiped. Drops all
  /// in-memory post collections and the selected post, then leaves the list
  /// empty until the user manually refreshes (pull-to-refresh) once online.
  /// The real-time stream is NOT restarted while [_cacheCleared] is true,
  /// because Firestore's local persistence cache would otherwise re-emit the
  /// very posts that were just deleted.
  Future<void> refreshAfterCacheClear() async {
    // Cancel the active real-time stream so no stale emission can repopulate
    // in-memory posts after the disk cache has been cleared.
    await _postsSubscription?.cancel();
    _postsSubscription = null;

    // Mark that the cache was cleared so stream emissions and fetch results
    // are suppressed until fresh data is loaded.
    _cacheCleared = true;

    // Drop all in-memory post collections and post-detail cache.
    _posts = [];
    _favoritePosts = [];
    _selectedPost = null;
    notifyListeners();

    // Do NOT call fetchPublishedPosts() here: while offline it would read from
    // Firestore's local persistence cache (untouched by CacheService.clearCache)
    // and resurrect the deleted posts. Do NOT restart the stream either.
    // Posts stay empty until the user pulls to refresh once online.
  }

  /// Fetch published posts (one-time)
  Future<void> fetchPublishedPosts() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _posts = await _postService.fetchPublishedPosts();
      await _updateFavoritesList();
      await _cleanupFavorites();
      _isLoading = false;

      // Fresh data loaded: clear the cache-cleared flag and restart the
      // real-time stream so live updates resume. If the result is empty
      // (e.g. offline with nothing cached), keep the flag set so posts
      // remain empty until fresh data arrives.
      if (_posts.isNotEmpty && _cacheCleared) {
        _cacheCleared = false;
        _subscribeToPostsStream();
      }

      notifyListeners();
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Listen to published posts in real time
  ///
  /// Sets [_isLoading] to true until the first snapshot arrives so the UI can
  /// show a loading indicator instead of an empty "no posts" state while the
  /// initial sync is in flight.
  void listenToPublishedPosts() {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    _subscribeToPostsStream();
  }

  /// Subscribe to the real-time posts stream and store the subscription so
  /// it can be cancelled when the temporary cache is cleared.
  void _subscribeToPostsStream() {
    try {
      _postsSubscription = _postService.streamPublishedPosts().listen(
        (posts) async {
          // While the cache-cleared flag is set, suppress all stream
          // emissions so Firestore's local persistence cache cannot
          // resurrect posts that were just deleted.
          if (_cacheCleared) return;
          _posts = posts;
          await _updateFavoritesList();
          await _cleanupFavorites();
          _isLoading = false;
          _errorMessage = null;
          notifyListeners();
        },
        onError: (error) {
          _errorMessage = error.toString();
          _isLoading = false;
          notifyListeners();
        },
      );
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Update favorites list based on current posts and local favorites
  Future<void> _updateFavoritesList() async {
    if (!_favoritesInitialized) return;

    try {
      _favoritePosts = _posts
          .where((post) => _favoritePostIds.contains(post.id))
          .map((post) => post.copyWith(isFavorite: true))
          .toList();
    } catch (e) {
      print('✗ Error updating favorites list: $e');
    }
  }

  /// Clean up favorites for deleted/unpublished posts
  Future<void> _cleanupFavorites() async {
    if (!_favoritesInitialized) return;

    try {
      final existingPostIds = _posts.map((post) => post.id).toList();
      await _favoritesService.cleanupDeletedPosts(existingPostIds);
      
      // Refresh local favorites list
      _favoritePostIds = await _favoritesService.getFavorites();
      await _updateFavoritesList();
    } catch (e) {
      print('✗ Error cleaning up favorites: $e');
    }
  }

  /// Fetch posts by category
  Future<void> fetchPostsByCategory(String categoryId) async {
    _selectedCategoryId = categoryId;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      if (categoryId == 'all' || categoryId.isEmpty) {
        _posts = await _postService.fetchPublishedPosts();
      } else {
        _posts = await _postService.fetchPostsByCategory(categoryId);
      }
      await _updateFavoritesList();
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Set selected post synchronously for immediate (0ms) rendering
  void setSelectedPost(Post post) {
    _selectedPost = post;
    _errorMessage = null;
    _isLoading = false;
    notifyListeners();
  }

  /// Record view silently in the background without triggering loading spinners
  Future<void> recordViewSilently(String postId) async {
    try {
      final wasCounted = await _viewCounterService.recordView(postId);
      if (wasCounted) {
        if (_selectedPost != null && _selectedPost!.id == postId) {
          final updatedViews = _selectedPost!.viewsCount + 1;
          _selectedPost = _selectedPost!.copyWith(viewsCount: updatedViews);
        }
        final idx = _posts.indexWhere((p) => p.id == postId);
        if (idx != -1) {
          final updatedViews = _posts[idx].viewsCount + 1;
          _posts[idx] = _posts[idx].copyWith(viewsCount: updatedViews);
        }
        notifyListeners();
      }
    } catch (e) {
      print('✗ Error recording view silently: $e');
    }
  }

  /// Fetch a single post by ID with performance optimizations:
  /// Uses existing in-memory/cached post data immediately when available.
  Future<void> fetchPostById(String postId, {Post? initialPost}) async {
    if (initialPost != null) {
      _selectedPost = initialPost;
      _isLoading = false;
      _errorMessage = null;
      notifyListeners();
      await recordViewSilently(postId);
      return;
    }

    // Check if post already exists in memory
    final existingPost = _posts.where((p) => p.id == postId).firstOrNull ??
        _favoritePosts.where((p) => p.id == postId).firstOrNull;

    if (existingPost != null) {
      _selectedPost = existingPost;
      _isLoading = false;
      _errorMessage = null;
      notifyListeners();
      await recordViewSilently(postId);
      return;
    }

    // Only if post is not in memory, show loading and fetch from service
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _selectedPost = await _postService.fetchPostById(postId);
      _isLoading = false;
      notifyListeners();

      if (_selectedPost != null) {
        await recordViewSilently(postId);
      }
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Fetch posts by type (app, article, job)
  Future<void> fetchPostsByType(String postType) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _posts = await _postService.fetchPostsByType(postType);
      await _updateFavoritesList();
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Search posts
  Future<void> searchPosts(String query) async {
    if (query.isEmpty) {
      await fetchPublishedPosts();
      return;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _posts = await _postService.searchPosts(query);
      await _updateFavoritesList();
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Add post to favorites / likes (with persistence & cloud sync)
  Future<void> addToFavorites(Post post) async {
    try {
      if (!_favoritesInitialized) {
        await _initializeFavorites();
      }

      final success = await _favoritesService.addFavorite(post.id);
      if (success) {
        if (!_favoritePostIds.contains(post.id)) {
          _favoritePostIds.add(post.id);
        }

        // Increment cloud and local likes count
        await _postService.incrementLikes(post.id, 1);

        // Update post in _posts list
        final idx = _posts.indexWhere((p) => p.id == post.id);
        final updatedLikes = (idx != -1 ? _posts[idx].likesCount : post.likesCount) + 1;

        if (idx != -1) {
          _posts[idx] = _posts[idx].copyWith(
            likesCount: updatedLikes,
            isFavorite: true,
          );
        }

        if (_selectedPost != null && _selectedPost!.id == post.id) {
          _selectedPost = _selectedPost!.copyWith(
            likesCount: updatedLikes,
            isFavorite: true,
          );
        }

        _favoritePosts.removeWhere((p) => p.id == post.id);
        _favoritePosts.add(post.copyWith(
          likesCount: updatedLikes,
          isFavorite: true,
        ));

        notifyListeners();
      }
    } catch (e) {
      print('✗ Error adding to favorites: $e');
    }
  }

  /// Remove post from favorites / likes (with persistence & cloud sync)
  Future<void> removeFromFavorites(String postId) async {
    try {
      if (!_favoritesInitialized) {
        await _initializeFavorites();
      }

      final success = await _favoritesService.removeFavorite(postId);
      if (success) {
        _favoritePostIds.remove(postId);

        // Decrement cloud and local likes count
        await _postService.incrementLikes(postId, -1);

        final idx = _posts.indexWhere((p) => p.id == postId);
        if (idx != -1) {
          final curLikes = _posts[idx].likesCount;
          _posts[idx] = _posts[idx].copyWith(
            likesCount: curLikes > 0 ? curLikes - 1 : 0,
            isFavorite: false,
          );
        }

        if (_selectedPost != null && _selectedPost!.id == postId) {
          final curLikes = _selectedPost!.likesCount;
          _selectedPost = _selectedPost!.copyWith(
            likesCount: curLikes > 0 ? curLikes - 1 : 0,
            isFavorite: false,
          );
        }

        _favoritePosts.removeWhere((p) => p.id == postId);
        notifyListeners();
      }
    } catch (e) {
      print('✗ Error removing from favorites: $e');
    }
  }

  /// Check if post is favorite
  bool isFavorite(String postId) {
    return _favoritePostIds.contains(postId);
  }

  /// Get favorites count
  int get favoritesCount => _favoritePostIds.length;

  /// Refresh all data
  Future<void> refresh() async {
    await fetchPublishedPosts();
    await _initializeFavorites();
  }

  /// Clear selected post
  void clearSelectedPost() {
    _selectedPost = null;
    notifyListeners();
  }

  /// Clear error message
  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  /// Get view count for a post
  Future<int> getViewCount(String postId) async {
    return await _viewCounterService.getViewCount(postId);
  }

  /// Clear favorites (for testing/reset)
  Future<void> clearFavorites() async {
    try {
      await _favoritesService.clearFavorites();
      _favoritePostIds.clear();
      _favoritePosts.clear();
      notifyListeners();
    } catch (e) {
      print('✗ Error clearing favorites: $e');
    }
  }
}
