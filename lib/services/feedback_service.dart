import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'settings_service.dart';

enum HapticIntensity { lite, mid }

enum SnapSoundEffect {
  tagClick,
  moveComplete,
  deleteComplete,
  allCaughtUp,
}

typedef HapticRunner = Future<void> Function(HapticIntensity intensity);
typedef SoundRunner = Future<void> Function(SnapSoundEffect effect);

/// Centralized haptic and audio feedback service respecting [SettingsService].
///
/// Audio playback uses a pluggable [SoundRunner] hook so custom sound assets
/// can be wired in without changing any call sites.
class FeedbackService {
  final SettingsService _settingsService;
  final HapticRunner? hapticRunner;
  final SoundRunner? soundRunner;

  FeedbackService(
    this._settingsService, {
    this.hapticRunner,
    this.soundRunner,
  });

  bool get isSoundEnabled => _settingsService.soundEnabled;
  bool get isVibrationEnabled => _settingsService.vibrationEnabled;

  Future<void> triggerHaptic(HapticIntensity intensity) async {
    if (!isVibrationEnabled || kIsWeb) return;
    try {
      if (hapticRunner != null) {
        await hapticRunner!(intensity);
        return;
      }
      switch (intensity) {
        case HapticIntensity.lite:
          await HapticFeedback.lightImpact();
          break;
        case HapticIntensity.mid:
          await HapticFeedback.mediumImpact();
          break;
      }
    } catch (_) {
      // Ignore platform/plugin errors on unsupported hosts.
    }
  }

  Future<void> playSound(SnapSoundEffect effect) async {
    if (!isSoundEnabled) return;
    try {
      if (soundRunner != null) {
        await soundRunner!(effect);
        return;
      }
      await SystemSound.play(SystemSoundType.click);
    } catch (_) {
      // Ignore platform/plugin errors on unsupported hosts.
    }
  }

  Future<void> onTagClick() async {
    await triggerHaptic(HapticIntensity.lite);
  }

  Future<void> onMoveComplete() async {
    await Future.wait([
      triggerHaptic(HapticIntensity.lite),
      playSound(SnapSoundEffect.moveComplete),
    ]);
  }

  Future<void> onDeleteComplete() async {
    await Future.wait([
      triggerHaptic(HapticIntensity.mid),
      playSound(SnapSoundEffect.deleteComplete),
    ]);
  }

  Future<void> onAllCaughtUp() async {
    await playSound(SnapSoundEffect.allCaughtUp);
  }
}
