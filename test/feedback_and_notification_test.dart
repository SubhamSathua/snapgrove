import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snapgrove/services/feedback_service.dart';
import 'package:snapgrove/services/notification_service.dart';
import 'package:snapgrove/services/settings_service.dart';
import 'package:snapgrove/services/storage_service.dart';
import 'package:snapgrove/theme/app_theme.dart';

class _MemStorage implements StorageService {
  final Map<String, Map<String, dynamic>> _data = {};

  @override
  Future<void> init() async {}

  @override
  Future<dynamic> read(String storeName, String key) async => _data[storeName]?[key];

  @override
  Future<void> write(String storeName, String key, dynamic value) async {
    _data.putIfAbsent(storeName, () => {})[key] = value;
  }

  @override
  Future<ThemeMode> getThemeMode() async => ThemeMode.system;

  @override
  Future<void> saveThemeMode(ThemeMode mode) async {}

  @override
  Future<String?> getScreenshotDir() async => null;

  @override
  Future<void> saveScreenshotDir(String path) async {}

  @override
  Future<String?> getPermanentScreenshotDir() async => null;

  @override
  Future<void> savePermanentScreenshotDir(String path) async {}
}

void main() {
  group('FeedbackService', () {
    late SettingsService settings;
    late List<HapticIntensity> haptics;
    late List<SnapSoundEffect> sounds;
    late FeedbackService feedback;

    setUp(() async {
      settings = SettingsService(_MemStorage());
      await settings.init();
      haptics = [];
      sounds = [];
      feedback = FeedbackService(
        settings,
        hapticRunner: (i) async => haptics.add(i),
        soundRunner: (s) async => sounds.add(s),
      );
    });

    test('triggers haptics and sounds when enabled', () async {
      await feedback.onTagClick();
      await feedback.onMoveComplete();
      await feedback.onDeleteComplete();
      await feedback.onAllCaughtUp();

      expect(
        haptics,
        equals([
          HapticIntensity.lite,
          HapticIntensity.lite,
          HapticIntensity.mid,
        ]),
      );
      expect(
        sounds,
        equals([
          SnapSoundEffect.tagClick,
          SnapSoundEffect.moveComplete,
          SnapSoundEffect.deleteComplete,
          SnapSoundEffect.allCaughtUp,
        ]),
      );
    });

    test('maps every sound effect to its bundled WAV asset', () {
      expect(
        FeedbackService.assetPathFor(SnapSoundEffect.tagClick),
        'sounds/tag_click.wav',
      );
      expect(
        FeedbackService.assetPathFor(SnapSoundEffect.moveComplete),
        'sounds/move_complete.wav',
      );
      expect(
        FeedbackService.assetPathFor(SnapSoundEffect.deleteComplete),
        'sounds/delete_complete.wav',
      );
      expect(
        FeedbackService.assetPathFor(SnapSoundEffect.allCaughtUp),
        'sounds/all_caught_up.wav',
      );
    });

    testWidgets('bundled sound assets are packaged and load as RIFF WAV', (tester) async {
      for (final effect in SnapSoundEffect.values) {
        final data = await rootBundle.load(
          'assets/${FeedbackService.assetPathFor(effect)}',
        );
        expect(data.lengthInBytes, greaterThan(44));
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        expect(String.fromCharCodes(bytes.sublist(0, 4)), equals('RIFF'));
        expect(String.fromCharCodes(bytes.sublist(8, 12)), equals('WAVE'));
      }
    });

    test('respects soundEnabled and vibrationEnabled toggles', () async {
      await settings.setSoundEnabled(false);
      await settings.setVibrationEnabled(false);

      await feedback.onTagClick();
      await feedback.onMoveComplete();
      await feedback.onDeleteComplete();
      await feedback.onAllCaughtUp();

      expect(haptics, isEmpty);
      expect(sounds, isEmpty);
    });
  });

  group('NotificationService RichText', () {
    test('buildBoldUnderlinedSpan styles folder name bold and underlined', () {
      final span = NotificationService.buildBoldUnderlinedSpan(
        'Moved 2 images to ',
        'Receipts',
      ) as TextSpan;

      expect(span.children, hasLength(2));
      final folderSpan = span.children![1] as TextSpan;
      expect(folderSpan.text, equals('Receipts'));
      expect(folderSpan.style?.fontWeight, equals(FontWeight.w700));
      expect(folderSpan.style?.decoration, equals(TextDecoration.underline));
    });

    testWidgets('showSnackBar renders richMessage with Undo action', (tester) async {
      final notifications = NotificationService();
      var undone = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          scaffoldMessengerKey: notifications.messengerKey,
          home: const Scaffold(body: SizedBox.shrink()),
        ),
      );

      notifications.showSnackBar(
        'Moved 3 images to Work',
        richMessage: NotificationService.buildBoldUnderlinedSpan(
          'Moved 3 images to ',
          'Work',
        ),
        actionLabel: 'Undo',
        onAction: () => undone = true,
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('Moved 3 images to Work'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(undone, isTrue);
    });
  });
}
