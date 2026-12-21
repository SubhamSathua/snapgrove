import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_constants.dart';
import '../core/locator.dart';
import '../services/bin_service.dart';
import '../services/notification_service.dart';
import '../services/share/share_service.dart';
import '../theme/app_theme.dart';
import '../theme/app_blur.dart';
import '../theme/app_typography.dart';
import '../theme/snap_symbols.dart';
import '../viewmodels/app_view_model.dart';
import '../viewmodels/bin_view_model.dart';
import 'widgets/delete_confirmation_sheet.dart';

class BinPreviewView extends StatefulWidget {
  final BinViewModel viewModel;
  final int initialIndex;
  final String? targetDirectory;

  const BinPreviewView({
    super.key,
    required this.viewModel,
    required this.initialIndex,
    this.targetDirectory,
  });

  @override
  State<BinPreviewView> createState() => _BinPreviewViewState();
}

class _BinPreviewViewState extends State<BinPreviewView> {
  late PageController _pageController;
  late List<BinFileInfo> _files;
  late int _currentIndex;
  bool _isFullScreen = false;

  late TransformationController _transformController;
  double _currentZoom = 1.0;
  Timer? _zoomCapsuleTimer;
  bool _showZoomCapsule = false;

  bool _isActionInProgress = false;
  final Map<String, Uint8List> _imageCache = {};
  final Map<String, Future<Uint8List?>> _inFlightReads = {};

  @override
  void initState() {
    super.initState();
    _files = List<BinFileInfo>.from(widget.viewModel.files);
    _currentIndex = widget.initialIndex.clamp(0, _files.isNotEmpty ? _files.length - 1 : 0);
    _pageController = PageController(initialPage: _currentIndex);
    _transformController = TransformationController();
    _transformController.addListener(_onZoomChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _preloadAdjacent(_currentIndex);
    });
  }

  Future<Uint8List?> _decryptFile(String path) {
    final cached = _imageCache[path];
    if (cached != null) return Future.value(cached);
    final existing = _inFlightReads[path];
    if (existing != null) return existing;
    final future = locator<BinService>().readDecryptedFile(path).then((bytes) {
      _inFlightReads.remove(path);
      if (bytes != null) {
        _imageCache[path] = bytes;
      }
      return bytes;
    }, onError: (Object _) {
      _inFlightReads.remove(path);
      return null;
    });
    _inFlightReads[path] = future;
    return future;
  }

  void _preloadAdjacent(int index) {
    for (final offset in [-1, 0, 1]) {
      final target = index + offset;
      if (target >= 0 && target < _files.length) {
        final file = _files[target];
        if (!_imageCache.containsKey(file.path)) {
          _decryptFile(file.path);
        }
      }
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    _transformController.dispose();
    _zoomCapsuleTimer?.cancel();
    super.dispose();
  }

  void _onZoomChanged() {
    final scale = _transformController.value.getMaxScaleOnAxis();
    if ((scale - _currentZoom).abs() < 0.01) return;

    if (mounted) {
      setState(() {
        _currentZoom = scale;
        _showZoomCapsule = true;
      });
      _zoomCapsuleTimer?.cancel();

      if (_currentZoom <= 1.01) {
        _zoomCapsuleTimer = Timer(const Duration(seconds: 2), () {
          if (mounted) {
            setState(() {
              _showZoomCapsule = false;
            });
          }
        });
      }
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

  void _toggleFullScreen() {
    setState(() {
      _isFullScreen = !_isFullScreen;
    });
  }

  void _goNext() {
    if (_currentIndex < _files.length - 1) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      );
    }
  }

  void _goPrev() {
    if (_currentIndex > 0) {
      _pageController.previousPage(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      );
    }
  }

  Future<void> _shareCurrentImage() async {
    if (_files.isEmpty) return;
    final file = _files[_currentIndex];
    final bytes = await _decryptFile(file.path);

    if (bytes != null) {
      final shared = await locator<ShareService>().shareImageFile(
        filePath: file.path,
        fileName: file.originalName,
        bytes: bytes,
      );

      if (!shared) {
        await Clipboard.setData(ClipboardData(text: file.originalName));
        locator<NotificationService>().showSnackBar('File name copied to clipboard');
      }
    }
  }

  void _removeCurrentFileFromList(String path) {
    _files.removeAt(_currentIndex);
    _imageCache.remove(path);
    _inFlightReads.remove(path);
    if (_files.isNotEmpty) {
      if (_currentIndex >= _files.length) {
        _currentIndex = _files.length - 1;
      }
      _transformController.value = Matrix4.identity();
      _currentZoom = 1.0;
      _showZoomCapsule = false;
      if (_pageController.hasClients) {
        _pageController.jumpToPage(_currentIndex);
      }
      _preloadAdjacent(_currentIndex);
    }
  }

  Future<void> _restoreCurrentImage() async {
    if (_files.isEmpty || _isActionInProgress) return;
    final file = _files[_currentIndex];
    String? target = widget.targetDirectory;
    if (target == null || target.isEmpty) {
      if (locator.isRegistered<AppViewModel>()) {
        final appVm = locator<AppViewModel>();
        target = appVm.screenshotDir ?? appVm.permanentScreenshotDir;
      }
    }
    setState(() => _isActionInProgress = true);
    try {
      final success = await widget.viewModel.restoreSingleFile(file.path, targetDirectory: target);
      if (!mounted) return;
      if (success) {
        setState(() {
          _removeCurrentFileFromList(file.path);
        });
        if (_files.isEmpty) {
          Navigator.of(context).pop();
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isActionInProgress = false);
      }
    }
  }

  Future<void> _confirmDeleteCurrentImage() async {
    if (_files.isEmpty || _isActionInProgress) return;
    final file = _files[_currentIndex];

    setState(() => _isActionInProgress = true);
    try {
      final choice = await DeleteConfirmationSheet.show(
        context,
        eyebrow: 'PERMANENT ACTION',
        title: 'Delete permanently?',
        message:
            '“${AppConstants.truncateFileName(file.originalName)}” will be permanently erased and cannot be recovered.',
        binLabel: 'Delete Forever',
        primaryLabel: 'Delete Forever',
        primaryValue: 'permanent',
        primaryDestructive: true,
        showSecondary: false,
      );

      if (choice == 'permanent' && mounted) {
        final success = await widget.viewModel.deleteSingleFile(file.path);
        if (!mounted) return;
        if (success) {
          setState(() {
            _removeCurrentFileFromList(file.path);
          });
          if (_files.isEmpty) {
            Navigator.of(context).pop();
          }
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isActionInProgress = false);
      }
    }
  }

  Future<ui.Size?> _resolveImageDimensions(String path) async {
    try {
      final bytes = await _decryptFile(path);
      if (bytes == null) return null;
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final size = ui.Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();
      return size;
    } catch (_) {
      return null;
    }
  }

  Future<void> _showFileInfoSheet(BinFileInfo file) async {
    if (_files.isEmpty) return;
    final dimensionsFuture = _resolveImageDimensions(file.path);
    final originalPath =
        file.parentBreadcrumb != null && file.parentBreadcrumb!.isNotEmpty
            ? '${file.parentBreadcrumb}/${file.folderName}'
            : file.folderName;
    final expiringSoon = file.daysRemaining <= 7;

    DateTime? createdDate;
    DateTime? modifiedDate;
    if (!kIsWeb) {
      try {
        final f = File(file.path);
        if (await f.exists()) {
          final stat = await f.stat();
          createdDate = stat.changed;
          modifiedDate = stat.modified;
        }
      } catch (_) {}
    }
    if (!mounted) return;

    String formatDate(DateTime? dt) {
      if (dt == null) return 'Unavailable';
      return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (sheetCtx) {
        final sc = sheetCtx.snapgroveColors;
        final isDark = Theme.of(sheetCtx).brightness == Brightness.dark;
        final primaryText = isDark ? Colors.white : Colors.black;

        return Container(
          decoration: BoxDecoration(
            color: sc.surfaceElevated,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            border: Border(top: BorderSide(color: sc.border)),
          ),
          padding: EdgeInsets.fromLTRB(
            20,
            14,
            20,
            20 + MediaQuery.paddingOf(sheetCtx).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: sc.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'File Details',
                    style: AppTypography.heading(
                      fontSize: 20,
                      color: primaryText,
                      height: 1.0,
                    ),
                  ),
                  GestureDetector(
                    onTap: () => Navigator.of(sheetCtx).pop(),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: sc.surfaceMuted,
                        shape: BoxShape.circle,
                        border: Border.all(color: sc.border),
                      ),
                      child: Center(
                        child: Icon(
                          SnapSymbols.close,
                          size: 15,
                          color: sc.muted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                decoration: BoxDecoration(
                  border: Border.symmetric(
                    horizontal: BorderSide(color: sc.border),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SheetDetailRow(
                      label: 'File',
                      value: file.originalName,
                    ),
                    Divider(height: 1, thickness: 1, color: sc.border),
                    _SheetDetailRow(
                      label: 'Original',
                      value: originalPath,
                    ),
                    Divider(height: 1, thickness: 1, color: sc.border),
                    _SheetDetailRow(
                      label: 'Created',
                      value: formatDate(createdDate),
                    ),
                    Divider(height: 1, thickness: 1, color: sc.border),
                    _SheetDetailRow(
                      label: 'Modified',
                      value: formatDate(modifiedDate),
                    ),
                    Divider(height: 1, thickness: 1, color: sc.border),
                    _SheetDetailRow(
                      label: 'Deleted',
                      value: file.formattedDeletedDate,
                    ),
                    Divider(height: 1, thickness: 1, color: sc.border),
                    _SheetDetailRow(
                      label: 'Auto-Delete',
                      value:
                          '${file.daysRemaining} day${file.daysRemaining == 1 ? '' : 's'} remaining',
                      valueColor: expiringSoon
                          ? const Color(0xFFFBBF24)
                          : primaryText,
                    ),
                    Divider(height: 1, thickness: 1, color: sc.border),
                    FutureBuilder<ui.Size?>(
                      future: dimensionsFuture,
                      builder: (context, snapshot) {
                        final dims = snapshot.data;
                        final sizeText = dims != null
                            ? '${dims.width.toInt()} × ${dims.height.toInt()} · ${file.formattedSize}'
                            : file.formattedSize;
                        return _SheetDetailRow(
                          label: 'Size',
                          value: sizeText,
                          valueColor: sc.muted,
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_files.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: const Center(
          child: Text('No images in bin', style: TextStyle(color: Colors.white, fontFamily: 'JetBrains Mono')),
        ),
      );
    }

    final currentFile = _files[_currentIndex];
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isDesktopOrWeb = kIsWeb || Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    final expiringSoon = currentFile.daysRemaining <= 7;

    return Scaffold(
      backgroundColor: Colors.black,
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
              _showFileInfoSheet(currentFile);
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              _goNext();
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              _goPrev();
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.delete ||
                event.logicalKey == LogicalKeyboardKey.backspace) {
              if (!_isActionInProgress) {
                _confirmDeleteCurrentImage();
              }
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: Stack(
        children: [
          // PageView with zoom
          GestureDetector(
            onTap: _toggleFullScreen,
            onDoubleTapDown: _handleDoubleTap,
            onDoubleTap: () {},
            child: PageView.builder(
              controller: _pageController,
              physics: _currentZoom > 1.01
                  ? const NeverScrollableScrollPhysics()
                  : const BouncingScrollPhysics(),
              itemCount: _files.length,
              onPageChanged: (index) {
                setState(() {
                  _currentIndex = index;
                  _transformController.value = Matrix4.identity();
                  _currentZoom = 1.0;
                });
                _preloadAdjacent(index);
              },
              itemBuilder: (context, index) {
                final file = _files[index];
                final cachedBytes = _imageCache[file.path];
                final fgColor = isDark ? Colors.white : Colors.black;
                return InteractiveViewer(
                  key: ValueKey<String>(file.path),
                  transformationController: _currentIndex == index ? _transformController : null,
                  minScale: 1.0,
                  maxScale: 5.0,
                  child: Center(
                    child: cachedBytes != null
                        ? Image.memory(
                            cachedBytes,
                            fit: BoxFit.contain,
                            errorBuilder: (ctx, err, stack) => Icon(
                              SnapSymbols.broken_image,
                              color: fgColor.withValues(alpha: 0.54),
                              size: 48,
                            ),
                          )
                        : FutureBuilder<Uint8List?>(
                            future: _decryptFile(file.path),
                            builder: (context, snapshot) {
                              if (snapshot.hasData && snapshot.data != null) {
                                return Image.memory(
                                  snapshot.data!,
                                  fit: BoxFit.contain,
                                  errorBuilder: (ctx, err, stack) => Icon(
                                    SnapSymbols.broken_image,
                                    color: fgColor.withValues(alpha: 0.54),
                                    size: 48,
                                  ),
                                );
                              }
                              if (snapshot.connectionState == ConnectionState.done) {
                                return Icon(
                                  SnapSymbols.broken_image,
                                  color: fgColor.withValues(alpha: 0.54),
                                  size: 48,
                                );
                              }
                              return Center(
                                child: CircularProgressIndicator(color: sc.accent, strokeWidth: 2),
                              );
                            },
                          ),
                  ),
                );
              },
            ),
          ),

          // Zoom capsule badge
          if (_showZoomCapsule)
            Positioned(
              top: MediaQuery.of(context).padding.top + 70,
              left: 0,
              right: 0,
              child: Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: BackdropFilter(
                    filter: AppBlur.filter(sigmaX: 10, sigmaY: 10)!,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      color: AppBlur.getBackgroundColor(Colors.black54),
                      child: Text(
                        '${(_currentZoom * 100).toInt()}%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontFamily: 'JetBrains Mono',
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // Top Floating Bar
          if (!_isFullScreen)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.55),
                      Colors.black.withValues(alpha: 0.20),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.55, 1.0],
                  ),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Left: Back Button
                        _BlurCircleButton(
                          size: 36,
                          icon: SnapSymbols.chevron_left,
                          iconSize: 20,
                          tooltip: isDesktopOrWeb ? 'Back (Esc)' : 'Back',
                          onTap: () => Navigator.of(context).pop(),
                        ),
                        const SizedBox(width: 8),
                        // Center: Frosted Metadata Pill
                        Expanded(
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 210),
                              child: AppBlur(
                                solidColor: const Color(0xFF0C0C0F),
                                blurOpacity: 0.72,
                                sigmaX: 12,
                                sigmaY: 12,
                                borderRadius: BorderRadius.circular(16),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.15),
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.35),
                                      blurRadius: 14,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      currentFile.originalName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: AppTypography.mono(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          '${currentFile.daysRemaining}d left',
                                          style: AppTypography.mono(
                                            fontSize: 9.5,
                                            fontWeight: expiringSoon
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                            color: expiringSoon
                                                ? const Color(0xFFFBBF24)
                                                : const Color(0xFFD4D4D8),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                          ),
                                          child: Text(
                                            '·',
                                            style: AppTypography.mono(
                                              fontSize: 9.5,
                                              color: Colors.white
                                                  .withValues(alpha: 0.30),
                                            ),
                                          ),
                                        ),
                                        Flexible(
                                          child: Text(
                                            currentFile.folderName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppTypography.mono(
                                              fontSize: 9.5,
                                              color: const Color(0xFFA1A1AA),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Right: Info + Share
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _BlurCircleButton(
                              size: 36,
                              icon: SnapSymbols.info_outline,
                              iconSize: 18,
                              tooltip: isDesktopOrWeb ? 'Info (i)' : 'Info',
                              onTap: () => _showFileInfoSheet(currentFile),
                            ),
                            const SizedBox(width: 6),
                            _BlurCircleButton(
                              size: 36,
                              icon: SnapSymbols.share,
                              iconSize: 18,
                              tooltip: 'Share',
                              onTap: _shareCurrentImage,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Prev / Next Floating Arrows
          if (_files.length > 1 && !_isFullScreen && _currentIndex > 0)
            Positioned(
              left: 10,
              top: 0,
              bottom: 0,
              child: Center(
                child: _BlurCircleButton(
                  size: 32,
                  icon: SnapSymbols.chevron_left,
                  iconSize: 18,
                  iconColor: Colors.white.withValues(alpha: 0.85),
                  tooltip: isDesktopOrWeb ? 'Previous (←)' : 'Previous',
                  onTap: _goPrev,
                ),
              ),
            ),
          if (_files.length > 1 && !_isFullScreen && _currentIndex < _files.length - 1)
            Positioned(
              right: 10,
              top: 0,
              bottom: 0,
              child: Center(
                child: _BlurCircleButton(
                  size: 32,
                  icon: SnapSymbols.chevron_right,
                  iconSize: 18,
                  iconColor: Colors.white.withValues(alpha: 0.85),
                  tooltip: isDesktopOrWeb ? 'Next (→)' : 'Next',
                  onTap: _goNext,
                ),
              ),
            ),

          // Bottom Floating Action Dock
          if (!_isFullScreen)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12 + MediaQuery.paddingOf(context).bottom,
              child: AppBlur(
                solidColor: const Color(0xFF0E0E11),
                blurOpacity: 0.94,
                sigmaX: 14,
                sigmaY: 14,
                borderRadius: BorderRadius.circular(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF26262C)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.75),
                      blurRadius: 32,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(6),
                child: Row(
                  children: [
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: _isActionInProgress
                            ? null
                            : _confirmDeleteCurrentImage,
                        borderRadius: BorderRadius.circular(12),
                        hoverColor: sc.deleteRed.withValues(alpha: 0.08),
                        splashColor: sc.deleteRed.withValues(alpha: 0.12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                SnapSymbols.delete_outline,
                                size: 16,
                                color: _isActionInProgress
                                    ? sc.deleteRed.withValues(alpha: 0.45)
                                    : sc.deleteRed,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Delete',
                                style: AppTypography.mono(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: _isActionInProgress
                                      ? sc.deleteRed.withValues(alpha: 0.45)
                                      : sc.deleteRed,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Material(
                        color: _isActionInProgress
                            ? sc.accent.withValues(alpha: 0.45)
                            : sc.accent,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          onTap: _isActionInProgress
                              ? null
                              : _restoreCurrentImage,
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  SnapSymbols.restore,
                                  size: 16,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'Restore to ${currentFile.folderName}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTypography.mono(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
        ),
      ),
    );
  }
}

class _BlurCircleButton extends StatelessWidget {
  final double size;
  final IconData icon;
  final double iconSize;
  final Color iconColor;
  final VoidCallback onTap;
  final String? tooltip;

  const _BlurCircleButton({
    this.size = 36,
    required this.icon,
    this.iconSize = 18,
    this.iconColor = Colors.white,
    required this.onTap,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final radius = size / 2;
    Widget button = AppBlur(
      width: size,
      height: size,
      solidColor: const Color(0xFF0C0C0F),
      blurOpacity: 0.58,
      sigmaX: 12,
      sigmaY: 12,
      borderRadius: BorderRadius.circular(radius),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          onTap: onTap,
          borderRadius: BorderRadius.circular(radius),
          child: Center(
            child: Icon(icon, color: iconColor, size: iconSize),
          ),
        ),
      ),
    );

    if (tooltip != null) {
      return Tooltip(message: tooltip!, child: button);
    }
    return button;
  }
}

class _SheetDetailRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _SheetDetailRow({
    required this.label,
    required this.value,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolvedValueColor =
        valueColor ?? (isDark ? Colors.white : Colors.black);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: AppTypography.mono(
              fontSize: 11,
              color: sc.muted,
            ),
          ),
          const SizedBox(width: 16),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: AppTypography.mono(
                fontSize: 11,
                color: resolvedValueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
