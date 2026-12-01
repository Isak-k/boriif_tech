import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/auth_service.dart';
import '../models/user_model.dart';

/// Provider for managing authentication state
class AuthProvider extends ChangeNotifier {
  final AuthService _authService = AuthService();

  User? _currentUser;
  AppUser? _currentAppUser;
  bool _isLoading = false;
  String? _errorMessage;
  bool _isAdmin = false;

  // Getters
  User? get currentUser => _currentUser;
  AppUser? get currentAppUser => _currentAppUser;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  bool get isAdmin => _isAdmin;
  bool get isAuthenticated => _currentUser != null || (_isAdmin && _currentAppUser != null);
  String? get activeEmail => _currentUser?.email ?? _currentAppUser?.email;

  AuthProvider() {
    _initializeAuthState();
  }

  /// Initialize authentication state on app start
  void _initializeAuthState() {
    _authService.authStateChanges.listen((user) {
      // Anonymous sessions are only used to scope notification read-state to
      // this install. They are not user accounts and must never surface in the
      // sign-in / sign-out UI.
      if (user != null && user.isAnonymous) {
        _currentUser = null;
        _currentAppUser = null;
        _isAdmin = false;
        notifyListeners();
        return;
      }

      _currentUser = user;
      if (user != null) {
        _loadUserData(user.uid);
      } else {
        _currentAppUser = null;
        _isAdmin = false;
      }
      notifyListeners();
    });
  }

  /// Load user data from Firestore and resolve administrator status.
  ///
  /// `_isAdmin` is set ONLY from the authoritative, rules-aligned check
  /// (verified super-admin email or a live `admins/{uid}` record). The legacy
  /// `users/{uid}.isAdmin` flag and the local SharedPreferences admin list are
  /// never used to grant access.
  Future<void> _loadUserData(String userId) async {
    try {
      _currentAppUser = await _authService.getUserData(userId);
    } catch (e) {
      print('Error loading user data: $e');
    }

    try {
      _isAdmin = await _authService.isCurrentUserAdmin();
    } catch (e) {
      print('Error checking admin status: $e');
      _isAdmin = false;
    }
    notifyListeners();

    // Safely complete a previously unsuccessful super-admin bootstrap for a
    // RESTORED session (no interactive sign-in). Strictly guarded inside
    // AuthService.ensureSuperAdminBootstrap to the verified super-admin email,
    // so it is a no-op for every other account and never escalates privileges.
    await _authService.ensureSuperAdminBootstrap();
  }

  /// Sign in with email and password.
  ///
  /// Authentication and authorization are delegated to Firebase Auth and the
  /// authoritative admin check. There is no local-credential fallback: a
  /// locally stored password hash or email list can never establish an admin
  /// session.
  Future<bool> signInWithEmail(String email, String password) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final user = await _authService.signInWithEmail(email, password);
      _currentUser = user;
      if (user != null) {
        await _loadUserData(user.uid);
      }
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Create a new user account.
  ///
  /// Creating an account never grants administrator privileges; authority is
  /// resolved solely from the authoritative, rules-aligned check.
  Future<bool> createUser(String email, String password) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final user = await _authService.createUser(email, password);
      _currentUser = user;
      if (user != null) {
        await _loadUserData(user.uid);
      }
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Send a password-reset email for an administrator account.
  ///
  /// This is the self-service recovery path: it lets an administrator who has
  /// forgotten their password reset the authoritative Firebase Auth credential.
  Future<bool> sendPasswordReset(String email) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _authService.sendPasswordResetEmail(email);
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('user-not-found')) {
        _errorMessage =
            'No Firebase account exists for $email. Use the default password or clear app data to reset locally.';
      } else {
        _errorMessage = msg;
      }
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Send a Firebase Auth email-verification link to the signed-in user.
  ///
  /// Used when an administrator signs in with an unverified email: the
  /// rules-aligned authorization check requires `emailVerified == true`.
  Future<bool> sendEmailVerification() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _authService.sendEmailVerification();
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Change password for the current authenticated user.
  ///
  /// Only Firebase Auth is updated — no password or password hash is ever
  /// persisted to Firestore or SharedPreferences.
  Future<bool> changePassword(String newPassword) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _authService.updatePassword(newPassword);
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Re-resolve administrator status from the authoritative sources.
  ///
  /// This is also how a revoked administrator loses client-side access: once
  /// the `admins/{uid}` record is removed, the live check returns false.
  Future<void> checkAdminStatus() async {
    try {
      _isAdmin = await _authService.isCurrentUserAdmin();
    } catch (e) {
      print('Error checking admin status: $e');
      _isAdmin = false;
    }
    notifyListeners();
  }

  /// Sign out current user
  Future<void> signOut() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _authService.signOut();
      _currentUser = null;
      _currentAppUser = null;
      _isAdmin = false;
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _currentUser = null;
      _currentAppUser = null;
      _isAdmin = false;
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Clear error message
  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }
}
