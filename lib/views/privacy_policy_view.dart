import 'package:flutter/material.dart';
import 'widgets/esc_back_scope.dart';
import '../data/privacy_policy_content.dart';
import '../theme/app_blur.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../theme/snap_symbols.dart';
import 'widgets/xmd_renderer.dart';

class PrivacyPolicyView extends StatelessWidget {
  const PrivacyPolicyView({super.key});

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
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: const XmdRenderer(
                        source: PrivacyPolicyContent.document,
                        padding: EdgeInsets.fromLTRB(20, 24, 20, 36),
                      ),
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    PrivacyPolicyContent.title,
                    style: AppTypography.heading(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: textPrimary,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Last updated: ${PrivacyPolicyContent.lastUpdated}',
                    style: AppTypography.body(
                      fontSize: 11,
                      color: sc.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
