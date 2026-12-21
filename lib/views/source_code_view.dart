import 'package:flutter/material.dart';
import 'widgets/esc_back_scope.dart';
import '../core/app_constants.dart';
import '../core/url_utils.dart';
import '../data/source_code_content.dart';
import '../theme/app_blur.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../theme/snap_symbols.dart';
import 'widgets/xmd_renderer.dart';

class SourceCodeView extends StatelessWidget {
  const SourceCodeView({super.key});

  Future<void> _openRepo(BuildContext context) async {
    final opened = await openExternalUrl(AppConstants.repoUrl);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not open ${AppConstants.repoUrl}',
            style: AppTypography.body(fontSize: 12),
          ),
        ),
      );
    }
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
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const XmdRenderer(
                            source: SourceCodeContent.document,
                            padding: EdgeInsets.fromLTRB(20, 24, 20, 12),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 36),
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: sc.accent,
                                foregroundColor:
                                    sc.accent.computeLuminance() > 0.4
                                        ? Colors.black
                                        : Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 22,
                                  vertical: 15,
                                ),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(
                                SnapSymbols.open_in_new,
                                size: 18,
                              ),
                              label: Text(
                                'Open Repository',
                                style: AppTypography.button(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: () => _openRepo(context),
                            ),
                          ),
                        ],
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
                    SourceCodeContent.title,
                    style: AppTypography.heading(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: textPrimary,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'SubhamSathua/snapgrove',
                    style: AppTypography.mono(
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
