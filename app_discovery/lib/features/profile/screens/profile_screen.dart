import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../widgets/app_bar_widget.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/boriif_colors.dart';
import '../../../core/routing/app_router.dart';
import '../../../core/localization/app_strings.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/notification_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../services/cache_service.dart';
import '../../../services/app_store_service.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  int? _cacheSize;
  bool _loadingCache = false;

  @override
  void initState() {
    super.initState();
    _loadCacheSize();
  }

  Future<void> _loadCacheSize() async {
    setState(() => _loadingCache = true);
    try {
      final size = await CacheService.getCacheSize();
      if (mounted) {
        setState(() => _cacheSize = size);
      }
    } finally {
      if (mounted) {
        setState(() => _loadingCache = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SettingsProvider>(
      builder: (context, settings, _) {
        final lang = settings.language;

        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBarWidget(
            title: AppStrings.get('profile', 'profile', lang),
            onNotificationPressed: () {
              Navigator.pushNamed(context, AppRouter.notificationCenter);
            },
            notificationCount:
                context.select((NotificationProvider n) => n.unreadCount),
          ),
          body: SingleChildScrollView(
            child: Column(
              children: [
                // Account section
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Container(
                        width: 58.8,
                        height: 58.8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white,
                          border: Border.all(color: AppColors.cyan, width: 2.5),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.cyan.withValues(alpha: 0.25),
                              blurRadius: 16,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: Padding(
                            padding: const EdgeInsets.all(6.0),
                            child: Image.asset(
                              'assets/images/boriif_icon.png',
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        AppStrings.get('common', 'appName', lang),
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        AppStrings.get('profile', 'aboutMessage', lang),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Consumer<AuthProvider>(
                        builder: (context, auth, _) {
                          final email = auth.activeEmail;
                          if (email != null && auth.isAdmin) {
                            return Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppColors.cyan.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: AppColors.cyan),
                                ),
                                child: Text(
                                  'Admin Active: $email',
                                  style: const TextStyle(
                                    color: AppColors.cyan,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            );
                          }
                          return const SizedBox();
                        },
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),

                // Settings section
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          AppStrings.get('profile', 'settings', lang),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildSwitchSettingsTile(
                        context,
                        icon: Icons.notifications,
                        title: AppStrings.get('profile', 'pushNotifications', lang),
                        value: settings.pushNotificationsEnabled,
                        onChanged: (value) {
                          settings.setPushNotifications(value);
                        },
                      ),
                      _buildThemeTile(
                        context,
                        settings: settings,
                        lang: lang,
                      ),
                      _buildSettingsTile(
                        context,
                        icon: Icons.delete_outline,
                        title: AppStrings.get('profile', 'clearCache', lang),
                        subtitle: _loadingCache
                            ? AppStrings.get('profile', 'cacheSizeCalculating', lang)
                            : (_cacheSize == null
                                ? null
                                : CacheService.formatBytes(_cacheSize!)),
                        onTap: () {
                          _showClearCacheDialog(context, lang);
                        },
                      ),
                    ],
                  ),
                ),

                const Divider(height: 1),

                // About section
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          AppStrings.get('profile', 'about', lang),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildSettingsTile(
                        context,
                        icon: Icons.share,
                        title: AppStrings.get('profile', 'shareWithFriends', lang),
                        onTap: () async {
                          try {
                            await AppStoreService.shareApp();
                          } catch (e) {
                            if (context.mounted) {
                              _showErrorSnackbar(context, 'Could not share app');
                            }
                          }
                        },
                      ),
                      _buildSettingsTile(
                        context,
                        icon: Icons.privacy_tip_outlined,
                        title: 'Privacy Policy',
                        subtitle: 'Learn how we protect and manage your data',
                        onTap: () {
                          Navigator.pushNamed(context, AppRouter.privacyPolicy);
                        },
                      ),
                    ],
                  ),
                ),

                const Divider(height: 1),

                // Admin section
                Consumer<AuthProvider>(
                  builder: (context, auth, _) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              AppStrings.get('profile', 'admin', lang),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          const SizedBox(height: 12),
                          _buildSettingsTile(
                            context,
                            icon: Icons.admin_panel_settings,
                            title: AppStrings.get('profile', 'adminDashboard', lang),
                            onTap: () {
                              if (auth.isAdmin) {
                                Navigator.pushNamed(context, AppRouter.adminDashboard);
                              } else {
                                Navigator.pushNamed(context, AppRouter.adminLogin);
                              }
                            },
                          ),
                          if (auth.currentUser != null)
                            _buildSettingsTile(
                              context,
                              icon: Icons.logout,
                              title: AppStrings.get('profile', 'signOut', lang),
                              onTap: () {
                                _showSignOutDialog(context, lang);
                              },
                            ),
                        ],
                      ),
                    );
                  },
                ),

                const SizedBox(height: 32),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSettingsTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
  }) {
    final colors = BoriifColors.of(context);
    return ListTile(
      leading: Icon(icon, color: AppColors.cyan),
      title: Text(title, style: Theme.of(context).textTheme.titleMedium),
      subtitle: subtitle != null
          ? Text(subtitle, style: Theme.of(context).textTheme.bodySmall)
          : null,
      trailing: Icon(Icons.arrow_forward_ios,
          size: 16, color: colors.textSecondary),
      onTap: onTap,
    );
  }

  Widget _buildSwitchSettingsTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required bool value,
    required Function(bool) onChanged,
  }) {
    return ListTile(
      leading: Icon(icon, color: AppColors.cyan),
      title: Text(title, style: Theme.of(context).textTheme.titleMedium),
      trailing: Switch(
        value: value,
        onChanged: onChanged,
        activeThumbColor: AppColors.cyan,
      ),
    );
  }

  Widget _buildThemeTile(
    BuildContext context, {
    required SettingsProvider settings,
    required String lang,
  }) {
    final colors = BoriifColors.of(context);
    return ListTile(
      leading: const Icon(Icons.brightness_6, color: AppColors.cyan),
      title: Text(
        AppStrings.get('profile', 'appearance', lang),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      subtitle: Text(
        _themeModeLabel(settings.themeMode, lang),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      trailing: Icon(Icons.arrow_forward_ios, size: 16, color: colors.textSecondary),
      onTap: () => _showThemeDialog(context, settings, lang),
    );
  }

  String _themeModeLabel(ThemeMode mode, String lang) {
    switch (mode) {
      case ThemeMode.light:
        return AppStrings.get('profile', 'themeLight', lang);
      case ThemeMode.system:
        return AppStrings.get('profile', 'themeSystem', lang);
      case ThemeMode.dark:
        return AppStrings.get('profile', 'themeDark', lang);
    }
  }

  void _showThemeDialog(
    BuildContext context,
    SettingsProvider settings,
    String lang,
  ) {
    showDialog(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(
          AppStrings.get('profile', 'appearance', lang),
          style: Theme.of(dialogContext).textTheme.titleLarge,
        ),
        children: [
          RadioGroup<ThemeMode>(
            groupValue: settings.themeMode,
            onChanged: (value) {
              if (value != null) {
                settings.setThemeMode(value);
              }
              Navigator.pop(dialogContext);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _themeOption(lang, ThemeMode.system, Icons.brightness_auto),
                _themeOption(lang, ThemeMode.light, Icons.light_mode),
                _themeOption(lang, ThemeMode.dark, Icons.dark_mode),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _themeOption(String lang, ThemeMode mode, IconData icon) {
    return RadioListTile<ThemeMode>(
      value: mode,
      activeColor: AppColors.cyan,
      secondary: Icon(icon, color: AppColors.cyan),
      title: Text(_themeModeLabel(mode, lang)),
    );
  }

  void _showClearCacheDialog(BuildContext context, String lang) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          AppStrings.get('profile', 'clearCache', lang),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        content: Text(
          AppStrings.get('profile', 'confirmClearCache', lang),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(AppStrings.get('common', 'cancel', lang)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);
              try {
                await CacheService.clearCache();
                _loadCacheSize();
                if (context.mounted) {
                  _showSuccessSnackbar(
                    context,
                    AppStrings.get('profile', 'cacheCleared', lang),
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  _showErrorSnackbar(context, 'Failed to clear cache');
                }
              }
            },
            child: Text(AppStrings.get('common', 'delete', lang)),
          ),
        ],
      ),
    );
  }

  void _showSignOutDialog(BuildContext context, String lang) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          AppStrings.get('profile', 'signOut', lang),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        content: Text(
          AppStrings.get('profile', 'confirmSignOut', lang),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(AppStrings.get('common', 'cancel', lang)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);
              await context.read<AuthProvider>().signOut();
              if (context.mounted) {
                Navigator.pushNamedAndRemoveUntil(
                  context,
                  AppRouter.home,
                  (route) => false,
                );
              }
            },
            child: Text(AppStrings.get('profile', 'signOut', lang)),
          ),
        ],
      ),
    );
  }

  void _showErrorSnackbar(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.error,
      ),
    );
  }

  void _showSuccessSnackbar(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.success,
      ),
    );
  }
}
