import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/boriif_colors.dart';
import '../../../core/constants/admin_constants.dart';
import '../../../core/routing/app_router.dart';
import '../../../providers/auth_provider.dart';
import '../../../widgets/snackbar_helper.dart';

class AdminLoginScreen extends StatefulWidget {
  const AdminLoginScreen({super.key});

  @override
  State<AdminLoginScreen> createState() => _AdminLoginScreenState();
}

class _AdminLoginScreenState extends State<AdminLoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isPasswordVisible = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = BoriifColors.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Admin Portal'),
        backgroundColor: colors.panel,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Consumer<AuthProvider>(
        builder: (context, authProvider, _) {
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Executive Admin Badge
                    Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.cyan, width: 2.5),
                        color: colors.surface,
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.cyan.withValues(alpha: 0.2),
                            blurRadius: 16,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.admin_panel_settings,
                          color: AppColors.cyan,
                          size: 42,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),

                    Text(
                      'Admin Command Center',
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Sign in with authorized administrator credentials',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 28),

                    // Glassmorphic Login Container
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: colors.border),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.4),
                            blurRadius: 20,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Email field
                          TextField(
                            controller: _emailController,
                            enabled: !authProvider.isLoading,
                            keyboardType: TextInputType.emailAddress,
                            decoration: const InputDecoration(
                              labelText: 'Admin Email',
                              hintText: 'Enter your admin email',
                              prefixIcon: Icon(Icons.email_outlined),
                            ),
                          ),
                          const SizedBox(height: 16),

                          // Password field
                          TextField(
                            controller: _passwordController,
                            enabled: !authProvider.isLoading,
                            obscureText: !_isPasswordVisible,
                            decoration: InputDecoration(
                              labelText: 'Password',
                              hintText: 'Enter your password',
                              prefixIcon: const Icon(Icons.lock_outline),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _isPasswordVisible
                                      ? Icons.visibility
                                      : Icons.visibility_off,
                                  color: colors.textSecondary,
                                ),
                                onPressed: () {
                                  setState(() =>
                                      _isPasswordVisible = !_isPasswordVisible);
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),

                          // Error message
                          if (authProvider.errorMessage != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppColors.error.withValues(alpha: 0.15),
                                  border: Border.all(color: AppColors.error),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  authProvider.errorMessage!,
                                  style: const TextStyle(
                                    color: AppColors.error,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ),

                          // Sign In Button (no password leak anywhere)
                          SizedBox(
                            height: 50,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.cyan,
                                foregroundColor: Colors.black,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                elevation: 0,
                              ),
                              onPressed: authProvider.isLoading
                                  ? null
                                  : () async {
                                      final email = _emailController.text.trim();
                                      final password = _passwordController.text;

                                      if (email.isEmpty || password.isEmpty) {
                                        SnackbarHelper.showError(
                                          context,
                                          'Please enter both email and password',
                                        );
                                        return;
                                      }

                                      // Authenticate with Firebase Auth, then
                                      // authorize against the authoritative,
                                      // rules-aligned check (verified super-admin
                                      // email or a live admins/{uid} record). No
                                      // email list or local credential shortcut.
                                      final success = await authProvider
                                          .signInWithEmail(email, password);

                                      if (!mounted) return;

                                      if (success && authProvider.isAdmin) {
                                        SnackbarHelper.showSuccess(
                                          context,
                                          'Welcome, Administrator',
                                        );
                                        Navigator.pushReplacementNamed(
                                          context,
                                          AppRouter.adminDashboard,
                                        );
                                        return;
                                      }

                                      if (success) {
                                        // Authenticated, but not (yet) an
                                        // authorized administrator. The one
                                        // recoverable case is the super-admin
                                        // whose Firebase email is unverified:
                                        // the rules (and isAuthorizedAdmin)
                                        // require email_verified == true, so
                                        // send the verification link before
                                        // signing out. This grants no access.
                                        final user = authProvider.currentUser;
                                        final superAdminUnverified =
                                            AdminConstants.isSuperAdmin(user?.email) &&
                                                user?.emailVerified == false;

                                        if (superAdminUnverified) {
                                          final target = user?.email ?? email;
                                          final sent =
                                              await authProvider.sendEmailVerification();
                                          final error = authProvider.errorMessage;
                                          await authProvider.signOut();
                                          if (!mounted) return;
                                          SnackbarHelper.showError(
                                            context,
                                            sent
                                                ? 'Email not verified. A verification link was sent to $target — open it, then sign in again.'
                                                : 'Email not verified. Could not send the verification link: ${error ?? 'unknown error'}',
                                          );
                                          return;
                                        }

                                        // Authenticated but not an
                                        // administrator: never grant console
                                        // access.
                                        await authProvider.signOut();
                                        if (!mounted) return;
                                        SnackbarHelper.showError(
                                          context,
                                          'Access denied: this account is not an authorized administrator.',
                                        );
                                        return;
                                      }

                                      SnackbarHelper.showError(
                                        context,
                                        authProvider.errorMessage ??
                                            'Invalid administrator credentials.',
                                      );
                                    },
                              child: authProvider.isLoading
                                  ? const SizedBox(
                                      height: 22,
                                      width: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.black,
                                      ),
                                    )
                                  : const Text(
                                      'Sign In',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 8),

                          // Password recovery: sends a Firebase reset email
                          Align(
                            alignment: Alignment.center,
                            child: TextButton(
                              onPressed: authProvider.isLoading
                                  ? null
                                  : () async {
                                      final email = _emailController.text.trim();
                                      if (email.isEmpty) {
                                        SnackbarHelper.showError(
                                          context,
                                          'Enter your admin email first',
                                        );
                                        return;
                                      }

                                      final sent =
                                          await authProvider.sendPasswordReset(email);
                                      if (!mounted) return;
                                      if (sent) {
                                        SnackbarHelper.showSuccess(
                                          context,
                                          'Password reset link sent to $email. Check your inbox (and spam).',
                                        );
                                      } else {
                                        SnackbarHelper.showError(
                                          context,
                                          authProvider.errorMessage ??
                                              'Could not send reset email.',
                                        );
                                      }
                                    },
                              child: const Text(
                                'Forgot password?',
                                style: TextStyle(
                                  color: AppColors.cyan,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
