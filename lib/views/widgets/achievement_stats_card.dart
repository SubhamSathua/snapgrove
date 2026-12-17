import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../../theme/snap_symbols.dart';

/// Compact achievement card shown in the all-caught-up empty state.
class AchievementStatsCard extends StatelessWidget {
  final int organizedCount;

  const AchievementStatsCard({super.key, required this.organizedCount});

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = organizedCount == 1 ? 'photo organized' : 'photos organized';

    return Container(
      key: const Key('achievement_stats_card'),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.black.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: sc.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: sc.accent.withValues(alpha: 0.16),
            ),
            child: Icon(
              SnapSymbols.star,
              size: 18,
              color: sc.accent,
            ),
          ),
          const SizedBox(width: 12),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'ACHIEVEMENT',
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                  color: sc.muted,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '$organizedCount $label',
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
