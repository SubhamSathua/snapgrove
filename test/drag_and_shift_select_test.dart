import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snapgrove/core/locator.dart';
import 'package:snapgrove/models/file_delete_result.dart';
import 'package:snapgrove/models/folder_node.dart';
import 'package:snapgrove/models/move_transaction.dart';
import 'package:snapgrove/services/file_service.dart';
import 'package:snapgrove/services/settings_service.dart';
import 'package:snapgrove/services/storage_service.dart';
import 'package:snapgrove/viewmodels/gallery_view_model.dart';
import 'package:snapgrove/views/widgets/grid_drag_select.dart';

class _MockStorageService implements StorageService {
  @override
  Future<void> init() async {}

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

  @override
  Future<void> write(String store, String key, dynamic value) async {}

  @override
  Future<dynamic> read(String store, String key) async => null;
}

class _MockFileService implements FileService {
  _MockFileService(this.images);

  List<String> images;

  @override
  Future<List<String>> listImages(
    String path, {
    bool includeSubfolders = false,
  }) async =>
      List<String>.from(images);

  @override
  Future<Uint8List?> readFile(String path) async => null;

  @override
  Future<List<String>> listSubfolders(String path) async => [];

  @override
  Future<bool> createSubfolder(String path, String name) async => true;

  @override
  Future<MoveResult> moveFilesToFolder(
    String path,
    String folderName,
    List<String> files,
  ) async =>
      MoveResult(succeededRecords: const []);

  @override
  Future<bool> undoMoveFiles(
    String path,
    String folderName,
    List<String> files, {
    List<MoveRecord>? records,
  }) async =>
      true;

  @override
  Future<bool> deleteFile(String path) async => true;

  @override
  Future<FileDeleteResult> moveToBin(String path, List<String> files) async =>
      FileDeleteResult.allSuccess(files);

  @override
  Future<FileDeleteResult> deleteFilesPermanently(List<String> files) async =>
      FileDeleteResult.allSuccess(files);

  @override
  Future<String?> renameFile(String path, String newName) async => newName;

  @override
  Future<bool> updateModifiedDate(String path, DateTime newDate) async => true;

  @override
  Future<bool> removeExifData(String path) async => true;

  @override
  Future<FolderNode?> getFolderTree(String rootPath) async => null;

  @override
  Future<bool> createNestedFolder(String parentPath, String folderName) async =>
      true;

  @override
  Future<bool> renameFolderNode(String currentPath, String newName) async =>
      true;

  @override
  Future<bool> deleteFolderNode(String folderPath) async => true;

  @override
  Future<int?> getFolderSizeBytes(String folderPath) async => null;

  @override
  Future<DateTime?> getFolderModifiedDate(String folderPath) async => null;

  @override
  Future<List<String>> listNonImageFiles(String folderPath) async => [];

  @override
  Future<bool> openInFileManager(String folderPath) async => false;

  @override
  Future<bool> openImageWith(String imagePath) async => false;

  @override
  ({DateTime? modified, int? size})? getCachedStat(String path) => null;

  @override
  Future<({DateTime? created, DateTime? modified})> getFileDates(
    String path,
  ) async =>
      (created: null, modified: null);

  @override
  Stream<FileSystemEvent>? watchDirectory(
    String path, {
    bool recursive = false,
  }) =>
      null;
}

Future<GalleryViewModel> _createLoadedViewModel(List<String> paths) async {
  final fileService = _MockFileService(paths);
  final vm = GalleryViewModel(path: '/test_dir', fileService: fileService);
  await vm.loadFiles();
  await vm.setSort(SortField.name, SortOrder.ascending);
  return vm;
}

void main() {
  setUpAll(() {
    if (!locator.isRegistered<StorageService>()) {
      locator.registerSingleton<StorageService>(_MockStorageService());
    }
    if (!locator.isRegistered<SettingsService>()) {
      locator.registerSingleton<SettingsService>(
        SettingsService(locator<StorageService>()),
      );
    }
  });

  group('GalleryViewModel.selectRangeTo', () {
    final testPaths = List<String>.generate(
      6,
      (i) => '/test_dir/img_$i.png',
    );

    test('forward range selection selects indices 1..4', () async {
      final vm = await _createLoadedViewModel(testPaths);
      addTearDown(vm.dispose);

      vm.enterSelectionMode();
      vm.toggleSelection(vm.files[1]);
      vm.selectRangeTo(vm.files[4]);

      expect(vm.selectedIndices, equals({1, 2, 3, 4}));
    });

    test('backward range selection selects indices 1..4', () async {
      final vm = await _createLoadedViewModel(testPaths);
      addTearDown(vm.dispose);

      vm.enterSelectionMode();
      vm.toggleSelection(vm.files[4]);
      vm.selectRangeTo(vm.files[1]);

      expect(vm.selectedIndices, equals({1, 2, 3, 4}));
    });

    test('preserves original anchor across consecutive selectRangeTo calls',
        () async {
      final vm = await _createLoadedViewModel(testPaths);
      addTearDown(vm.dispose);

      vm.enterSelectionMode();
      vm.toggleSelection(vm.files[2]);

      vm.selectRangeTo(vm.files[4]);
      expect(vm.selectedIndices, equals({2, 3, 4}));

      // Anchor remains at index 2, so selecting to index 1 adds [1..2]
      // rather than shifting anchor to 4.
      vm.selectRangeTo(vm.files[1]);
      expect(vm.selectedIndices, equals({1, 2, 3, 4}));
    });

    test('falls back gracefully when anchor is null or missing from _files',
        () async {
      final vm = await _createLoadedViewModel(testPaths);
      addTearDown(vm.dispose);

      // Case 1: Not in selection mode and anchor is null -> enters selection
      // mode and selects target.
      expect(vm.isSelectionMode, isFalse);
      vm.selectRangeTo(vm.files[2]);
      expect(vm.isSelectionMode, isTrue);
      expect(vm.selectedIndices, equals({2}));

      // Case 2: In selection mode with null anchor -> toggles target.
      vm.exitSelectionMode();
      vm.enterSelectionMode(); // null anchor
      vm.selectRangeTo(vm.files[3]);
      expect(vm.selectedIndices, equals({3}));

      // Case 3: Anchor is missing from _files -> falls back to toggling target
      // without throwing.
      vm.exitSelectionMode();
      vm.enterSelectionMode(initialPath: '/test_dir/missing_anchor.png');
      vm.selectRangeTo(vm.files[1]);
      expect(vm.isPathSelected(vm.files[1]), isTrue);
      expect(vm.isPathSelected('/test_dir/missing_anchor.png'), isTrue);
    });
  });

  group('GalleryViewModel.applyDragSelectionRange', () {
    final testPaths = List<String>.generate(
      6,
      (i) => '/test_dir/img_$i.png',
    );

    test('preserves baseSelection items while selecting [startIdx .. endIdx]',
        () async {
      final vm = await _createLoadedViewModel(testPaths);
      addTearDown(vm.dispose);

      final base = {vm.files[0]};
      vm.applyDragSelectionRange(base, 2, 4);

      expect(vm.isSelectionMode, isTrue);
      expect(vm.selectedIndices, equals({0, 2, 3, 4}));
    });

    test('dragging forward then back shrinks dragged range while keeping baseSelection',
        () async {
      final vm = await _createLoadedViewModel(testPaths);
      addTearDown(vm.dispose);

      final base = {vm.files[0]};
      vm.applyDragSelectionRange(base, 2, 5);
      expect(vm.selectedIndices, equals({0, 2, 3, 4, 5}));

      vm.applyDragSelectionRange(base, 2, 3);
      expect(vm.selectedIndices, equals({0, 2, 3}));
    });

    test('clamps out-of-bounds indices safely without throwing', () async {
      final vm = await _createLoadedViewModel(testPaths);
      addTearDown(vm.dispose);

      final base = {vm.files[1]};

      vm.applyDragSelectionRange(base, -5, 2);
      expect(vm.selectedIndices, equals({0, 1, 2}));

      vm.applyDragSelectionRange(base, 3, 999);
      expect(vm.selectedIndices, equals({1, 3, 4, 5}));

      vm.applyDragSelectionRange(base, -10, -1);
      expect(vm.selectedIndices, equals({0, 1}));

      // Empty files list should also not throw.
      final emptyVm = await _createLoadedViewModel(const []);
      addTearDown(emptyVm.dispose);
      expect(
        () => emptyVm.applyDragSelectionRange(const {}, 0, 5),
        returnsNormally,
      );
      expect(emptyVm.isSelectionMode, isTrue);
      expect(emptyVm.selectedPaths, isEmpty);
    });
  });

  group('GridDragSelectController', () {
    testWidgets(
      'startDrag, updateDrag, and endDrag hit-test SliverGrid tiles and toggle isDragging',
      (tester) async {
        const itemCount = 18;
        const crossAxisCount = 3;
        const horizontalPadding = 10.0;
        const spacing = 6.0;

        final scrollController = ScrollController();
        final gridKey = GlobalKey();
        final viewportKey = GlobalKey();

        final recordedRanges = <(int, int)>[];
        final dragStates = <bool>[];
        late GridDragSelectController controller;

        controller = GridDragSelectController(
          scrollController: scrollController,
          gridKey: gridKey,
          itemCount: () => itemCount,
          crossAxisCount: () => crossAxisCount,
          mainAxisSpacing: () => spacing,
          crossAxisSpacing: () => spacing,
          horizontalPadding: horizontalPadding,
          onRangeChanged: (start, current) {
            recordedRanges.add((start, current));
          },
          onDragStateChanged: () {
            dragStates.add(controller.isDragging);
          },
        );

        addTearDown(() {
          controller.dispose();
          scrollController.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 332, // (332 - 20 padding - 12 spacing) / 3 = 100px tiles
                height: 600,
                child: CustomScrollView(
                  key: viewportKey,
                  controller: scrollController,
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: horizontalPadding,
                      ),
                      sliver: SliverGrid(
                        key: gridKey,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: crossAxisCount,
                          mainAxisSpacing: spacing,
                          crossAxisSpacing: spacing,
                          childAspectRatio: 1.0,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) => Container(
                            key: ValueKey('tile_$index'),
                            color: Colors.blueGrey,
                          ),
                          childCount: itemCount,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        final viewportBox =
            viewportKey.currentContext!.findRenderObject()! as RenderBox;

        // Tile centers for 100x100 tiles with 10px horizontal padding and 6px spacing:
        // col 0: x = 10 + 50 = 60, col 1: x = 10 + 106 + 50 = 166, col 2: x = 10 + 212 + 50 = 272
        // row 0: y = 50, row 1: y = 106 + 50 = 156, row 2: y = 212 + 50 = 262
        final tile0Center = tester.getCenter(find.byKey(const ValueKey('tile_0')));
        final tile2Center = tester.getCenter(find.byKey(const ValueKey('tile_2')));
        final tile5Center = tester.getCenter(find.byKey(const ValueKey('tile_5')));
        final tile7Center = tester.getCenter(find.byKey(const ValueKey('tile_7')));

        expect(controller.isDragging, isFalse);

        controller.startDrag(tile0Center, 0, viewportBox);
        expect(controller.isDragging, isTrue);

        controller.updateDrag(tile2Center, viewportBox);
        controller.updateDrag(tile5Center, viewportBox);
        controller.updateDrag(tile7Center, viewportBox);

        // Moving again within the same tile should not emit a duplicate range.
        controller.updateDrag(tile7Center + const Offset(5, 5), viewportBox);

        controller.endDrag();
        expect(controller.isDragging, isFalse);

        expect(dragStates, equals([true, false]));
        expect(
          recordedRanges,
          equals([
            (0, 0),
            (0, 2),
            (0, 5),
            (0, 7),
          ]),
        );
      },
    );
  });
}
