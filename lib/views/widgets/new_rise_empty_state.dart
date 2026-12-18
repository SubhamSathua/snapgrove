import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/locator.dart';
import '../../services/settings_service.dart';
import '../../theme/app_theme.dart';
import 'achievement_stats_card.dart';

/// Vector art + message shown when the user has organized all images
/// (distinguished from opening a truly blank folder).
class NewRiseEmptyState extends StatefulWidget {
  static const List<String> quotes = [
    'Every screenshot has found its home. Fresh horizon ahead.',
    'A tidy gallery, a clearer mind. Ready for what comes next.',
    'Small steps, big calm. Everything is in its place.',
    'Order out of chaos — enjoy the view.',
    'Done and dusted. Your next screenshot starts fresh.',
  ];

  final VoidCallback? onShown;
  final String? quote;

  const NewRiseEmptyState({super.key, this.onShown, this.quote});

  @override
  State<NewRiseEmptyState> createState() => _NewRiseEmptyStateState();
}

class _NewRiseEmptyStateState extends State<NewRiseEmptyState>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _riseAnim;
  late final String _quote;

  @override
  void initState() {
    super.initState();
    _quote = widget.quote ??
        NewRiseEmptyState
            .quotes[math.Random().nextInt(NewRiseEmptyState.quotes.length)];
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _riseAnim = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _controller.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.onShown?.call();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = locator.isRegistered<SettingsService>()
        ? locator<SettingsService>()
        : null;
    if (settings == null) {
      return _buildContent(context, 0);
    }
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => _buildContent(context, settings.organizedCount),
    );
  }

  Widget _buildContent(BuildContext context, int organizedCount) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: FadeTransition(
          opacity: _riseAnim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.08),
              end: Offset.zero,
            ).animate(_riseAnim),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 176,
                  height: 124,
                  child: AnimatedBuilder(
                    animation: _riseAnim,
                    builder: (context, _) {
                      return CustomPaint(
                        painter: _NewRisePainter(
                          progress: _riseAnim.value,
                          accent: sc.accent,
                          isDark: isDark,
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'All caught up!',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'JetBrains Mono',
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Text(
                    _quote,
                    key: const Key('new_rise_quote'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'Playfair Display',
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      height: 1.45,
                      color: sc.muted,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                AchievementStatsCard(organizedCount: organizedCount),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NewRisePainter extends CustomPainter {
  final double progress;
  final Color accent;
  final bool isDark;

  _NewRisePainter({
    required this.progress,
    required this.accent,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final horizonY = h * 0.68;
    final sunCenter = Offset(w * 0.5, horizonY - (14.0 * progress) + 6.0);
    final sunRadius = 28.0;

    // Warm atmospheric glow
    final glowRect = Rect.fromCircle(center: sunCenter, radius: 64);
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          accent.withValues(alpha: 0.32 * progress),
          const Color(0xFFFCD34D).withValues(alpha: 0.14 * progress),
          Colors.transparent,
        ],
      ).createShader(glowRect);
    canvas.drawCircle(sunCenter, 64, glowPaint);

    // Radiating light rays above the horizon
    final rayPaint = Paint()
      ..color = accent.withValues(alpha: 0.55 * progress)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    const rayAngles = [-2.55, -2.1, -1.57, -1.04, -0.59];
    for (final angle in rayAngles) {
      final inner = sunRadius + 8;
      final outer = sunRadius + 16 + (4 * progress);
      final p1 = Offset(
        sunCenter.dx + math.cos(angle) * inner,
        sunCenter.dy + math.sin(angle) * inner,
      );
      final p2 = Offset(
        sunCenter.dx + math.cos(angle) * outer,
        sunCenter.dy + math.sin(angle) * outer,
      );
      if (p1.dy < horizonY && p2.dy < horizonY) {
        canvas.drawLine(p1, p2, rayPaint);
      }
    }

    // Rising sun disc clipped above horizon
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, w, horizonY + 2));
    final sunPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFFFDE68A),
          accent,
        ],
      ).createShader(Rect.fromCircle(center: sunCenter, radius: sunRadius));
    canvas.drawCircle(sunCenter, sunRadius, sunPaint);
    canvas.restore();

    // Distant calm hill
    final backHill = Path()
      ..moveTo(w * 0.06, horizonY + 12)
      ..quadraticBezierTo(w * 0.30, horizonY - 12, w * 0.56, horizonY + 4)
      ..quadraticBezierTo(w * 0.78, horizonY + 16, w * 0.94, horizonY)
      ..lineTo(w * 0.94, h)
      ..lineTo(w * 0.06, h)
      ..close();
    canvas.drawPath(
      backHill,
      Paint()
        ..color = (isDark ? const Color(0xFF2B2B2B) : const Color(0xFFE7E2DA))
            .withValues(alpha: 0.85),
    );

    // Foreground horizon wave
    final frontHill = Path()
      ..moveTo(w * 0.04, horizonY + 8)
      ..quadraticBezierTo(w * 0.28, horizonY + 24, w * 0.54, horizonY + 10)
      ..quadraticBezierTo(w * 0.78, horizonY - 4, w * 0.96, horizonY + 12);

    canvas.drawPath(
      frontHill,
      Paint()
        ..color = accent.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _NewRisePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.accent != accent ||
      oldDelegate.isDark != isDark;
}
