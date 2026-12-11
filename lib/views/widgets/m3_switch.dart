import 'dart:ui' show lerpDouble;
import 'package:flutter/material.dart';
import '../../theme/app_springs.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_typography.dart';
import '../../theme/snap_symbols.dart';

/// Material 3 Expressive spring-animated Switch.
///
/// Features spring-driven thumb translation, expressive pill stretch on press
/// and mid-transition, and an active checkmark inside the thumb.
/// Scaled down by default ([scale] = 0.88) to fit Snapgrove's compact UI.
class M3Switch extends StatefulWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;
  final double scale;

  const M3Switch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.scale = 0.88,
  });

  @override
  State<M3Switch> createState() => _M3SwitchState();
}

class _M3SwitchState extends State<M3Switch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _pressed = false;

  static const double _trackWidth = 48.0;
  static const double _trackHeight = 28.0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
      value: widget.value ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant M3Switch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      if (widget.value) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleTap() {
    if (widget.onChanged == null) return;
    widget.onChanged!(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    final activeColor = widget.activeColor ?? sc.accent;
    final enabled = widget.onChanged != null;

    final inactiveTrack =
        isDark ? const Color(0xFF161619) : const Color(0xFFE7E0EC);
    final inactiveOutline =
        isDark ? const Color(0xFF5A5A62) : const Color(0xFF79747E);
    final inactiveThumb =
        isDark ? const Color(0xFF8E8E93) : const Color(0xFF79747E);

    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? _handleTap : null,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          child: Transform.scale(
            scale: widget.scale,
            child: Opacity(
              opacity: enabled ? 1.0 : 0.45,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final raw = _controller.value;
                  final posT = AppSprings.spatialDefaultBouncyCurve
                      .transform(raw);
                  final colorT = AppSprings.effectsCurve.transform(raw);

                  // Expressive mid-flight / press thumb stretch.
                  final flightStretch = (1.0 - (2.0 * raw - 1.0).abs()) * 4.5;
                  final pressStretch = _pressed ? 3.5 : 0.0;

                  final baseThumbSize = lerpDouble(14.0, 20.0, colorT)!;
                  final thumbHeight =
                      _pressed ? baseThumbSize + 2.0 : baseThumbSize;
                  final thumbWidth =
                      baseThumbSize + flightStretch + pressStretch;

                  final trackColor =
                      Color.lerp(inactiveTrack, activeColor, colorT)!;
                  final outlineColor =
                      Color.lerp(inactiveOutline, activeColor, colorT)!;
                  final outlineWidth = lerpDouble(1.5, 0.0, colorT)!;
                  final thumbColor =
                      Color.lerp(inactiveThumb, Colors.white, colorT)!;

                  // OFF: 14px thumb centered at left=7.0 (7px from left/top/bottom).
                  // ON:  20px thumb centered at left=24.0 (4px from right/top/bottom).
                  const startLeft = 7.0;
                  final endLeft = _trackWidth - 4.0 - thumbWidth;
                  final thumbLeft =
                      lerpDouble(startLeft, endLeft, posT)!
                          .clamp(startLeft - 1.5, endLeft + 1.5);
                  final thumbTop = (_trackHeight - thumbHeight) / 2;

                  return Container(
                    width: _trackWidth,
                    height: _trackHeight,
                    decoration: BoxDecoration(
                      color: trackColor,
                      borderRadius: BorderRadius.circular(_trackHeight / 2),
                    ),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        if (outlineWidth > 0.05)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius:
                                      BorderRadius.circular(_trackHeight / 2),
                                  border: Border.all(
                                    color: outlineColor,
                                    width: outlineWidth,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          left: thumbLeft,
                          top: thumbTop,
                          child: Container(
                            width: thumbWidth,
                            height: thumbHeight,
                            decoration: BoxDecoration(
                              color: thumbColor,
                              borderRadius:
                                  BorderRadius.circular(thumbHeight / 2),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: isDark ? 0.35 : 0.14,
                                  ),
                                  blurRadius: 3,
                                  offset: const Offset(0, 1),
                                ),
                              ],
                            ),
                            child: colorT > 0.35
                                ? Center(
                                    child: Transform.scale(
                                      scale: ((colorT - 0.35) / 0.65)
                                          .clamp(0.0, 1.0),
                                      child: Icon(
                                        SnapSymbols.check,
                                        size: 12,
                                        color: activeColor,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Helper to read [AppTypography] without importing it separately when
/// customizing switch-adjacent labels.
typedef SwitchLabelTypography = AppTypography;
