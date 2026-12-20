import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../theme/app_blur.dart';
import '../../theme/app_springs.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_typography.dart';
import '../../theme/snap_symbols.dart';

/// Unified monochrome + rose delete confirmation dialog/sheet matching
/// `Scratchpad/src/snapgrove_delete_confirmation_ui_pc_mobile.html`.
///
/// For Gallery & Preview: returns `'cancel'`, `'bin'`, `'permanent'`, or `null`.
/// For Manage Folders: returns `'cancel'`, `'delete_images'`, `'delete_folder'`, or `null`.
class DeleteConfirmationSheet {
  static const Color _roseAccent = Color(0xFFFF1E6E);

  static Future<String?> show(
    BuildContext context, {
    required String title,
    required String message,
    required String binLabel,
    String? eyebrow,
    List<String> nonImageFiles = const [],
    String? primaryLabel,
    String? primaryValue,
    bool primaryEnabled = true,
    String? secondaryLabel,
    String? secondaryArmedLabel,
    String? secondaryValue,
    bool showSecondary = true,
    bool primaryDestructive = false,
  }) {
    final effectivePrimaryLabel =
        primaryLabel ?? (kIsWeb ? 'Permanently Delete' : binLabel);
    final effectivePrimaryValue =
        primaryValue ?? (kIsWeb ? 'permanent' : 'bin');
    final effectiveSecondaryLabel =
        secondaryLabel ?? (kIsWeb ? null : 'Permanently Delete');
    final effectiveSecondaryArmedLabel =
        secondaryArmedLabel ?? 'Tap again to permanently delete';
    final effectiveSecondaryValue = secondaryValue ?? 'permanent';

    return showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.65),
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (ctx, anim1, anim2) {
        return _DeleteConfirmationContent(
          eyebrow: eyebrow,
          title: title,
          message: message,
          nonImageFiles: nonImageFiles,
          primaryLabel: effectivePrimaryLabel,
          primaryValue: effectivePrimaryValue,
          primaryEnabled: primaryEnabled,
          secondaryLabel:
              showSecondary ? effectiveSecondaryLabel : null,
          secondaryArmedLabel: effectiveSecondaryArmedLabel,
          secondaryValue: effectiveSecondaryValue,
          primaryDestructive: primaryDestructive,
        );
      },
      transitionBuilder: (ctx, anim1, anim2, child) {
        final width = MediaQuery.sizeOf(ctx).width;
        final isMobile =
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ||
                width < 600;
        if (!isMobile) {
          return AppSprings.dialogTransitionBuilder(ctx, anim1, anim2, child);
        }
        final curved =
            CurvedAnimation(parent: anim1, curve: AppSprings.spatialDefaultCurve);
        return FadeTransition(
          opacity: CurvedAnimation(parent: anim1, curve: AppSprings.effectsCurve),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.14),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}

class _DeleteConfirmationContent extends StatefulWidget {
  final String? eyebrow;
  final String title;
  final String message;
  final List<String> nonImageFiles;
  final String primaryLabel;
  final String primaryValue;
  final bool primaryEnabled;
  final String? secondaryLabel;
  final String secondaryArmedLabel;
  final String secondaryValue;
  final bool primaryDestructive;

  const _DeleteConfirmationContent({
    this.eyebrow,
    required this.title,
    required this.message,
    required this.nonImageFiles,
    required this.primaryLabel,
    required this.primaryValue,
    required this.primaryEnabled,
    this.secondaryLabel,
    required this.secondaryArmedLabel,
    required this.secondaryValue,
    this.primaryDestructive = false,
  });

  @override
  State<_DeleteConfirmationContent> createState() =>
      _DeleteConfirmationContentState();
}

class _DeleteConfirmationContentState
    extends State<_DeleteConfirmationContent> {
  bool _isExpanded = false;
  bool _isArmed = false;

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.sizeOf(context).width;
    final isMobile =
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ||
            width < 600;

    final surfaceColor = isDark ? const Color(0xFF0A0A0A) : Colors.white;
    final borderColor =
        isDark ? const Color(0xFF222222) : const Color(0xFFE4E4E7);
    final hairlineColor =
        isDark ? const Color(0xFF1E1E22) : const Color(0xFFE4E4E7);
    final rowHairlineColor =
        isDark ? const Color(0xFF161616) : const Color(0xFFF4F4F5);
    final headlineColor = isDark ? const Color(0xFFF5F5F7) : Colors.black;
    final subtitleColor = isDark ? const Color(0xFF8E8E93) : sc.muted;

    final nonCount = widget.nonImageFiles.length;
    final needsCollapse = nonCount > 4;
    final visibleFiles = (needsCollapse && !_isExpanded)
        ? widget.nonImageFiles.take(3).toList()
        : widget.nonImageFiles;

    final cardRadius = isMobile
        ? const BorderRadius.vertical(top: Radius.circular(18))
        : BorderRadius.circular(14);

    Widget body = AppBlur(
      borderRadius: cardRadius,
      solidColor: surfaceColor,
      blurOpacity: 0.72,
      sigmaX: 20,
      sigmaY: 20,
      decoration: BoxDecoration(
        borderRadius: cardRadius,
        border: isMobile
            ? Border(top: BorderSide(color: borderColor))
            : Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.38),
            blurRadius: 30,
            offset: Offset(0, isMobile ? -4 : 12),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          isMobile ? 20 : 28,
          isMobile ? 14 : 26,
          isMobile ? 20 : 28,
          (isMobile ? 18 : 24) +
              (isMobile ? MediaQuery.paddingOf(context).bottom : 0),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isMobile) ...[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF2A2A2A)
                          : const Color(0xFFD4D4D8),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ],
              if (widget.eyebrow != null && widget.eyebrow!.isNotEmpty) ...[
                Text(
                  widget.eyebrow!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'JetBrains Mono',
                    fontSize: 11,
                    color: widget.primaryDestructive ||
                            widget.eyebrow!.toUpperCase() == 'PERMANENT ACTION'
                        ? sc.deleteRed
                        : (isDark ? const Color(0xFF71717A) : sc.muted),
                  ),
                ),
                const SizedBox(height: 6),
              ],
              Text(
                widget.title,
                style: TextStyle(
                  fontFamily: 'Playfair Display',
                  fontSize: isMobile ? 22 : 24,
                  fontWeight: FontWeight.w700,
                  height: 1.18,
                  color: headlineColor,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.message,
                style: AppTypography.body(
                  fontSize: 13,
                  height: 1.45,
                  color: subtitleColor,
                ),
              ),
              if (nonCount > 0) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    border: Border.symmetric(
                      horizontal: BorderSide(color: hairlineColor),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            SnapSymbols.warning,
                            size: 16,
                            color: Color(0xFFF59E0B),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '$nonCount non-image file${nonCount == 1 ? '' : 's'} kept safe',
                              style: TextStyle(
                                fontFamily: 'Playfair Display',
                                fontFamilyFallback: const [
                                  'Playfair Display',
                                  'Georgia',
                                  'serif',
                                ],
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? const Color(0xFFF5F5F7)
                                    : Colors.black,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 165),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final filePath in visibleFiles)
                                _NonImageRow(
                                  filePath: filePath,
                                  hairlineColor: rowHairlineColor,
                                  isDark: isDark,
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (needsCollapse) ...[
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: InkWell(
                            onTap: () =>
                                setState(() => _isExpanded = !_isExpanded),
                            borderRadius: BorderRadius.circular(6),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 4, vertical: 3),
                              child: Text(
                                _isExpanded
                                    ? 'Show less'
                                    : '+ ${nonCount - 3} more',
                                style: TextStyle(
                                  fontFamily: 'JetBrains Mono',
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: subtitleColor,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              SizedBox(height: isMobile ? 18 : 22),
              // Row 1: Cancel + Primary Rose Action
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: isDark
                            ? const Color(0xFF0A0A0B)
                            : const Color(0xFFF4F4F5),
                        foregroundColor: isDark ? Colors.white : Colors.black,
                        side: BorderSide(
                          color: isDark
                              ? const Color(0xFF2A2A2A)
                              : const Color(0xFFD4D4D8),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(isMobile ? 8 : 10),
                        ),
                        padding: isMobile
                            ? const EdgeInsets.symmetric(vertical: 12)
                            : const EdgeInsets.symmetric(
                                vertical: 14,
                                horizontal: 16,
                              ),
                      ),
                      onPressed: () {
                        setState(() => _isArmed = false);
                        Navigator.of(context).pop('cancel');
                      },
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontWeight: FontWeight.w500,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: isMobile ? 10 : 12),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: widget.primaryDestructive
                            ? sc.deleteRed
                            : DeleteConfirmationSheet._roseAccent,
                        foregroundColor: widget.primaryDestructive
                            ? Colors.white
                            : Colors.black,
                        disabledBackgroundColor: (widget.primaryDestructive
                                ? sc.deleteRed
                                : DeleteConfirmationSheet._roseAccent)
                            .withValues(alpha: 0.25),
                        disabledForegroundColor: (widget.primaryDestructive
                                ? Colors.white
                                : Colors.black)
                            .withValues(alpha: 0.45),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(isMobile ? 8 : 10),
                        ),
                        padding: isMobile
                            ? const EdgeInsets.symmetric(vertical: 12)
                            : const EdgeInsets.symmetric(
                                vertical: 14,
                                horizontal: 16,
                              ),
                      ),
                      onPressed: widget.primaryEnabled
                          ? () => Navigator.of(context).pop(widget.primaryValue)
                          : null,
                      child: Text(
                        widget.primaryLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (widget.secondaryLabel != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.only(top: 10),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: hairlineColor)),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _isArmed
                            ? sc.deleteRed.withValues(
                                alpha: isDark ? 0.10 : 0.08,
                              )
                            : Colors.transparent,
                        foregroundColor: _isArmed
                            ? sc.deleteRed
                            : (isDark
                                ? const Color(0xFF71717A)
                                : sc.muted),
                        side: BorderSide(
                          color: _isArmed
                              ? sc.deleteRed
                              : Colors.transparent,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(isMobile ? 8 : 10),
                        ),
                        padding: EdgeInsets.symmetric(vertical: isMobile ? 10 : 13),
                      ),
                      onPressed: () {
                        if (!_isArmed) {
                          setState(() => _isArmed = true);
                          return;
                        }
                        Navigator.of(context).pop(widget.secondaryValue);
                      },
                      child: Text(
                        _isArmed
                            ? widget.secondaryArmedLabel
                            : widget.secondaryLabel!,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (isMobile) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Material(color: Colors.transparent, child: body),
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Material(color: Colors.transparent, child: body),
        ),
      ),
    );
  }
}

class _NonImageRow extends StatelessWidget {
  final String filePath;
  final Color hairlineColor;
  final bool isDark;

  const _NonImageRow({
    required this.filePath,
    required this.hairlineColor,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final clean = filePath.replaceAll(r'\', '/');
    final fileName = clean.split('/').last;
    final dotIdx = fileName.lastIndexOf('.');
    final ext = (dotIdx > 0 && dotIdx < fileName.length - 1)
        ? fileName.substring(dotIdx + 1).toUpperCase()
        : 'FILE';

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 0, 6),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: hairlineColor)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              clean,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 11.5,
                color: isDark ? const Color(0xFFD4D4D8) : Colors.black87,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            ext,
            style: TextStyle(
              fontFamily: 'JetBrains Mono',
              fontSize: 10.5,
              color: isDark ? const Color(0xFF666666) : Colors.black45,
            ),
          ),
        ],
      ),
    );
  }
}
