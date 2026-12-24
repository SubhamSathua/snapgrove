import 'package:flutter/material.dart';

import '../core/app_constants.dart';
import '../core/app_log.dart';
import '../core/url_utils.dart';
import '../theme/app_blur.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../theme/snap_symbols.dart';
import 'debug/logs_debug_view.dart';
import 'widgets/esc_back_scope.dart';

/// End-user Feedback screen: opens the logs viewer and the browser feedback form.
class FeedbackView extends StatelessWidget {
  const FeedbackView({super.key});

  Future<void> _openFeedback(BuildContext context) async {
    final opened = await openExternalUrl(AppConstants.feedbackUrl);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Could not open feedback page',
              style: AppTypography.body(fontSize: 12),
            ),
            behavior: SnackBarBehavior.floating,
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
                    child: Column(
                      children: [
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                            physics: const BouncingScrollPhysics(),
                            children: [
                              _buildIntroCard(sc, isDark),
                              const SizedBox(height: 16),
                              _buildPrivacyNote(sc),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          child: _buildSendFeedbackButton(context, sc),
                        ),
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
    final narrow = MediaQuery.sizeOf(context).width < 400;
    return AppBlur(
      sigmaX: 12,
      sigmaY: 12,
      solidColor: isDark ? const Color(0xFF000000) : Colors.white,
      borderRadius: BorderRadius.zero,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: narrow ? 12 : 16, vertical: 12),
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
                'Feedback',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.heading(
                  fontSize: narrow ? 17 : 21,
                  fontWeight: FontWeight.w700,
                  color: textPrimary,
                  height: 1.1,
                ),
              ),
            ),
            const SizedBox(width: 10),
            _buildOpenLogsButton(context, sc, isDark, narrow),
          ],
        ),
      ),
    );
  }

  Widget _buildOpenLogsButton(
    BuildContext context,
    SnapgroveColors sc,
    bool isDark,
    bool narrow,
  ) {
    // Folder accent yellow (same as the app's New Folder / ROOT accents).
    const yellow = Color(0xFFF59E0B);
    const onYellow = Color(0xFF0A0A0B);

    return ValueListenableBuilder<int>(
      valueListenable: AppLog.instance.version,
      builder: (context, _, _) {
        final count = AppLog.instance.entries
            .where((entry) => entry.userRelevant)
            .length;

        return Material(
          color: yellow,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const LogsDebugView(userRelevantOnly: true),
                ),
              );
            },
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: narrow ? 10 : 12,
                vertical: 8,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(SnapSymbols.code, size: 15, color: onYellow),
                  const SizedBox(width: 7),
                  Text(
                    'Open Logs',
                    style: AppTypography.mono(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: onYellow,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$count',
                      style: AppTypography.mono(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: onYellow,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildIntroCard(SnapgroveColors sc, bool isDark) {
    final textPrimary = isDark ? Colors.white : Colors.black;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: sc.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: sc.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: sc.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              SnapSymbols.bug_report_outlined,
              color: sc.accent,
              size: 22,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Help us improve Snapgrove',
                  style: AppTypography.body(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  'Check recent activity logs for context, then share bug reports or feature ideas through the feedback form.',
                  style: AppTypography.body(
                    fontSize: 12.5,
                    color: sc.muted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrivacyNote(SnapgroveColors sc) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            SnapSymbols.lock,
            size: 15,
            color: sc.dim,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Logs stay on this device and only last for the current app session. They are never uploaded automatically.',
              style: AppTypography.body(
                fontSize: 11.5,
                color: sc.dim,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSendFeedbackButton(BuildContext context, SnapgroveColors sc) {
    final foreground = sc.accent.computeLuminance() > 0.4
        ? Colors.black
        : Colors.white;
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: sc.accent,
          foregroundColor: foreground,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        icon: const Icon(SnapSymbols.open_in_new, size: 19),
        label: Text(
          'Write a Feedback',
          style: AppTypography.button(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        onPressed: () => _openFeedback(context),
      ),
    );
  }
}
