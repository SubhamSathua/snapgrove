import 'package:flutter_test/flutter_test.dart';
import 'package:snapgrove/models/move_transaction.dart';
import 'package:snapgrove/viewmodels/preview_undo_helper.dart';

void main() {
  group('PreviewUndoStack & bug1 index compensation', () {
    test('rapid 5 moves then slide 7 images right then Undo keeps user on exact viewed image', () {
      final files = List.generate(15, (i) => '/dir/img_$i.png');
      final stack = PreviewUndoStack();
      int currentIndex = 2; // Viewing img_2

      // Rapidly move 5 images: img_2, img_3, img_4, img_5, img_6
      for (int m = 0; m < 5; m++) {
        final moving = files[currentIndex];
        final anchorNext = currentIndex + 1 < files.length ? files[currentIndex + 1] : null;
        files.removeAt(currentIndex);
        stack.push(UndoMoveEntry(
          record: MoveRecord(
            originalSource: moving,
            exactDestination: '/dir/Work/${moving.split('/').last}',
            targetFolder: 'Work',
            timestamp: DateTime(2026),
          ),
          targetFolder: 'Work',
          anchorNextPath: anchorNext,
          fallbackIndex: currentIndex,
        ));
      }

      // Now files has 10 items: [img_0, img_1, img_7, img_8, ..., img_14]
      expect(files.length, 10);
      expect(files[currentIndex], '/dir/img_7.png');

      // Slide 7 images right -> viewing img_14 at index 9
      currentIndex = (currentIndex + 7).clamp(0, files.length - 1);
      final viewedBeforeUndo = files[currentIndex];
      expect(viewedBeforeUndo, '/dir/img_14.png');

      // Hit Undo once -> restores img_6 (last moved), user MUST still be viewing img_14!
      final popped = stack.pop()!;
      expect(popped.record.originalSource, '/dir/img_6.png');
      currentIndex = PreviewUndoStack.restoreIntoList(files, popped, currentIndex);

      expect(files[currentIndex], viewedBeforeUndo);
      expect(files.contains('/dir/img_6.png'), isTrue);

      // Undo the remaining 4 moves in LIFO order -> reconstructs exact original list
      while (stack.isNotEmpty) {
        final entry = stack.pop()!;
        currentIndex = PreviewUndoStack.restoreIntoList(files, entry, currentIndex);
        expect(files[currentIndex], viewedBeforeUndo);
      }

      expect(files, List.generate(15, (i) => '/dir/img_$i.png'));
      expect(files[currentIndex], '/dir/img_14.png');
    });

    test('Undo when anchorNextPath is missing falls back safely to clamped index', () {
      final files = ['/dir/a.png', '/dir/b.png'];
      final entry = UndoMoveEntry(
        record: MoveRecord(
          originalSource: '/dir/z.png',
          exactDestination: '/dir/Work/z.png',
          targetFolder: 'Work',
          timestamp: DateTime(2026),
        ),
        targetFolder: 'Work',
        anchorNextPath: '/dir/deleted_anchor.png',
        fallbackIndex: 99,
      );

      final nextIdx = PreviewUndoStack.restoreIntoList(files, entry, 1);
      expect(files, ['/dir/a.png', '/dir/b.png', '/dir/z.png']);
      expect(nextIdx, 1); // Still viewing '/dir/b.png'
    });

    test('Undo into empty list sets currentIndex to 0', () {
      final files = <String>[];
      final entry = UndoMoveEntry(
        record: MoveRecord(
          originalSource: '/dir/only.png',
          exactDestination: '/dir/Work/only.png',
          targetFolder: 'Work',
          timestamp: DateTime(2026),
        ),
        targetFolder: 'Work',
        anchorNextPath: null,
        fallbackIndex: 0,
      );

      final nextIdx = PreviewUndoStack.restoreIntoList(files, entry, 0);
      expect(files, ['/dir/only.png']);
      expect(nextIdx, 0);
    });
  });
}
