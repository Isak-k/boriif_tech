import 'dart:io';
import 'package:flutter/foundation.dart' hide Category;
import '../services/admin_service.dart';
import '../services/auth_service.dart';
import '../services/storage_service.dart';
import '../models/post_model.dart';
import '../models/category_model.dart';

/// Time range used to filter the admin dashboard analytics.
enum AnalyticsRange { all, day, week, month, year }

extension AnalyticsRangeExt on AnalyticsRange {
  /// Short label shown on the range selector.
  String get label {
    switch (this) {
      case AnalyticsRange.all:
        return 'All';
      case AnalyticsRange.day:
        return 'Day';
      case AnalyticsRange.week:
        return 'Week';
      case AnalyticsRange.month:
        return 'Month';
      case AnalyticsRange.year:
        return 'Year';
    }
  }

  /// Start of the rolling window, or null for all-time.
  DateTime? get since {
    final now = DateTime.now();
    switch (this) {
      case AnalyticsRange.all:
        return null;
      case AnalyticsRange.day:
        return now.subtract(const Duration(days: 1));
      case AnalyticsRange.week:
        return now.subtract(const Duration(days: 7));
      case AnalyticsRange.month:
        return now.subtract(const Duration(days: 30));
      case AnalyticsRange.year:
        return now.subtract(const Duration(days: 365));
    }
  }
}

/// Provider for admin-only operations
class AdminProvider extends ChangeNotifier {
  AdminProvider({AdminService? adminService})
      : _adminService = adminService ?? AdminService();

  final AdminService _adminService;
  final AuthService _authService = AuthService();
  final StorageService _storageService = StorageService();

  bool _isLoading = false;
  String? _errorMessage;
  String? _pushWarning;
  bool _hasAdminAccess = false;
  double _uploadProgress = 0;
  Map<String, dynamic> _dashboardStats = {
    'totalPosts': 0,
    'publishedPosts': 0,
    'totalViews': 0,
    'totalFavorites': 0,
    'totalCategories': 0,
  };
  List<Post> _allPosts = [];
  List<Category> _categories = [];
  List<Post> _recentPosts = [];
  AnalyticsRange _analyticsRange = AnalyticsRange.all;

  // Getters
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String? get pushWarning => _pushWarning;
  bool get hasAdminAccess => _hasAdminAccess;

  @visibleForTesting
  void setHasAdminAccessForTesting(bool value) {
    _hasAdminAccess = value;
  }
  double get uploadProgress => _uploadProgress;
  Map<String, dynamic> get dashboardStats => _dashboardStats;
  List<Post> get allPosts => _allPosts;
  List<Category> get categories => _categories;
  List<Post> get recentPosts => _recentPosts;
  AnalyticsRange get analyticsRange => _analyticsRange;

  /// Re-verify administrator access against the authoritative sources.
  ///
  /// Delegates to the rules-aligned check (verified super-admin email or a live
  /// `admins/{uid}` record). There is no local-list or local-credential
  /// shortcut: `_hasAdminAccess` can only become true for an account the
  /// Firestore rules would also accept. If a revoked administrator's
  /// `admins/{uid}` record has been deleted, this returns false and their
  /// client-side access is withdrawn.
  Future<bool> verifyAdminAccess() async {
    try {
      _hasAdminAccess = await _authService.isCurrentUserAdmin();
    } catch (e) {
      _errorMessage = e.toString();
      _hasAdminAccess = false;
    }
    notifyListeners();
    return _hasAdminAccess;
  }

  /// Load dashboard statistics for the currently selected analytics range.
  Future<void> loadDashboardStats() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _dashboardStats = await _adminService.getDashboardStats(
        since: _analyticsRange.since,
      );
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Change the analytics time range and reload the dashboard statistics.
  Future<void> setAnalyticsRange(AnalyticsRange range) async {
    if (_analyticsRange == range) return;
    _analyticsRange = range;
    notifyListeners();
    await loadDashboardStats();
  }

  /// Fetch all posts (including drafts)
  Future<void> fetchAllPosts() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _allPosts = await _adminService.fetchAllPosts();
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Load recent posts for dashboard
  Future<void> loadRecentPosts() async {
    try {
      _recentPosts = await _adminService.fetchRecentPosts();
      notifyListeners();
    } catch (e) {
      print('Error loading recent posts: $e');
    }
  }

  /// Fetch all categories
  Future<void> fetchCategories() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _categories = await _adminService.fetchAllCategories();
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Deduplicates concurrent post submissions keyed by their idempotency key.
  final InFlightGuard _submitGuard = InFlightGuard();

  /// Create a new post.
  ///
  /// [idempotencyKey] is a stable key for one "Save & Publish" action. A fast
  /// double-tap (or a retried callback) can reach here more than once before the
  /// UI disables; passing the same key collapses those duplicate submissions
  /// into a single create so no duplicate post is ever written.
  Future<String?> createPost({
    required String title,
    required String shortDescription,
    required String description,
    required String postType,
    required String categoryId,
    String? code,
    String? imageUrl,
    String? playStoreUrl,
    String? externalUrl,
    bool isPublished = false,
    String? idempotencyKey,
    String? notificationTitle,
    String? notificationMessage,
  }) async {
    if (!_hasAdminAccess) {
      _errorMessage = 'You do not have admin access';
      notifyListeners();
      return null;
    }

    final key = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
        ? idempotencyKey.trim()
        : null;

    if (key != null) {
      return _submitGuard.runValue<String?>(key, () => _createPostInternal(
            title: title,
            shortDescription: shortDescription,
            description: description,
            postType: postType,
            categoryId: categoryId,
            code: code,
            imageUrl: imageUrl,
            playStoreUrl: playStoreUrl,
            externalUrl: externalUrl,
            isPublished: isPublished,
            idempotencyKey: key,
            notificationTitle: notificationTitle,
            notificationMessage: notificationMessage,
          ));
    }

    return _createPostInternal(
      title: title,
      shortDescription: shortDescription,
      description: description,
      postType: postType,
      categoryId: categoryId,
      code: code,
      imageUrl: imageUrl,
      playStoreUrl: playStoreUrl,
      externalUrl: externalUrl,
      isPublished: isPublished,
      notificationTitle: notificationTitle,
      notificationMessage: notificationMessage,
    );
  }

  Future<String?> _createPostInternal({
    required String title,
    required String shortDescription,
    required String description,
    required String postType,
    required String categoryId,
    String? code,
    String? imageUrl,
    String? playStoreUrl,
    String? externalUrl,
    bool isPublished = false,
    String? idempotencyKey,
    String? notificationTitle,
    String? notificationMessage,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    _pushWarning = null;
    notifyListeners();

    try {
      final postId = await _adminService.createPost(
        title: title,
        shortDescription: shortDescription,
        description: description,
        postType: postType,
        categoryId: categoryId,
        code: code,
        imageUrl: imageUrl,
        playStoreUrl: playStoreUrl,
        externalUrl: externalUrl,
        isPublished: isPublished,
        idempotencyKey: idempotencyKey,
        notificationTitle: notificationTitle,
        notificationMessage: notificationMessage,
      );

      _pushWarning = _adminService.lastPushWarning;
      _isLoading = false;
      await fetchAllPosts();
      notifyListeners();
      return postId;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return null;
    }
  }

  /// Update a post
  Future<bool> updatePost({
    required String postId,
    required String title,
    required String shortDescription,
    required String description,
    required String postType,
    required String categoryId,
    String? code,
    String? imageUrl,
    String? playStoreUrl,
    String? externalUrl,
    bool? isPublished,
  }) async {
    if (!_hasAdminAccess) {
      _errorMessage = 'You do not have admin access';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _adminService.updatePost(
        postId: postId,
        title: title,
        shortDescription: shortDescription,
        description: description,
        postType: postType,
        categoryId: categoryId,
        code: code,
        imageUrl: imageUrl,
        playStoreUrl: playStoreUrl,
        externalUrl: externalUrl,
        isPublished: isPublished,
      );

      _isLoading = false;
      await fetchAllPosts();
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Delete a post
  Future<bool> deletePost(String postId) async {
    if (!_hasAdminAccess) {
      _errorMessage = 'You do not have admin access';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _adminService.deletePost(postId);
      _isLoading = false;
      await fetchAllPosts();
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Delete only a post's image (never the post) through the trusted backend.
  ///
  /// Kept deliberately separate from [deletePost]: this removes the Cloudinary
  /// asset and clears the post's image fields while preserving the post and all
  /// of its other content. Returns true only when the backend confirmed the
  /// deletion.
  Future<bool> deletePostImage(String postId) async {
    if (!_hasAdminAccess) {
      _errorMessage = 'You do not have admin access';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _adminService.deletePostImage(postId);
      _isLoading = false;
      await fetchAllPosts();
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceFirst('Exception: ', '');
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Publish a post
  Future<bool> publishPost(
    String postId, {
    String? notificationTitle,
    String? notificationMessage,
  }) async {
    if (!_hasAdminAccess) {
      _errorMessage = 'You do not have admin access';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    _pushWarning = null;
    notifyListeners();

    try {
      await _adminService.publishPost(
        postId,
        notificationTitle: notificationTitle,
        notificationMessage: notificationMessage,
      );
      _pushWarning = _adminService.lastPushWarning;
      _isLoading = false;
      await fetchAllPosts();
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Unpublish a post
  Future<bool> unpublishPost(String postId) async {
    if (!_hasAdminAccess) {
      _errorMessage = 'You do not have admin access';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _adminService.unpublishPost(postId);
      _isLoading = false;
      await fetchAllPosts();
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Create a new category
  Future<bool> createCategory(String name) async {
    if (!_hasAdminAccess) {
      _errorMessage = 'You do not have admin access';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _adminService.createCategory(name);
      _isLoading = false;
      await fetchCategories();
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Update a category
  Future<bool> updateCategory({
    required String categoryId,
    required String name,
  }) async {
    if (!_hasAdminAccess) {
      _errorMessage = 'You do not have admin access';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _adminService.updateCategory(
        categoryId: categoryId,
        name: name,
      );

      _isLoading = false;
      await fetchCategories();
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Delete a category (with safeguard checking)
  Future<bool> deleteCategory(String categoryId) async {
    if (!_hasAdminAccess) {
      _errorMessage = 'You do not have admin access';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      // Check if category has associated posts
      final postCount = await _adminService.getPostsCountByCategory(categoryId);
      if (postCount > 0) {
        _errorMessage = 'Cannot delete category with $postCount associated posts. Please reassign posts first.';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      await _adminService.deleteCategory(categoryId);
      _isLoading = false;
      await fetchCategories();
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Upload image file
  Future<String?> uploadImage(File imageFile) async {
    _isLoading = true;
    _uploadProgress = 0;
    _errorMessage = null;
    notifyListeners();

    try {
      final fileName = 'post-${DateTime.now().millisecondsSinceEpoch}';
      final url = await _storageService.uploadImage(
        file: imageFile,
        folder: 'posts',
        fileName: fileName,
      );

      _isLoading = false;
      _uploadProgress = 1;
      notifyListeners();
      return url;
    } catch (e) {
      _errorMessage = 'Failed to upload image: ${e.toString()}';
      _isLoading = false;
      _uploadProgress = 0;
      notifyListeners();
      return null;
    }
  }

  /// Reset upload progress
  void resetUploadProgress() {
    _uploadProgress = 0;
    notifyListeners();
  }

  /// Clear error message
  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }
}
