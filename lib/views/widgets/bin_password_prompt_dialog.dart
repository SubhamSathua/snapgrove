import 'package:flutter/material.dart';
import '../../services/settings_service.dart';
import '../../theme/app_blur.dart';
import '../../theme/app_theme.dart';
import '../../theme/snap_symbols.dart';

/// Reusable PC Bin password prompt dialog used when opening Bin or toggling Bin Auth.
class PcBinPasswordPromptDialog extends StatefulWidget {
  final SettingsService settings;
  final String subtitle;

  const PcBinPasswordPromptDialog({
    super.key,
    required this.settings,
    this.subtitle = 'Enter your Bin password to access deleted screenshots.',
  });

  static Future<bool> show(
    BuildContext context, {
    required SettingsService settings,
    String subtitle = 'Enter your Bin password to access deleted screenshots.',
  }) async {
    return await showGeneralDialog<bool>(
          context: context,
          barrierDismissible: false,
          barrierLabel: 'BinPassword',
          barrierColor: Colors.black.withValues(
            alpha: Theme.of(context).brightness == Brightness.dark ? 0.45 : 0.25,
          ),
          transitionDuration: const Duration(milliseconds: 240),
          pageBuilder: (ctx, anim1, anim2) => PcBinPasswordPromptDialog(
            settings: settings,
            subtitle: subtitle,
          ),
          transitionBuilder: (ctx, anim1, anim2, child) {
            final curve = Curves.easeOutBack.transform(anim1.value);
            return Transform.scale(
              scale: 0.9 + 0.1 * curve,
              child: Opacity(opacity: anim1.value, child: child),
            );
          },
        ) ??
        false;
  }

  @override
  State<PcBinPasswordPromptDialog> createState() => _PcBinPasswordPromptDialogState();
}

class _PcBinPasswordPromptDialogState extends State<PcBinPasswordPromptDialog> {
  final TextEditingController _passwordController = TextEditingController();
  bool _obscureText = true;
  bool _hasError = false;
  bool _showHint = false;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  void _submit() {
    final entered = _passwordController.text;
    if (widget.settings.verifyBinPassword(entered)) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _hasError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.of(context).size.width;
    final hint = widget.settings.binPasswordHint;

    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Material(
            color: Colors.transparent,
            child: AppBlur(
              borderRadius: BorderRadius.circular(14),
              solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
              blurOpacity: 0.85,
              sigmaX: 20,
              sigmaY: 20,
              width: screenWidth * 0.92 > 380 ? 380 : screenWidth * 0.92,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 30,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(SnapSymbols.lock_rounded, size: 20, color: sc.accent),
                      const SizedBox(width: 10),
                      Text(
                        'Bin Authentication',
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    widget.subtitle,
                    style: TextStyle(
                      fontFamily: 'Playfair Display',
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: sc.muted,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Container(
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF111112) : const Color(0xFFF7F7F7),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _hasError
                            ? const Color(0xFFE53935)
                            : (isDark ? const Color(0x22FFFFFF) : const Color(0x18000000)),
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _passwordController,
                            autofocus: true,
                            obscureText: _obscureText,
                            onChanged: (_) {
                              if (_hasError) setState(() => _hasError = false);
                            },
                            onSubmitted: (_) => _submit(),
                            style: TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontSize: 14,
                              color: isDark ? Colors.white : Colors.black,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Enter password',
                              hintStyle: TextStyle(
                                fontFamily: 'JetBrains Mono',
                                fontSize: 13,
                                color: sc.muted.withValues(alpha: 0.5),
                              ),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                          ),
                        ),
                        IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          icon: Icon(
                            _obscureText ? SnapSymbols.visibility_off_outlined : SnapSymbols.visibility_outlined,
                            size: 18,
                            color: sc.muted,
                          ),
                          onPressed: () => setState(() => _obscureText = !_obscureText),
                        ),
                      ],
                    ),
                  ),
                  if (_hasError) ...[
                    const SizedBox(height: 6),
                    const Text(
                      'Incorrect password. Please try again.',
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 11,
                        color: Color(0xFFE53935),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                  if (hint != null && hint.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () => setState(() => _showHint = !_showHint),
                        child: Row(
                          children: [
                            Icon(
                              SnapSymbols.help_outline_rounded,
                              size: 14,
                              color: sc.muted.withValues(alpha: 0.8),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _showHint ? 'Hint: $hint' : 'Show Hint',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'JetBrains Mono',
                                  fontSize: 11,
                                  color: _showHint ? sc.accent : sc.muted.withValues(alpha: 0.8),
                                  fontWeight: _showHint ? FontWeight.w600 : FontWeight.normal,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isDark ? Colors.white : Colors.black,
                            side: BorderSide(color: sc.border),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: () => Navigator.of(context).pop(false),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: sc.accent,
                            foregroundColor: Colors.black,
                            elevation: 0,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: _submit,
                          child: const Text(
                            'Unlock',
                            style: TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
