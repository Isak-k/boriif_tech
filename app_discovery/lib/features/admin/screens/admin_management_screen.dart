import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart' hide AuthProvider;
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/boriif_colors.dart';
import '../../../core/constants/admin_constants.dart';
import '../../../providers/auth_provider.dart';
import '../../../widgets/snackbar_helper.dart';
import '../../../services/admin_service.dart';
import '../../../services/firebase_options.dart';

class AdminManagementScreen extends StatefulWidget {
  const AdminManagementScreen({super.key});

  @override
  State<AdminManagementScreen> createState() => _AdminManagementScreenState();
}

class _AdminManagementScreenState extends State<AdminManagementScreen> {
  final _emailController = TextEditingController();
  final _adminService = AdminService();
  bool _isLoading = false;

  /// Administrator records pulled from Firestore, keyed by real Auth UID.
  List<Map<String, dynamic>> _admins = [];

  @override
  void initState() {
    super.initState();
    _loadAdmins();
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  /// Refresh the administrator list from Firestore. Fails soft when the caller
  /// is offline or not yet recognised as an administrator by the rules.
  Future<void> _loadAdmins() async {
    final admins = await _adminService.fetchAllAdmins();
    if (!mounted) return;
    setState(() => _admins = admins);
  }

  /// Rows rendered in the "Active Administrators" list.
  ///
  /// Always includes the super-administrator and merges in any locally-known
  /// administrators so the list stays usable before migration / offline.
  List<_AdminRow> get _adminRows {
    final rows = <_AdminRow>[
      _AdminRow(email: AdminConstants.superAdminEmail, isSuper: true),
    ];

    for (final record in _admins) {
      final email = (record['email'] as String?) ?? '';
      if (email.isEmpty || AdminConstants.isSuperAdmin(email)) continue;
      if (rows.any((r) => r.email.toLowerCase() == email.toLowerCase())) continue;
      rows.add(_AdminRow(email: email, isSuper: record['isSuperAdmin'] == true));
    }

    for (final email in AdminConstants.getAllAdminEmails()) {
      if (AdminConstants.isSuperAdmin(email)) continue;
      if (rows.any((r) => r.email.toLowerCase() == email.toLowerCase())) continue;
      rows.add(_AdminRow(email: email, isSuper: false));
    }

    return rows;
  }

  /// Provision a new administrator.
  ///
  /// Flow:
  ///   1. Create the Firebase Auth account on a SECONDARY app so the active
  ///      super-admin session is preserved.
  ///   2. Write the authoritative `admins/{uid}` record. If this fails, delete
  ///      the just-created Auth account so no orphan remains.
  ///   3. Send a Firebase password-setup (reset) email so the new administrator
  ///      chooses their own password.
  ///
  /// No temporary password is ever created, displayed, stored or logged: the
  /// placeholder credential is random, never revealed, and is replaced via the
  /// setup email before first use.
  Future<void> _addNewAdmin(String currentEmail) async {
    final newEmail = _emailController.text.trim();

    if (newEmail.isEmpty) {
      SnackbarHelper.showError(context, 'Please enter the new admin email');
      return;
    }

    if (!newEmail.contains('@') || !newEmail.contains('.')) {
      SnackbarHelper.showError(context, 'Please enter a valid email address');
      return;
    }

    if (!AdminConstants.isSuperAdmin(currentEmail)) {
      SnackbarHelper.showError(context, 'Unauthorized: Only ${AdminConstants.superAdminEmail} can add admins');
      return;
    }

    setState(() => _isLoading = true);

    FirebaseApp? secondaryApp;
    User? createdUser;
    bool accountCreated = false;
    try {
      // 1. Create the Auth account on a SECONDARY app so the active super-admin
      //    session is never signed out.
      secondaryApp = await Firebase.initializeApp(
        name: 'admin-provisioning-${DateTime.now().millisecondsSinceEpoch}',
        options: DefaultFirebaseOptions.currentPlatform,
      );
      final secondaryAuth = FirebaseAuth.instanceFor(app: secondaryApp);

      // Opaque, never-revealed placeholder credential. The administrator sets
      // their real password via the setup email below.
      final placeholder = AdminConstants.generatePlaceholderPassword();
      final credential = await secondaryAuth.createUserWithEmailAndPassword(
        email: newEmail,
        password: placeholder,
      );
      createdUser = credential.user;
      accountCreated = true;
      final uid = createdUser?.uid;
      if (uid == null) {
        throw Exception('Could not create the administrator account.');
      }

      // 2. Grant privileges keyed by the REAL Firebase Auth UID. The rules
      //    require admins/{uid} to exist, carry isAdmin == true and have
      //    uid == the document id.
      final granted = await _adminService.grantAdminAccess(uid, newEmail);
      if (!granted) {
        throw Exception('Firestore rejected the administrator record.');
      }

      // 3. Send the Firebase password-setup (reset) email.
      var emailSent = true;
      try {
        await secondaryAuth.sendPasswordResetEmail(email: newEmail);
      } catch (_) {
        emailSent = false;
      }

      // Drop the secondary session; the Auth record persists.
      await secondaryAuth.signOut();

      // 4. Remember the email locally for the management list (display only).
      await AdminConstants.addAdmin(newEmail, requestedBy: currentEmail);
      await _loadAdmins();

      _emailController.clear();

      if (mounted) {
        setState(() => _isLoading = false);
        SnackbarHelper.showSuccess(
          context,
          emailSent
              ? 'Admin access granted to $newEmail. A password setup email was sent — they must set their own password before signing in.'
              : 'Admin access granted to $newEmail. Use "Forgot password?" to send a password setup email.',
        );
      }
    } on FirebaseAuthException catch (e) {
      // Roll back an orphaned Auth account if we created it before failing.
      if (accountCreated) {
        try {
          await createdUser?.delete();
        } catch (_) {}
      }
      if (mounted) {
        setState(() => _isLoading = false);
        final message = e.code == 'email-already-in-use'
            ? 'A Firebase account already exists for $newEmail. No privileges were changed.'
            : 'Error adding admin: ${e.message ?? e.code}';
        SnackbarHelper.showError(context, message);
      }
    } catch (e) {
      // Clean up the newly created Auth account when the administrator record
      // could not be written, so we never leave an orphan account behind.
      if (accountCreated) {
        try {
          await createdUser?.delete();
        } catch (_) {}
      }
      if (mounted) {
        setState(() => _isLoading = false);
        SnackbarHelper.showError(
          context,
          'Error adding admin: $e. No administrator record was created.',
        );
      }
    } finally {
      // Release the secondary app so repeated provisioning keeps working.
      try {
        await secondaryApp?.delete();
      } catch (_) {}
    }
  }

  Future<void> _removeAdmin(String adminEmail, String currentEmail) async {
    final colors = BoriifColors.of(context);

    if (!AdminConstants.isSuperAdmin(currentEmail)) {
      SnackbarHelper.showError(context, 'Unauthorized: Only ${AdminConstants.superAdminEmail} can revoke admins');
      return;
    }
    if (AdminConstants.isSuperAdmin(adminEmail)) {
      SnackbarHelper.showError(context, 'The Super Administrator cannot be revoked.');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: colors.dialogSurface,
        title: const Text('Revoke Admin Privileges'),
        content: Text('Are you sure you want to remove administrator privileges from $adminEmail?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isLoading = true);
    try {
      // 1. Resolve the real UID. Without it we cannot delete the authoritative
      //    record and must NOT report success.
      final uid = await _adminService.findAdminUidByEmail(adminEmail);

      // 2. Delete the authoritative Firestore record FIRST. The rules read the
      //    /admins document live, so privileges are removed immediately.
      final deleteSucceeded =
          uid != null && await _adminService.revokeAdminAccess(uid);

      if (!AdminService.revocationSucceeded(
        resolvedUid: uid,
        deleteSucceeded: deleteSucceeded,
      )) {
        // Preserve the local record; report a clear failure instead of success.
        if (mounted) {
          setState(() => _isLoading = false);
          SnackbarHelper.showError(
            context,
            uid == null
                ? 'No Firestore administrator record found for $adminEmail. Nothing was revoked.'
                : 'Could not revoke admin privileges for $adminEmail. The administrator record was preserved — check your connection and try again.',
          );
        }
        return;
      }

      // 3. Only now update local state (display list).
      await AdminConstants.removeAdmin(adminEmail, requestedBy: currentEmail);
      await _loadAdmins();

      if (mounted) {
        setState(() => _isLoading = false);
        SnackbarHelper.showSuccess(context, 'Admin privileges revoked for $adminEmail');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        SnackbarHelper.showError(context, 'Error revoking admin: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = BoriifColors.of(context);
    final auth = context.watch<AuthProvider>();
    final currentEmail = auth.activeEmail ?? '';
    final isSuper = AdminConstants.isSuperAdmin(currentEmail);

    if (!isSuper) {
      return Scaffold(
        appBar: AppBar(title: const Text('Admin Management')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.gpp_bad, size: 64, color: AppColors.error),
                const SizedBox(height: 16),
                Text(
                  'Access Restricted',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  'Only the Super Administrator (${AdminConstants.superAdminEmail}) has permissions to add or manage administrators.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final adminList = _adminRows;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Manage Administrators'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.cyan.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.shield, color: AppColors.cyan, size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Super Admin Access Active',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          'Logged in as $currentEmail',
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Add Admin Card
            Text(
              'Add New Administrator',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: [
                  TextField(
                    controller: _emailController,
                    enabled: !_isLoading,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'New Admin Email',
                      hintText: 'name@example.com',
                      prefixIcon: Icon(Icons.person_add),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.cyan.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.cyan.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.info_outline, color: AppColors.cyan, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'No temporary password is created. A secure Firebase '
                            'password-setup email is sent so the new administrator '
                            'chooses their own password before signing in.',
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 12.5,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: _isLoading ? null : () => _addNewAdmin(currentEmail),
                      icon: _isLoading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.add_moderator),
                      label: Text(_isLoading ? 'Granting Access...' : 'Grant Admin Privileges'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),

            // Active Admins list
            Text(
              'Active Administrators (${adminList.length})',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: adminList.length,
              itemBuilder: (context, index) {
                final row = adminList[index];
                final email = row.email;
                final isThisSuper = row.isSuper;

                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: isThisSuper ? AppColors.cyan.withValues(alpha: 0.2) : colors.surface,
                      child: Icon(
                        isThisSuper ? Icons.stars : Icons.security,
                        color: isThisSuper ? AppColors.cyan : colors.textSecondary,
                      ),
                    ),
                    title: Text(
                      email,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      isThisSuper ? 'Super Administrator' : 'Administrator',
                      style: TextStyle(
                        color: isThisSuper ? AppColors.cyan : colors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    trailing: isThisSuper
                        ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.cyan.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'OWNER',
                              style: TextStyle(
                                color: AppColors.cyan,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          )
                        : IconButton(
                            icon: const Icon(Icons.delete_outline, color: AppColors.error),
                            tooltip: 'Revoke Admin Privileges',
                            onPressed: () => _removeAdmin(email, currentEmail),
                          ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Display row for an administrator in the management list.
class _AdminRow {
  const _AdminRow({required this.email, required this.isSuper});

  final String email;
  final bool isSuper;
}
