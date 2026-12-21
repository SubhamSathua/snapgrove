import 'widgets/delete_confirmation_sheet.dart';
import 'widgets/folder_tree_picker_modal.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../core/app_constants.dart';
import '../core/locator.dart';
import '../core/queue_utils.dart';
import '../services/feedback_service.dart';
import '../core/system_ui_util.dart';
import '../models/folder_node.dart';
import '../models/move_transaction.dart';
import '../services/clipboard/clipboard_image_service.dart';
import '../services/file_service.dart';
import '../services/notification_service.dart';
import '../services/settings_service.dart';
import '../services/share/share_service.dart';
import '../theme/app_blur.dart';
import '../theme/app_springs.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../theme/snap_symbols.dart';
import '../viewmodels/gallery_view_model.dart';
import '../viewmodels/preview_undo_helper.dart';
import 'settings_view.dart';

class ImagePreviewView extends StatefulWidget {
  final List<String> files;
  final int initialIndex;
  final String? directoryPath;
  final List<String>? subfolders;
  final Future<bool> Function(String name)? onFolderCreated;
  final Future<bool> Function(String filePath, String folderName)? onFileMoved;
  final Future<MoveResult> Function(String filePath, String folderName)? onFileMovedWithResult;
  final Future<bool> Function(List<String> files, String folderName, {List<MoveRecord>? records})? onUndoMove;
  final Future<bool> Function(String filePath)? onFileDeleted;
  final Future<bool> Function(String filePath)? onFileMoveToBin;
  final void Function(String oldPath, String newPath)? onFileRenamed;
  final void Function(String filePath)? onFileMetadataChanged;
  final bool isSelectionPreview;
  final bool Function(String path)? isPathSelected;
  final void Function(String path)? onToggleSelection;
  final Listenable? selectionListenable;

  const ImagePreviewView({
    super.key,
    required this.files,
    required this.initialIndex,
    this.directoryPath,
    this.subfolders,
    this.onFolderCreated,
    this.onFileMoved,
    this.onFileMovedWithResult,
    this.onUndoMove,
    this.onFileDeleted,
    this.onFileMoveToBin,
    this.onFileRenamed,
    this.onFileMetadataChanged,
    this.isSelectionPreview = false,
    this.isPathSelected,
    this.onToggleSelection,
    this.selectionListenable,
  });

  @override
  State<ImagePreviewView> createState() => _ImagePreviewViewState();
}

class _ImagePreviewViewState extends State<ImagePreviewView> with TickerProviderStateMixin {
  late PageController _pageController;
  late List<String> _files;
  late List<String> _subfolders;
  int _currentIndex = 0;
  bool _isDesktopOrWeb = false;
  bool _isFullScreen = false;

  // Zoom and Drag state
  late TransformationController _transformController;
  double _currentZoom = 1.0;
  Timer? _zoomCapsuleTimer;
  bool _showZoomCapsule = false;
  bool _isDragging = false;
  bool _isInteracting = false;
  bool _isFileOperationInProgress = false;
  final Set<int> _activePointers = <int>{};

  // Horizontal scroll controller for tags
  final ScrollController _tagsScrollController = ScrollController();
  bool _canScrollTagsLeft = false;
  bool _canScrollTagsRight = false;
  FolderNode? _cachedFolderTree;

  // Slow operation floating card state (fallback after 3s)
  Timer? _slowOperationTimer;
  bool _showSlowOperationCard = false;
  String? _slowOperationStatus;

  // Paint-style LIFO Undo stack & feedback timers
  final PreviewUndoStack _undoStack = PreviewUndoStack();
  bool _isUndoing = false;
  bool _showUndoSuccessTick = false;
  Timer? _undoTickTimer;

  // Header move success tick & rapid move counter
  late final AnimationController _moveTickController;
  int _recentMoveCount = 0;
  Timer? _moveFeedbackTimer;
  DateTime? _lastMoveTime;
  bool _isRapidMoveMode = false;

  @override
  void initState() {
    super.initState();
    _files = List<String>.from(widget.files);
    _subfolders = List<String>.from(widget.subfolders ?? []);
    _currentIndex = widget.initialIndex.clamp(0, _files.isNotEmpty ? _files.length - 1 : 0);
    _pageController = PageController(initialPage: _currentIndex);
    _isDesktopOrWeb = kIsWeb || Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    _transformController = TransformationController();
    _transformController.addListener(_onZoomChanged);
    _tagsScrollController.addListener(_updateTagsScrollIndicators);
    _moveTickController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateTagsScrollIndicators();
      _preloadAdjacent(_currentIndex);
    });

    if (widget.directoryPath != null && widget.directoryPath!.isNotEmpty) {
      _loadSubfolders();
    }
  }

  void _preloadAdjacent(int index) {
    for (final offset in [-1, 1]) {
      final target = index + offset;
      if (target >= 0 && target < _files.length) {
        final path = _files[target];
        if ((kIsWeb || path.startsWith('content://')) && !_PreviewImageTileState.isCached(path)) {
          locator<FileService>().readFile(path).then((bytes) {
            if (mounted && bytes != null) {
              _PreviewImageTileState.addToCache(path, bytes);
            }
          }).catchError((_) {});
        }
      }
    }
  }

  void _updateTagsScrollIndicators() {
    if (!_tagsScrollController.hasClients) return;
    final maxScroll = _tagsScrollController.position.maxScrollExtent;
    final currentOffset = _tagsScrollController.offset;
    final canLeft = currentOffset > 4.0;
    final canRight = currentOffset < (maxScroll - 4.0) && maxScroll > 0;

    if (canLeft != _canScrollTagsLeft || canRight != _canScrollTagsRight) {
      if (mounted) {
        setState(() {
          _canScrollTagsLeft = canLeft;
          _canScrollTagsRight = canRight;
        });
      }
    }
  }

  void _scrollTags(double delta) {
    if (!_tagsScrollController.hasClients) return;
    final target = (_tagsScrollController.offset + delta).clamp(
      0.0,
      _tagsScrollController.position.maxScrollExtent,
    );
    _tagsScrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _loadSubfolders() async {
    try {
      final folders = await locator<FileService>().listSubfolders(widget.directoryPath!);
      final tree = await locator<FileService>().getFolderTree(widget.directoryPath!);
      if (mounted) {
        setState(() {
          _subfolders = folders;
          _cachedFolderTree = tree;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _updateTagsScrollIndicators();
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    SystemUiUtil.restoreSystemUI();
    _PreviewImageTileState.clearAllCache();
    _slowOperationTimer?.cancel();
    _moveFeedbackTimer?.cancel();
    _undoTickTimer?.cancel();
    _moveTickController.dispose();
    _pageController.dispose();
    _transformController.dispose();
    _tagsScrollController.removeListener(_updateTagsScrollIndicators);
    _tagsScrollController.dispose();
    _zoomCapsuleTimer?.cancel();
    super.dispose();
  }

  void _onZoomChanged() {
    final scale = _transformController.value.getMaxScaleOnAxis();
    if ((scale - _currentZoom).abs() < 0.01) return;

    if (mounted) {
      setState(() {
        _currentZoom = scale;
        if (_currentZoom <= 1.01 && _activePointers.length < 2) {
          _isInteracting = false;
          _transformController.value = Matrix4.identity();
        }
        _showZoomCapsule = true;
      });
      _zoomCapsuleTimer?.cancel();
      _zoomCapsuleTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) {
          setState(() {
            _showZoomCapsule = false;
          });
        }
      });
    }
  }

  void _setZoom(double targetZoom, [Offset? focalPoint]) {
    if (targetZoom <= 1.01) {
      _transformController.value = Matrix4.identity();
      return;
    }
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    final Size size = box?.hasSize == true ? box!.size : (MediaQuery.maybeOf(context)?.size ?? Size.zero);
    if (size.width <= 0 || size.height <= 0) return;

    final double cx = (focalPoint?.dx ?? (size.width / 2.0)).clamp(0.0, size.width);
    final double cy = (focalPoint?.dy ?? (size.height / 2.0)).clamp(0.0, size.height);

    final double minTx = -size.width * (targetZoom - 1.0);
    final double minTy = -size.height * (targetZoom - 1.0);
    final double tx = ((size.width / 2.0) - (cx * targetZoom)).clamp(minTx, 0.0);
    final double ty = ((size.height / 2.0) - (cy * targetZoom)).clamp(minTy, 0.0);

    final Matrix4 matrix = Matrix4.identity()
      ..translateByDouble(tx, ty, 0.0, 1.0)
      ..scaleByDouble(targetZoom, targetZoom, 1.0, 1.0);
    _transformController.value = matrix;
  }

  void _handleDoubleTap(TapDownDetails details) {
    if (_currentZoom > 1.05) {
      _setZoom(1.0);
    } else {
      _setZoom(2.0, details.localPosition);
    }
  }

  void _goNext() {
    if (_currentIndex < _files.length - 1) {
      _pageController.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
    }
  }

  void _goPrev() {
    if (_currentIndex > 0) {
      _pageController.previousPage(duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
    }
  }

  void _toggleFullScreen() {
    setState(() {
      _isFullScreen = !_isFullScreen;
    });
    SystemUiUtil.setFullscreen(_isFullScreen);
  }

  Future<void> _copyCurrentImage() async {
    if (_files.isEmpty) return;
    final currentPath = _files[_currentIndex];
    final ok = await ClipboardImageService().copyImageToClipboard(filePath: currentPath);
    if (!mounted) return;
    locator<NotificationService>().showSnackBar(
      ok ? 'Image copied to clipboard' : 'Failed to copy image',
      isError: !ok,
    );
  }

  Future<void> _openMoveToTreePicker() async {
    if (_files.isEmpty) return;
    final currentPath = _files[_currentIndex];
    final currentTag = _getSubfolderTag(currentPath);
    if (_cachedFolderTree == null && widget.directoryPath != null && widget.directoryPath!.isNotEmpty) {
      _cachedFolderTree = await locator<FileService>().getFolderTree(widget.directoryPath!);
    }
    if (!mounted) return;
    final chosen = await FolderTreePickerModal.show(
      context,
      rootNode: _cachedFolderTree,
      currentSelectedTags: [currentTag ?? 'ROOT'],
    );
    if (chosen != null && mounted) {
      await _moveImageToFolder(chosen, skipSubfolderPrompt: true);
    }
  }

  Future<void> _openWithCurrentImage() async {
    if (_files.isEmpty) return;
    final currentPath = _files[_currentIndex];
    final ok = await locator<FileService>().openImageWith(currentPath);
    if (!ok && mounted) {
      locator<NotificationService>().showSnackBar(
        'No app available to open this image',
        isError: true,
      );
    }
  }

  Future<void> _showPreviewMoreMenu(BuildContext context) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Preview Menu',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 150),
      transitionBuilder: (ctx, anim1, anim2, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: anim1, curve: Curves.easeOut),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.95, end: 1.0).animate(
              CurvedAnimation(parent: anim1, curve: Curves.easeOutCubic),
            ),
            alignment: Alignment.topRight,
            child: child,
          ),
        );
      },
      pageBuilder: (ctx, anim1, anim2) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => Navigator.of(ctx).pop(),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 56, right: 12),
                child: AppBlur(
                  width: 210,
                  borderRadius: BorderRadius.circular(12),
                  solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
                  blurOpacity: 0.88,
                  sigmaX: 20,
                  sigmaY: 20,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.28),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _PreviewMoreMenuItem(
                          icon: SnapSymbols.content_copy,
                          label: 'Copy to clipboard',
                          isDark: isDark,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            _copyCurrentImage();
                          },
                        ),
                        _PreviewMoreMenuItem(
                          icon: SnapSymbols.share_outlined,
                          label: 'Share',
                          isDark: isDark,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            _shareCurrentImage();
                          },
                        ),
                        if (!kIsWeb)
                          _PreviewMoreMenuItem(
                            icon: SnapSymbols.open_in_new,
                            label: 'Open with',
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _openWithCurrentImage();
                            },
                          ),
                        _PreviewMoreMenuItem(
                          icon: SnapSymbols.print_outlined,
                          label: 'Print',
                          isDark: isDark,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            locator<NotificationService>().showSnackBar('Print coming soon');
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _shareCurrentImage() async {
    if (_files.isEmpty) return;
    final currentPath = _files[_currentIndex];
    final fileName = p.basename(currentPath).replaceAll('%2F', '/').split('/').last;

    Uint8List? bytes;
    try {
      if (kIsWeb || currentPath.startsWith('content://')) {
        bytes = await locator<FileService>().readFile(currentPath);
      }
    } catch (_) {}

    final shared = await locator<ShareService>().shareImageFile(
      filePath: currentPath,
      fileName: fileName,
      bytes: bytes,
    );

    if (!shared) {
      await Clipboard.setData(ClipboardData(text: currentPath));
      locator<NotificationService>().showSnackBar('Image path copied to clipboard');
    }
  }

  Future<void> _showCreateFolderDialog() async {
    final folderName = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.6),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) => const _PreviewCreateFolderDialog(),
      transitionBuilder: (ctx, anim1, anim2, child) {
        final curve = Curves.easeOutBack.transform(anim1.value);
        return Transform.scale(
          scale: 0.9 + (0.1 * curve),
          child: Opacity(opacity: anim1.value, child: child),
        );
      },
    );

    if (folderName != null && folderName.isNotEmpty) {
      bool success = false;
      if (widget.onFolderCreated != null) {
        success = await widget.onFolderCreated!(folderName);
      } else if (widget.directoryPath != null) {
        success = await locator<FileService>().createSubfolder(widget.directoryPath!, folderName);
      }

      if (!mounted) return;
      if (success) {
        _cachedFolderTree = null;
        if (!_subfolders.contains(folderName)) {
          setState(() {
            _subfolders.add(folderName);
            _subfolders.sort();
          });
        }
        locator<NotificationService>().showSnackBar('Folder "$folderName" created');
      } else {
        locator<NotificationService>().showSnackBar('Failed to create folder', isError: true);
      }
    }
  }

  Future<void> _showTagSubfoldersMenu(BuildContext context, String folder, Offset? position) async {
    if (_cachedFolderTree == null && widget.directoryPath != null && widget.directoryPath!.isNotEmpty) {
      _cachedFolderTree = await locator<FileService>().getFolderTree(widget.directoryPath!);
    }
    if (!context.mounted) return;
    final currentPath = _files.isNotEmpty && _currentIndex < _files.length ? _files[_currentIndex] : '';
    final currentTag = _getSubfolderTag(currentPath);

    final chosen = await FolderTreePickerModal.show(
      context,
      rootNode: _cachedFolderTree,
      currentFolderName: folder,
      currentSelectedTags: [currentTag ?? 'ROOT'],
      scopeToCurrentFolder: true,
      anchorPosition: position,
    );
    if (chosen == null || !mounted) return;
    await _moveImageToFolder(chosen, skipSubfolderPrompt: true);
  }
  String? _getSubfolderTag(String filePath) {
    return GalleryViewModel.extractSubfolderTag(widget.directoryPath ?? '', filePath);
  }

  void _recordMoveFeedback() {
    final now = DateTime.now();
    final bool isFast = _lastMoveTime != null && now.difference(_lastMoveTime!).inMilliseconds < 800;
    _lastMoveTime = now;
    _moveFeedbackTimer?.cancel();

    setState(() {
      _recentMoveCount += 1;
      _isRapidMoveMode = isFast;
    });

    if (isFast) {
      _moveTickController.stop();
      _moveTickController.value = 1.0;
    } else {
      _moveTickController.forward(from: 0.0);
    }

    _moveFeedbackTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() {
          _recentMoveCount = 0;
          _isRapidMoveMode = false;
        });
      }
    });
  }

  Widget _buildMoveSuccessBadge() {
    if (_recentMoveCount <= 0) return const SizedBox.shrink();
    final msg = '$_recentMoveCount ${_recentMoveCount == 1 ? 'image has' : 'images have'} moved successfully';

    return Tooltip(
      message: msg,
      triggerMode: TooltipTriggerMode.tap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            _isRapidMoveMode
                ? const Icon(
                    SnapSymbols.check_circle,
                    size: 24,
                    color: Color(0xFF22C55E),
                  )
                : AnimatedBuilder(
                    animation: _moveTickController,
                    builder: (context, _) {
                      final fill = Curves.easeOutCubic.transform(
                        (_moveTickController.value * 4.5).clamp(0.0, 1.0),
                      );
                      return ShaderMask(
                        blendMode: BlendMode.srcIn,
                        shaderCallback: (bounds) => LinearGradient(
                          begin: Alignment.bottomLeft,
                          end: Alignment.topRight,
                          stops: [fill, fill],
                          colors: const [
                            Color(0xFF22C55E),
                            Color(0x5522C55E),
                          ],
                        ).createShader(bounds),
                        child: const Icon(
                          SnapSymbols.check_circle,
                          size: 24,
                          color: Colors.white,
                        ),
                      );
                    },
                  ),
            if (_recentMoveCount > 1)
              Positioned(
                top: -4,
                right: -6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: const Color(0xFF16A34A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.black, width: 1),
                  ),
                  child: Text(
                    '$_recentMoveCount',
                    style: const TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _undoLastMove() async {
    if (_undoStack.isEmpty || _isUndoing) return;
    final entry = _undoStack.pop()!;
    setState(() {
      _isUndoing = true;
      _isFileOperationInProgress = true;
    });

    final fileName = p.basename(entry.record.originalSource).replaceAll('%2F', '/').split('/').last;
    _slowOperationTimer?.cancel();
    _slowOperationTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() {
          _showSlowOperationCard = true;
          _slowOperationStatus = 'Restoring "$fileName"...';
        });
      }
    });

    try {
      bool undoSuccess = false;
      if (widget.onUndoMove != null) {
        undoSuccess = await widget.onUndoMove!(
          [entry.record.originalSource],
          entry.targetFolder,
          records: [entry.record],
        );
      } else if (widget.directoryPath != null) {
        undoSuccess = await locator<FileService>().undoMoveFiles(
          widget.directoryPath!,
          entry.targetFolder,
          [entry.record.originalSource],
          records: [entry.record],
        );
      }

      if (!mounted) return;
      if (undoSuccess) {
        if (widget.onUndoMove == null &&
            locator.isRegistered<SettingsService>()) {
          unawaited(locator<SettingsService>().incrementOrganizedCount(-1));
        }
        setState(() {
          _currentIndex = PreviewUndoStack.restoreIntoList(_files, entry, _currentIndex);
          _showUndoSuccessTick = true;
        });
        if (_pageController.hasClients) {
          _pageController.jumpToPage(_currentIndex);
        }
        _preloadAdjacent(_currentIndex);
        _undoTickTimer?.cancel();
        _undoTickTimer = Timer(const Duration(seconds: 1), () {
          if (mounted) {
            setState(() {
              _showUndoSuccessTick = false;
            });
          }
        });
      } else {
        _undoStack.push(entry);
        locator<NotificationService>().showSnackBar('Failed to undo move', isError: true);
      }
    } finally {
      _slowOperationTimer?.cancel();
      _slowOperationTimer = null;
      if (mounted) {
        setState(() {
          _isUndoing = false;
          _isFileOperationInProgress = false;
          _showSlowOperationCard = false;
          _slowOperationStatus = null;
        });
      }
    }
  }

  Future<void> _moveImageToFolder(
    String folderName, {
    bool skipSubfolderPrompt = false,
    Offset? anchorPosition,
  }) async {
    if (_files.isEmpty) return;
    final currentPath = _files[_currentIndex];
    final fileName = p.basename(currentPath).replaceAll('%2F', '/').split('/').last;

    // Check if target folder has nested subfolders (reusing cached tree when available)
    if (!skipSubfolderPrompt &&
        locator<SettingsService>().isTagTapShowsTree &&
        widget.directoryPath != null &&
        widget.directoryPath!.isNotEmpty) {
      _cachedFolderTree ??= await locator<FileService>().getFolderTree(widget.directoryPath!);
      final matchingNode = _cachedFolderTree?.findByRelPath(folderName);
      if (matchingNode != null && matchingNode.hasChildren) {
        final currentTag = _getSubfolderTag(currentPath);
        if (!mounted) return;
        final chosen = await FolderTreePickerModal.show(
          context,
          rootNode: _cachedFolderTree,
          currentFolderName: folderName,
          currentSelectedTags: [currentTag ?? 'ROOT'],
          scopeToCurrentFolder: true,
          anchorPosition: anchorPosition,
        );
        if (chosen == null || !mounted) return;
        return _moveImageToFolder(chosen, skipSubfolderPrompt: true);
      }
    }

    final String? currentTag = _getSubfolderTag(currentPath);
    final bool isMovingToRoot = (folderName == 'ROOT' || folderName.isEmpty);
    final bool isAlreadyInDest = isMovingToRoot
        ? (currentTag == null)
        : (currentTag != null && currentTag.toLowerCase() == folderName.toLowerCase());

    if (isAlreadyInDest) {
      locator<NotificationService>().showSnackBar(
        isMovingToRoot ? 'This image is already in root' : 'This image is already in $folderName',
      );
      return;
    }

    // Start 3-second fallback timer: only shows if operation takes longer than 3 seconds
    _slowOperationTimer?.cancel();
    _slowOperationTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() {
          _showSlowOperationCard = true;
          _slowOperationStatus = 'Moving "$fileName" to $folderName...';
        });
      }
    });

    // Optimistic removal from preview
    final currentIndex = _currentIndex;
    final String? anchorNextPath =
        (currentIndex + 1 < _files.length) ? _files[currentIndex + 1] : null;
    _PreviewImageTileState.clearCache(currentPath);
    setState(() {
      _isFileOperationInProgress = true;
      _files.removeAt(currentIndex);
      if (_files.isNotEmpty) {
        if (_currentIndex >= _files.length) {
          _currentIndex = _files.length - 1;
        }
        _transformController.value = Matrix4.identity();
        _currentZoom = 1.0;
        _isInteracting = false;
        if (_pageController.hasClients) {
          _pageController.jumpToPage(_currentIndex);
        }
        _preloadAdjacent(_currentIndex);
      }
    });

    // Perform file move and record exact Undo journal
    try {
      MoveResult result;
      if (widget.onFileMovedWithResult != null) {
        result = await widget.onFileMovedWithResult!(currentPath, folderName);
      } else if (widget.onFileMoved != null) {
        final ok = await widget.onFileMoved!(currentPath, folderName);
        result = ok
            ? MoveResult(
                succeededRecords: [
                  MoveRecord(
                    originalSource: currentPath,
                    exactDestination: currentPath,
                    targetFolder: folderName,
                    timestamp: DateTime.now(),
                  ),
                ],
                failedSources: const [],
              )
            : MoveResult(succeededRecords: const [], failedSources: [currentPath]);
      } else if (widget.directoryPath != null) {
        result = await locator<FileService>().moveFilesToFolder(
          widget.directoryPath!,
          folderName,
          [currentPath],
        );
        if (result.totalMoved > 0) {
          if (locator.isRegistered<SettingsService>()) {
            unawaited(
              locator<SettingsService>().incrementOrganizedCount(
                result.totalMoved,
              ),
            );
          }
          if (locator.isRegistered<FeedbackService>()) {
            unawaited(locator<FeedbackService>().onMoveComplete());
          }
        }
      } else {
        result = MoveResult(succeededRecords: const [], failedSources: [currentPath]);
      }

      if (!mounted) return;
      if (result.isSuccess) {
        final record = result.succeededRecords.isNotEmpty
            ? result.succeededRecords.first
            : MoveRecord(
                originalSource: currentPath,
                exactDestination: currentPath,
                targetFolder: folderName,
                timestamp: DateTime.now(),
              );
        _undoStack.push(UndoMoveEntry(
          record: record,
          targetFolder: folderName,
          anchorNextPath: anchorNextPath,
          fallbackIndex: currentIndex,
        ));
        // GalleryViewModel.moveFilesToFolder already records folder usage.
        if (!isMovingToRoot &&
            widget.onFileMoved == null &&
            widget.onFileMovedWithResult == null &&
            locator.isRegistered<SettingsService>()) {
          unawaited(locator<SettingsService>().incrementFolderFrequency(folderName));
        }
        _recordMoveFeedback();
        if (_files.isEmpty) {
          Navigator.of(context).pop();
        }
      } else {
        // Rollback optimistic removal on failure
        setState(() {
          final insertAt = currentIndex.clamp(0, _files.length);
          _files.insert(insertAt, currentPath);
          _currentIndex = insertAt;
          if (_pageController.hasClients) {
            _pageController.jumpToPage(_currentIndex);
          }
        });
        locator<NotificationService>().showSnackBar(
          'Failed to move "$fileName"',
          isError: true,
        );
      }
    } finally {
      _slowOperationTimer?.cancel();
      _slowOperationTimer = null;
      if (mounted) {
        setState(() {
          _isFileOperationInProgress = false;
          if (_showSlowOperationCard) {
            _showSlowOperationCard = false;
            _slowOperationStatus = null;
          }
        });
      }
    }
  }

  Future<void> _confirmDelete() async {
    if (_files.isEmpty) return;
    final currentPath = _files[_currentIndex];
    final fileName = p.basename(currentPath).replaceAll('%2F', '/').split('/').last;

    String destinationName;
    if (kIsWeb) {
      destinationName = '';
    } else if (Platform.isAndroid) {
      destinationName = 'bin';
    } else if (Platform.isWindows) {
      destinationName = 'Windows Recycle Bin';
    } else {
      destinationName = 'trash';
    }

    final String displayFileName = AppConstants.truncateFileName(fileName, maxLength: 28);
    final String message = kIsWeb
        ? 'Are you sure you want to permanently delete "$displayFileName"?'
        : '"$displayFileName" is being moved to the $destinationName.';

    final choice = await DeleteConfirmationSheet.show(
      context,
      title: 'Delete image?',
      message: message,
      binLabel: !kIsWeb && Platform.isWindows ? 'Recycle Bin' : 'Bin',
    );

    if ((choice == 'bin' || choice == 'permanent') && mounted) {
      final bool isPermanent = choice == 'permanent';
      final currentIndex = _currentIndex;
      final navigator = Navigator.of(context);
      _PreviewImageTileState.clearCache(currentPath);

      _slowOperationTimer?.cancel();
      _slowOperationTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) {
          setState(() {
            _showSlowOperationCard = true;
            _slowOperationStatus = isPermanent
                ? 'Deleting "$fileName"...'
                : 'Moving "$fileName" to $destinationName...';
          });
        }
      });

      setState(() {
        _isFileOperationInProgress = true;
        _files.removeAt(currentIndex);
        if (_files.isNotEmpty) {
          if (_currentIndex >= _files.length) {
            _currentIndex = _files.length - 1;
          }
          _transformController.value = Matrix4.identity();
          _currentZoom = 1.0;
          _isInteracting = false;
          if (_pageController.hasClients) {
            _pageController.jumpToPage(_currentIndex);
          }
          _preloadAdjacent(_currentIndex);
        }
      });

      try {
        bool success;
        if (isPermanent) {
          if (widget.onFileDeleted != null) {
            success = await widget.onFileDeleted!(currentPath);
          } else {
            final result = await locator<FileService>().deleteFilesPermanently([currentPath]);
            success = result.success;
            if (success) {
              if (locator.isRegistered<SettingsService>()) {
                unawaited(locator<SettingsService>().incrementOrganizedCount(1));
              }
              if (locator.isRegistered<FeedbackService>()) {
                unawaited(locator<FeedbackService>().onDeleteComplete());
              }
            }
          }
        } else {
          if (widget.onFileMoveToBin != null) {
            success = await widget.onFileMoveToBin!(currentPath);
          } else {
            final result = await locator<FileService>()
                .moveToBin(widget.directoryPath ?? '', [currentPath]);
            success = result.success;
            if (success) {
              if (locator.isRegistered<SettingsService>()) {
                unawaited(locator<SettingsService>().incrementOrganizedCount(1));
              }
              if (locator.isRegistered<FeedbackService>()) {
                unawaited(locator<FeedbackService>().onDeleteComplete());
              }
            }
          }
        }

        if (!mounted) return;

        if (!success) {
          // Rollback optimistic removal on failure
          setState(() {
            final insertAt = currentIndex.clamp(0, _files.length);
            _files.insert(insertAt, currentPath);
            _currentIndex = insertAt;
            if (_pageController.hasClients) {
              _pageController.jumpToPage(_currentIndex);
            }
          });
          locator<NotificationService>().showSnackBar(
            isPermanent ? 'Failed to delete image' : 'Failed to move image to $destinationName',
            isError: true,
          );
          return;
        }

        if (_files.isEmpty) {
          navigator.pop();
        }

        if (isPermanent) {
          locator<NotificationService>().showSnackBar('Permanently deleted');
        } else {
          final settings = locator<SettingsService>();
          final isOtherPc = !kIsWeb && (defaultTargetPlatform == TargetPlatform.linux || defaultTargetPlatform == TargetPlatform.macOS);
          if (isOtherPc && !settings.binFirstMoveDone && !settings.isBinPasswordSet) {
            settings.markBinFirstMoveDone();
            locator<NotificationService>().showSnackBar(
              'Moved to $destinationName',
              actionLabel: 'Set Bin Password',
              onAction: () {
                navigator.push(
                  MaterialPageRoute(
                    builder: (_) => const SettingsView(highlightBinAuth: true),
                  ),
                );
              },
              duration: const Duration(seconds: 6),
            );
          } else {
            locator<NotificationService>().showSnackBar('Moved to $destinationName');
          }
        }
      } finally {
        _slowOperationTimer?.cancel();
        _slowOperationTimer = null;
        if (mounted) {
          setState(() {
            _isFileOperationInProgress = false;
            if (_showSlowOperationCard) {
              _showSlowOperationCard = false;
              _slowOperationStatus = null;
            }
          });
        }
      }
    }
  }

  Future<void> _showInfoDialog() async {
    if (_files.isEmpty) return;
    String currentPath = _files[_currentIndex];
    String currentFileName = p.basename(currentPath).replaceAll('%2F', '/').split('/').last;
    String extension = p.extension(currentPath).toUpperCase().replaceAll('.', '');
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    int? fileSize;
    DateTime? createdDate;
    DateTime? modifiedDate;
    int? imgWidth;
    int? imgHeight;

    try {
      final fileService = locator<FileService>();
      final dates = await fileService.getFileDates(currentPath);
      createdDate = dates.created;
      modifiedDate = dates.modified;

      if (!kIsWeb && !currentPath.startsWith('content://')) {
        final f = File(currentPath);
        if (await f.exists()) {
          final stat = await f.stat();
          fileSize = stat.size;
          createdDate ??= stat.changed;
          modifiedDate ??= stat.modified;
        }
      } else if (!kIsWeb) {
        fileSize = fileService.getCachedStat(currentPath)?.size;
      }

      final bytes = await fileService.readFile(currentPath);
      if (bytes != null) {
        fileSize ??= bytes.length;
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        imgWidth = frame.image.width;
        imgHeight = frame.image.height;
        frame.image.dispose();
      }
    } catch (_) {}

    String formatBytes(int? bytes) {
      if (bytes == null) return 'Unknown';
      if (bytes < 1024) return '$bytes B';
      if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }

    String formatDate(DateTime? dt) {
      if (dt == null) return 'Unavailable';
      return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }

    if (!mounted) return;

    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.6),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> handleRename() async {
              final newName = await showGeneralDialog<String>(
                context: ctx,
                barrierDismissible: true,
                barrierLabel: 'Dismiss',
                barrierColor: Colors.black.withValues(alpha: 0.6),
                transitionDuration: const Duration(milliseconds: 200),
                pageBuilder: (dCtx, a1, a2) =>
                    _RenameImageDialog(initialName: currentFileName),
                transitionBuilder: (dCtx, a1, a2, child) {
                  final curve = Curves.easeOutBack.transform(a1.value);
                  return Transform.scale(
                    scale: 0.9 + (0.1 * curve),
                    child: Opacity(opacity: a1.value, child: child),
                  );
                },
              );

              if (newName == null || newName.isEmpty || newName == currentFileName) {
                return;
              }
              final renamedPath = await locator<FileService>().renameFile(currentPath, newName);
              if (!mounted) return;
              if (renamedPath != null) {
                widget.onFileRenamed?.call(currentPath, renamedPath);
                setState(() {
                  _files[_currentIndex] = renamedPath;
                });
                if (ctx.mounted) {
                  setDialogState(() {
                    currentPath = renamedPath;
                    currentFileName = newName;
                    extension = p.extension(renamedPath).toUpperCase().replaceAll('.', '');
                  });
                }
                locator<NotificationService>().showSnackBar('Renamed to "$newName"');
              } else {
                locator<NotificationService>().showSnackBar('Failed to rename file', isError: true);
              }
            }
            Future<void> handleEditDateTime() async {
              final initial = modifiedDate ?? DateTime.now();
              final pickedDate = await showDatePicker(
                context: ctx,
                initialDate: initial,
                firstDate: DateTime(1970),
                lastDate: DateTime(2100),
                builder: (pickerContext, child) {
                  return Theme(
                    data: Theme.of(pickerContext).copyWith(
                      colorScheme: isDark
                          ? const ColorScheme.dark(
                              primary: Color(0xFFf89838),
                              surface: Color(0xFF242424),
                            )
                          : const ColorScheme.light(
                              primary: Color(0xFFf89838),
                              surface: Colors.white,
                            ),
                    ),
                    child: child!,
                  );
                },
              );

              if (pickedDate == null || !mounted || !ctx.mounted) return;

              final pickedTime = await showTimePicker(
                context: ctx,
                initialTime: TimeOfDay.fromDateTime(initial),
                builder: (pickerContext, child) {
                  return Theme(
                    data: Theme.of(pickerContext).copyWith(
                      colorScheme: isDark
                          ? const ColorScheme.dark(
                              primary: Color(0xFFf89838),
                              surface: Color(0xFF242424),
                            )
                          : const ColorScheme.light(
                              primary: Color(0xFFf89838),
                              surface: Colors.white,
                            ),
                    ),
                    child: child!,
                  );
                },
              );

              if (pickedTime == null || !mounted || !ctx.mounted) return;

              final newDateTime = DateTime(
                pickedDate.year,
                pickedDate.month,
                pickedDate.day,
                pickedTime.hour,
                pickedTime.minute,
              );

              final success = await locator<FileService>().updateModifiedDate(currentPath, newDateTime);
              if (!mounted || !ctx.mounted) return;
              if (success) {
                widget.onFileMetadataChanged?.call(currentPath);
                setDialogState(() {
                  modifiedDate = newDateTime;
                });
                locator<NotificationService>().showSnackBar('Modified date & time updated');
              } else {
                locator<NotificationService>().showSnackBar('Failed to update date & time', isError: true);
              }
            }

            Future<void> handleRemoveExif() async {
              final success = await locator<FileService>().removeExifData(currentPath);
              if (!mounted) return;
              if (success) {
                try {
                  if (!kIsWeb && !currentPath.startsWith('content://')) {
                    final f = File(currentPath);
                    if (await f.exists()) {
                      final stat = await f.stat();
                      fileSize = stat.size;
                      createdDate = stat.changed;
                      modifiedDate = stat.modified;
                    }
                  } else {
                    final bytes = await locator<FileService>().readFile(currentPath);
                    if (bytes != null) fileSize = bytes.length;
                  }
                } catch (_) {}

                if (!mounted) return;
                widget.onFileMetadataChanged?.call(currentPath);
                if (ctx.mounted) setDialogState(() {});
                locator<NotificationService>().showSnackBar('EXIF metadata removed');
              } else {
                locator<NotificationService>().showSnackBar('Failed to remove EXIF data', isError: true);
              }
            }

            return Center(
              child: Material(
                color: Colors.transparent,
                child: SelectionArea(
                  child: AppBlur(
                    width: MediaQuery.of(ctx).size.width * 0.92 > 480 ? 480 : MediaQuery.of(ctx).size.width * 0.92,
                    padding: const EdgeInsets.all(22),
                    borderRadius: BorderRadius.circular(16),
                    sigmaX: 20,
                    sigmaY: 20,
                    decoration: BoxDecoration(
                      color: AppBlur.getBackgroundColor(sc.surfaceElevated.withValues(alpha: 0.88)),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: sc.border),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.25),
                          blurRadius: 30,
                          offset: const Offset(0, 15),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Icon(SnapSymbols.info_outline, size: 20, color: isDark ? Colors.white : Colors.black),
                                  const SizedBox(width: 8),
                                  const Flexible(
                                    child: Text(
                                      'Image Details',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: 'JetBrains Mono',
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _DialogCloseButton(
                              onTap: () => Navigator.of(ctx).pop(),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.of(ctx).size.height * 0.62,
                          ),
                          child: SingleChildScrollView(
                            physics: const BouncingScrollPhysics(),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: sc.surfaceMuted,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: sc.border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _DetailRow(
                                    label: 'File Name',
                                    value: currentFileName,
                                    trailing: kIsWeb
                                        ? null
                                        : _EditIconButton(
                                            tooltip: 'Rename',
                                            onTap: handleRename,
                                          ),
                                  ),
                                  const SizedBox(height: 8),
                                  _DetailRow(
                                    label: 'Resolution',
                                    value: imgWidth != null && imgHeight != null
                                        ? '$imgWidth × $imgHeight (${(imgWidth * imgHeight / 1000000).toStringAsFixed(2)} MP)'
                                        : 'Loading...',
                                  ),
                                  const SizedBox(height: 8),
                                  _DetailRow(label: 'File Size', value: formatBytes(fileSize)),
                                  const SizedBox(height: 8),
                                  _DetailRow(label: 'Format', value: extension.isEmpty ? 'Image' : extension),
                                  const SizedBox(height: 8),
                                  _DetailRow(
                                    label: 'Created',
                                    value: formatDate(createdDate),
                                  ),
                                  const SizedBox(height: 8),
                                  _DetailRow(
                                    label: 'Modified',
                                    value: formatDate(modifiedDate),
                                    trailing: kIsWeb
                                        ? null
                                        : _EditIconButton(
                                            tooltip: 'Edit Date & Time',
                                            onTap: handleEditDateTime,
                                          ),
                                  ),
                                  const SizedBox(height: 8),
                                  _DetailRow(label: 'Location', value: currentPath, isPath: true),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (!kIsWeb)
                              _DialogActionButton(
                                label: 'Remove EXIF',
                                isPrimary: false,
                                onTap: handleRemoveExif,
                              ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _DialogActionButton(
                                  label: 'Copy Path',
                                  isPrimary: false,
                                  onTap: () {
                                    Clipboard.setData(ClipboardData(text: currentPath));
                                    Navigator.of(ctx).pop();
                                    locator<NotificationService>().showSnackBar('Path copied to clipboard');
                                  },
                                ),
                                _DialogActionButton(
                                  label: 'Close',
                                  isPrimary: true,
                                  onTap: () => Navigator.of(ctx).pop(),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
      transitionBuilder: (ctx, anim1, anim2, child) {
        final curve = Curves.easeOutBack.transform(anim1.value);
        return Transform.scale(
          scale: 0.9 + (0.1 * curve),
          child: Opacity(opacity: anim1.value, child: child),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_files.isEmpty) {
      if (!_isFileOperationInProgress) {
        return Scaffold(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          body: Center(
            child: Text(
              'No images to display',
              style: TextStyle(color: isDark ? Colors.white : Colors.black),
            ),
          ),
        );
      }
      // Last photo removed optimistically: keep the progress card visible while
      // the disk operation is still running instead of jumping to "No images".
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: Stack(
          children: [
            const SizedBox.expand(),
            if (_showSlowOperationCard) _buildSlowOperationFloatingCard(),
          ],
        ),
      );
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final isWide = screenWidth >= 600;
    final bool isPcLayout = isWide && !widget.isSelectionPreview;

    final safeTop = MediaQuery.paddingOf(context).top;
    final safeBottom = MediaQuery.paddingOf(context).bottom;

    final double restTop = (_isFullScreen || isPcLayout)
        ? 0.0
        : (widget.isSelectionPreview ? (safeTop + 56.0) : (safeTop + 98.0));
    final double restBottom = _isFullScreen
        ? 0.0
        : (isWide ? (safeBottom + 16.0) : (64.0 + safeBottom));
    final double restHorizontal = (_isFullScreen || !isWide) ? 0.0 : 68.0;

    return PopScope(
      canPop: !_isFullScreen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          SystemUiUtil.restoreSystemUI();
          return;
        }
        if (_isFullScreen) {
          _toggleFullScreen();
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        resizeToAvoidBottomInset: false,
        extendBody: true,
        bottomNavigationBar: (!_isFullScreen && !isWide) ? _buildBottomActionBar() : null,
        body: Focus(
          autofocus: true,
          onKeyEvent: (FocusNode node, KeyEvent event) {
            if (event is KeyDownEvent) {
              if (event.logicalKey == LogicalKeyboardKey.escape) {
                if (_isFullScreen) {
                  _toggleFullScreen();
                } else {
                  Navigator.of(context).pop();
                }
                return KeyEventResult.handled;
              } else if (event.logicalKey == LogicalKeyboardKey.keyF) {
                _toggleFullScreen();
                return KeyEventResult.handled;
              } else if (event.logicalKey == LogicalKeyboardKey.keyI) {
                _showInfoDialog();
                return KeyEventResult.handled;
              } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                _goNext();
                return KeyEventResult.handled;
              } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                _goPrev();
                return KeyEventResult.handled;
              }
            }
            return KeyEventResult.ignored;
          },
          child: Row(
            children: [
              Expanded(
                child: Stack(
          children: [
            // Main Image Viewer in Rest Area (Expands edge-to-edge in Fullscreen)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              top: restTop,
              bottom: restBottom,
              left: restHorizontal,
              right: restHorizontal,
              child: GestureDetector(
                onTap: () {
                  if (_isFullScreen) _toggleFullScreen();
                },
                child: Listener(
                  onPointerDown: (e) {
                    _activePointers.add(e.pointer);
                    if (_activePointers.length >= 2 && !_isInteracting) {
                      setState(() {
                        _isInteracting = true;
                      });
                    }
                  },
                  onPointerUp: (e) {
                    _activePointers.remove(e.pointer);
                    if (_activePointers.length < 2 && _currentZoom <= 1.01 && _isInteracting) {
                      setState(() {
                        _isInteracting = false;
                      });
                    }
                  },
                  onPointerCancel: (e) {
                    _activePointers.remove(e.pointer);
                    if (_activePointers.length < 2 && _currentZoom <= 1.01 && _isInteracting) {
                      setState(() {
                        _isInteracting = false;
                      });
                    }
                  },
                  child: PageView.builder(
                    controller: _pageController,
                    itemCount: _files.length,
                    physics: (_currentZoom > 1.01 || _isInteracting)
                        ? const NeverScrollableScrollPhysics()
                        : const PageScrollPhysics(parent: BouncingScrollPhysics()),
                    onPageChanged: (idx) {
                      setState(() {
                        _currentIndex = idx;
                        _activePointers.clear();
                        _transformController.value = Matrix4.identity();
                        _currentZoom = 1.0;
                        _isInteracting = false;
                      });
                      _preloadAdjacent(idx);
                    },
                    itemBuilder: (context, index) {
                      final path = _files[index];
                      return Listener(
                        key: ValueKey<String>(path),
                        onPointerSignal: (pointerSignal) {
                          if (pointerSignal is PointerScrollEvent) {
                            if (HardwareKeyboard.instance.isShiftPressed) {
                              final delta = pointerSignal.scrollDelta.dy;
                              double newZoom = _currentZoom - (delta / 500);
                              newZoom = newZoom.clamp(1.0, 5.0);
                              _setZoom(newZoom);
                            }
                          }
                        },
                        child: GestureDetector(
                          onDoubleTapDown: _handleDoubleTap,
                          child: MouseRegion(
                            cursor: _isDesktopOrWeb
                                ? (_isDragging ? SystemMouseCursors.grabbing : SystemMouseCursors.grab)
                                : MouseCursor.defer,
                            child: InteractiveViewer(
                              transformationController:
                                  index == _currentIndex ? _transformController : null,
                              minScale: 1.0,
                              maxScale: 5.0,
                              onInteractionStart: (details) {
                                if (mounted) {
                                  setState(() {
                                    _isDragging = true;
                                    _isInteracting = true;
                                  });
                                }
                              },
                              onInteractionEnd: (details) {
                                if (mounted) {
                                  setState(() {
                                    _isDragging = false;
                                    if (_currentZoom <= 1.02) {
                                      _transformController.value = Matrix4.identity();
                                      _currentZoom = 1.0;
                                      _isInteracting = false;
                                    } else if (_activePointers.length < 2) {
                                      _isInteracting = false;
                                    }
                                  });
                                }
                              },
                              child: Hero(
                                tag: index == _currentIndex ? path : 'preview_$path',
                                child: Center(
                                  child: _buildImage(context, path),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),

            // Exit Fullscreen Button
            if (_isFullScreen)
              Positioned(
                bottom: 24,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Center(
                    child: Opacity(
                      opacity: 0.5,
                      child: _ExitFullScreenButton(onTap: _toggleFullScreen),
                    ),
                  ),
                ),
              ),

            // Left / Right Navigation Arrows (Desktop / Web)
            if (!_isFullScreen && _isDesktopOrWeb && _currentIndex > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: _NavArrowButton(
                    icon: SnapSymbols.chevron_left,
                    tooltip: 'Previous Image',
                    onTap: _goPrev,
                  ),
                ),
              ),
            if (!_isFullScreen && _isDesktopOrWeb && _currentIndex < _files.length - 1)
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: _NavArrowButton(
                    icon: SnapSymbols.chevron_right,
                    tooltip: 'Next Image',
                    onTap: _goNext,
                  ),
                ),
              ),

            // Zoom UI (Capsule + Slider)
            if (!_isFullScreen)
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.only(bottom: isWide ? 32.0 : (MediaQuery.of(context).padding.bottom + 90.0)),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 300),
                    opacity: _showZoomCapsule ? 1.0 : 0.0,
                    child: IgnorePointer(
                      ignoring: !_showZoomCapsule,
                      child: Container(
                        height: 48,
                        width: _isDesktopOrWeb ? 400 : null,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: const Color(0x33FFFFFF)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${(_currentZoom * 100).toInt()}%',
                              style: const TextStyle(
                                fontFamily: 'JetBrains Mono',
                                color: Colors.white,
                                fontSize: 13,
                              ),
                            ),
                            if (_isDesktopOrWeb) ...[
                              const SizedBox(width: 16),
                              const Icon(SnapSymbols.zoom_out, color: Colors.white70, size: 20),
                              Expanded(
                                child: Slider(
                                  value: _currentZoom.clamp(1.0, 5.0).toDouble(),
                                  min: 1.0,
                                  max: 5.0,
                                  activeColor: const Color(0xFFf89838),
                                  inactiveColor: Colors.white30,
                                  onChanged: (val) => _setZoom(val),
                                ),
                              ),
                              const Icon(SnapSymbols.zoom_in, color: Colors.white70, size: 20),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // Top Header & Tags Pane Overlay (Mobile or Selection Preview; PC has dedicated right pane)
            if (!_isFullScreen && !isPcLayout)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _wrapZoomNavBlur(
                  Container(
                    decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.8),
                        Colors.black.withValues(alpha: 0.5),
                        Colors.transparent,
                      ],
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Header Bar
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: Row(
                            children: [
                              // Back button
                              _RoundBackButton(
                                tooltip: _isDesktopOrWeb ? 'Back (Esc)' : 'Back',
                                onTap: () => Navigator.of(context).pop(),
                              ),
                              const Spacer(),

                              // Selection Preview Checkbox OR Mobile Header Actions
                              if (widget.isSelectionPreview) ...[
                                _PreviewActionButton(
                                  icon: SnapSymbols.info_outline,
                                  tooltip: _isDesktopOrWeb ? 'Info (I)' : 'Info',
                                  onTap: _showInfoDialog,
                                ),
                                const SizedBox(width: 8),
                                Builder(
                                  builder: (context) {
                                    final currentPath = _files.isNotEmpty && _currentIndex < _files.length
                                        ? _files[_currentIndex]
                                        : '';
                                    Widget buildCheckbox() {
                                      final isSelected = widget.isPathSelected?.call(currentPath) ?? false;
                                      final sc = context.snapgroveColors;
                                      return Tooltip(
                                        message: isSelected ? 'Deselect image' : 'Select image',
                                        child: Material(
                                          color: Colors.black.withValues(alpha: 0.65),
                                          borderRadius: BorderRadius.circular(10),
                                          clipBehavior: Clip.antiAlias,
                                          child: InkWell(
                                            onTap: currentPath.isEmpty
                                                ? null
                                                : () {
                                                    widget.onToggleSelection?.call(currentPath);
                                                    setState(() {});
                                                  },
                                            child: Container(
                                              width: 38,
                                              height: 38,
                                              decoration: BoxDecoration(
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(
                                                  color: isSelected ? sc.accent : Colors.white.withValues(alpha: 0.45),
                                                  width: 1.5,
                                                ),
                                              ),
                                              child: Icon(
                                                isSelected ? SnapSymbols.check_circle : SnapSymbols.check_box_outline_blank,
                                                size: 20,
                                                color: isSelected ? sc.accent : Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    }

                                    if (widget.selectionListenable != null) {
                                      return ListenableBuilder(
                                        listenable: widget.selectionListenable!,
                                        builder: (_, _) => buildCheckbox(),
                                      );
                                    }
                                    return buildCheckbox();
                                  },
                                ),
                              ] else ...[
                                if (_recentMoveCount > 0) ...[
                                  _buildMoveSuccessBadge(),
                                  const SizedBox(width: 6),
                                ],
                                // Solid Create Folder icon button
                                Tooltip(
                                  message: 'Create folder',
                                  child: Material(
                                    color: const Color(0xFFf89838),
                                    borderRadius: BorderRadius.circular(9),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: _showCreateFolderDialog,
                                      child: const SizedBox(
                                        width: 36,
                                        height: 36,
                                        child: Icon(
                                          SnapSymbols.create_new_folder_outlined,
                                          size: 19,
                                          color: Colors.black,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _PreviewActionButton(
                                  icon: SnapSymbols.info,
                                  tooltip: 'Info',
                                  onTap: _showInfoDialog,
                                ),
                                const SizedBox(width: 8),
                                _PreviewActionButton(
                                  icon: SnapSymbols.more_vert,
                                  tooltip: 'More options',
                                  onTap: () => _showPreviewMoreMenu(context),
                                ),
                              ],
                            ],
                          ),
                        ),

                        // Categories / Tags Pane (hidden in selection preview mode)
                        if (!widget.isSelectionPreview)
                          Padding(
                          padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
                          child: Row(
                            children: [
                              if (isWide) ...[
                                _CreateFolderPillButton(
                                  onTap: _showCreateFolderDialog,
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: SizedBox(
                                  height: 40,
                                  child: Row(
                                    children: [
                                      if (_canScrollTagsLeft) ...[
                                        _ScrollIndicatorArrow(
                                          direction: AxisDirection.left,
                                          isVisible: _canScrollTagsLeft,
                                          onTap: () => _scrollTags(-140),
                                        ),
                                        const SizedBox(width: 4),
                                      ],
                                      Expanded(
                                        child: Builder(
                                          builder: (context) {
                                            final currentPath = _files.isNotEmpty && _currentIndex < _files.length
                                                ? _files[_currentIndex]
                                                : '';
                                            final currentTag = _getSubfolderTag(currentPath);
                                            final showRoot = currentTag != null;
                                            final visibleTags = _subfolders
                                                .where((t) => !isQueueFolderName(t))
                                                .toList();
                                            return ListView.separated(
                                              controller: _tagsScrollController,
                                              scrollDirection: Axis.horizontal,
                                              physics: const BouncingScrollPhysics(),
                                              itemCount: visibleTags.length + (showRoot ? 1 : 0),
                                              separatorBuilder: (_, _) => const SizedBox(width: 8),
                                              itemBuilder: (context, index) {
                                                if (showRoot && index == 0) {
                                                  return _CategoryPillChip(
                                                    label: 'ROOT',
                                                    isRoot: true,
                                                    isEnabled: true,
                                                    onTap: () => _moveImageToFolder('ROOT'),
                                                  );
                                                }
                                                final tag = visibleTags[showRoot ? index - 1 : index];
                                                final isEnabled = currentTag == null || currentTag.toLowerCase() != tag.toLowerCase();
                                                final hasSub = _cachedFolderTree?.findByRelPath(tag)?.hasChildren ?? false;
                                                final isQueue = isQueueFolderName(tag);
                                                return _CategoryPillChip(
                                                  label: displayFolderName(tag),
                                                  isEnabled: isEnabled,
                                                  isQueue: isQueue,
                                                  hasSubfolders: hasSub,
                                                  tooltip: isEnabled ? null : 'This image is already in ${displayFolderName(tag)}',
                                                  onTap: null,
                        onTapAt: isEnabled ? (pos) => _moveImageToFolder(tag, anchorPosition: pos) : null,
                                                  onRename: (pos) => _showTagSubfoldersMenu(context, tag, pos),
                                                );
                                              },
                                            );
                                          },
                                        ),
                                      ),
                                      if (_canScrollTagsRight) ...[
                                        const SizedBox(width: 4),
                                        _ScrollIndicatorArrow(
                                          direction: AxisDirection.right,
                                          isVisible: _canScrollTagsRight,
                                          onTap: () => _scrollTags(140),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ),
              ),

            // Slow operation fallback floating card (after 3s)
            if (_showSlowOperationCard)
              _buildSlowOperationFloatingCard(),
          ],
        ),
              ),
              if (!_isFullScreen && isPcLayout) _buildPcRightPane(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPcRightPane(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    final currentPath = _files.isNotEmpty && _currentIndex < _files.length ? _files[_currentIndex] : '';
    final currentTag = _getSubfolderTag(currentPath);
    final showRoot = currentTag != null;
    final queueFolderName = resolveExistingQueueFolderName(_subfolders);
    final queueEnabled = currentTag == null ||
        currentTag.toLowerCase() != queueFolderName.toLowerCase();

    return Container(
      width: 300,
      decoration: BoxDecoration(
        color: sc.surfaceElevated,
        border: Border(
          left: BorderSide(color: sc.hairline),
        ),
      ),
      child: SafeArea(
        left: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Row 1: Fixed Back on far left, square Share / Info / Copy on right
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
              child: Row(
                children: [
                  _RoundBackButton(
                    tooltip: 'Back (Esc)',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 6),
                  if (_recentMoveCount > 0) _buildMoveSuccessBadge(),
                  const Spacer(),
                  _PcSquareIconButton(
                    icon: SnapSymbols.share_outlined,
                    tooltip: 'Share',
                    onTap: _shareCurrentImage,
                  ),
                  const SizedBox(width: 8),
                  _PcSquareIconButton(
                    icon: SnapSymbols.info,
                    tooltip: 'Info (i)',
                    onTap: _showInfoDialog,
                  ),
                  const SizedBox(width: 8),
                  _PcSquareIconButton(
                    icon: SnapSymbols.content_copy,
                    tooltip: 'Copy image',
                    onTap: _copyCurrentImage,
                  ),
                ],
              ),
            ),

            // Row 2: Tonal rose Del capsule on left, M3 expressive solid white grouped Undo/Move/Full on right
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
              child: Row(
                children: [
                  Tooltip(
                    message: 'Delete',
                    child: Material(
                      color: sc.deleteRed.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        hoverColor: sc.deleteRed.withValues(alpha: 0.12),
                        splashColor: sc.deleteRed.withValues(alpha: 0.2),
                        onTap: _confirmDelete,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(SnapSymbols.delete_outline, size: 18, color: sc.deleteRed),
                              const SizedBox(width: 6),
                              Text(
                                'Del',
                                style: TextStyle(
                                  fontFamily: 'JetBrains Mono',
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: sc.deleteRed,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Container(
                    decoration: BoxDecoration(
                      color: isDark ? sc.surfaceMuted : sc.surfaceSubtle,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: sc.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _PcGroupedIconButton(
                          icon: _showUndoSuccessTick ? SnapSymbols.check_circle : SnapSymbols.undo,
                          iconColor: _showUndoSuccessTick
                              ? const Color(0xFF22C55E)
                              : (_undoStack.isNotEmpty && !_isUndoing
                                  ? (isDark ? Colors.white : Colors.black87)
                                  : sc.dim.withValues(alpha: 0.45)),
                          tooltip: _showUndoSuccessTick ? 'Restored' : 'Undo',
                          onTap: (_undoStack.isNotEmpty && !_isUndoing && !_showUndoSuccessTick)
                              ? _undoLastMove
                              : null,
                        ),
                        Container(width: 1, height: 20, color: sc.hairline),
                        _PcGroupedIconButton(
                          icon: SnapSymbols.drive_file_move_outlined,
                          tooltip: 'Move to folder',
                          onTap: _openMoveToTreePicker,
                        ),
                        Container(width: 1, height: 20, color: sc.hairline),
                        _PcGroupedIconButton(
                          icon: SnapSymbols.fullscreen,
                          tooltip: 'Fullscreen (f)',
                          onTap: _toggleFullScreen,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            Divider(height: 1, color: sc.hairline),

            // Create Folder + Queue + 2-column folder grid
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: _CreateFolderPillButton(
                      onTap: _showCreateFolderDialog,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _CategoryPillChip(
                    label: 'Queue',
                    isQueue: true,
                    isEnabled: queueEnabled,
                    tooltip: queueEnabled
                        ? 'Move to Queue'
                        : 'This image is already in Queue',
                    onTap: queueEnabled
                        ? () => _moveImageToFolder(queueFolderName)
                        : null,
                  ),
                ],
              ),
            ),
            Expanded(
              child: Builder(
                builder: (context) {
                  final wideTags = _subfolders
                      .where((t) => !isQueueFolderName(t))
                      .toList();
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio:
                          2.6 / MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.35),
                    ),
                    itemCount: wideTags.length + (showRoot ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (showRoot && index == 0) {
                        return _CategoryPillChip(
                          label: 'ROOT',
                          isRoot: true,
                          isEnabled: true,
                          onTap: () => _moveImageToFolder('ROOT'),
                        );
                      }
                      final tag = wideTags[showRoot ? index - 1 : index];
                  final isEnabled = currentTag == null || currentTag.toLowerCase() != tag.toLowerCase();
                      final hasSub = _cachedFolderTree?.findByRelPath(tag)?.hasChildren ?? false;
                      final isQueue = isQueueFolderName(tag);
                      return _CategoryPillChip(
                        label: displayFolderName(tag),
                        isEnabled: isEnabled,
                        isQueue: isQueue,
                        hasSubfolders: hasSub,
                        tooltip: isEnabled ? null : 'This image is already in ${displayFolderName(tag)}',
                        onTap: null,
                        onTapAt: isEnabled ? (pos) => _moveImageToFolder(tag, anchorPosition: pos) : null,
                        onRename: (pos) => _showTagSubfoldersMenu(context, tag, pos),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSlowOperationFloatingCard() {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Positioned(
      bottom: 80 + bottomInset,
      left: 16,
      right: 16,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 380),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: sc.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: sc.border,
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFf89838)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _slowOperationStatus ?? 'Moving image...',
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    minHeight: 4,
                    backgroundColor: const Color(0xFFf89838).withValues(alpha: 0.15),
                    valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFf89838)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _wrapZoomNavBlur(Widget child) {
    if (_currentZoom > 1.01 && !AppBlur.isBlurDisabled) {
      return ClipRect(
        child: BackdropFilter(
          filter: AppBlur.filter(sigmaX: 16, sigmaY: 16)!,
          child: child,
        ),
      );
    }
    return child;
  }

  Widget _buildBottomActionBar() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    return _wrapZoomNavBlur(
      Container(
        decoration: BoxDecoration(
        color: (isDark ? const Color(0xFF0A0A0B) : Colors.white).withValues(alpha: 0.95),
        border: Border(top: BorderSide(color: sc.hairline)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.12),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: widget.isSelectionPreview
                ? [
                    Expanded(
                      child: _BottomBarAction(
                        icon: SnapSymbols.chevron_left,
                        label: 'Previous',
                        onTap: _currentIndex > 0 ? _goPrev : null,
                      ),
                    ),
                    Expanded(
                      child: _BottomBarAction(
                        icon: SnapSymbols.info,
                        label: 'Info',
                        onTap: _showInfoDialog,
                      ),
                    ),
                    Expanded(
                      child: _BottomBarAction(
                        icon: SnapSymbols.chevron_right,
                        label: 'Next',
                        onTap: _currentIndex < _files.length - 1 ? _goNext : null,
                      ),
                    ),
                  ]
                : [
                    Expanded(
                      child: _BottomBarAction(
                        icon: SnapSymbols.delete_outline,
                        label: 'Bin',
                        isDestructive: true,
                        onTap: _confirmDelete,
                      ),
                    ),
                    Expanded(
                      child: _BottomBarAction(
                        icon: _showUndoSuccessTick ? SnapSymbols.check_circle : SnapSymbols.undo,
                        iconColorOverride: _showUndoSuccessTick ? const Color(0xFF22C55E) : null,
                        label: _showUndoSuccessTick ? 'Restored' : 'Undo',
                        onTap: (_undoStack.isNotEmpty && !_isUndoing && !_showUndoSuccessTick)
                            ? _undoLastMove
                            : null,
                      ),
                    ),
                    Expanded(
                      child: _BottomBarAction(
                        icon: SnapSymbols.drive_file_move_outlined,
                        label: 'Move',
                        onTap: _openMoveToTreePicker,
                      ),
                    ),
                    Expanded(
                      child: _BottomBarAction(
                        icon: SnapSymbols.snooze,
                        iconColorOverride: kQueueFolderColor,
                        label: 'Queue',
                        onTap: () => _moveImageToFolder(
                          resolveExistingQueueFolderName(_subfolders),
                          skipSubfolderPrompt: true,
                        ),
                      ),
                    ),
                    Expanded(
                      child: _BottomBarAction(
                        icon: _isFullScreen ? SnapSymbols.fullscreen_exit : SnapSymbols.fullscreen,
                        label: 'Fullscreen',
                        onTap: _toggleFullScreen,
                      ),
                    ),
                    ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildImage(BuildContext context, String path) {
    return _PreviewImageTile(key: ValueKey<String>(path), path: path);
  }
}

class _PreviewImageTile extends StatefulWidget {
  final String path;
  const _PreviewImageTile({super.key, required this.path});

  @override
  State<_PreviewImageTile> createState() => _PreviewImageTileState();
}

class _PreviewImageTileState extends State<_PreviewImageTile> {
  static final Map<String, Uint8List> _previewCache = {};
  static final List<String> _cacheKeys = [];
  static const int _maxCacheSize = 25;

  Uint8List? _bytes;
  bool _hasError = false;

  static bool isCached(String path) => _previewCache.containsKey(path);

  static void clearAllCache() {
    _previewCache.clear();
    _cacheKeys.clear();
  }

  static void clearCache(String key) {
    _previewCache.remove(key);
    _cacheKeys.remove(key);
  }

  static void addToCache(String key, Uint8List bytes) {
    if (_cacheKeys.length >= _maxCacheSize) {
      final oldest = _cacheKeys.removeAt(0);
      _previewCache.remove(oldest);
    }
    _previewCache[key] = bytes;
    _cacheKeys.remove(key);
    _cacheKeys.add(key);
  }

  static void _touchCache(String key) {
    _cacheKeys.remove(key);
    _cacheKeys.add(key);
  }

  @override
  void initState() {
    super.initState();
    _loadImage();
  }

  @override
  void didUpdateWidget(_PreviewImageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _bytes = null;
      _hasError = false;
      _loadImage();
    }
  }

  void _loadImage() {
    if (!kIsWeb && !widget.path.startsWith('content://')) {
      return;
    }

    if (_previewCache.containsKey(widget.path)) {
      _touchCache(widget.path);
      _bytes = _previewCache[widget.path];
      _hasError = false;
      return;
    }

    _bytes = null;
    _hasError = false;

    final targetPath = widget.path;
    locator<FileService>().readFile(targetPath).then((bytes) {
      if (!mounted || widget.path != targetPath) return;
      if (bytes != null && bytes.isNotEmpty) {
        addToCache(targetPath, bytes);
        setState(() {
          _bytes = bytes;
          _hasError = false;
        });
      } else {
        setState(() {
          _hasError = true;
        });
      }
    }).catchError((_) {
      if (!mounted || widget.path != targetPath) return;
      setState(() {
        _hasError = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fgColor = isDark ? Colors.white : Colors.black;

    if (!kIsWeb && !widget.path.startsWith('content://')) {
      return Image.file(
        File(widget.path),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) {
          return Icon(SnapSymbols.broken_image, size: 100, color: fgColor);
        },
      );
    }

    if (_bytes != null) {
      return Image.memory(
        _bytes!,
        fit: BoxFit.contain,
        gaplessPlayback: true,
      );
    }

    if (_hasError) {
      return Icon(SnapSymbols.broken_image, size: 100, color: fgColor);
    }

    return Center(
      child: CircularProgressIndicator(color: fgColor),
    );
  }
}

class _RoundBackButton extends StatefulWidget {
  final VoidCallback onTap;
  final String? tooltip;

  const _RoundBackButton({required this.onTap, this.tooltip});

  @override
  State<_RoundBackButton> createState() => _RoundBackButtonState();
}

class _RoundBackButtonState extends State<_RoundBackButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    final iconColor = isDark ? Colors.white : Colors.black;
    final Widget button = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: _isHovered ? sc.surfaceMuted : sc.iconBg,
          shape: BoxShape.circle,
          border: Border.all(color: sc.iconBorder),
        ),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: widget.onTap,
            hoverColor: Colors.transparent,
            splashColor: sc.rippleColor,
            highlightColor: sc.menuHover,
            child: Center(
              child: Icon(
                SnapSymbols.arrow_back_ios_new,
                size: 18,
                color: iconColor,
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null) {
      return Tooltip(message: widget.tooltip!, child: button);
    }
    return button;
  }
}

class _PreviewActionButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _PreviewActionButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  State<_PreviewActionButton> createState() => _PreviewActionButtonState();
}

class _PreviewActionButtonState extends State<_PreviewActionButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final Color bgColor = _isHovered
        ? Colors.white.withValues(alpha: 0.18)
        : const Color(0xFF242424).withValues(alpha: 0.9);

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: bgColor,
            shape: BoxShape.circle,
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: widget.onTap,
              hoverColor: Colors.transparent,
              splashColor: Colors.white.withValues(alpha: 0.25),
              highlightColor: Colors.white.withValues(alpha: 0.1),
              child: Center(
                child: Icon(
                  widget.icon,
                  size: 19,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavArrowButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _NavArrowButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  State<_NavArrowButton> createState() => _NavArrowButtonState();
}

class _NavArrowButtonState extends State<_NavArrowButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: _isHovered
                ? sc.surfaceMuted
                : sc.iconBg.withValues(alpha: 0.9),
            shape: BoxShape.circle,
            border: Border.all(
              color: _isHovered ? sc.accent.withValues(alpha: 0.5) : sc.iconBorder,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.12),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: widget.onTap,
              hoverColor: Colors.transparent,
              splashColor: sc.rippleColor,
              highlightColor: sc.menuHover,
              child: Center(
                child: Icon(
                  widget.icon,
                  size: 26,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExitFullScreenButton extends StatefulWidget {
  final VoidCallback onTap;

  const _ExitFullScreenButton({required this.onTap});

  @override
  State<_ExitFullScreenButton> createState() => _ExitFullScreenButtonState();
}

class _ExitFullScreenButtonState extends State<_ExitFullScreenButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isDesktopOrWeb = kIsWeb || Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    return Tooltip(
      message: isDesktopOrWeb ? 'Exit Fullscreen (f)' : 'Exit Fullscreen',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: _isHovered
                ? const Color(0xFF383838).withValues(alpha: 0.95)
                : const Color(0xFF181818).withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _isHovered ? const Color(0x88FFFFFF) : const Color(0x33FFFFFF),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              splashColor: Colors.white.withValues(alpha: 0.2),
              hoverColor: Colors.transparent,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(SnapSymbols.fullscreen_exit, size: 18, color: Colors.white),
                    SizedBox(width: 6),
                    Text(
                      'Exit',
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScrollIndicatorArrow extends StatefulWidget {
  final AxisDirection direction;
  final bool isVisible;
  final VoidCallback onTap;

  const _ScrollIndicatorArrow({
    required this.direction,
    required this.isVisible,
    required this.onTap,
  });

  @override
  State<_ScrollIndicatorArrow> createState() => _ScrollIndicatorArrowState();
}

class _ScrollIndicatorArrowState extends State<_ScrollIndicatorArrow> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.isVisible) return const SizedBox.shrink();

    final isLeft = widget.direction == AxisDirection.left;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: _isHovered
              ? const Color(0xFF3E3E3E).withValues(alpha: 0.95)
              : const Color(0xFF222222).withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: _isHovered ? const Color(0x66FFFFFF) : const Color(0x28FFFFFF),
          ),
        ),
        child: Material(
          color: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: widget.onTap,
            hoverColor: Colors.transparent,
            splashColor: Colors.white.withValues(alpha: 0.2),
            child: Center(
              child: Icon(
                isLeft ? SnapSymbols.chevron_left : SnapSymbols.chevron_right,
                size: 18,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CreateFolderPillButton extends StatefulWidget {
  final VoidCallback onTap;

  const _CreateFolderPillButton({required this.onTap});

  @override
  State<_CreateFolderPillButton> createState() => _CreateFolderPillButtonState();
}

class _CreateFolderPillButtonState extends State<_CreateFolderPillButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    const Color defaultBg = Color(0xFFf89838);
    const Color hoverBg = Color(0xFFe68524);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: _isHovered
              ? [
                  BoxShadow(
                    color: const Color(0xFFf89838).withValues(alpha: 0.35),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: _isHovered ? hoverBg : defaultBg,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            splashColor: Colors.black.withValues(alpha: 0.25),
            highlightColor: Colors.black.withValues(alpha: 0.12),
            hoverColor: Colors.transparent,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(SnapSymbols.create_new_folder, size: 14, color: Colors.black),
                  SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Create Folder',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.black,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryPillChip extends StatefulWidget {
  final String label;
  final VoidCallback? onTap;
  final void Function(Offset?)? onTapAt;
  final bool isRoot;
  final bool isQueue;
  final bool hasSubfolders;
  final bool isEnabled;
  final String? tooltip;
  final void Function(Offset?)? onRename;

  const _CategoryPillChip({
    required this.label,
    required this.onTap,
    this.onTapAt,
    this.isRoot = false,
    this.isQueue = false,
    this.hasSubfolders = false,
    this.isEnabled = true,
    this.tooltip,
    this.onRename,
  });

  @override
  State<_CategoryPillChip> createState() => _CategoryPillChipState();
}

class _CategoryPillChipState extends State<_CategoryPillChip> {
  bool _isHovered = false;
  bool _showClickedTick = false;
  Timer? _tickTimer;
  Offset? _lastTapGlobalPos;

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }

  void _handleTap() {
    if (locator.isRegistered<FeedbackService>()) {
      unawaited(locator<FeedbackService>().onTagClick());
    }
    _tickTimer?.cancel();
    setState(() => _showClickedTick = true);
    _tickTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _showClickedTick = false);
    });
    if (widget.onTapAt != null) {
      final box = context.findRenderObject() as RenderBox?;
      final anchor = _lastTapGlobalPos ?? box?.localToGlobal(Offset(0, box.size.height + 6));
      widget.onTapAt!(anchor);
    } else {
      widget.onTap?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    final isPcOrWeb = kIsWeb || defaultTargetPlatform != TargetPlatform.android;
    final bool isEnabled = widget.isEnabled && (widget.onTap != null || widget.onTapAt != null);
    final Color bgColor;
    final Color borderColor;
    final Color contentColor;

    if (widget.isRoot) {
      if (!isEnabled) {
        bgColor = const Color(0xFFf89838).withValues(alpha: 0.06);
        borderColor = const Color(0xFFf89838).withValues(alpha: 0.2);
        contentColor = const Color(0xFFf89838).withValues(alpha: 0.35);
      } else {
        bgColor = _isHovered
            ? const Color(0xFFf89838).withValues(alpha: 0.35)
            : const Color(0xFFf89838).withValues(alpha: 0.22);
        borderColor = const Color(0xFFf89838);
        contentColor = const Color(0xFFf89838);
      }
    } else {
      if (!isEnabled) {
        bgColor = sc.surfaceElevated.withValues(alpha: 0.5);
        borderColor = sc.hairline;
        contentColor = sc.dim.withValues(alpha: 0.45);
      } else {
        bgColor = _isHovered ? sc.surfaceMuted : sc.iconBg;
        borderColor = _isHovered ? sc.accent.withValues(alpha: 0.45) : sc.border;
        contentColor = isDark ? Colors.white : Colors.black;
      }
    }

    Widget chip = MouseRegion(
      cursor: isEnabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) {
        if (isEnabled) setState(() => _isHovered = true);
      },
      onExit: (_) {
        if (isEnabled) setState(() => _isHovered = false);
      },
      child: AnimatedScale(
        scale: _isHovered && isEnabled ? 1.03 : 1.0,
        duration: const Duration(milliseconds: 220),
        curve: AppSprings.spatialFastCurve,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: AppSprings.spatialFastCurve,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: borderColor,
            ),
          ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: (isEnabled && isPcOrWeb && !widget.isRoot && widget.onRename != null)
              ? (details) => widget.onRename!(details.globalPosition)
              : null,
          child: Material(
            color: bgColor,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTapDown: (details) => _lastTapGlobalPos = details.globalPosition,
              onTap: isEnabled ? _handleTap : null,
              onLongPress: (isEnabled && !isPcOrWeb && !widget.isRoot && widget.onRename != null)
                  ? () {
                      final box = context.findRenderObject() as RenderBox?;
                      final offset = box?.localToGlobal(Offset(0, box.size.height + 6));
                      widget.onRename!(offset);
                    }
                  : null,
              splashColor: const Color(0xFFf89838).withValues(alpha: 0.35),
              highlightColor: const Color(0xFFf89838).withValues(alpha: 0.15),
              hoverColor: Colors.transparent,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      widget.isRoot
                          ? SnapSymbols.home_outlined
                          : (widget.isQueue ? SnapSymbols.snooze : SnapSymbols.folder_outlined),
                      size: 13,
                      color: widget.isQueue
                          ? (isEnabled ? kQueueFolderColor : kQueueFolderColor.withValues(alpha: 0.35))
                          : (widget.isRoot ? contentColor : (isEnabled ? (isDark ? Colors.white70 : Colors.black54) : contentColor)),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: contentColor,
                        ),
                      ),
                    ),
                    if (_showClickedTick) ...[
                      const SizedBox(width: 6),
                      Container(
                        width: 14,
                        height: 14,
                        decoration: const BoxDecoration(
                          color: Color(0xFF3B82F6),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          SnapSymbols.check,
                          size: 10,
                          color: Colors.white,
                        ),
                      ),
                    ] else if (widget.hasSubfolders) ...[
                      const SizedBox(width: 6),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: Color(0xFFF59E0B),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        ),
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      chip = Tooltip(
        message: widget.tooltip!,
        child: chip,
      );
    }

    return chip;
  }
}

class _BottomBarAction extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool isDestructive;
  final Color? iconColorOverride;

  const _BottomBarAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
    this.iconColorOverride,
  });

  @override
  State<_BottomBarAction> createState() => _BottomBarActionState();
}

class _BottomBarActionState extends State<_BottomBarAction> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    final bool isEnabled = widget.onTap != null;
    final Color iconColor = widget.iconColorOverride ??
        (!isEnabled
            ? (widget.isDestructive
                ? sc.deleteRed.withValues(alpha: 0.35)
                : sc.dim.withValues(alpha: 0.45))
            : (widget.isDestructive
                ? sc.deleteRed
                : (_isHovered ? const Color(0xFFf89838) : (isDark ? Colors.white : Colors.black))));

    return MouseRegion(
      cursor: isEnabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) {
        if (isEnabled) setState(() => _isHovered = true);
      },
      onExit: (_) {
        if (isEnabled) setState(() => _isHovered = false);
      },
      child: Material(
        color: (_isHovered && isEnabled)
            ? (widget.isDestructive
                ? sc.deleteRed.withValues(alpha: 0.12)
                : sc.menuHover)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: widget.onTap,
          splashColor: widget.isDestructive
              ? sc.deleteRed.withValues(alpha: 0.3)
              : const Color(0xFFf89838).withValues(alpha: 0.25),
          highlightColor: sc.menuHover,
          child: Tooltip(
            message: widget.label,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Icon(widget.icon, size: 24, color: iconColor),
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isPath;
  final Widget? trailing;

  const _DetailRow({
    required this.label,
    required this.value,
    this.isPath = false,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 95,
            child: Text(
              label,
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: sc.muted.withValues(alpha: 0.7),
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white : Colors.black87,
                height: 1.35,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 6),
            trailing!,
          ],
        ],
      ),
    );
  }
}

class _EditIconButton extends StatefulWidget {
  final String tooltip;
  final VoidCallback onTap;

  const _EditIconButton({
    required this.tooltip,
    required this.onTap,
  });

  @override
  State<_EditIconButton> createState() => _EditIconButtonState();
}

class _EditIconButtonState extends State<_EditIconButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: _isHovered
                ? sc.menuHover
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: widget.onTap,
              splashColor: sc.rippleColor,
              child: Center(
                child: Icon(
                  SnapSymbols.edit_outlined,
                  size: 14,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DialogCloseButton extends StatefulWidget {
  final VoidCallback onTap;

  const _DialogCloseButton({required this.onTap});

  @override
  State<_DialogCloseButton> createState() => _DialogCloseButtonState();
}

class _DialogCloseButtonState extends State<_DialogCloseButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: _isHovered ? sc.menuHover : Colors.transparent,
          shape: BoxShape.circle,
        ),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: widget.onTap,
            splashColor: sc.rippleColor,
            child: const Center(child: Icon(SnapSymbols.close, size: 18)),
          ),
        ),
      ),
    );
  }
}

class _DialogActionButton extends StatefulWidget {
  final String label;
  final bool isPrimary;
  final VoidCallback onTap;

  const _DialogActionButton({
    required this.label,
    required this.isPrimary,
    required this.onTap,
  });

  @override
  State<_DialogActionButton> createState() => _DialogActionButtonState();
}

class _DialogActionButtonState extends State<_DialogActionButton> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isActive = _isHovered || _isFocused;

    Color bg;
    Color fg;
    Color border;

    if (widget.isPrimary) {
      bg = isActive
          ? (isDark ? const Color(0xFFE0E0E0) : const Color(0xFF333333))
          : (isDark ? Colors.white : Colors.black);
      fg = isDark ? Colors.black : Colors.white;
      border = _isFocused ? sc.accent : Colors.transparent;
    } else {
      bg = isActive ? sc.surfaceMuted : Colors.transparent;
      fg = isDark ? Colors.white70 : Colors.black87;
      border = _isFocused ? sc.accent : sc.border;
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: widget.onTap,
            onFocusChange: (focused) => setState(() => _isFocused = focused),
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
            splashColor: sc.rippleColor,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                widget.label,
                style: AppTypography.button(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewMoreMenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isDark;
  final VoidCallback onTap;

  const _PreviewMoreMenuItem({
    required this.icon,
    required this.label,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    return InkWell(
      onTap: onTap,
      hoverColor: sc.menuHover,
      splashColor: sc.rippleColor,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PcSquareIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _PcSquareIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: sc.iconBg,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: sc.surfaceMuted,
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: sc.iconBorder),
            ),
            child: Icon(icon, size: 18, color: isDark ? Colors.white : Colors.black),
          ),
        ),
      ),
    );
  }
}

class _PcGroupedIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color? iconColor;

  const _PcGroupedIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        hoverColor: onTap != null
            ? (isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06))
            : Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Icon(
            icon,
            size: 18,
            color: iconColor ?? (isDark ? Colors.white : Colors.black87),
          ),
        ),
      ),
    );
  }
}

class _PreviewCreateFolderDialog extends StatefulWidget {
  const _PreviewCreateFolderDialog();

  @override
  State<_PreviewCreateFolderDialog> createState() =>
      _PreviewCreateFolderDialogState();
}

class _PreviewCreateFolderDialogState
    extends State<_PreviewCreateFolderDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Material(
            color: Colors.transparent,
            child: AppBlur(
              width: MediaQuery.of(context).size.width * 0.9 > 360 ? 360 : MediaQuery.of(context).size.width * 0.9,
              padding: const EdgeInsets.all(20),
              borderRadius: BorderRadius.circular(14),
              sigmaX: 20,
              sigmaY: 20,
              decoration: BoxDecoration(
                color: AppBlur.getBackgroundColor(sc.surfaceElevated.withValues(alpha: 0.88)),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: sc.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 30,
                    offset: const Offset(0, 15),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Create Folder',
                    style: AppTypography.heading(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _controller,
                    autofocus: true,
                    textCapitalization: TextCapitalization.sentences,
                    style: AppTypography.body(
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Folder name',
                      hintStyle: AppTypography.body(
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                        color: sc.muted.withValues(alpha: 0.6),
                      ),
                      filled: true,
                      fillColor: sc.surfaceMuted,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: sc.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: Color(0xFFf89838), width: 1.5),
                      ),
                    ),
                    onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      _DialogActionButton(
                        label: 'Cancel',
                        isPrimary: false,
                        onTap: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 8),
                      _DialogActionButton(
                        label: 'Create',
                        isPrimary: true,
                        onTap: () => Navigator.of(context).pop(_controller.text.trim()),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RenameImageDialog extends StatefulWidget {
  final String initialName;

  const _RenameImageDialog({required this.initialName});

  @override
  State<_RenameImageDialog> createState() => _RenameImageDialogState();
}

class _RenameImageDialogState extends State<_RenameImageDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Material(
            color: Colors.transparent,
            child: AppBlur(
              width: MediaQuery.of(context).size.width * 0.88 > 360 ? 360 : MediaQuery.of(context).size.width * 0.88,
              padding: const EdgeInsets.all(20),
              borderRadius: BorderRadius.circular(14),
              sigmaX: 20,
              sigmaY: 20,
              decoration: BoxDecoration(
                color: AppBlur.getBackgroundColor(sc.surfaceElevated.withValues(alpha: 0.88)),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: sc.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 30,
                    offset: const Offset(0, 15),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Rename Image',
                    style: AppTypography.heading(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _controller,
                    autofocus: true,
                    textCapitalization: TextCapitalization.sentences,
                    style: AppTypography.body(
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                    ),
                    decoration: InputDecoration(
                      hintText: 'New file name',
                      hintStyle: AppTypography.body(
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                        color: sc.muted.withValues(alpha: 0.6),
                      ),
                      filled: true,
                      fillColor: sc.surfaceMuted,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: sc.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: Color(0xFFf89838), width: 1.5),
                      ),
                    ),
                    onSubmitted: (val) => Navigator.of(context).pop(val.trim()),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      _DialogActionButton(
                        label: 'Cancel',
                        isPrimary: false,
                        onTap: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 8),
                      _DialogActionButton(
                        label: 'Rename',
                        isPrimary: true,
                        onTap: () => Navigator.of(context).pop(_controller.text.trim()),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

