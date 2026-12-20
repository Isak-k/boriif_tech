import 'package:flutter_test/flutter_test.dart';
import 'package:app_discovery/services/url_launcher_service.dart';

/// Unit tests for the pure URL helpers that decide how the "Get it now" and
/// "Visit Website" actions are handled. These do not launch anything, so they
/// are safe to run in CI without a device.
void main() {
  group('UrlLauncherService.isPlayStoreLink', () {
    test('accepts a Play Store https link', () {
      expect(
        UrlLauncherService.isPlayStoreLink(
          'https://play.google.com/store/apps/details?id=com.acme.app',
        ),
        isTrue,
      );
    });

    test('accepts a market:// link', () {
      expect(
        UrlLauncherService.isPlayStoreLink('market://details?id=com.acme.app'),
        isTrue,
      );
    });

    test('accepts a bare reverse-domain package name', () {
      expect(UrlLauncherService.isPlayStoreLink('com.acme.app'), isTrue);
    });

    test('rejects a scheme-less website domain', () {
      // Regression: a bare website link must open in the browser, not the store.
      expect(UrlLauncherService.isPlayStoreLink('example.com'), isFalse);
      expect(UrlLauncherService.isPlayStoreLink('www.example.com'), isFalse);
    });

    test('rejects an https website link', () {
      expect(
        UrlLauncherService.isPlayStoreLink('https://www.example.com'),
        isFalse,
      );
    });

    test('rejects an Apple App Store link', () {
      expect(
        UrlLauncherService.isPlayStoreLink(
          'https://apps.apple.com/us/app/acme/id123456789',
        ),
        isFalse,
      );
    });

    test('rejects an official download page', () {
      expect(
        UrlLauncherService.isPlayStoreLink('https://www.acme.com/download'),
        isFalse,
      );
    });

    test('rejects a GitHub releases page', () {
      expect(
        UrlLauncherService.isPlayStoreLink(
          'https://github.com/acme/app/releases',
        ),
        isFalse,
      );
    });

    test('rejects empty and whitespace input', () {
      expect(UrlLauncherService.isPlayStoreLink(''), isFalse);
      expect(UrlLauncherService.isPlayStoreLink('   '), isFalse);
    });
  });

  group('UrlLauncherService.isValidHttpsUrl', () {
    test('accepts http and https URLs', () {
      expect(UrlLauncherService.isValidHttpsUrl('https://example.com'), isTrue);
      expect(UrlLauncherService.isValidHttpsUrl('http://example.com'), isTrue);
    });

    test('rejects empty, plain text and non-http schemes', () {
      expect(UrlLauncherService.isValidHttpsUrl(''), isFalse);
      expect(UrlLauncherService.isValidHttpsUrl('example'), isFalse);
      expect(UrlLauncherService.isValidHttpsUrl('ftp://example.com'), isFalse);
    });
  });

  group('UrlLauncherService.isValidPlayStoreUrl', () {
    test('accepts Play Store links and package names', () {
      expect(
        UrlLauncherService.isValidPlayStoreUrl(
          'https://play.google.com/store/apps/details?id=com.acme.app',
        ),
        isTrue,
      );
      expect(UrlLauncherService.isValidPlayStoreUrl('com.acme.app'), isTrue);
    });

    test('rejects an Apple App Store link', () {
      expect(
        UrlLauncherService.isValidPlayStoreUrl(
          'https://apps.apple.com/us/app/acme/id123456789',
        ),
        isFalse,
      );
    });
  });

  group('"Get it now" vs "Visit Website" routing', () {
    // These mirror the two buttons in post_details_screen.dart:
    //   - "Get it now"   uses post.playStoreUrl -> store when isPlayStoreLink.
    //   - "Visit Website" uses post.externalUrl -> always external browser.
    // The two buttons must therefore route to DIFFERENT destinations.

    test('Play Store download link -> store, website link -> browser', () {
      const downloadUrl = 'https://play.google.com/store/apps/details?id=com.acme.app';
      const websiteUrl = 'https://www.acme.com';

      // Two distinct URLs are used by the two independent buttons.
      expect(downloadUrl, isNot(equals(websiteUrl)));

      // The download button routes to the Play Store...
      expect(UrlLauncherService.isPlayStoreLink(downloadUrl), isTrue);
      // ...while the website button never does (external browser).
      expect(UrlLauncherService.isPlayStoreLink(websiteUrl), isFalse);
    });

    test('non-Play-Store download link -> browser (not the store)', () {
      const appStoreUrl = 'https://apps.apple.com/us/app/acme/id123456789';
      const downloadPage = 'https://www.acme.com/download';
      const githubUrl = 'https://github.com/acme/app/releases';

      expect(UrlLauncherService.isPlayStoreLink(appStoreUrl), isFalse);
      expect(UrlLauncherService.isPlayStoreLink(downloadPage), isFalse);
      expect(UrlLauncherService.isPlayStoreLink(githubUrl), isFalse);
    });

    test('regression: scheme-less website never opens the Play Store', () {
      // The exact reported bug: a website link (no scheme) opened the store.
      for (final website in const ['example.com', 'www.example.com', 'acme.io']) {
        expect(
          UrlLauncherService.isPlayStoreLink(website),
          isFalse,
          reason: '$website must open in the external browser, not the store',
        );
      }
    });
  });
}
