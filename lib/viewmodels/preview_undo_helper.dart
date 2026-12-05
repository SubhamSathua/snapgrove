import '../models/move_transaction.dart';

/// Immutable journal entry for a single move operation performed in ImagePreviewView.
class UndoMoveEntry {
  final MoveRecord record;
  final String targetFolder;
  final String? anchorNextPath;
  final int fallbackIndex;

  const UndoMoveEntry({
    required this.record,
    required this.targetFolder,
    required this.anchorNextPath,
    required this.fallbackIndex,
  });
}

/// Paint-style LIFO undo stack for ImagePreviewView.
///
/// Tracks exact [MoveRecord]s and neighbor anchors so undoing after sliding
/// several images forward or backward restores the image to its original
/// relative position without shifting the user's currently viewed image (`bug1`).
class PreviewUndoStack {
  final List<UndoMoveEntry> _stack = [];

  bool get isEmpty => _stack.isEmpty;
  bool get isNotEmpty => _stack.isNotEmpty;
  int get length => _stack.length;

  void push(UndoMoveEntry entry) {
    _stack.add(entry);
  }

  UndoMoveEntry? pop() {
    if (_stack.isEmpty) return null;
    return _stack.removeLast();
  }

  void clear() => _stack.clear();

  /// Inserts [entry.record.originalSource] back into [files] at its original
  /// relative position using [entry.anchorNextPath] (falling back to
  /// [entry.fallbackIndex]) and returns the compensated `currentIndex` so the
  /// viewer stays locked on the image the user was looking at.
  static int restoreIntoList(
    List<String> files,
    UndoMoveEntry entry,
    int currentIndex,
  ) {
    int insertIdx;
    if (entry.anchorNextPath != null) {
      final anchorIdx = files.indexOf(entry.anchorNextPath!);
      insertIdx = anchorIdx != -1
          ? anchorIdx
          : entry.fallbackIndex.clamp(0, files.length);
    } else {
      insertIdx = entry.fallbackIndex.clamp(0, files.length);
    }

    final bool wasEmpty = files.isEmpty;
    files.insert(insertIdx, entry.record.originalSource);

    if (wasEmpty) {
      return 0;
    }
    if (insertIdx <= currentIndex) {
      return (currentIndex + 1).clamp(0, files.length - 1);
    }
    return currentIndex.clamp(0, files.length - 1);
  }
}
