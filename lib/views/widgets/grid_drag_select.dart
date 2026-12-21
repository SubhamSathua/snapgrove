import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Manages hold-and-drag range selection over a [SliverGrid], including
/// hit-testing global pointer coordinates to grid indices and smooth
/// edge auto-scrolling when the pointer approaches the top or bottom edge.
class GridDragSelectController {
  GridDragSelectController({
    required this.scrollController,
    required this.gridKey,
    required this.itemCount,
    required this.crossAxisCount,
    required this.mainAxisSpacing,
    required this.crossAxisSpacing,
    required this.horizontalPadding,
    required this.onRangeChanged,
    required this.onDragStateChanged,
  });

  final ScrollController scrollController;
  final GlobalKey gridKey;
  final int Function() itemCount;
  final int Function() crossAxisCount;
  final double Function() mainAxisSpacing;
  final double Function() crossAxisSpacing;
  final double horizontalPadding;
  final void Function(int startIndex, int currentIndex) onRangeChanged;
  final VoidCallback onDragStateChanged;

  static const Duration _autoScrollTick = Duration(milliseconds: 16);
  static const double _maxScrollPixelsPerTick = 18.0;
  static const double _minScrollPixelsPerTick = 3.0;

  bool _isDragging = false;
  bool _disposed = false;
  int _startIndex = 0;
  int _lastCurrentIndex = 0;
  double _topEdgeZone = 110;
  double _bottomEdgeZone = 110;
  Offset? _lastGlobalPos;
  RenderBox? _lastViewportBox;
  Timer? _autoScrollTimer;

  bool get isDragging => _isDragging;

  /// Begins a drag-select gesture anchored at [startIndex].
  void startDrag(
    Offset globalPos,
    int startIndex,
    RenderBox viewportBox, {
    double topEdgeZone = 110,
    double bottomEdgeZone = 110,
  }) {
    if (_disposed) return;
    _isDragging = true;
    _startIndex = startIndex;
    _lastCurrentIndex = startIndex;
    _topEdgeZone = topEdgeZone;
    _bottomEdgeZone = bottomEdgeZone;
    _lastGlobalPos = globalPos;
    _lastViewportBox = viewportBox;
    onDragStateChanged();
    onRangeChanged(startIndex, startIndex);
    _updateAutoScroll(globalPos, viewportBox);
  }

  /// Updates the active drag-select range for a new pointer position.
  void updateDrag(Offset globalPos, RenderBox viewportBox) {
    if (!_isDragging || _disposed) return;
    _lastGlobalPos = globalPos;
    _lastViewportBox = viewportBox;

    final currentIndex = _hitTestIndex(globalPos, viewportBox);
    if (currentIndex != null && currentIndex != _lastCurrentIndex) {
      _lastCurrentIndex = currentIndex;
      onRangeChanged(_startIndex, currentIndex);
    }

    _updateAutoScroll(globalPos, viewportBox);
  }

  /// Ends the active drag-select gesture and stops any edge auto-scrolling.
  void endDrag() {
    _stopAutoScroll();
    _lastGlobalPos = null;
    _lastViewportBox = null;
    if (_isDragging) {
      _isDragging = false;
      onDragStateChanged();
    }
  }

  /// Releases timers and references held by this controller.
  void dispose() {
    _disposed = true;
    _stopAutoScroll();
    _isDragging = false;
    _lastGlobalPos = null;
    _lastViewportBox = null;
  }

  int? _hitTestIndex(Offset globalPos, RenderBox viewportBox) {
    final renderObject = gridKey.currentContext?.findRenderObject();
    if (renderObject is! RenderSliverGrid) return null;

    final count = itemCount();
    if (count <= 0) return null;

    final cols = crossAxisCount();
    if (cols <= 0) return null;

    final crossSpacing = crossAxisSpacing();
    final mainSpacing = mainAxisSpacing();
    final precedingScrollExtent =
        renderObject.constraints.precedingScrollExtent;
    final crossAxisExtent = renderObject.constraints.crossAxisExtent;

    final tileWidth = (crossAxisExtent - (cols - 1) * crossSpacing) / cols;
    if (tileWidth <= 0) return null;

    final delegate = renderObject.gridDelegate;
    final double tileHeight;
    if (delegate is SliverGridDelegateWithFixedCrossAxisCount) {
      tileHeight =
          delegate.mainAxisExtent ?? (tileWidth / delegate.childAspectRatio);
    } else {
      tileHeight = tileWidth;
    }
    if (tileHeight <= 0) return null;

    final localPos = viewportBox.globalToLocal(globalPos);
    final scrollOffset =
        scrollController.hasClients ? scrollController.offset : 0.0;
    final contentY = localPos.dy + scrollOffset - precedingScrollExtent;
    final contentX = localPos.dx - horizontalPadding;

    final strideX = tileWidth + crossSpacing;
    final strideY = tileHeight + mainSpacing;

    final col = (contentX / strideX).floor().clamp(0, cols - 1);
    final row = math.max(0, (contentY / strideY).floor());
    return (row * cols + col).clamp(0, count - 1);
  }

  double _computeScrollDelta(Offset globalPos, RenderBox viewportBox) {
    if (!viewportBox.attached) return 0.0;
    final localPos = viewportBox.globalToLocal(globalPos);
    final viewportHeight = viewportBox.size.height;

    if (_topEdgeZone > 0 && localPos.dy < _topEdgeZone) {
      final factor = ((_topEdgeZone - localPos.dy) / _topEdgeZone).clamp(
        0.0,
        1.0,
      );
      return -(_minScrollPixelsPerTick +
          (_maxScrollPixelsPerTick - _minScrollPixelsPerTick) * factor);
    }

    if (_bottomEdgeZone > 0 && localPos.dy > viewportHeight - _bottomEdgeZone) {
      final factor =
          ((localPos.dy - (viewportHeight - _bottomEdgeZone)) / _bottomEdgeZone)
              .clamp(0.0, 1.0);
      return _minScrollPixelsPerTick +
          (_maxScrollPixelsPerTick - _minScrollPixelsPerTick) * factor;
    }

    return 0.0;
  }

  void _updateAutoScroll(Offset globalPos, RenderBox viewportBox) {
    final delta = _computeScrollDelta(globalPos, viewportBox);
    if (delta == 0.0) {
      _stopAutoScroll();
      return;
    }
    _autoScrollTimer ??= Timer.periodic(_autoScrollTick, (_) => _onScrollTick());
  }

  void _onScrollTick() {
    if (!_isDragging || _disposed || !scrollController.hasClients) {
      _stopAutoScroll();
      return;
    }
    final globalPos = _lastGlobalPos;
    final viewportBox = _lastViewportBox;
    if (globalPos == null || viewportBox == null || !viewportBox.attached) {
      _stopAutoScroll();
      return;
    }

    final delta = _computeScrollDelta(globalPos, viewportBox);
    if (delta == 0.0) {
      _stopAutoScroll();
      return;
    }

    final position = scrollController.position;
    final nextOffset = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (nextOffset != position.pixels) {
      scrollController.jumpTo(nextOffset);
      final currentIndex = _hitTestIndex(globalPos, viewportBox);
      if (currentIndex != null && currentIndex != _lastCurrentIndex) {
        _lastCurrentIndex = currentIndex;
        onRangeChanged(_startIndex, currentIndex);
      }
    }
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
  }
}
