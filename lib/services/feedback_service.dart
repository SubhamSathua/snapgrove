import 'package:audioplayers/audioplayers.dart';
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
/// Audio playback uses bundled WAV assets through `audioplayers`; callers and
/// tests can still override the [soundRunner] and [hapticRunner] hooks.
class FeedbackService {
  final SettingsService _settingsService;
  final HapticRunner? hapticRunner;
  final SoundRunner? soundRunner;
  final Map<SnapSoundEffect, AudioPlayer> _players = {};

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
      // Android can ignore impact haptics when system touch feedback is off;
      // vibrate() provides a more reliable fallback on that platform.
      if (defaultTargetPlatform == TargetPlatform.android) {
        await HapticFeedback.vibrate();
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

  static String assetPathFor(SnapSoundEffect effect) {
    switch (effect) {
      case SnapSoundEffect.tagClick:
        return 'sounds/tag_click.wav';
      case SnapSoundEffect.moveComplete:
        return 'sounds/move_complete.wav';
      case SnapSoundEffect.deleteComplete:
        return 'sounds/delete_complete.wav';
      case SnapSoundEffect.allCaughtUp:
        return 'sounds/all_caught_up.wav';
    }
  }

  Future<void> _playDefaultSound(SnapSoundEffect effect) async {
    final player = _players.putIfAbsent(effect, () => AudioPlayer());
    await player.stop();
    await player.play(
      AssetSource(assetPathFor(effect)),
      volume: effect == SnapSoundEffect.allCaughtUp ? 0.8 : 0.65,
    );
  }

  Future<void> playSound(SnapSoundEffect effect) async {
    if (!isSoundEnabled) return;
    try {
      if (soundRunner != null) {
        await soundRunner!(effect);
        return;
      }
      await _playDefaultSound(effect);
    } catch (_) {
      // Ignore platform/plugin errors on unsupported hosts.
    }
  }

  Future<void> onTagClick() async {
    await Future.wait([
      triggerHaptic(HapticIntensity.lite),
      playSound(SnapSoundEffect.tagClick),
    ]);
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
