import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snapgrove/models/folder_node.dart';
import 'package:snapgrove/services/file_service.dart';
import 'package:snapgrove/theme/app_theme.dart';
import 'package:snapgrove/theme/snap_symbols.dart';
import 'package:snapgrove/views/widgets/folder_tree_picker_modal.dart';

void main() {
  group('FolderTreePickerModal Multi-Select Merge Mode', () {
    test('deduplicateSelectedRelPaths removes redundant descendants', () {
      expect(
        FolderTreePickerModal.deduplicateSelectedRelPaths([
          'Work/Receipts',
          'Work',
          'Personal/Travel',
          'Work/Receipts/2026',
        ]),
        equals(['Work', 'Personal/Travel']),
      );
    });

    testWidgets('allows selecting a subfolder without selecting its parent and requires >= 2 folders', (tester) async {
      const rootNode = FolderNode(
        name: 'ROOT',
        path: '/root',
        relPath: '',
        children: [
          FolderNode(
            name: 'Work',
            path: '/root/Work',
            relPath: 'Work',
            children: [
              FolderNode(
                name: 'Receipts',
                path: '/root/Work/Receipts',
                relPath: 'Work/Receipts',
              ),
            ],
          ),
          FolderNode(
            name: 'Personal',
            path: '/root/Personal',
            relPath: 'Personal',
          ),
        ],
      );

      List<String>? result;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await FolderTreePickerModal.showMultiSelect(
                    context,
                    rootNode: rootNode,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Tap parent "Work" chevron -> expands without selecting "Work"
      await tester.tap(find.byIcon(SnapSymbols.chevron_right));
      await tester.pumpAndSettle();
      expect(find.text('Receipts'), findsOneWidget);

      // Tap leaf "Receipts" -> selects only "Work/Receipts"; still needs >= 2
      await tester.tap(find.text('Receipts'));
      await tester.pumpAndSettle();
      expect(find.text('Select at least 2 folders to merge'), findsOneWidget);

      // Tap "Personal" -> now 2 folders selected -> Merge (2) enabled
      await tester.tap(find.text('Personal'));
      await tester.pumpAndSettle();

      expect(find.text('Merge (2)'), findsOneWidget);
      await tester.tap(find.text('Merge (2)'));
      await tester.pumpAndSettle();

      expect(result, equals(['Personal', 'Work/Receipts']));
    });
  });

  group('Recursive Image-Only Merge & Multi-Subfolder Undo', () {
    late Directory tempRoot;
    late FileServiceImpl fileService;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('snapgrove_merge_');
      fileService = FileServiceImpl();
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('flattens only images into ROOT merged folder, preserves folders/non-images, and undoes cleanly', () async {
      final workDir = Directory(p.join(tempRoot.path, 'Work'));
      final workSubDir = Directory(p.join(workDir.path, 'Sub'));
      final personalDir = Directory(p.join(tempRoot.path, 'Personal'));
      await workSubDir.create(recursive: true);
      await personalDir.create(recursive: true);

      final imgA = File(p.join(workDir.path, 'a.png'))..writeAsBytesSync([1, 2]);
      final imgB = File(p.join(workSubDir.path, 'b.jpg'))..writeAsBytesSync([3, 4]);
      final nonImg = File(p.join(workSubDir.path, 'notes.txt'))..writeAsStringSync('keep me');
      final imgC = File(p.join(personalDir.path, 'c.png'))..writeAsBytesSync([5, 6]);

      final workImages = await fileService.listImages(workDir.path, includeSubfolders: true);
      final personalImages = await fileService.listImages(personalDir.path, includeSubfolders: true);
      final allImages = {...workImages, ...personalImages}.toList();

      expect(allImages.length, equals(3));

      final mergeResult = await fileService.moveFilesToFolder(
        tempRoot.path,
        'work_merged',
        allImages,
      );

      expect(mergeResult.totalMoved, equals(3));
      final mergedDir = Directory(p.join(tempRoot.path, 'work_merged'));
      expect(await mergedDir.exists(), isTrue);
      expect(await File(p.join(mergedDir.path, 'a.png')).exists(), isTrue);
      expect(await File(p.join(mergedDir.path, 'b.jpg')).exists(), isTrue);
      expect(await File(p.join(mergedDir.path, 'c.png')).exists(), isTrue);

      // Source folders & non-image files were NOT deleted
      expect(await workDir.exists(), isTrue);
      expect(await workSubDir.exists(), isTrue);
      expect(await nonImg.exists(), isTrue);

      // Undo restores all images back to their original nested folders
      final undone = await fileService.undoMoveFiles(
        tempRoot.path,
        'work_merged',
        mergeResult.movedDestinations,
        records: mergeResult.succeededRecords,
      );

      expect(undone, isTrue);
      expect(await imgA.exists(), isTrue);
      expect(await imgB.exists(), isTrue);
      expect(await imgC.exists(), isTrue);
      expect(await File(p.join(mergedDir.path, 'a.png')).exists(), isFalse);
    });
  });
}
