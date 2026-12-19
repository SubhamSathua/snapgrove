import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../../core/locator.dart';
import '../../services/settings_service.dart';
import '../../theme/app_blur.dart';
import '../../theme/app_theme.dart';
import '../../theme/snap_symbols.dart';

void _triggerScrollHaptic() {
  if (kIsWeb) return;
  if (locator.isRegistered<SettingsService>() &&
      !locator<SettingsService>().vibrationEnabled) {
    return;
  }
  HapticFeedback.selectionClick().catchError((_) {});
}

/// Standalone Android fast-drag scrollbar overlay listening directly to
/// [controller] so scrolling/dragging causes zero parent `setState` rebuilds.
class AndroidFastDragScrollbar extends StatefulWidget {
  final ScrollController controller;
  final double topPadding;
  final double bottomPadding;

  const AndroidFastDragScrollbar({
    super.key,
    required this.controller,
    this.topPadding = 0,
    this.bottomPadding = 0,
  });

  @override
  State<AndroidFastDragScrollbar> createState() =>
      _AndroidFastDragScrollbarState();
}

class _AndroidFastDragScrollbarState extends State<AndroidFastDragScrollbar> {
  static const double _minThumbHeight = 44.0;
  static const double _maxThumbHeight = 84.0;

  bool _isVisible = false;
  bool _isDragging = false;
  double _fraction = 0.0;
  double _thumbHeight = 52.0;
  int _dragBound = 0; // -1 = top, 1 = bottom, 0 = middle
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScrollChanged);
  }

  @override
  void didUpdateWidget(covariant AndroidFastDragScrollbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScrollChanged);
      widget.controller.addListener(_onScrollChanged);
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    widget.controller.removeListener(_onScrollChanged);
    super.dispose();
  }

  void _onScrollChanged() {
    if (!widget.controller.hasClients) return;
    final pos = widget.controller.position;
    final maxExtent = pos.maxScrollExtent;
    if (maxExtent <= 0) {
      if (_isVisible && mounted) setState(() => _isVisible = false);
      return;
    }

    final viewport = pos.viewportDimension;
    final nextFraction = (pos.pixels / maxExtent).clamp(0.0, 1.0);
    final nextThumbHeight = ((viewport / (viewport + maxExtent)) * viewport)
        .clamp(_minThumbHeight, _maxThumbHeight);

    if (mounted) {
      setState(() {
        _fraction = nextFraction;
        _thumbHeight = nextThumbHeight;
        _isVisible = true;
      });
    }

    if (!_isDragging) {
      _scheduleHide();
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted && !_isDragging) {
        setState(() => _isVisible = false);
      }
    });
  }

  void _jumpFromLocalY(
    double localY,
    double trackHeight, {
    bool isDragStart = false,
  }) {
    if (!widget.controller.hasClients) return;
    final pos = widget.controller.position;
    final maxExtent = pos.maxScrollExtent;
    if (maxExtent <= 0) return;

    final usableTrack = (trackHeight - _thumbHeight).clamp(1.0, double.infinity);
    final nextFraction =
        ((localY - (_thumbHeight / 2)) / usableTrack).clamp(0.0, 1.0);
    final nextBound = nextFraction <= 0.0 ? -1 : (nextFraction >= 1.0 ? 1 : 0);
    if (!isDragStart && nextBound != 0 && nextBound != _dragBound) {
      _triggerScrollHaptic();
    }
    _dragBound = nextBound;
    widget.controller.jumpTo(nextFraction * maxExtent);
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const SizedBox.shrink();
    }

    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Positioned(
      top: widget.topPadding + 8,
      bottom: widget.bottomPadding + 8,
      right: 2,
      width: 28,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final trackHeight = constraints.maxHeight;
          if (trackHeight <= _minThumbHeight) return const SizedBox.shrink();
          final usableTrack =
              (trackHeight - _thumbHeight).clamp(0.0, double.infinity);
          final thumbTop = _fraction * usableTrack;

          return AnimatedOpacity(
            opacity: (_isVisible || _isDragging) ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 180),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragStart: (details) {
                _hideTimer?.cancel();
                setState(() {
                  _isDragging = true;
                  _isVisible = true;
                });
                _triggerScrollHaptic();
                _jumpFromLocalY(
                  details.localPosition.dy,
                  trackHeight,
                  isDragStart: true,
                );
              },
              onVerticalDragUpdate: (details) {
                _jumpFromLocalY(details.localPosition.dy, trackHeight);
              },
              onVerticalDragEnd: (_) {
                _dragBound = 0;
                setState(() => _isDragging = false);
                _scheduleHide();
              },
              onVerticalDragCancel: () {
                _dragBound = 0;
                setState(() => _isDragging = false);
                _scheduleHide();
              },
              child: Stack(
                children: [
                  Positioned(
                    top: thumbTop,
                    right: 2,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: _isDragging ? 8 : 5,
                      height: _thumbHeight,
                      decoration: BoxDecoration(
                        color: _isDragging
                            ? sc.accent
                            : (isDark
                                ? Colors.white.withValues(alpha: 0.45)
                                : Colors.black.withValues(alpha: 0.35)),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Standalone directional Jump-to-Top / Jump-to-Bottom button listening to
/// [controller] with jump-then-animate optimization for huge galleries.
class DirectionalJumpButton extends StatefulWidget {
  final ScrollController controller;
  final double bottomOffset;
  final double rightOffset;

  const DirectionalJumpButton({
    super.key,
    required this.controller,
    this.bottomOffset = 18,
    this.rightOffset = 16,
  });

  @override
  State<DirectionalJumpButton> createState() => _DirectionalJumpButtonState();
}

class _DirectionalJumpButtonState extends State<DirectionalJumpButton> {
  bool _visible = false;
  bool _jumpToBottom = true;
  double _lastOffset = 0.0;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant DirectionalJumpButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (!widget.controller.hasClients) return;
    final pos = widget.controller.position;
    final maxExtent = pos.maxScrollExtent;
    if (maxExtent <= 200) {
      if (_visible && mounted) setState(() => _visible = false);
      return;
    }

    final current = pos.pixels;
    final delta = current - _lastOffset;
    _lastOffset = current;

    if (delta.abs() < 2.0) return;

    final dir = pos.userScrollDirection;
    final goingDown =
        dir == ScrollDirection.reverse || (dir == ScrollDirection.idle && delta > 0);
    final goingUp =
        dir == ScrollDirection.forward || (dir == ScrollDirection.idle && delta < 0);

    bool nextVisible = _visible;
    bool nextJumpToBottom = _jumpToBottom;

    if (goingDown) {
      nextJumpToBottom = true;
      nextVisible = (maxExtent - current) > 160;
    } else if (goingUp) {
      nextJumpToBottom = false;
      nextVisible = current > 160;
    }

    if (mounted &&
        (nextVisible != _visible || nextJumpToBottom != _jumpToBottom)) {
      setState(() {
        _visible = nextVisible;
        _jumpToBottom = nextJumpToBottom;
      });
    }

    _hideTimer?.cancel();
    if (nextVisible) {
      _hideTimer = Timer(const Duration(milliseconds: 2400), () {
        if (mounted) setState(() => _visible = false);
      });
    }
  }

  Future<void> _executeJump() async {
    if (!widget.controller.hasClients) return;
    _triggerScrollHaptic();
    final pos = widget.controller.position;
    final target = _jumpToBottom ? pos.maxScrollExtent : 0.0;
    final distance = (target - pos.pixels).abs();

    // Jump-then-animate optimization for large lists
    if (distance > 1400) {
      final preJump = _jumpToBottom ? (target - 900).clamp(0.0, target) : 900.0;
      widget.controller.jumpTo(preJump);
    }
    await widget.controller.animateTo(
      target,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
    if (mounted) setState(() => _visible = false);
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Positioned(
      right: widget.rightOffset,
      bottom: widget.bottomOffset,
      child: IgnorePointer(
        ignoring: !_visible,
        child: AnimatedOpacity(
          opacity: _visible ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 180),
          child: AnimatedScale(
            scale: _visible ? 1.0 : 0.85,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutBack,
            child: Tooltip(
              message: _jumpToBottom ? 'Jump to bottom' : 'Jump to top',
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _executeJump,
                  borderRadius: BorderRadius.circular(999),
                  child: AppBlur(
                    borderRadius: BorderRadius.circular(999),
                    sigmaX: 16,
                    sigmaY: 16,
                    solidColor: isDark ? const Color(0xFF242424) : Colors.white,
                    blurOpacity: 0.85,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: sc.accent.withValues(alpha: 0.4),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.2),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _jumpToBottom
                              ? SnapSymbols.keyboard_arrow_down_rounded
                              : SnapSymbols.keyboard_arrow_up_rounded,
                          size: 18,
                          color: sc.accent,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _jumpToBottom ? 'Bottom' : 'Top',
                          style: TextStyle(
                            fontFamily: 'JetBrains Mono',
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
