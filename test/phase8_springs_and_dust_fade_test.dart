import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snapgrove/core/locator.dart';
import 'package:snapgrove/services/feedback_service.dart';
import 'package:snapgrove/services/file_service.dart';
import 'package:snapgrove/services/settings_service.dart';
import 'package:snapgrove/services/storage_service.dart';
import 'package:snapgrove/theme/app_springs.dart';
import 'package:snapgrove/viewmodels/gallery_view_model.dart';

class _MemStorage implements StorageService {
  @override
  Future<void> init() async {}
  @override
  Future<dynamic> read(String storeName, String key) async => null;
  @override
  Future<void> write(String storeName, String key, dynamic value) async {}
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
  group('AppSprings', () {
    test('SpringCurve maps boundaries and intermediate spring progress', () {
      expect(AppSprings.spatialDefaultCurve.transform(0.0), equals(0.0));
      expect(AppSprings.spatialDefaultCurve.transform(1.0), equals(1.0));
      expect(AppSprings.spatialDefaultCurve.transform(0.5), greaterThan(0.5));
      expect(AppSprings.effectsCurve.transform(0.0), equals(0.0));
      expect(AppSprings.effectsCurve.transform(1.0), equals(1.0));
    });
  });

  group('GalleryViewModel Dust-Fade & FeedbackService', () {
    late Directory tempDir;
    late SettingsService settings;
    late List<HapticIntensity> haptics;
    late List<SnapSoundEffect> sounds;
    late GalleryViewModel viewModel;

    setUp(() async {
      await locator.reset();
      tempDir = await Directory.systemTemp.createTemp('snapgrove_p8_');
      final storage = _MemStorage();
      settings = SettingsService(storage);
      await settings.init();
      haptics = [];
      sounds = [];

      locator.registerSingleton<StorageService>(storage);
      locator.registerSingleton<SettingsService>(settings);
      locator.registerSingleton<FileService>(FileServiceImpl());
      locator.registerSingleton<FeedbackService>(
        FeedbackService(
          settings,
          hapticRunner: (i) async => haptics.add(i),
          soundRunner: (s) async => sounds.add(s),
        ),
      );

      viewModel = GalleryViewModel(path: tempDir.path, fileService: locator<FileService>());
      viewModel.dustFadeDuration = const Duration(milliseconds: 40);
    });

    tearDown(() async {
      viewModel.dispose();
      await locator.reset();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('moveFilesToFolder with animateDustFade marks move skeleton + feedback before removal', () async {
      await Directory(p.join(tempDir.path, 'Work')).create();
      final f1 = File(p.join(tempDir.path, 'm1.png'))..writeAsBytesSync([1, 2]);
      await viewModel.loadFiles();

      final result = await viewModel.moveFilesToFolder(
        [f1.path],
        'Work',
        animateDustFade: true,
      );
      expect(result.isSuccess, isTrue);
      expect(viewModel.fadingKindFor(f1.path), equals(DustFadeKind.move));
      expect(haptics, contains(HapticIntensity.lite));
      expect(sounds, contains(SnapSoundEffect.moveComplete));

      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(viewModel.hasFadingOut, isFalse);
      expect(viewModel.files, isEmpty);
    });

    test('deleteFilesPermanently with animateDustFade marks delete skeleton + mid haptic + sound', () async {
      final f1 = File(p.join(tempDir.path, 'd1.png'))..writeAsBytesSync([1, 2]);
      await viewModel.loadFiles();

      final ok = await viewModel.deleteFilesPermanently(
        [f1.path],
        animateDustFade: true,
      );
      expect(ok, isTrue);
      expect(haptics, contains(HapticIntensity.mid));
      expect(sounds, contains(SnapSoundEffect.deleteComplete));
      expect(viewModel.hasFadingOut, isFalse);
      expect(viewModel.files, isEmpty);
    });
  });
}
