import 'package:flutter/material.dart';
import 'widgets/esc_back_scope.dart';
import '../core/app_constants.dart';
import '../core/url_utils.dart';
import '../theme/app_blur.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../theme/snap_symbols.dart';
import 'licenses_view.dart';
import 'feedback_view.dart';
import 'privacy_policy_view.dart';
import 'source_code_view.dart';

class AboutView extends StatelessWidget {
  const AboutView({super.key});

  Future<void> _launchUrl(String url) async {
    await openExternalUrl(url);
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.of(context).size.width;
    final contentMax =
        width >= 900 ? 760.0 : (width >= 600 ? 640.0 : double.infinity);

    return EscBackScope(
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          child: Column(
            children: [
              _buildTopBar(context, sc, isDark),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: contentMax),
                    child: ListView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 20,
                      ),
                      physics: const BouncingScrollPhysics(),
                      children: [
                        _buildHeroBlock(sc, isDark),
                        const SizedBox(height: 24),
                        _buildSectionTitle('Core Highlights', isDark),
                        const SizedBox(height: 10),
                        _buildHighlightsCard(sc, isDark),
                        const SizedBox(height: 24),
                        _buildSectionTitle('Documents & Code', isDark),
                        const SizedBox(height: 10),
                        _buildDocumentsCard(context, sc, isDark),
                        const SizedBox(height: 20),
                        _buildFooterCreditCard(sc, isDark),
                        const SizedBox(height: 28),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    SnapgroveColors sc,
    bool isDark,
  ) {
    final textPrimary = isDark ? Colors.white : Colors.black;
    return AppBlur(
      sigmaX: 12,
      sigmaY: 12,
      solidColor: isDark ? const Color(0xFF000000) : Colors.white,
      borderRadius: BorderRadius.zero,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: AppBlur.getBackgroundColor(
            (isDark ? const Color(0xFF000000) : Colors.white)
                .withValues(alpha: 0.85),
          ),
          border: Border(bottom: BorderSide(color: sc.hairline)),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: sc.iconBg,
                shape: BoxShape.circle,
                border: Border.all(color: sc.iconBorder),
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.of(context).pop(),
                  splashColor: sc.rippleColor,
                  child: Center(
                    child: Icon(
                      SnapSymbols.arrow_back_ios_new,
                      size: 16,
                      color: isDark ? const Color(0xFFD4D4D8) : textPrimary,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'About Snapgrove',
                style: AppTypography.heading(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  color: textPrimary,
                  height: 1.1,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: sc.surfaceElevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: sc.border),
              ),
              child: Text(
                AppConstants.appVersionName,
                style: AppTypography.mono(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: sc.accent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroBlock(SnapgroveColors sc, bool isDark) {
    final textPrimary = isDark ? Colors.white : Colors.black;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      decoration: BoxDecoration(
        color: sc.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: sc.border),
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(
              color: Colors.transparent,
            ),
            child: Image.asset(
              'assets/logo/logo.png',
              fit: BoxFit.contain,
              // Degrade gracefully if the asset bundle is briefly incomplete
              // (e.g. during a hot-reload asset re-sync).
              errorBuilder: (context, error, stackTrace) => const SizedBox(
                width: 64,
                height: 64,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            AppConstants.appName,
            style: AppTypography.heading(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              color: textPrimary,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: Text(
              AppConstants.appTagline,
              textAlign: TextAlign.center,
              style: AppTypography.body(
                fontSize: 13,
                color: sc.muted,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildMetaPill(AppConstants.appVersionName, sc, isDark),
              _buildMetaPill('Open Source', sc, isDark),
              _buildMetaPill(AppConstants.licenseType, sc, isDark),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetaPill(String label, SnapgroveColors sc, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: sc.surfaceMuted,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: sc.border),
      ),
      child: Text(
        label,
        style: AppTypography.mono(
          fontSize: 10,
          color: isDark ? const Color(0xFFA1A1AA) : sc.muted,
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Text(
        title,
        style: AppTypography.heading(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: isDark ? Colors.white : Colors.black,
        ),
      ),
    );
  }

  Widget _buildHighlightsCard(SnapgroveColors sc, bool isDark) {
    final textPrimary = isDark ? Colors.white : Colors.black;
    final features = AppConstants.keyFeatures;

    return Container(
      decoration: BoxDecoration(
        color: sc.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: sc.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < features.length; i++) ...[
            if (i > 0) Container(height: 1, color: sc.hairline),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      features[i].icon,
                      size: 18,
                      color: sc.accent,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          features[i].title,
                          style: AppTypography.body(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          features[i].description,
                          style: AppTypography.body(
                            fontSize: 12,
                            color: sc.muted,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDocumentsCard(
    BuildContext context,
    SnapgroveColors sc,
    bool isDark,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: sc.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: sc.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _buildDocRow(
            icon: SnapSymbols.shield_outlined,
            title: 'Privacy Policy',
            subtitle: '100% offline & local data handling details',
            sc: sc,
            isDark: isDark,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PrivacyPolicyView()),
            ),
          ),
          Container(height: 1, color: sc.hairline),
          _buildDocRow(
            icon: SnapSymbols.description,
            title: 'Open Source Licenses',
            subtitle: 'Third-party libraries & license attributions',
            sc: sc,
            isDark: isDark,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const LicensesView()),
            ),
          ),
          Container(height: 1, color: sc.hairline),
          _buildDocRow(
            icon: SnapSymbols.code,
            title: 'Source Code',
            subtitle: 'Repository overview, version, and GitHub link',
            sc: sc,
            isDark: isDark,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SourceCodeView()),
            ),
          ),
          Container(height: 1, color: sc.hairline),
          _buildDocRow(
            icon: SnapSymbols.open_in_new,
            title: 'Send Feedback',
            subtitle: 'Open logs and share bug reports or feature ideas',
            sc: sc,
            isDark: isDark,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const FeedbackView()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDocRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required SnapgroveColors sc,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final textPrimary = isDark ? Colors.white : Colors.black;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        hoverColor: sc.surfaceMuted,
        splashColor: sc.rippleColor,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(icon, size: 18, color: sc.muted),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTypography.body(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: AppTypography.body(
                        fontSize: 12,
                        color: sc.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                SnapSymbols.chevron_right_rounded,
                size: 18,
                color: sc.dim,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFooterCreditCard(SnapgroveColors sc, bool isDark) {
    final textPrimary = isDark ? Colors.white : Colors.black;
    return Material(
      color: sc.surfaceElevated,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _launchUrl(AppConstants.authorGithub),
        hoverColor: sc.surfaceMuted,
        splashColor: sc.rippleColor,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: sc.border),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: sc.surfaceMuted,
                  shape: BoxShape.circle,
                  border: Border.all(color: sc.border),
                ),
                child: Center(
                  child: Text(
                    'SS',
                    style: AppTypography.body(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: sc.accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Created by ${AppConstants.authorName}',
                      style: AppTypography.body(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Crafted with focus on speed, aesthetics, and privacy.',
                      style: AppTypography.body(
                        fontSize: 12,
                        color: sc.muted,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                SnapSymbols.open_in_new_rounded,
                size: 16,
                color: sc.dim,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
