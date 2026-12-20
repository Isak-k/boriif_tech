import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';

/// Service for handling URL launching with direct Google Play Store navigation
class UrlLauncherService {
  /// Regular expression for validating Play Store package names
  static final RegExp _packageNameRegex = RegExp(
    r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$',
  );

  /// Open app directly in Google Play Store app with 0 confirmation dialogs
  /// Priority:
  /// 1. Direct Play Store app launch via market:// with LaunchMode.externalNonBrowserApplication
  /// 2. External app launch via market://
  /// 3. Fallback to https://play.google.com/store/apps/details?id=...
  /// 4. Direct web URL launch
  static Future<bool> launchPlayStoreUrl(String url, BuildContext context) async {
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty) {
      _showError(context, 'No application download URL provided.');
      return false;
    }

    try {
      final packageId = _extractPackageId(cleanUrl);

      if (packageId.isNotEmpty) {
        final marketUri = Uri.parse('market://details?id=$packageId');
        
        // 1. Direct Play Store application intent (skips browser selection dialog)
        try {
          final launched = await launchUrl(
            marketUri,
            mode: LaunchMode.externalNonBrowserApplication,
          );
          if (launched) return true;
        } catch (_) {}

        // 2. Fallback to externalApplication mode
        try {
          final launched = await launchUrl(
            marketUri,
            mode: LaunchMode.externalApplication,
          );
          if (launched) return true;
        } catch (_) {}

        // 3. Fallback to Play Store web page
        final webPlayStoreUri = Uri.parse('https://play.google.com/store/apps/details?id=$packageId');
        return await launchUrl(
          webPlayStoreUri,
          mode: LaunchMode.externalApplication,
        );
      }

      // Not a Play Store package link: treat it as a normal web / download link
      // (e.g. Apple App Store, an official download page, a web app or GitHub).
      final directUri = _normalizeWebUri(cleanUrl);
      if (directUri == null) {
        if (context.mounted) {
          _showError(context, 'This application link is not valid.');
        }
        return false;
      }
      return await launchUrl(
        directUri,
        mode: LaunchMode.externalApplication,
      );
    } catch (e) {
      if (context.mounted) {
        _showError(context, 'Could not open application link. Please check your internet connection.');
      }
      return false;
    }
  }

  /// Launch an external web URL (official website, article, etc.) directly in
  /// the user's browser. Validates the URL first and reports failures instead of
  /// silently doing nothing.
  static Future<bool> launchExternalUrl(String url, BuildContext context) async {
    final uri = _normalizeWebUri(url);
    if (uri == null) {
      if (context.mounted) {
        _showError(context, 'This link is not valid.');
      }
      return false;
    }

    try {
      final launched =
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && context.mounted) {
        _showError(context, 'Could not open the link.');
      }
      return launched;
    } catch (e) {
      if (context.mounted) {
        _showError(context, 'Could not open the link. Please check your internet connection.');
      }
      return false;
    }
  }

  /// Whether [url] targets the Google Play Store, so the calling action should
  /// use the store launcher instead of the external browser.
  ///
  /// A URL is a Play Store target only when it is:
  ///   1. a `market://` link, or
  ///   2. a `play.google.com` link, or
  ///   3. a bare, scheme-less reverse-domain package name such as
  ///      `com.acme.app` (at least two dots and not starting with `www.`).
  ///
  /// Ordinary domains like `example.com` or `www.example.com` are web addresses,
  /// NOT package names. Treating them as package names is exactly the bug that
  /// sent website links to the Play Store via `market://details?id=<domain>`.
  static bool isPlayStoreLink(String url) {
    final clean = url.trim();
    if (clean.isEmpty) return false;
    if (clean.toLowerCase().startsWith('market://')) return true;

    final isSchemeLess = !clean.contains('://');
    if (isSchemeLess &&
        !clean.toLowerCase().startsWith('www.') &&
        _packageNameRegex.hasMatch(clean) &&
        '.'.allMatches(clean).length >= 2) {
      return true;
    }

    return _normalizeWebUri(clean)?.host == 'play.google.com';
  }

  /// Normalise a user-entered link into a safe http(s) [Uri], or `null` when it
  /// is empty or unsupported. A missing scheme is assumed to be `https://`.
  static Uri? _normalizeWebUri(String url) {
    final clean = url.trim();
    if (clean.isEmpty) return null;
    final candidate =
        clean.startsWith('http://') || clean.startsWith('https://')
            ? clean
            : 'https://$clean';
    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.host.isEmpty) return null;
    return uri;
  }

  /// Extract package ID from URL or return raw package name
  static String _extractPackageId(String url) {
    try {
      final clean = url.trim();
      if (_packageNameRegex.hasMatch(clean)) {
        return clean;
      }
      final uri = Uri.parse(clean);
      if (uri.queryParameters.containsKey('id')) {
        final id = uri.queryParameters['id'] ?? '';
        if (_packageNameRegex.hasMatch(id)) return id;
      }
      if (uri.scheme == 'market' && uri.host == 'details') {
        final id = uri.queryParameters['id'] ?? '';
        if (_packageNameRegex.hasMatch(id)) return id;
      }
      return '';
    } catch (_) {
      return '';
    }
  }

  /// Check if URL is valid Play Store URL or package name
  static bool isValidPlayStoreUrl(String url) {
    if (url.trim().isEmpty) return false;
    final packageId = _extractPackageId(url);
    return packageId.isNotEmpty || url.contains('play.google.com') || url.startsWith('market://');
  }

  /// Check if URL is valid HTTPS URL
  static bool isValidHttpsUrl(String url) {
    if (url.trim().isEmpty) return false;
    try {
      final uri = Uri.parse(url.trim());
      return uri.scheme == 'https' || uri.scheme == 'http';
    } catch (_) {
      return false;
    }
  }

  /// Show clean error message
  static void _showError(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.redAccent,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// Open Play Store URL (wrapper method for compatibility)
  static Future<bool> openPlayStoreUrl(String url, BuildContext context) {
    return launchPlayStoreUrl(url, context);
  }

  /// Open external URL (wrapper method for compatibility)
  static Future<bool> openExternalUrl(String url, BuildContext context) {
    return launchExternalUrl(url, context);
  }

  /// Validate URL format without launching
  static bool validateUrl(String url, String postType) {
    return url.trim().isNotEmpty;
  }

  /// Get user-friendly error message for URL validation failure
  static String getUrlErrorMessage(String postType) {
    return 'Please enter a valid link';
  }
}
