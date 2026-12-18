import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snapgrove/core/locator.dart';
import 'package:snapgrove/models/folder_node.dart';
import 'package:snapgrove/services/file_service.dart';
import 'package:snapgrove/services/settings_service.dart';
import 'package:snapgrove/services/storage_service.dart';
import 'package:snapgrove/viewmodels/gallery_view_model.dart';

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
  group('Frequent sort & Preserve Selection on Undo', () {
    late Directory tempDir;
    late SettingsService settings;
    late GalleryViewModel viewModel;

    setUp(() async {
      await locator.reset();
      tempDir = await Directory.systemTemp.createTemp('snapgrove_p6_');
      final storage = _MemStorage();
      settings = SettingsService(storage);
      await settings.init();
      locator.registerSingleton<StorageService>(storage);
      locator.registerSingleton<SettingsService>(settings);
      locator.registerSingleton<FileService>(FileServiceImpl());
      viewModel = GalleryViewModel(path: tempDir.path, fileService: locator<FileService>());
    });

    tearDown(() async {
      viewModel.dispose();
      await locator.reset();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('SettingsService frequent_desc sorts by move frequency while pinning __queue__', () async {
      await settings.setFolderSortOrder('frequent_desc');
      await settings.incrementFolderFrequency('Receipts', delta: 5);
      await settings.incrementFolderFrequency('Travel', delta: 2);

      final nodes = [
        const FolderNode(name: 'Alpha', path: '/a', relPath: 'Alpha'),
        const FolderNode(name: 'Travel', path: '/t', relPath: 'Travel'),
        const FolderNode(name: '__queue__', path: '/q', relPath: '__queue__'),
        const FolderNode(name: 'Receipts', path: '/r', relPath: 'Receipts'),
      ];

      settings.sortFolderNodes(nodes);
      expect(nodes.map((n) => n.name).toList(), equals(['__queue__', 'Receipts', 'Travel', 'Alpha']));
    });

    test('GalleryViewModel re-sorts tags live on enterSelectionMode when frequent_desc is active', () async {
      await Directory(p.join(tempDir.path, 'Alpha')).create();
      await Directory(p.join(tempDir.path, 'Work')).create();
      await File(p.join(tempDir.path, 'shot1.png')).writeAsBytes([1, 2, 3]);

      await settings.setFolderSortOrder('frequent_desc');
      await viewModel.loadFiles();
      expect(viewModel.subfolders, equals(['Alpha', 'Work']));

      await settings.incrementFolderFrequency('Work', delta: 3);
      viewModel.enterSelectionMode(initialIndex: 0);
      expect(viewModel.subfolders, equals(['Work', 'Alpha']));
    });

    test('moveFilesToFolder + undoMoveFiles + selectRestoredPaths preserves selection', () async {
      await Directory(p.join(tempDir.path, 'Work')).create();
      final f1 = File(p.join(tempDir.path, 'a.png'))..writeAsBytesSync([1, 2]);
      final f2 = File(p.join(tempDir.path, 'b.png'))..writeAsBytesSync([3, 4]);

      await viewModel.loadFiles();
      final moveResult = await viewModel.moveFilesToFolder([f1.path, f2.path], 'Work');
      expect(moveResult.totalMoved, equals(2));
      expect(viewModel.files, isEmpty);

      viewModel.exitSelectionMode();
      final undone = await viewModel.undoMoveFiles(
        [f1.path, f2.path],
        'Work',
        records: moveResult.succeededRecords,
      );
      expect(undone, isTrue);

      viewModel.selectRestoredPaths(moveResult.movedSources);
      expect(viewModel.isSelectionMode, isTrue);
      expect(viewModel.selectedCount, equals(2));
      expect(viewModel.isPathSelected(f1.path), isTrue);
      expect(viewModel.isPathSelected(f2.path), isTrue);
    });
  });
}
