import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/boriif_colors.dart';
import '../../../services/url_launcher_service.dart';

/// Full-screen professional Privacy Policy page.
///
/// The content mirrors the public web version published at [publicPolicyUrl].
/// It keeps the Boriif Tech visual language (cyan accents on the dark surface)
/// with clear section hierarchy and a scrollable, readable layout.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  /// Application identity reused across the page.
  static const String appName = 'Boriif Tech';
  static const String developerName = 'Isak Kadi';
  static const String contactEmail = 'hisakkedi@gmail.com';
  static const String effectiveDate = 'December 2, 2026';

  /// Public, unauthenticated web copy of this policy (GitHub Pages).
  static const String publicPolicyUrl =
      'https://isak-k.github.io/boriif_tech/privacy-policy.html';

  @override
  Widget build(BuildContext context) {
    final colors = BoriifColors.of(context);
    final body = _bodyStyle(colors);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Privacy Policy'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top badge + effective date
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.cyan.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: AppColors.cyan.withValues(alpha: 0.35),
                      width: 1,
                    ),
                  ),
                  child: const Text(
                    'Boriif Tech • Legal & Privacy',
                    style: TextStyle(
                      color: AppColors.cyan,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  'Effective: $effectiveDate',
                  style: TextStyle(color: colors.textMuted, fontSize: 11),
                ),
              ],
            ),
            const SizedBox(height: 16),

            Text(
              'Privacy Policy for $appName',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 24,
                fontWeight: FontWeight.bold,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '$appName is a technology discovery application that helps you '
              'find recommended apps, articles, and software. This Privacy '
              'Policy explains what information is processed when you use the '
              'app, why it is processed, and the choices available to you.',
              style: body,
            ),
            const SizedBox(height: 16),

            // Prominent privacy commitment callout.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.cyan.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.cyan.withValues(alpha: 0.35)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.verified_user_outlined,
                      color: AppColors.cyan, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '$appName does not intentionally collect users\' personal '
                      'information for tracking, marketing, profiling, or '
                      'selling purposes. You can browse the main content of the '
                      'app without submitting any personal information.',
                      style: body.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            _buildDivider(colors),

            // 1. Introduction
            _section(colors, '1', 'Introduction', [
              _paragraph(
                colors,
                'This Privacy Policy applies to the $appName mobile '
                'application (the "App") developed by $developerName. It '
                'describes how the App handles information and the role of the '
                'third-party services the App relies on. This policy is '
                'effective as of $effectiveDate.',
              ),
              _paragraph(
                colors,
                'General users can explore the App\'s content freely. Creating '
                'an account is not required to browse, read, or use the main '
                'features of the App.',
                top: 10,
              ),
            ]),

            // 2. Our Privacy Commitment
            _section(colors, '2', 'Our Privacy Commitment', [
              _paragraph(
                colors,
                'We built $appName around a simple principle: your browsing '
                'should not come at the cost of your privacy.',
              ),
              _paragraph(
                colors,
                'We do not intentionally collect users\' personal information '
                'for tracking, marketing, profiling, or selling purposes. We do '
                'not sell, rent, or trade personal information.',
                top: 10,
              ),
              _paragraph(
                colors,
                'At the same time, we want to be fully transparent: some '
                'technical information is necessarily processed by the '
                'third-party services that power the App\'s functionality '
                '(such as delivering content, images, ads, and notifications). '
                'Those services are described in the sections below.',
                top: 10,
              ),
            ]),

            // 3. Information and Technical Data Processing
            _section(colors, '3', 'Information and Technical Data Processing', [
              _paragraph(
                colors,
                'The App processes only what is needed to operate and improve '
                'the service. This includes:',
              ),
              _bullets(colors, const [
                'Local preferences: your favorites, language, and theme choice '
                    'are stored on your own device so the App remembers them. '
                    'These stay on your device and are not used to identify you.',
                'Content engagement: when you open a post, the App increases an '
                    'aggregate view counter (and a like counter when you react) '
                    'stored in our cloud database. These counters are not linked '
                    'to your identity.',
                'Duplicate-view prevention: the App keeps a small local record '
                    'of the posts you have recently opened so that repeated taps '
                    'do not inflate counts.',
                'Administrator access: authorized administrators sign in through '
                    'Firebase Authentication to manage content. General users are '
                    'never asked to sign in or submit personal details.',
              ]),
            ]),

            // 4. Third-Party Services
            _section(colors, '4', 'Third-Party Services', [
              _paragraph(
                colors,
                'The App integrates trusted third-party providers. Each provider '
                'may process technical information necessary for it to deliver '
                'its service, in accordance with its own privacy policy:',
              ),
              _bullets(colors, const [
                'Firebase Authentication and Firestore (Google): used to '
                    'authenticate administrators and to store the App\'s content '
                    'and engagement counters in a cloud database.',
                'Firebase Cloud Messaging (Google): used to deliver push '
                    'notifications about new content. It may process a '
                    'device-specific notification token so messages can reach the '
                    'right device.',
                'Google AdMob: used to display advertisements in the App. AdMob '
                    'may process advertising-related information such as an '
                    'advertising identifier, as described in Google\'s policies.',
                'Cloudinary: used to host and deliver post images efficiently '
                    'through its image CDN.',
              ]),
              _paragraph(
                colors,
                'We encourage you to review the privacy policies of these '
                'providers to understand how they handle data.',
                top: 10,
              ),
            ]),

            // 5. Advertising and Advertising Identifiers
            _section(colors, '5', 'Advertising and Advertising Identifiers', [
              _paragraph(
                colors,
                'The App displays advertisements through Google AdMob to keep '
                'the service free. AdMob and its advertising partners may use '
                'advertising identifiers (such as the Android advertising ID) '
                'and technical information to serve and measure ads, subject to '
                'Google\'s own privacy policies.',
              ),
              _paragraph(
                colors,
                '$appName does not control, and does not receive, the personal '
                'information that AdMob or its partners may process for '
                'advertising. You can reset or limit your advertising identifier '
                'at any time through your device\'s settings.',
                top: 10,
              ),
            ]),

            // 6. Push Notifications
            _section(colors, '6', 'Push Notifications', [
              _paragraph(
                colors,
                'If you allow notifications, $appName uses Firebase Cloud '
                'Messaging to let you know when new content is published. To do '
                'this, the App registers a device-specific notification token '
                'with our notification infrastructure; this token is used only '
                'to deliver notifications and may be rotated by Firebase over '
                'time.',
              ),
              _paragraph(
                colors,
                'You remain in control of notifications. You can turn them off '
                'or manage them at any time through your device\'s notification '
                'settings.',
                top: 10,
              ),
            ]),

            // 7. Data Sharing and Selling
            _section(colors, '7', 'Data Sharing and Selling', [
              _paragraph(
                colors,
                'We do not sell, rent, or trade users\' personal information. '
                'We do not share personal information with third parties except '
                'the service providers described above, and only as necessary to '
                'operate the App, or where required by applicable law.',
              ),
              _paragraph(
                colors,
                'Third-party providers may independently process technical '
                'information necessary for the services they supply to function.',
                top: 10,
              ),
            ]),

            // 8. Data Security
            _section(colors, '8', 'Data Security', [
              _paragraph(
                colors,
                'We take reasonable measures to protect the information the App '
                'handles. Data sent to our cloud providers (such as Firebase and '
                'Cloudinary) is transmitted over secure HTTPS connections, and '
                'content management access is restricted to authenticated '
                'administrators.',
              ),
              _paragraph(
                colors,
                'Please note that no method of transmission or storage is '
                'completely secure. The App is designed to collect as little as '
                'possible, which reduces the data that could ever be at risk.',
                top: 10,
              ),
            ]),

            // 9. Children's Privacy
            _section(colors, '9', 'Children\'s Privacy', [
              _paragraph(
                colors,
                '$appName is intended for a general audience interested in '
                'technology. It is not directed to children under the age of 13, '
                'and we do not knowingly collect personal information from '
                'children. If you believe a child has provided personal '
                'information, please contact us so we can take appropriate '
                'action.',
              ),
            ]),

            // 10. External Websites and Links
            _section(colors, '10', 'External Websites and Links', [
              _paragraph(
                colors,
                'The App includes links to external websites, such as a '
                'developer\'s official site, a download page, or an app store '
                'listing. These websites are operated by third parties and have '
                'their own privacy policies.',
              ),
              _paragraph(
                colors,
                'We are not responsible for the content or privacy practices of '
                'external sites. We encourage you to review the privacy policy of '
                'any website you visit before providing information to it.',
                top: 10,
              ),
            ]),

            // 11. Changes to This Privacy Policy
            _section(colors, '11', 'Changes to This Privacy Policy', [
              _paragraph(
                colors,
                'We may update this Privacy Policy from time to time to reflect '
                'changes to the App or to legal requirements. When we do, we will '
                'update the effective date shown at the top of this page. We '
                'encourage you to review this policy periodically.',
              ),
            ]),

            // 12. Contact Information
            _section(colors, '12', 'Contact Information', [
              _paragraph(
                colors,
                'If you have questions, feedback, or concerns about this Privacy '
                'Policy or the App\'s data practices, please contact us:',
              ),
              const SizedBox(height: 10),
              _infoLine(colors, 'Application: ', appName),
              _infoLine(colors, 'Developer: ', developerName),
              _linkLine(
                colors,
                'Email: ',
                contactEmail,
                () => _openEmail(context, contactEmail),
              ),
              _linkLine(
                colors,
                'Read online: ',
                publicPolicyUrl,
                () => UrlLauncherService.launchExternalUrl(publicPolicyUrl, context),
              ),
              _paragraph(
                colors,
                'We appreciate your trust in $appName.',
                top: 12,
              ),
            ]),

            const SizedBox(height: 12),
            Center(
              child: Text(
                '© 2026 $appName. All rights reserved.',
                style: TextStyle(color: colors.textMuted, fontSize: 12),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- helpers

  TextStyle _bodyStyle(BoriifColors colors) => TextStyle(
        color: colors.textSecondary,
        fontSize: 14,
        height: 1.55,
      );

  Widget _section(
    BoriifColors colors,
    String number,
    String title,
    List<Widget> children,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.cyan.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.cyan, width: 1),
                ),
                child: Text(
                  number,
                  style: const TextStyle(
                    color: AppColors.cyan,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  Widget _paragraph(BoriifColors colors, String text, {double top = 0}) {
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Text(text, style: _bodyStyle(colors)),
    );
  }

  Widget _bullets(BoriifColors colors, List<String> items) {
    final body = _bodyStyle(colors);
    return Column(
      children: items
          .map(
            (text) => Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('•  ', style: body.copyWith(color: AppColors.cyan)),
                  Expanded(child: Text(text, style: body)),
                ],
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _infoLine(BoriifColors colors, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text.rich(
        TextSpan(
          style: _bodyStyle(colors),
          children: [
            TextSpan(
              text: label,
              style: TextStyle(
                color: colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(text: value),
          ],
        ),
      ),
    );
  }

  Widget _linkLine(
    BoriifColors colors,
    String label,
    String linkText,
    VoidCallback onTap,
  ) {
    final body = _bodyStyle(colors);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            label,
            style: body.copyWith(
              color: colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          GestureDetector(
            onTap: onTap,
            child: Text(
              linkText,
              style: body.copyWith(
                color: AppColors.cyan,
                decoration: TextDecoration.underline,
                decorationColor: AppColors.cyan,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDivider(BoriifColors colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Divider(color: colors.divider, thickness: 1),
    );
  }

  /// Opens the user's email app addressed to [email]. Best-effort: shows a
  /// message if no handler can be resolved.
  Future<void> _openEmail(BuildContext context, String email) async {
    final uri = Uri(scheme: 'mailto', path: email);
    try {
      final launched =
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && context.mounted) {
        _showInfo(context, email);
      }
    } catch (_) {
      if (context.mounted) _showInfo(context, email);
    }
  }

  void _showInfo(BuildContext context, String email) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Contact us at $email')),
    );
  }
}
