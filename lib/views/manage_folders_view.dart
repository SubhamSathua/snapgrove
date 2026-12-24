import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../core/app_log.dart';
import '../core/locator.dart';
import '../core/queue_utils.dart';
import '../core/system_ui_util.dart';
import '../models/folder_node.dart';
import '../models/move_transaction.dart';
import '../services/feedback_service.dart';
import '../services/file_service.dart';
import '../services/settings_service.dart';
import '../services/storage_service.dart';
import '../services/notification_service.dart';
import '../services/thumbnail_manager.dart';
import '../services/web_image_utils.dart';
import '../viewmodels/app_view_model.dart';
import '../viewmodels/gallery_view_model.dart';
import '../theme/app_theme.dart';
import '../theme/app_blur.dart';
import '../theme/app_springs.dart';
import '../theme/app_typography.dart';
import '../theme/snap_symbols.dart';
import 'settings_view.dart';
import 'theme_dialog.dart';
import 'widgets/delete_confirmation_sheet.dart';
import 'widgets/esc_back_scope.dart';
import 'widgets/folder_tree_picker_modal.dart';
import 'widgets/gallery_scroll_overlay.dart';
import 'widgets/grid_drag_select.dart';
import 'image_preview_view.dart';

// ─────────────────────────────────────────────────────────────────────────────
//  ManageFoldersView
// ─────────────────────────────────────────────────────────────────────────────

class ManageFoldersView extends StatefulWidget {
  final String rootPath;
  final String rootTitle;
  final String? initialRelPath;
  final FolderNode? initialTree;

  const ManageFoldersView({
    super.key,
    required this.rootPath,
    required this.rootTitle,
    this.initialRelPath,
    this.initialTree,
  });

  @override
  State<ManageFoldersView> createState() => _ManageFoldersViewState();
}

class _ManageFoldersViewState extends State<ManageFoldersView> {
  final _fileService = locator<FileService>();
  final _notificationService = locator<NotificationService>();
  final _thumbnailManager = ThumbnailManager();
  final ScrollController _scrollController = ScrollController();

  bool _isLoading = true;
  bool _isNavigatingFolder = false;
  bool _isMerging = false;
  String? _mergeStatus;
  bool _hasPendingMergeUndo = false;
  bool _isMoving = false;
  bool _isRestoringMove = false;
  int _moveProgressCurrent = 0;
  int _moveProgressTotal = 0;
  String? _moveTargetFolderName;
  int _navigationGeneration = 0;
  FolderNode? _rootTree;
  bool _isRootHidden = false;

  // Navigation stack within the tree: stores relPath (empty string = root)
  final List<String> _navigationStack = [''];

  // Current folder's images & multi-selection
  List<String> _currentImages = [];
  final Set<String> _selectedImagePaths = {};
  final ValueNotifier<int> _selectionVersion = ValueNotifier<int>(0);
  bool _isSelectionMode = false;
  String? _selectionAnchorPath;

  // Drag-to-select (Android)
  final GlobalKey _imageGridSliverKey = GlobalKey();
  final GlobalKey _scrollViewportKey = GlobalKey();
  GridDragSelectController? _dragSelectController;
  Set<String> _preDragSelection = {};

  // Move / Delete dust-fade & Undo restore glow state
  final Map<String, DustFadeKind> _fadingOutPaths = {};
  final Map<String, Timer> _dustFadeTimers = {};
  final Set<String> _restoringPaths = {};
  static const Duration _dustFadeDuration = Duration(milliseconds: 1000);

  // Image Grid Layout & Sort preferences (image-only)
  int? _userSelectedColumns;
  SortField _sortField = SortField.dateModified;
  SortOrder _sortOrder = SortOrder.descending;
  final Map<String, DateTime> _statDateCache = {};
  final Map<String, int> _statSizeCache = {};

  // List / Grid toggle — grid default on desktop, list default on Android
  bool _isGridView = !kIsWeb && defaultTargetPlatform != TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (widget.initialRelPath != null && widget.initialRelPath!.isNotEmpty) {
      _navigationStack.add(widget.initialRelPath!);
    }
    if (widget.initialTree != null) {
      _rootTree = widget.initialTree;
      _isLoading = false;
    }
    _scrollController.addListener(_onScroll);
    _dragSelectController = GridDragSelectController(
      scrollController: _scrollController,
      gridKey: _imageGridSliverKey,
      itemCount: () => _currentImages.length,
      crossAxisCount: () =>
          mounted ? _getEffectiveColumns(MediaQuery.sizeOf(context).width) : 3,
      mainAxisSpacing: _currentGridSpacing,
      crossAxisSpacing: _currentGridSpacing,
      horizontalPadding: 16.0,
      onRangeChanged: _onDragSelectRangeChanged,
      onDragStateChanged: () {
        if (mounted) setState(() {});
      },
    );
    _loadPreferences();
    _loadTreeAndCurrentLevel(silent: widget.initialTree != null);
  }

  @override
  void dispose() {
    _cancelDustFadeTimers();
    _dismissPendingMergeUndo();
    _dragSelectController?.dispose();
    _selectionVersion.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _cancelDustFadeTimers([Iterable<String>? paths]) {
    if (paths == null) {
      for (final timer in _dustFadeTimers.values) {
        timer.cancel();
      }
      _dustFadeTimers.clear();
      _fadingOutPaths.clear();
      return;
    }
    for (final path in paths) {
      _dustFadeTimers.remove(path)?.cancel();
      _fadingOutPaths.remove(path);
    }
  }

  void _startDustFade(Iterable<String> paths, DustFadeKind kind) {
    for (final path in paths) {
      _dustFadeTimers.remove(path)?.cancel();
      _restoringPaths.remove(path);
      _fadingOutPaths[path] = kind;
      _dustFadeTimers[path] = Timer(_dustFadeDuration, () {
        _dustFadeTimers.remove(path);
        if (!mounted) return;
        if (_fadingOutPaths[path] != kind) return;
        setState(() {
          _fadingOutPaths.remove(path);
          _currentImages.remove(path);
          _selectedImagePaths.remove(path);
          _selectionVersion.value++;
        });
      });
    }
  }

  Future<void> _loadPreferences() async {
    try {
      if (!locator.isRegistered<StorageService>()) return;
      final storage = locator<StorageService>();
      final savedCols = await storage.read('settings', 'manage_grid_columns');
      final savedField = await storage.read('settings', 'manage_sort_field');
      final savedOrder = await storage.read('settings', 'manage_sort_order');
      if (!mounted) return;
      setState(() {
        if (savedCols is int) _userSelectedColumns = savedCols;
        if (savedField is String) {
          _sortField = SortField.values.firstWhere(
            (e) => e.name == savedField,
            orElse: () => SortField.dateModified,
          );
        }
        if (savedOrder is String) {
          _sortOrder = SortOrder.values.firstWhere(
            (e) => e.name == savedOrder,
            orElse: () => SortOrder.descending,
          );
        }
        if (_currentImages.isNotEmpty) {
          _sortImageList(_currentImages);
        }
      });
      if (_sortField != SortField.name && _currentImages.isNotEmpty) {
        unawaited(_prefetchImageStats(_currentImages, _navigationGeneration));
      }
    } catch (_) {}
  }

  void _dismissPendingMergeUndo() {
    if (!_hasPendingMergeUndo) return;
    _hasPendingMergeUndo = false;
    _notificationService.messengerKey.currentState?.hideCurrentSnackBar();
  }

  void _onScroll() {
    final hidden = _scrollController.hasClients && _scrollController.offset > 80;
    if (hidden != _isRootHidden) {
      setState(() => _isRootHidden = hidden);
    }
  }

  String get _currentRelPath => _navigationStack.last;

  FolderNode? get _currentNode {
    if (_rootTree == null) return null;
    if (_currentRelPath.isEmpty) return _rootTree;
    return _rootTree!.findByRelPath(_currentRelPath);
  }

  Future<void> _loadTreeAndCurrentLevel({bool silent = false}) async {
    if (!silent) {
      setState(() => _isLoading = true);
    }
    final gen = ++_navigationGeneration;
    try {
      final tree = await _fileService.getFolderTree(widget.rootPath);
      if (!mounted) return;
      _rootTree = tree;
      await _loadImagesForCurrentNode(gen);
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Failed to load folder tree',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
    } finally {
      if (!silent && mounted) {
        setState(() => _isLoading = false);
      } else if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _loadImagesForCurrentNode(int generation) async {
    final node = _currentNode;
    if (node == null) {
      if (generation == _navigationGeneration && mounted) {
        setState(() {
          _currentImages = [];
          _isNavigatingFolder = false;
        });
      }
      return;
    }
    try {
      final loaded =
          await _fileService.listImages(node.path, includeSubfolders: false);
      if (generation != _navigationGeneration || !mounted) return;
      _sortImageList(loaded);
      if (_fadingOutPaths.isNotEmpty) {
        final fadingInCurrent = _currentImages
            .where((path) =>
                _fadingOutPaths.containsKey(path) && !loaded.contains(path))
            .toList();
        for (final fadingPath in fadingInCurrent) {
          final oldIdx = _currentImages.indexOf(fadingPath);
          if (oldIdx >= 0 && oldIdx <= loaded.length) {
            loaded.insert(oldIdx, fadingPath);
          } else {
            loaded.add(fadingPath);
          }
        }
      }
      setState(() {
        _currentImages = loaded;
        _isNavigatingFolder = false;
      });
      if (_sortField != SortField.name && loaded.isNotEmpty) {
        unawaited(_prefetchImageStats(loaded, generation));
      }
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Failed to load images for folder',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      if (generation != _navigationGeneration || !mounted) return;
      setState(() {
        _currentImages = [];
        _isNavigatingFolder = false;
      });
    }
  }

  Future<void> _prefetchImageStats(List<String> paths, int generation) async {
    if (kIsWeb || paths.isEmpty) return;

    bool seededSaf = false;
    final pendingLocal = <String>[];
    for (final path in paths) {
      if (_statDateCache.containsKey(path) && _statSizeCache.containsKey(path)) {
        continue;
      }
      if (path.startsWith('content://')) {
        final cached = _fileService.getCachedStat(path);
        if (cached != null) {
          if (cached.modified != null) {
            _statDateCache[path] = cached.modified!;
            seededSaf = true;
          }
          if (cached.size != null) {
            _statSizeCache[path] = cached.size!;
            seededSaf = true;
          }
        }
      } else {
        pendingLocal.add(path);
      }
    }

    if (pendingLocal.isEmpty) {
      if (seededSaf && mounted && generation == _navigationGeneration) {
        setState(() {
          _sortImageList(_currentImages);
        });
      }
      return;
    }

    const int chunkSize = 64;
    for (int i = 0; i < pendingLocal.length; i += chunkSize) {
      if (!mounted || generation != _navigationGeneration) return;
      final end = (i + chunkSize < pendingLocal.length) ? i + chunkSize : pendingLocal.length;
      final chunk = pendingLocal.sublist(i, end);
      await Future.wait(chunk.map((filePath) async {
        try {
          final stat = await File(filePath).stat();
          if (stat.type != FileSystemEntityType.notFound) {
            _statDateCache[filePath] = stat.modified;
            _statSizeCache[filePath] = stat.size;
          }
        } catch (_) {}
      }));
    }

    if (!mounted || generation != _navigationGeneration) return;
    setState(() {
      _sortImageList(_currentImages);
    });
  }

  void _sortImageList(List<String> files) {
    if (files.isEmpty) return;
    switch (_sortField) {
      case SortField.name:
        files.sort((a, b) {
          final nameA = _extractFileName(a).toLowerCase();
          final nameB = _extractFileName(b).toLowerCase();
          final cmp = GalleryViewModel.naturalCompare(nameA, nameB);
          return _sortOrder == SortOrder.ascending ? cmp : -cmp;
        });
        break;
      case SortField.dateModified:
        final dateMap = <String, DateTime>{};
        for (final path in files) {
          dateMap[path] = _getDateForPath(path);
        }
        files.sort((a, b) {
          int cmp = dateMap[a]!.compareTo(dateMap[b]!);
          if (cmp == 0) {
            cmp = GalleryViewModel.naturalCompare(
              _extractFileName(a).toLowerCase(),
              _extractFileName(b).toLowerCase(),
            );
          }
          return _sortOrder == SortOrder.ascending ? cmp : -cmp;
        });
        break;
      case SortField.size:
        final sizeMap = <String, int>{};
        for (final path in files) {
          sizeMap[path] = _getSizeForPath(path);
        }
        files.sort((a, b) {
          int cmp = sizeMap[a]!.compareTo(sizeMap[b]!);
          if (cmp == 0) {
            cmp = GalleryViewModel.naturalCompare(
              _extractFileName(a).toLowerCase(),
              _extractFileName(b).toLowerCase(),
            );
          }
          return _sortOrder == SortOrder.ascending ? cmp : -cmp;
        });
        break;
    }
  }

  DateTime _getDateForPath(String path) {
    final cached = _statDateCache[path];
    if (cached != null) return cached;
    final filename = _extractFileName(path);
    final dateMatch = RegExp(
      r'(\d{4})[-_]?(\d{2})[-_]?(\d{2})(?:[_\s-]?(\d{2})[-_]?(\d{2})[-_]?(\d{2})?)?',
    ).firstMatch(filename);
    if (dateMatch != null) {
      try {
        final year = int.parse(dateMatch.group(1)!);
        final month = int.parse(dateMatch.group(2)!);
        final day = int.parse(dateMatch.group(3)!);
        final hour = dateMatch.group(4) != null ? int.parse(dateMatch.group(4)!) : 0;
        final minute = dateMatch.group(5) != null ? int.parse(dateMatch.group(5)!) : 0;
        final second = dateMatch.group(6) != null ? int.parse(dateMatch.group(6)!) : 0;
        if (year >= 1990 && year <= 2100 && month >= 1 && month <= 12 && day >= 1 && day <= 31) {
          return DateTime(year, month, day, hour, minute, second);
        }
      } catch (_) {}
    }
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  int _getSizeForPath(String path) => _statSizeCache[path] ?? 0;

  static String _extractFileName(String path) {
    if (path.isEmpty) return '';
    String decoded = path;
    if (path.startsWith('content://')) {
      try {
        decoded = Uri.decodeComponent(path);
      } catch (_) {}
    }
    final clean = decoded.replaceAll(r'\', '/');
    final lastSlash = clean.lastIndexOf('/');
    return lastSlash != -1 ? clean.substring(lastSlash + 1) : clean;
  }

  Future<void> _setSort(SortField field, SortOrder order) async {
    setState(() {
      _sortField = field;
      _sortOrder = order;
      _sortImageList(_currentImages);
    });
    if (locator.isRegistered<StorageService>()) {
      final storage = locator<StorageService>();
      await Future.wait([
        storage.write('settings', 'manage_sort_field', field.name),
        storage.write('settings', 'manage_sort_order', order.name),
      ]);
    }
    if (field != SortField.name && _currentImages.isNotEmpty) {
      unawaited(_prefetchImageStats(_currentImages, _navigationGeneration));
    }
  }

  int _getMaxAllowedColumns(double width) {
    if (width < 380) return 3;
    if (width < 600) return 5;
    if (width < 900) return 7;
    if (width < 1400) return 10;
    return 12;
  }

  int _getEffectiveColumns(double width) {
    final isMobile = width < 600;
    final defaultCols = isMobile ? 3 : 7;
    final maxAllowed = _getMaxAllowedColumns(width);
    final userPref = _userSelectedColumns ?? defaultCols;
    return userPref.clamp(isMobile ? 2 : 3, maxAllowed);
  }

  void _optimisticallyAddSubfolder(String parentRelPath, String folderName) {
    if (_rootTree == null) return;
    final firstSegment = folderName
        .split(RegExp(r'[/\\]'))
        .where((s) => s.isNotEmpty)
        .firstOrNull;
    if (firstSegment == null || firstSegment.isEmpty) return;

    _rootTree = _updateNodeInTree(_rootTree!, parentRelPath, (node) {
      final exists = node.children.any(
        (c) => c.name.toLowerCase() == firstSegment.toLowerCase(),
      );
      if (exists) return node;
      final childRelPath =
          parentRelPath.isEmpty ? firstSegment : '$parentRelPath/$firstSegment';
      final childPath = node.path.startsWith('content://')
          ? node.path
          : p.join(node.path, firstSegment);
      final updatedChildren = List<FolderNode>.from(node.children)
        ..add(FolderNode(
          name: firstSegment,
          path: childPath,
          relPath: childRelPath,
        ));
      if (locator.isRegistered<SettingsService>()) {
        locator<SettingsService>().sortFolderNodes(updatedChildren);
      } else {
        updatedChildren.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      }
      return node.copyWith(children: updatedChildren);
    });
    setState(() {});
  }

  FolderNode _updateNodeInTree(
    FolderNode node,
    String targetRelPath,
    FolderNode Function(FolderNode) transform,
  ) {
    final normNode = node.relPath.replaceAll('\\', '/').toLowerCase();
    final normTarget = targetRelPath.replaceAll('\\', '/').toLowerCase();
    if (normNode == normTarget) {
      return transform(node);
    }
    return node.copyWith(
      children: node.children
          .map((c) => _updateNodeInTree(c, targetRelPath, transform))
          .toList(),
    );
  }

  void _switchFolderLevel(VoidCallback mutateStack) {
    final gen = ++_navigationGeneration;
    _cancelDustFadeTimers();
    _dragSelectController?.endDrag();
    setState(() {
      mutateStack();
      _currentImages = [];
      _selectedImagePaths.clear();
      _restoringPaths.clear();
      _isSelectionMode = false;
      _selectionAnchorPath = null;
      _isRootHidden = false;
      _isNavigatingFolder = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    });
    _loadImagesForCurrentNode(gen);
  }

  void _navigateToChild(FolderNode child) {
    _switchFolderLevel(() {
      _navigationStack.add(child.relPath);
    });
  }

  void _navigateBack() {
    if (_isMerging || _isMoving) return;
    if (_isSelectionMode) {
      unawaited(_confirmExitSelectionMode(context));
      return;
    }

    if (_navigationStack.length > 1) {
      _switchFolderLevel(() {
        _navigationStack.removeLast();
      });
    } else {
      _dismissPendingMergeUndo();
      Navigator.of(context).pop();
    }
  }

  Future<void> _confirmExitSelectionMode(BuildContext context) async {
    if (_selectedImagePaths.isEmpty) {
      setState(() {
        _isSelectionMode = false;
        _selectionAnchorPath = null;
        _selectedImagePaths.clear();
      });
      return;
    }

    final sc = context.snapgroveColors;
    final accentFg =
        sc.accent.computeLuminance() > 0.4 ? Colors.black : Colors.white;
    final result = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, anim1, anim2) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final isDesktop = MediaQuery.sizeOf(ctx).width >= 600 &&
            (kIsWeb || defaultTargetPlatform != TargetPlatform.android);
        final buttonShape = RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(isDesktop ? 10 : 8),
        );
        final buttonPadding = EdgeInsets.symmetric(
          vertical: isDesktop ? 14 : 12,
          horizontal: 16,
        );
        return Center(
          child: Material(
            color: Colors.transparent,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: BackdropFilter(
                filter: AppBlur.filter(sigmaX: 20, sigmaY: 20)!,
                child: Container(
                  width: isDesktop ? 400 : 320,
                  padding: isDesktop
                      ? const EdgeInsets.fromLTRB(28, 26, 28, 24)
                      : const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: AppBlur.getBackgroundColor(
                      (isDark ? const Color(0xFF0A0A0B) : Colors.white)
                          .withValues(alpha: 0.88),
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isDark
                          ? const Color(0x22FFFFFF)
                          : const Color(0x18000000),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 30,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Discard selection?',
                        style: AppTypography.heading(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Your current selection of ${_selectedImagePaths.length} item(s) will be lost.',
                        textAlign: TextAlign.center,
                        style: AppTypography.body(
                          fontSize: 13.5,
                          color: sc.muted,
                        ),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: sc.accent,
                                foregroundColor: accentFg,
                                elevation: 0,
                                shape: buttonShape,
                                padding: buttonPadding,
                              ),
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: Text(
                                'Stay',
                                style: AppTypography.button(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: accentFg,
                                ),
                              ),
                            ),
                          ),
                          SizedBox(width: isDesktop ? 12 : 8),
                          Expanded(
                            child: TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: sc.muted,
                                shape: buttonShape,
                                padding: buttonPadding,
                              ),
                              onPressed: () => Navigator.of(ctx).pop(true),
                              child: Text(
                                'Discard',
                                style: AppTypography.button(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: sc.muted,
                                ),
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
        );
      },
      transitionBuilder: (ctx, anim1, anim2, child) {
        return FadeTransition(
          opacity: anim1,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1.0).animate(anim1),
            child: child,
          ),
        );
      },
    );

    if (result == true && mounted) {
      setState(() {
        _isSelectionMode = false;
        _selectionAnchorPath = null;
        _selectedImagePaths.clear();
      });
    }
  }

  // ── Create folder ──────────────────────────────────────────────────────────

  Future<void> _showCreateFolderDialog() async {
    final parentNode = _currentNode;
    if (parentNode == null) {
      _notificationService.showSnackBar(
        'Folder does not exist on disk yet',
        isError: true,
      );
      return;
    }
    final parentPath = parentNode.path;

    final folderName = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (ctx, anim1, anim2) => const _ManageCreateFolderDialog(),
    );

    if (folderName != null && folderName.isNotEmpty && mounted) {
      final success =
          await _fileService.createNestedFolder(parentPath, folderName);
      if (!mounted) return;
      if (success) {
        _notificationService.showSnackBar('Folder "$folderName" created');
        _optimisticallyAddSubfolder(_currentRelPath, folderName);
        await _loadTreeAndCurrentLevel(silent: true);
      } else {
        _notificationService.showSnackBar('Failed to create folder',
            isError: true);
      }
    }
  }

  // ── Folder action dispatcher ───────────────────────────────────────────────

  void _onFolderAction(BuildContext context, FolderNode node, Offset? pos) {
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    if (isAndroid) {
      _showAndroidFolderBottomSheet(context, node);
    } else {
      _showDesktopContextMenu(context, node, pos ?? const Offset(200, 200));
    }
  }

  // ── Blurred desktop context menu helper ────────────────────────────────────

  Future<String?> _showBlurredContextMenu(
    BuildContext context,
    Offset position,
    List<({String value, IconData icon, String label, bool isDanger, bool dividerBefore})> items,
  ) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    final size = MediaQuery.of(context).size;
    const double menuWidth = 220;
    final double estHeight = items.length * 40.0 + 16.0;
    final double left = position.dx.clamp(12.0, (size.width - menuWidth - 12.0).clamp(12.0, double.infinity));
    final double top = position.dy.clamp(12.0, (size.height - estHeight - 12.0).clamp(12.0, double.infinity));

    return showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'ContextMenu',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 140),
      pageBuilder: (ctx, anim1, anim2) {
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: menuWidth,
              child: Material(
                color: Colors.transparent,
                child: AppBlur(
                  borderRadius: BorderRadius.circular(12),
                  sigmaX: 20,
                  sigmaY: 20,
                  solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
                  blurOpacity: 0.86,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: isDark ? const Color(0x26FFFFFF) : const Color(0x18000000),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.22),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final item in items) ...[
                        if (item.dividerBefore)
                          Divider(
                            height: 1,
                            color: isDark ? const Color(0x1AFFFFFF) : const Color(0x12000000),
                          ),
                        InkWell(
                          onTap: () => Navigator.of(ctx).pop(item.value),
                          hoverColor: item.isDanger
                              ? sc.deleteRed.withValues(alpha: 0.1)
                              : sc.menuHover,
                          splashColor: item.isDanger
                              ? sc.deleteRed.withValues(alpha: 0.16)
                              : sc.rippleColor,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                            child: Row(
                              children: [
                                Icon(
                                  item.icon,
                                  size: 17,
                                  color: item.isDanger
                                      ? sc.deleteRed
                                      : (isDark ? Colors.white70 : Colors.black87),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    item.label,
                                    style: TextStyle(
                                      fontFamily: 'JetBrains Mono',
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      color: item.isDanger
                                          ? sc.deleteRed
                                          : (isDark ? Colors.white : Colors.black87),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (ctx, anim1, anim2, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: anim1, curve: Curves.easeOut),
          child: child,
        );
      },
    );
  }

  Future<void> _openFolderInFileManager(String folderPath) async {
    final ok = await _fileService.openInFileManager(folderPath);
    if (!ok && mounted) {
      _notificationService.showSnackBar(
        'Could not open folder in file manager',
        isError: true,
      );
    }
  }

  // ── Desktop context menu (anchored to mouse coordinates) ───────────────────

  Future<void> _showDesktopContextMenu(
      BuildContext context, FolderNode node, Offset position) async {
    final isQueue = isQueueFolderName(node.name);
    final selected = await _showBlurredContextMenu(
      context,
      position,
      [
        (
          value: 'open_fm',
          icon: SnapSymbols.folder_open_rounded,
          label: 'Open in File Manager',
          isDanger: false,
          dividerBefore: false,
        ),
        if (!isQueue)
          (
            value: 'rename',
            icon: SnapSymbols.drive_file_rename_outline_rounded,
            label: 'Rename Folder',
            isDanger: false,
            dividerBefore: false,
          ),
        (
          value: 'properties',
          icon: SnapSymbols.info_outline_rounded,
          label: 'Folder Properties',
          isDanger: false,
          dividerBefore: false,
        ),
        if (!isQueue)
          (
            value: 'delete',
            icon: SnapSymbols.delete_outline_rounded,
            label: 'Delete Folder',
            isDanger: true,
            dividerBefore: true,
          ),
      ],
    );

    if (!mounted || selected == null) return;
    if (selected == 'open_fm') {
      await _openFolderInFileManager(node.path);
    } else if (selected == 'rename') {
      _showRenameFolderDialog(node);
    } else if (selected == 'properties') {
      _showFolderInfoDialog(node);
    } else if (selected == 'delete') {
      _showDeleteFolderDialog(node);
    }
  }

  // ── Desktop image context menu (Preview, Select, New Folder) ──────────────

  Future<void> _showImageContextMenu(
      BuildContext context, String imgPath, Offset position) async {
    final selected = await _showBlurredContextMenu(
      context,
      position,
      [
        (
          value: 'preview',
          icon: SnapSymbols.fullscreen,
          label: 'Preview',
          isDanger: false,
          dividerBefore: false,
        ),
        (
          value: 'select_images',
          icon: SnapSymbols.checklist,
          label: 'Select Images',
          isDanger: false,
          dividerBefore: false,
        ),
        (
          value: 'select_all',
          icon: SnapSymbols.done_all,
          label: 'Select All',
          isDanger: false,
          dividerBefore: false,
        ),
        (
          value: 'new_folder',
          icon: SnapSymbols.create_new_folder,
          label: 'New Folder',
          isDanger: false,
          dividerBefore: true,
        ),
      ],
    );

    if (!mounted || selected == null) return;
    if (selected == 'preview') {
      final index = _currentImages.indexOf(imgPath);
      if (index >= 0) {
        _openImagePreview(index, selectionPreview: _isSelectionMode);
      }
    } else if (selected == 'select_images') {
      setState(() {
        _isSelectionMode = true;
        _selectedImagePaths.add(imgPath);
        _selectionAnchorPath = imgPath;
        _selectionVersion.value++;
      });
    } else if (selected == 'select_all') {
      if (!_isSelectionMode) {
        setState(() {
          _isSelectionMode = true;
        });
      }
      _selectAllImages();
    } else if (selected == 'new_folder') {
      _showCreateFolderDialog();
    }
  }

  // ── Android compact bottom-nav-style folder sheet ──────────────────────────

  Future<void> _showAndroidFolderBottomSheet(
      BuildContext context, FolderNode node) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    final isQueue = isQueueFolderName(node.name);
    final iconColor = isQueue ? kQueueFolderColor : sc.accent;
    final displayName = displayFolderName(node.name);

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
          child: BackdropFilter(
            filter: AppBlur.filter(sigmaX: 20, sigmaY: 20)!,
            child: Container(
              padding: EdgeInsets.fromLTRB(
                  16, 12, 16, 10 + MediaQuery.of(ctx).padding.bottom),
              decoration: BoxDecoration(
                color: AppBlur.getBackgroundColor(
                  (isDark ? const Color(0xFF161616) : Colors.white)
                      .withValues(alpha: 0.90),
                ),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(18)),
                border: Border(
                  top: BorderSide(
                    color: isDark
                        ? const Color(0x22FFFFFF)
                        : const Color(0x18000000),
                  ),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // LHS compact folder header
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        Icon(
                          isQueue ? SnapSymbols.snooze : SnapSymbols.folder,
                          size: 18,
                          color: iconColor,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            displayName,
                            style: const TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          '${node.totalImageCount} items',
                          style: TextStyle(
                            fontFamily: 'JetBrains Mono',
                            fontSize: 11,
                            color: sc.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Divider(
                    height: 1,
                    color: isDark
                        ? const Color(0x1AFFFFFF)
                        : const Color(0x12000000),
                  ),
                  const SizedBox(height: 6),
                  // Bottom-nav style flat icon + label actions (no square cards)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _BottomSheetActionItem(
                        icon: SnapSymbols.folder_open_rounded,
                        tooltip: 'Open in File Manager',
                        label: 'Open in',
                        color: isDark ? Colors.white : Colors.black87,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _openFolderInFileManager(node.path);
                        },
                      ),
                      if (!isQueue)
                        _BottomSheetActionItem(
                          icon: SnapSymbols.drive_file_rename_outline_rounded,
                          tooltip: 'Rename',
                          label: 'Rename',
                          color: isDark ? Colors.white : Colors.black87,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            _showRenameFolderDialog(node);
                          },
                        ),
                      _BottomSheetActionItem(
                        icon: SnapSymbols.info_outline_rounded,
                        tooltip: 'Folder Properties',
                        label: 'Info',
                        color: isDark ? Colors.white : Colors.black87,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _showFolderInfoDialog(node);
                        },
                      ),
                      if (!isQueue)
                        _BottomSheetActionItem(
                          icon: SnapSymbols.delete_outline_rounded,
                          tooltip: 'Delete Folder',
                          label: 'Delete',
                          color: sc.deleteRed,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            _showDeleteFolderDialog(node);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ── Rename dialog ──────────────────────────────────────────────────────────

  Future<void> _showRenameFolderDialog(FolderNode node) async {
    if (isQueueFolderName(node.name)) {
      _notificationService.showSnackBar('Queue folder cannot be renamed');
      return;
    }
    final newName = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      pageBuilder: (ctx, anim1, anim2) =>
          _RenameFolderDialog(initialName: node.name),
    );

    if (newName != null &&
        newName.isNotEmpty &&
        newName != node.name &&
        mounted) {
      final ok = await _fileService.renameFolderNode(node.path, newName);
      if (!mounted) return;
      if (ok) {
        _notificationService.showSnackBar('Renamed to "$newName"');
        await _loadTreeAndCurrentLevel(silent: true);
      } else {
        _notificationService.showSnackBar('Failed to rename folder',
            isError: true);
      }
    }
  }

  // ── Folder Info / Properties dialog ────────────────────────────────────────

  Future<void> _showFolderInfoDialog(FolderNode node) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;

    String? createdStr;
    String? modifiedStr;
    String? sizeStr;

    try {
      if (!kIsWeb && !node.path.startsWith('content://')) {
        final dir = Directory(node.path);
        final stat = await dir.stat();
        createdStr = _formatDateTime(stat.changed);
        modifiedStr = _formatDateTime(stat.modified);
        int totalBytes = 0;
        await for (final entity
            in dir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            try {
              totalBytes += await entity.length();
            } catch (_) {}
          }
        }
        sizeStr = _formatBytes(totalBytes);
      } else if (!kIsWeb && node.path.startsWith('content://')) {
        final modDate = node.modifiedDate ??
            await _fileService.getFolderModifiedDate(node.path);
        if (modDate != null) {
          modifiedStr = _formatDateTime(modDate);
        }
      }
    } catch (_) {}

    if (!mounted) return;

    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.4),
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (ctx, anim1, anim2) {
        return Center(
          child: Material(
            color: Colors.transparent,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: BackdropFilter(
                filter: AppBlur.filter(sigmaX: 20, sigmaY: 20)!,
                child: Container(
                  width: 320,
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: AppBlur.getBackgroundColor(
                      (isDark ? const Color(0xFF0A0A0B) : Colors.white)
                          .withValues(alpha: 0.88),
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isDark
                          ? const Color(0x22FFFFFF)
                          : const Color(0x18000000),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 30,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: const Color(0xFFF59E0B)
                                  .withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(SnapSymbols.folder,
                                color: Color(0xFFF59E0B), size: 22),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Folder Properties',
                                  style: TextStyle(
                                    fontFamily: 'JetBrains Mono',
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: sc.muted,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                                Text(
                                  displayFolderName(node.name),
                                  style: const TextStyle(
                                    fontFamily: 'JetBrains Mono',
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Divider(
                          height: 1,
                          color: isDark
                              ? const Color(0x1FFFFFFF)
                              : const Color(0x18000000)),
                      const SizedBox(height: 14),
                      _InfoRow(
                          label: 'Items',
                          value: '${node.totalImageCount}',
                          sc: sc),
                      const SizedBox(height: 8),
                      _InfoRow(
                          label: 'Subfolders',
                          value: '${node.children.length}',
                          sc: sc),
                      if (sizeStr != null) ...[
                        const SizedBox(height: 8),
                        _InfoRow(label: 'Total Size', value: sizeStr, sc: sc),
                      ],
                      const SizedBox(height: 8),
                      _InfoRow(
                          label: 'Created',
                          value: createdStr ?? 'Unavailable',
                          sc: sc),
                      const SizedBox(height: 8),
                      _InfoRow(
                          label: 'Modified',
                          value: modifiedStr ?? 'Unavailable',
                          sc: sc),
                      const SizedBox(height: 8),
                      _InfoRow(
                        label: 'Path',
                        value: node.path,
                        sc: sc,
                        isMonospace: true,
                        maxLines: 3,
                      ),
                      const SizedBox(height: 18),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('Done',
                              style: TextStyle(fontFamily: 'JetBrains Mono')),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, anim1, anim2, child) => FadeTransition(
        opacity: anim1,
        child: ScaleTransition(
          scale:
              Tween<double>(begin: 0.95, end: 1.0).animate(CurvedAnimation(
            parent: anim1,
            curve: Curves.easeOutCubic,
          )),
          child: child,
        ),
      ),
    );
  }

  // ── Delete dialog ──────────────────────────────────────────────────────────

  Future<void> _showDeleteFolderDialog(FolderNode node) async {
    if (isQueueFolderName(node.name)) {
      _notificationService.showSnackBar('Queue folder cannot be deleted');
      return;
    }

    final nonImageFiles = await _fileService.listNonImageFiles(node.path);
    final images = await _fileService.listImages(node.path, includeSubfolders: true);
    if (!mounted) return;

    final hasNonImages = nonImageFiles.isNotEmpty;
    final imgCount = images.length;
    final nonCount = nonImageFiles.length;

    final displayName = displayFolderName(node.name);
    final choice = await DeleteConfirmationSheet.show(
      context,
      eyebrow: node.relPath.isNotEmpty ? node.relPath : displayName,
      title: 'Delete "$displayName"?',
      message: hasNonImages
          ? '$imgCount image${imgCount == 1 ? '' : 's'} can be deleted while keeping this folder and its $nonCount non-image file${nonCount == 1 ? '' : 's'} safe.'
          : 'This folder contains $imgCount image${imgCount == 1 ? '' : 's'}. Delete only the images or erase the complete folder.',
      binLabel: 'Delete Images Only',
      nonImageFiles: nonImageFiles,
      primaryLabel: 'Delete Images Only',
      primaryValue: 'delete_images',
      primaryEnabled: imgCount > 0,
      secondaryLabel: 'Delete Complete Folder',
      secondaryArmedLabel: hasNonImages
          ? 'Tap again to erase folder + $nonCount file${nonCount == 1 ? '' : 's'}'
          : 'Tap again to erase complete folder',
      secondaryValue: 'delete_folder',
      showSecondary: !kIsWeb,
    );

    if (!mounted || choice == null || choice == 'cancel') return;

    if (choice == 'delete_images') {
      if (images.isEmpty) return;
      final result = await _fileService.deleteFilesPermanently(images);
      if (result.anySucceeded && locator.isRegistered<FeedbackService>()) {
        unawaited(locator<FeedbackService>().onDeleteComplete());
      }
      if (!mounted) return;
      if (result.success) {
        _notificationService.showSnackBar(
          'Deleted $imgCount image${imgCount == 1 ? '' : 's'} (kept folder & other files)',
        );
        await _loadTreeAndCurrentLevel(silent: true);
      } else if (result.anySucceeded) {
        final failedNames = result.failed
            .map((f) => p.basename(f).replaceAll('%2F', '/').split('/').last)
            .take(3)
            .join(', ');
        final extra = result.failed.length > 3 ? ' +${result.failed.length - 3} more' : '';
        _notificationService.showSnackBar(
          'Deleted ${result.succeeded.length} of $imgCount images. Failed: $failedNames$extra',
          isError: true,
          duration: const Duration(seconds: 6),
        );
        await _loadTreeAndCurrentLevel(silent: true);
      } else {
        _notificationService.showSnackBar('Failed to delete images',
            isError: true);
      }
      return;
    }

    if (choice == 'delete_folder') {
      final ok = await _fileService.deleteFolderNode(node.path);
      if (!mounted) return;
      if (ok) {
        if (locator.isRegistered<FeedbackService>()) {
          unawaited(locator<FeedbackService>().onDeleteComplete());
        }
        _notificationService.showSnackBar('Folder deleted');
        if (_currentRelPath == node.relPath ||
            _currentRelPath.startsWith('${node.relPath}/')) {
          _navigationStack.removeRange(1, _navigationStack.length);
        }
        await _loadTreeAndCurrentLevel(silent: true);
      } else if (mounted) {
        _notificationService.showSnackBar('Failed to delete folder',
            isError: true);
      }
    }
  }

  // ── Merge folders (Images only + Multi-subfolder Undo) ─────────────────────

  FolderNode? _findNodeByRelPath(FolderNode? root, String relPath) {
    if (root == null) return null;
    if (root.relPath.toLowerCase() == relPath.toLowerCase()) return root;
    for (final child in root.children) {
      final match = _findNodeByRelPath(child, relPath);
      if (match != null) return match;
    }
    return null;
  }

  int _countMergeableFolders(FolderNode? node) {
    if (node == null) return 0;
    int count = 0;
    for (final child in node.children) {
      if (!isQueueFolderName(child.name)) {
        count += 1 + _countMergeableFolders(child);
      }
    }
    return count;
  }

  Future<void> _startMergeFoldersFlow() async {
    if (_countMergeableFolders(_rootTree) < 2) {
      _notificationService.showSnackBar('Need at least 2 folders to merge');
      return;
    }

    final selectedRelPaths = await FolderTreePickerModal.showMultiSelect(
      context,
      rootNode: _rootTree,
      title: 'Merge Folders',
      confirmLabel: 'Next',
      minSelectionCount: 2,
    );
    if (selectedRelPaths == null || selectedRelPaths.length < 2 || !mounted) {
      return;
    }

    await _showMergeConfirmationDialog(selectedRelPaths);
  }

  Future<void> _showMergeConfirmationDialog(List<String> selectedRelPaths) async {
    final mergedName = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'MergeFolders',
      barrierColor: Colors.black.withValues(alpha: 0.65),
      transitionDuration: const Duration(milliseconds: 240),
      transitionBuilder: AppSprings.dialogTransitionBuilder,
      pageBuilder: (ctx, anim1, anim2) =>
          _MergeFoldersDialog(selectedRelPaths: selectedRelPaths),
    );

    if (mergedName != null && mergedName.isNotEmpty && mounted) {
      await _executeMergeFolders(selectedRelPaths, mergedName);
    }
  }

  Future<void> _executeMergeFolders(
    List<String> selectedRelPaths,
    String mergedFolderName,
  ) async {
    setState(() {
      _isMerging = true;
      _hasPendingMergeUndo = false;
      _mergeStatus =
          'Scanning ${selectedRelPaths.length} folders for images...';
    });

    try {
      final Set<String> allImagePaths = {};
      for (final relPath in selectedRelPaths) {
        final node = _findNodeByRelPath(_rootTree, relPath);
        if (node == null) continue;
        final images = await _fileService.listImages(
          node.path,
          includeSubfolders: true,
        );
        allImagePaths.addAll(images);
      }

      if (!mounted) return;
      if (allImagePaths.isEmpty) {
        _notificationService.showSnackBar('No images found in selected folders');
        return;
      }

      setState(() {
        _mergeStatus =
            'Merging ${allImagePaths.length} image${allImagePaths.length == 1 ? '' : 's'} into $mergedFolderName...';
      });

      final result = await _fileService.moveFilesToFolder(
        widget.rootPath,
        mergedFolderName,
        allImagePaths.toList(),
      );

      if (!mounted) return;
      if (result.totalMoved == 0) {
        _notificationService.showSnackBar(
          'Failed to merge images into $mergedFolderName',
          isError: true,
        );
        return;
      }

      if (locator.isRegistered<FeedbackService>()) {
        unawaited(locator<FeedbackService>().onMoveComplete());
      }
      await _loadTreeAndCurrentLevel(silent: true);
      if (!mounted) return;

      _hasPendingMergeUndo = true;
      _notificationService.showSnackBar(
        'Merged ${result.totalMoved} image(s) into $mergedFolderName',
        richMessage: NotificationService.buildBoldUnderlinedSpan(
          'Merged ${result.totalMoved} image(s) into ',
          mergedFolderName,
        ),
        actionLabel: 'Undo',
        onAction: () async {
          _hasPendingMergeUndo = false;
          if (!mounted) return;
          setState(() {
            _isMerging = true;
            _mergeStatus = 'Restoring ${result.totalMoved} image(s)...';
          });
          try {
            final undone = await _fileService.undoMoveFiles(
              widget.rootPath,
              mergedFolderName,
              result.movedDestinations,
              records: result.succeededRecords,
            );
            if (undone && mounted) {
              _notificationService.showSnackBar(
                'Undid merge into $mergedFolderName',
                richMessage: NotificationService.buildBoldUnderlinedSpan(
                  'Undid merge into ',
                  mergedFolderName,
                ),
              );
              await _loadTreeAndCurrentLevel(silent: true);
            } else if (mounted) {
              _notificationService.showSnackBar(
                'Failed to undo merge',
                isError: true,
              );
            }
          } finally {
            if (mounted) {
              setState(() {
                _isMerging = false;
                _mergeStatus = null;
              });
            }
          }
        },
      );
    } finally {
      if (mounted) {
        setState(() {
          _isMerging = false;
          _mergeStatus = null;
        });
      }
    }
  }

  // ── Move images ────────────────────────────────────────────────────────────

  Future<void> _deleteSelectedImages() async {
    if (_selectedImagePaths.isEmpty) return;
    final selectedFiles = _selectedImagePaths.toList();
    final count = selectedFiles.length;

    final destinationName =
        !kIsWeb && Platform.isWindows ? 'Recycle Bin' : 'Bin';
    final singleName = count == 1
        ? p.basename(selectedFiles.first).replaceAll('%2F', '/').split('/').last
        : '';
    final truncatedSingleName = singleName.length > 36
        ? '${singleName.substring(0, 33)}...'
        : singleName;

    final message = kIsWeb
        ? (count == 1
            ? '"$truncatedSingleName" will be deleted permanently.'
            : '$count files will be deleted permanently.')
        : (count == 1
            ? '"$truncatedSingleName" is being moved to the $destinationName.'
            : '$count files are being moved to the $destinationName.');

    final choice = await DeleteConfirmationSheet.show(
      context,
      title: count == 1 ? 'Delete image?' : 'Delete $count files?',
      message: message,
      binLabel: destinationName,
    );

    if (!mounted || choice == null || choice == 'cancel') return;

    if (choice == 'bin') {
      final result =
          await _fileService.moveToBin(widget.rootPath, selectedFiles);
      if (result.anySucceeded && locator.isRegistered<FeedbackService>()) {
        unawaited(locator<FeedbackService>().onDeleteComplete());
      }
      if (!mounted) return;
      if (result.success) {
        setState(() {
          _startDustFade(selectedFiles, DustFadeKind.delete);
          _selectedImagePaths.clear();
          _isSelectionMode = false;
          _selectionAnchorPath = null;
          _selectionVersion.value++;
        });
        _notificationService.showSnackBar(
          'Moved $count ${count == 1 ? "file" : "files"} to $destinationName',
        );
        await _loadTreeAndCurrentLevel(silent: true);
      } else if (result.anySucceeded) {
        final succeededSet = result.succeeded.toSet();
        setState(() {
          _startDustFade(result.succeeded, DustFadeKind.delete);
          _selectedImagePaths.removeWhere(succeededSet.contains);
          if (_selectedImagePaths.isEmpty) {
            _isSelectionMode = false;
            _selectionAnchorPath = null;
          }
          _selectionVersion.value++;
        });
        _notificationService.showSnackBar(
          'Moved ${result.succeeded.length} of $count to $destinationName',
          isError: true,
          duration: const Duration(seconds: 6),
        );
        await _loadTreeAndCurrentLevel(silent: true);
      } else {
        _notificationService.showSnackBar(
          'Failed to move files to $destinationName',
          isError: true,
        );
      }
    } else if (choice == 'permanent') {
      final result =
          await _fileService.deleteFilesPermanently(selectedFiles);
      if (result.anySucceeded && locator.isRegistered<FeedbackService>()) {
        unawaited(locator<FeedbackService>().onDeleteComplete());
      }
      if (!mounted) return;
      if (result.success) {
        setState(() {
          _startDustFade(selectedFiles, DustFadeKind.delete);
          _selectedImagePaths.clear();
          _isSelectionMode = false;
          _selectionAnchorPath = null;
          _selectionVersion.value++;
        });
        _notificationService.showSnackBar(
          'Permanently deleted $count ${count == 1 ? "file" : "files"}',
        );
        await _loadTreeAndCurrentLevel(silent: true);
      } else if (result.anySucceeded) {
        final succeededSet = result.succeeded.toSet();
        setState(() {
          _startDustFade(result.succeeded, DustFadeKind.delete);
          _selectedImagePaths.removeWhere(succeededSet.contains);
          if (_selectedImagePaths.isEmpty) {
            _isSelectionMode = false;
            _selectionAnchorPath = null;
          }
          _selectionVersion.value++;
        });
        _notificationService.showSnackBar(
          'Deleted ${result.succeeded.length} of $count images',
          isError: true,
          duration: const Duration(seconds: 6),
        );
        await _loadTreeAndCurrentLevel(silent: true);
      } else {
        _notificationService.showSnackBar(
          'Failed to delete images',
          isError: true,
        );
      }
    }
  }

  Future<void> _moveSelectedImages() async {
    if (_selectedImagePaths.isEmpty || _isMoving) return;

    final targetRelPath = await FolderTreePickerModal.show(
      context,
      rootNode: _rootTree,
      currentFolderName:
          _currentRelPath.isEmpty ? 'ROOT' : _currentRelPath,
      currentSelectedTags: [
        _currentRelPath.isEmpty ? 'ROOT' : _currentRelPath
      ],
    );

    if (targetRelPath != null && mounted) {
      final selectedList = _selectedImagePaths.toList();
      final displayTarget = (targetRelPath == 'ROOT' || targetRelPath.isEmpty)
          ? 'ROOT'
          : displayFolderName(targetRelPath.split('/').last);

      setState(() {
        _isMoving = true;
        _isRestoringMove = false;
        _moveProgressCurrent = 0;
        _moveProgressTotal = selectedList.length;
        _moveTargetFolderName = displayTarget;
      });

      try {
        final result = await _fileService.moveFilesToFolder(
          widget.rootPath,
          targetRelPath,
          selectedList,
        );

        if (!mounted) return;
        final records = result.succeededRecords;
        final movedCount = result.totalMoved;

        if (movedCount > 0) {
          setState(() {
            _moveProgressCurrent = movedCount;
          });
          if (locator.isRegistered<FeedbackService>()) {
            unawaited(locator<FeedbackService>().onMoveComplete());
          }
          if (result.isSuccess) {
            setState(() {
              _startDustFade(selectedList, DustFadeKind.move);
              _selectedImagePaths.clear();
              _isSelectionMode = false;
              _selectionAnchorPath = null;
              _selectionVersion.value++;
            });
          } else {
            final succeededKeys =
                records.map((r) => r.originalSource).toSet();
            setState(() {
              _startDustFade(succeededKeys, DustFadeKind.move);
              _selectedImagePaths.removeWhere((p) => succeededKeys.contains(p));
              if (_selectedImagePaths.isEmpty) {
                _isSelectionMode = false;
                _selectionAnchorPath = null;
              }
              _selectionVersion.value++;
            });
          }

          await _loadTreeAndCurrentLevel(silent: true);
          if (!mounted) return;

          final msgText = result.isPartial
              ? 'Moved $movedCount ${movedCount == 1 ? "image" : "images"} to $displayTarget (${result.totalFailed} failed)'
              : 'Moved $movedCount ${movedCount == 1 ? "image" : "images"} to $displayTarget';
          _notificationService.showSnackBar(
            msgText,
            richMessage: NotificationService.buildBoldUnderlinedSpan(
              'Moved $movedCount ${movedCount == 1 ? "image" : "images"} to ',
              displayTarget,
              suffix: result.isPartial ? ' (${result.totalFailed} failed)' : '',
            ),
            actionLabel: 'Undo',
            onAction: () => _undoLastMove(selectedList, targetRelPath, records),
            duration: const Duration(seconds: 6),
          );
        } else {
          _notificationService.showSnackBar('Failed to move images',
              isError: true);
        }
      } finally {
        if (mounted) {
          setState(() {
            _isMoving = false;
            _isRestoringMove = false;
            _moveProgressCurrent = 0;
            _moveProgressTotal = 0;
            _moveTargetFolderName = null;
          });
        }
      }
    }
  }

  Future<void> _undoLastMove(
    List<String> filesToRestore,
    String targetRelPath,
    List<MoveRecord> records,
  ) async {
    if (!mounted || records.isEmpty) return;
    final displayTarget = (targetRelPath == 'ROOT' || targetRelPath.isEmpty)
        ? 'ROOT'
        : displayFolderName(targetRelPath.split('/').last);
    final movedCount = records.length;

    setState(() {
      _isMoving = true;
      _isRestoringMove = true;
      _moveProgressCurrent = 0;
      _moveProgressTotal = movedCount;
      _moveTargetFolderName = displayTarget;
    });

    try {
      final undoSuccess = await _fileService.undoMoveFiles(
        widget.rootPath,
        targetRelPath,
        filesToRestore,
        records: records,
      );
      if (!mounted) return;
      if (undoSuccess) {
        _cancelDustFadeTimers(filesToRestore);
        setState(() {
          _moveProgressCurrent = movedCount;
          for (final path in filesToRestore) {
            if (!_currentImages.contains(path)) {
              _currentImages.add(path);
            }
          }
          _sortImageList(_currentImages);
          _restoringPaths.addAll(filesToRestore);
        });
        await _loadTreeAndCurrentLevel(silent: true);
        if (!mounted) return;
        unawaited(
          Future<void>.delayed(_dustFadeDuration).then((_) {
            if (!mounted) return;
            setState(() {
              _restoringPaths.removeAll(filesToRestore);
            });
          }),
        );
        _notificationService.showSnackBar(
          'Restored $movedCount ${movedCount == 1 ? "image" : "images"} from $displayTarget',
          richMessage: NotificationService.buildBoldUnderlinedSpan(
            'Restored $movedCount ${movedCount == 1 ? "image" : "images"} from ',
            displayTarget,
          ),
        );
      } else {
        _notificationService.showSnackBar(
          'Failed to undo move',
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isMoving = false;
          _isRestoringMove = false;
          _moveProgressCurrent = 0;
          _moveProgressTotal = 0;
          _moveTargetFolderName = null;
        });
      }
    }
  }

  Widget _buildMovingProgressFloatingCard(
      SnapgroveColors sc, bool isDark, bool isDesktop) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomOffset = (_isSelectionMode && !isDesktop)
        ? 84.0 + bottomInset
        : 16.0 + bottomInset;
    final targetName = _moveTargetFolderName ?? 'folder';
    final statusText = _isRestoringMove
        ? 'Restoring $_moveProgressTotal ${_moveProgressTotal == 1 ? "file" : "files"} from $targetName...'
        : 'Moving $_moveProgressTotal ${_moveProgressTotal == 1 ? "file" : "files"} to $targetName...';
    final double? progressValue =
        (_moveProgressTotal > 0 && _moveProgressCurrent > 0)
            ? (_moveProgressCurrent / _moveProgressTotal).clamp(0.0, 1.0)
            : null;

    return Positioned(
      bottom: bottomOffset,
      left: 16,
      right: 16,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 380),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: (isDark ? const Color(0xFF0A0A0B) : Colors.white)
                  .withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: sc.accent.withValues(alpha: 0.4),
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
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(sc.accent),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        statusText,
                        style: const TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (_moveProgressTotal > 0) ...[
                      const SizedBox(width: 8),
                      Text(
                        '$_moveProgressCurrent/$_moveProgressTotal',
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: sc.muted,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    minHeight: 4,
                    value: progressValue,
                    backgroundColor: sc.accent.withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation<Color>(sc.accent),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionFloatingDock(SnapgroveColors sc, bool isDark) {
    final hasSelection = _selectedImagePaths.isNotEmpty && !_isMoving;
    return Positioned(
      left: 14,
      right: 14,
      bottom: 14 + MediaQuery.paddingOf(context).bottom,
      child: AppBlur(
        solidColor: isDark ? const Color(0xFF0F0F12) : Colors.white,
        blurOpacity: 0.94,
        sigmaX: 16,
        sigmaY: 16,
        borderRadius: BorderRadius.circular(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? const Color(0xFF26262C) : sc.border,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 36,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Row(
            children: [
              TextButton(
                style: ButtonStyle(
                  backgroundColor: WidgetStateProperty.all(Colors.transparent),
                  foregroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.disabled)) {
                      return sc.deleteRed.withValues(alpha: 0.35);
                    }
                    return sc.deleteRed;
                  }),
                  overlayColor: WidgetStateProperty.all(
                    sc.deleteRed.withValues(alpha: 0.1),
                  ),
                  padding: WidgetStateProperty.all(
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                  shape: WidgetStateProperty.all(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  minimumSize: WidgetStateProperty.all(Size.zero),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: hasSelection ? _deleteSelectedImages : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(SnapSymbols.delete_outline, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      'Delete (${_selectedImagePaths.length})',
                      style: const TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Material(
                  color: hasSelection
                      ? sc.accent
                      : sc.accent.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: hasSelection ? _moveSelectedImages : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            SnapSymbols.drive_file_move_outline,
                            size: 15,
                            color: hasSelection ? Colors.white : Colors.white70,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Move (${_selectedImagePaths.length})',
                            style: TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color:
                                  hasSelection ? Colors.white : Colors.white70,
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
    );
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  String _formatDateTime(DateTime dt) {
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${pad(dt.month)}-${pad(dt.day)}  ${pad(dt.hour)}:${pad(dt.minute)}';
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.of(context).size.width;
    final topPadding = MediaQuery.paddingOf(context).top;
    const double headerBarHeight = 60.0;
    const double breadcrumbHeight = 40.0;
    final double stickyHeaderHeight =
        topPadding + headerBarHeight + breadcrumbHeight;
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final isDesktopPlatform =
        kIsWeb || defaultTargetPlatform != TargetPlatform.android;
    final isDesktop = !isAndroid && width >= 720;

    final currentNode = _currentNode;
    final isRoot = _currentRelPath.isEmpty;
    final childFolders = List<FolderNode>.from(currentNode?.children ?? []);
    if (locator.isRegistered<SettingsService>()) {
      locator<SettingsService>().sortFolderNodes(childFolders);
    }

    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );

    return EscBackScope(
      onBack: _navigateBack,
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (!isDesktopPlatform || !(ModalRoute.of(context)?.isCurrent ?? true)) {
            return KeyEventResult.ignored;
          }
          final primaryFocus = FocusManager.instance.primaryFocus;
          if (primaryFocus?.context?.widget is EditableText) {
            return KeyEventResult.ignored;
          }
          final isControlOrMeta =
              HardwareKeyboard.instance.isControlPressed ||
              HardwareKeyboard.instance.isMetaPressed;
          if (isControlOrMeta &&
              event.logicalKey == LogicalKeyboardKey.keyA) {
            if (_currentRelPath.isNotEmpty && _currentImages.isNotEmpty) {
              if (!_isSelectionMode) {
                setState(() {
                  _isSelectionMode = true;
                });
              }
              _selectAllImages();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          if (!isControlOrMeta &&
              !HardwareKeyboard.instance.isAltPressed &&
              event.logicalKey == LogicalKeyboardKey.keyM) {
            if (_isSelectionMode &&
                _selectedImagePaths.isNotEmpty &&
                !_isMoving) {
              unawaited(_moveSelectedImages());
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.delete ||
              event.logicalKey == LogicalKeyboardKey.backspace) {
            if (_isSelectionMode &&
                _selectedImagePaths.isNotEmpty &&
                !_isMoving) {
              unawaited(_deleteSelectedImages());
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          return KeyEventResult.ignored;
        },
        child: PopScope(
        canPop: !_isMerging &&
            !_isMoving &&
            !_isSelectionMode &&
            _navigationStack.length <= 1,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          _navigateBack();
        },
        child: AbsorbPointer(
          absorbing: _isMerging,
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: overlayStyle,
            child: Scaffold(
              backgroundColor: Theme.of(context).scaffoldBackgroundColor,
              body: Stack(
                children: [
                  _isLoading
                      ? Builder(
                          builder: (context) {
                            final effectiveColumns =
                                _getEffectiveColumns(width);
                            final double spacing =
                                (width < 600 && effectiveColumns >= 5)
                                    ? 3.0
                                    : 6.0;
                            return GridView.builder(
                              padding: EdgeInsets.fromLTRB(
                                16,
                                stickyHeaderHeight + 16,
                                16,
                                16 + MediaQuery.paddingOf(context).bottom,
                              ),
                              physics: const NeverScrollableScrollPhysics(),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: effectiveColumns,
                                crossAxisSpacing: spacing,
                                mainAxisSpacing: spacing,
                                childAspectRatio: 1.0,
                              ),
                              itemCount: effectiveColumns * 4,
                              itemBuilder: (context, index) =>
                                  const _ManageSkeletonTile(),
                            );
                          },
                        )
                      : KeyedSubtree(
                          key: ValueKey<String>(
                              'manage_scroll_$_currentRelPath'),
                          child: CustomScrollView(
                            key: _scrollViewportKey,
                            controller: _scrollController,
                            physics: _dragSelectController?.isDragging == true
                                ? const NeverScrollableScrollPhysics()
                                : null,
                            slivers: [
                            SliverToBoxAdapter(
                              child: SizedBox(height: stickyHeaderHeight),
                            ),

                            // ── Root compact callout (only at root level) ────
                            if (isRoot && currentNode != null)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding:
                                      const EdgeInsets.only(top: 10, bottom: 4),
                                  child: _buildRootCard(
                                      context, sc, isDark, currentNode, width),
                                ),
                              ),

                            // ── Folders / Subfolders section ─────────────────
                            if (childFolders.isNotEmpty && isRoot) ...[
                              SliverToBoxAdapter(
                                child: _buildFolderSectionHeader(
                                  title: 'FOLDERS',
                                  folderCount: childFolders.length,
                                  isRoot: true,
                                  sc: sc,
                                ),
                              ),
                              _isGridView
                                  ? _buildFolderGrid(context, sc, isDark,
                                      childFolders, isAndroid, width)
                                  : _buildFolderList(context, sc, isDark,
                                      childFolders, isAndroid),
                            ] else if (childFolders.isNotEmpty && !isRoot)
                              SliverToBoxAdapter(
                                child: AnimatedCrossFade(
                                  duration: const Duration(milliseconds: 240),
                                  sizeCurve: Curves.easeInOut,
                                  firstCurve: Curves.easeOut,
                                  secondCurve: Curves.easeIn,
                                  alignment: Alignment.topCenter,
                                  crossFadeState: _isSelectionMode
                                      ? CrossFadeState.showSecond
                                      : CrossFadeState.showFirst,
                                  firstChild: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _buildFolderSectionHeader(
                                        title: 'SUBFOLDERS',
                                        folderCount: childFolders.length,
                                        isRoot: false,
                                        sc: sc,
                                      ),
                                      _isGridView
                                          ? _buildFolderGridBox(
                                              context,
                                              sc,
                                              isDark,
                                              childFolders,
                                              isAndroid,
                                              width,
                                            )
                                          : _buildFolderListBox(
                                              context,
                                              sc,
                                              isDark,
                                              childFolders,
                                              isAndroid,
                                            ),
                                    ],
                                  ),
                                  secondChild: const SizedBox.shrink(),
                                ),
                              ),

                            // ── Images section ───────────────────────────────
                            if (!isRoot) ...[
                              if (_currentImages.isNotEmpty)
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding:
                                        const EdgeInsets.fromLTRB(16, 18, 16, 8),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'IMAGES IN THIS FOLDER (${_currentImages.length})',
                                          style: TextStyle(
                                            fontFamily: 'JetBrains Mono',
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: sc.muted,
                                            letterSpacing: 0.8,
                                          ),
                                        ),
                                        if (!_isSelectionMode)
                                          InkWell(
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            onTap: () {
                                              setState(() {
                                                _isSelectionMode = true;
                                              });
                                            },
                                            child: Padding(
                                              padding: const EdgeInsets.symmetric(
                                                  horizontal: 8, vertical: 3),
                                              child: Text(
                                                'Select',
                                                style: TextStyle(
                                                  fontFamily: 'JetBrains Mono',
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: sc.accent,
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (_isNavigatingFolder)
                                SliverPadding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 4),
                                  sliver: Builder(
                                    builder: (context) {
                                      final effectiveColumns =
                                          _getEffectiveColumns(width);
                                      final double spacing =
                                          (width < 600 && effectiveColumns >= 5)
                                              ? 3.0
                                              : 6.0;
                                      return SliverGrid(
                                        gridDelegate:
                                            SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: effectiveColumns,
                                          crossAxisSpacing: spacing,
                                          mainAxisSpacing: spacing,
                                          childAspectRatio: 1.0,
                                        ),
                                        delegate: SliverChildBuilderDelegate(
                                          (context, index) =>
                                              const _ManageSkeletonTile(),
                                          childCount: effectiveColumns * 3,
                                        ),
                                      );
                                    },
                                  ),
                                )
                              else if (_currentImages.isEmpty)
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.all(32),
                                    child: Center(
                                      child: Text(
                                        'No images directly in this folder',
                                        style: TextStyle(
                                            fontFamily: 'JetBrains Mono',
                                            fontSize: 13,
                                            color: sc.muted),
                                      ),
                                    ),
                                  ),
                                )
                              else
                                SliverPadding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 4),
                                  sliver: Builder(
                                    builder: (context) {
                                      final effectiveColumns =
                                          _getEffectiveColumns(width);
                                      final double spacing =
                                          (width < 600 && effectiveColumns >= 5)
                                              ? 3.0
                                              : 6.0;
                                      return SliverGrid(
                                        key: _imageGridSliverKey,
                                        gridDelegate:
                                            SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: effectiveColumns,
                                          crossAxisSpacing: spacing,
                                          mainAxisSpacing: spacing,
                                          childAspectRatio: 1.0,
                                        ),
                                        delegate: SliverChildBuilderDelegate(
                                          (context, index) => _buildImageTile(
                                              context, sc, index),
                                          childCount: _currentImages.length,
                                        ),
                                      );
                                    },
                                  ),
                                ),
                            ],

                            SliverToBoxAdapter(
                              child: SizedBox(
                                height: ((_isSelectionMode && !isDesktop)
                                        ? 108
                                        : 80) +
                                    MediaQuery.paddingOf(context).bottom,
                              ),
                            ),
                          ],
                        ),
                      ),

                  // ── Sticky blurred Top Header + Breadcrumb ─────────────────
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: _buildStickyTopHeaderAndBreadcrumb(
                      context: context,
                      sc: sc,
                      isDark: isDark,
                      isDesktop: isDesktop,
                      isAndroid: isAndroid,
                      currentNode: currentNode,
                      width: width,
                      topPadding: topPadding,
                      isRoot: isRoot,
                    ),
                  ),

                  if (!_isLoading) ...[
                    AndroidFastDragScrollbar(
                      controller: _scrollController,
                      topPadding: stickyHeaderHeight,
                      bottomPadding: MediaQuery.paddingOf(context).bottom +
                          ((_isSelectionMode && !isDesktop) ? 74.0 : 0.0),
                    ),
                    DirectionalJumpButton(
                      controller: _scrollController,
                      bottomOffset: MediaQuery.paddingOf(context).bottom +
                          18 +
                          ((_isSelectionMode && !isDesktop) ? 74.0 : 0.0),
                      rightOffset: isAndroid ? 26 : 18,
                    ),
                  ],

                  if (_isMerging)
                    Positioned(
                      bottom: 24 + MediaQuery.paddingOf(context).bottom,
                      left: 16,
                      right: 16,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: AppBlur(
                            borderRadius: BorderRadius.circular(14),
                            solidColor:
                                isDark ? const Color(0xFF0A0A0A) : Colors.white,
                            blurOpacity: 0.90,
                            sigmaX: 20,
                            sigmaY: 20,
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isDark
                                    ? const Color(0xFF222222)
                                    : const Color(0xFFE4E4E7),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.28),
                                  blurRadius: 20,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Color(0xFFFF1E6E),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        _mergeStatus ?? 'Merging folders...',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: 'JetBrains Mono',
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: const LinearProgressIndicator(
                                    minHeight: 4,
                                    color: Color(0xFFFF1E6E),
                                    backgroundColor: Color(0x22FF1E6E),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                  if (_isMoving)
                    _buildMovingProgressFloatingCard(sc, isDark, isDesktop),

                  if (isAndroid && MediaQuery.paddingOf(context).bottom > 0)
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      height: MediaQuery.paddingOf(context).bottom,
                      child: IgnorePointer(
                        child: AppBlur(
                          borderRadius: BorderRadius.zero,
                          sigmaX: 20,
                          sigmaY: 20,
                          solidColor:
                              Theme.of(context).scaffoldBackgroundColor,
                          blurOpacity: isDark ? 0.75 : 0.85,
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(
                                color: isDark
                                    ? const Color(0x18FFFFFF)
                                    : const Color(0x10000000),
                                width: 0.8,
                              ),
                            ),
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),

                  if (_isSelectionMode && !isDesktop)
                    _buildSelectionFloatingDock(sc, isDark),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }

  void _navigateToBreadcrumbRelPath(String targetRelPath) {
    if (targetRelPath == _currentRelPath) return;
    if (targetRelPath.isEmpty) {
      if (_navigationStack.length > 1) {
        _switchFolderLevel(() {
          _navigationStack.removeRange(1, _navigationStack.length);
        });
      }
      return;
    }
    final segments =
        targetRelPath.split('/').where((s) => s.isNotEmpty).toList();
    _switchFolderLevel(() {
      _navigationStack
        ..clear()
        ..add('');
      for (int i = 0; i < segments.length; i++) {
        _navigationStack.add(segments.sublist(0, i + 1).join('/'));
      }
    });
  }

  Widget _buildStickyTopHeaderAndBreadcrumb({
    required BuildContext context,
    required SnapgroveColors sc,
    required bool isDark,
    required bool isDesktop,
    required bool isAndroid,
    required FolderNode? currentNode,
    required double width,
    required double topPadding,
    required bool isRoot,
  }) {
    final bgColor = AppBlur.getBackgroundColor(
      (isDark ? const Color(0xFF000000) : Colors.white)
          .withValues(alpha: 0.85),
      Theme.of(context).scaffoldBackgroundColor,
    );

    return ClipRect(
      child: BackdropFilter(
        filter: AppBlur.filter(sigmaX: 16, sigmaY: 16)!,
        child: Container(
          color: bgColor,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: topPadding),
              Container(
                height: 60,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    if (isDesktop && _isSelectionMode) ...[
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF141418)
                              : sc.iconBg,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF22222A)
                                : sc.iconBorder,
                          ),
                        ),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: _navigateBack,
                            splashColor: sc.rippleColor,
                            child: Center(
                              child: Icon(
                                SnapSymbols.close,
                                size: 16,
                                color: isDark
                                    ? const Color(0xFFD4D4D8)
                                    : Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Flexible(
                              child: Text(
                                displayFolderName(
                                    currentNode?.name ?? 'Folder'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.heading(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : Colors.black,
                                  height: 1.1,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text.rich(
                              TextSpan(
                                style: const TextStyle(
                                  fontFamily: 'JetBrains Mono',
                                  fontSize: 11,
                                ),
                                children: [
                                  TextSpan(
                                    text: '${_currentImages.length} items · ',
                                    style: TextStyle(color: sc.dim),
                                  ),
                                  TextSpan(
                                    text:
                                        '${_selectedImagePaths.length} SELECTED',
                                    style: TextStyle(
                                      color: _selectedImagePaths.isNotEmpty
                                          ? sc.accent
                                          : sc.dim,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: sc.iconBg,
                          shape: BoxShape.circle,
                          border: Border.all(color: sc.iconBorder),
                        ),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: _navigateBack,
                            splashColor: sc.rippleColor,
                            child: Center(
                              child: Icon(
                                SnapSymbols.arrow_back_ios_new,
                                size: 16,
                                color: isDark
                                    ? const Color(0xFFD4D4D8)
                                    : Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _isSelectionMode
                              ? '${_selectedImagePaths.length} selected'
                              : (isRoot
                                  ? 'Manage Folders'
                                  : displayFolderName(
                                      _currentRelPath.split('/').last)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.heading(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black,
                            height: 1.1,
                          ),
                        ),
                      ),
                    ],
                    ..._buildAppBarActions(context, sc, isDark, isDesktop,
                        isAndroid, currentNode, width),
                  ],
                ),
              ),
              _buildBreadcrumbBar(context, sc, isDark, isRoot),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBreadcrumbBar(
    BuildContext context,
    SnapgroveColors sc,
    bool isDark,
    bool isRoot,
  ) {
    final segments = isRoot
        ? const <String>[]
        : _currentRelPath.split('/').where((s) => s.isNotEmpty).toList();

    Widget buildCapsule({
      required VoidCallback? onTap,
      required Widget child,
      bool isActive = false,
    }) {
      return Material(
        color: isActive
            ? sc.accent.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          hoverColor: sc.menuHover,
          focusColor: sc.accent.withValues(alpha: 0.16),
          splashColor: sc.rippleColor,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: child,
          ),
        ),
      );
    }

    return Container(
      height: 40,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.02)
            : Colors.black.withValues(alpha: 0.02),
        border: Border(
          bottom: BorderSide(color: sc.hairline),
        ),
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              buildCapsule(
                isActive: isRoot,
                onTap: () => _navigateToBreadcrumbRelPath(''),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(SnapSymbols.home_outlined, size: 15, color: sc.accent),
                    const SizedBox(width: 5),
                    Text(
                      widget.rootTitle.isNotEmpty ? widget.rootTitle : 'ROOT',
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 12,
                        fontWeight: isRoot ? FontWeight.w700 : FontWeight.w500,
                        color: isRoot ? sc.accent : sc.muted,
                      ),
                    ),
                  ],
                ),
              ),
              for (int i = 0; i < segments.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Icon(SnapSymbols.chevron_right,
                      size: 15, color: sc.muted),
                ),
                buildCapsule(
                  isActive: i == segments.length - 1,
                  onTap: i < segments.length - 1
                      ? () => _navigateToBreadcrumbRelPath(
                            segments.sublist(0, i + 1).join('/'),
                          )
                      : null,
                  child: Text(
                    displayFolderName(segments[i]),
                    style: TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 12,
                      fontWeight: i == segments.length - 1
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: i == segments.length - 1 ? sc.accent : sc.muted,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFolderSectionHeader({
    required String title,
    required int folderCount,
    required bool isRoot,
    required SnapgroveColors sc,
  }) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$title ($folderCount)',
                style: AppTypography.mono(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: sc.dim,
                  letterSpacing: 1.2,
                ),
              ),
              if (isRoot && _isRootHidden) ...[
                const SizedBox(width: 8),
                Tooltip(
                  message:
                      '${_rootTree?.totalImageCount ?? 0} items • ${_rootTree?.children.length ?? 0} folders',
                  triggerMode: TooltipTriggerMode.tap,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.4),
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(SnapSymbols.folder_special_rounded,
                            size: 11, color: Color(0xFFF59E0B)),
                        SizedBox(width: 3),
                        Text(
                          'ROOT',
                          style: TextStyle(
                            fontFamily: 'JetBrains Mono',
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFF59E0B),
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => setState(() => _isGridView = !_isGridView),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: sc.surfaceMuted,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: sc.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _isGridView
                          ? SnapSymbols.view_list
                          : SnapSymbols.grid_view,
                      size: 15,
                      color: sc.muted,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _isGridView ? 'List' : 'Grid',
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: sc.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── AppBar actions ─────────────────────────────────────────────────────────

  List<Widget> _buildAppBarActions(
    BuildContext context,
    dynamic sc,
    bool isDark,
    bool isDesktop,
    bool isAndroid,
    FolderNode? currentNode,
    double width,
  ) {
    final isRoot = _currentRelPath.isEmpty;

    // 1. Selection mode
    if (_isSelectionMode) {
      if (isDesktop) {
        final hasSelection = _selectedImagePaths.isNotEmpty;
        final allSelected = _currentImages.isNotEmpty &&
            _selectedImagePaths.length == _currentImages.length;
        final pillBg = isDark ? const Color(0xFF141419) : sc.surfaceMuted;
        final pillBorder =
            Border.all(color: isDark ? const Color(0xFF22222A) : sc.border);

        return [
          _DesktopSelectDropdownPill(
            allSelected: allSelected,
            hasSelection: hasSelection,
            onSelectAll: _selectAllImages,
            onUnselectAll: _clearImageSelection,
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(999),
              border: pillBorder,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedOpacity(
                  opacity: hasSelection ? 1.0 : 0.35,
                  duration: const Duration(milliseconds: 150),
                  child: Material(
                    color: sc.accent,
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: hasSelection ? _moveSelectedImages : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              SnapSymbols.drive_file_move_outline,
                              size: 14,
                              color: isDark ? Colors.black : Colors.white,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Move (${_selectedImagePaths.length})',
                              style: TextStyle(
                                fontFamily: 'JetBrains Mono',
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.black : Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                AnimatedOpacity(
                  opacity: hasSelection ? 1.0 : 0.35,
                  duration: const Duration(milliseconds: 150),
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      hoverColor: sc.deleteRed.withValues(alpha: 0.12),
                      onTap: hasSelection ? _deleteSelectedImages : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              SnapSymbols.delete_outline,
                              size: 14,
                              color: sc.deleteRed,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Delete',
                              style: TextStyle(
                                fontFamily: 'JetBrains Mono',
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: sc.deleteRed,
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
          const SizedBox(width: 8),
        ];
      } else {
        // Mobile in selection mode: blurred More menu (Delete is in the floating dock)
        return [
          IconButton(
            icon: const Icon(SnapSymbols.more_vert, size: 22),
            tooltip: 'Selection options',
            onPressed: () async {
              final screenW = MediaQuery.sizeOf(context).width;
              final chosen = await _showBlurredContextMenu(
                context,
                Offset(screenW - 236, MediaQuery.paddingOf(context).top + 56),
                [
                  (
                    value: 'select_all',
                    icon: SnapSymbols.done_all,
                    label: 'Select all',
                    isDanger: false,
                    dividerBefore: false,
                  ),
                  (
                    value: 'unselect_all',
                    icon: SnapSymbols.deselect,
                    label: 'Unselect all',
                    isDanger: false,
                    dividerBefore: false,
                  ),
                  (
                    value: 'cancel_select',
                    icon: SnapSymbols.close_rounded,
                    label: 'Cancel select',
                    isDanger: true,
                    dividerBefore: true,
                  ),
                ],
              );
              if (!mounted || chosen == null) return;
              switch (chosen) {
                case 'select_all':
                  setState(() {
                    _selectedImagePaths.addAll(_currentImages);
                    _selectionVersion.value++;
                  });
                  break;
                case 'unselect_all':
                  setState(() {
                    _selectedImagePaths.clear();
                    _selectionAnchorPath = null;
                    _selectionVersion.value++;
                  });
                  break;
                case 'cancel_select':
                  setState(() {
                    _isSelectionMode = false;
                    _selectedImagePaths.clear();
                    _selectionAnchorPath = null;
                    _selectionVersion.value++;
                  });
                  break;
              }
            },
          ),
          const SizedBox(width: 4),
        ];
      }
    }

    // 2. Normal mode at ROOT: Merge + More menu (with New Folder inside)
    if (isRoot) {
      final canMerge = _countMergeableFolders(_rootTree) >= 2;
      return [
        Center(
          child: Tooltip(
            message: 'Merge folders (requires 2+)',
            child: Opacity(
              opacity: canMerge ? 1.0 : 0.4,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: canMerge ? _startMergeFoldersFlow : null,
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: sc.iconBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: sc.iconBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(SnapSymbols.call_merge, size: 15, color: sc.accent),
                      const SizedBox(width: 5),
                      Text(
                        'Merge',
                        style: AppTypography.button(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: sc.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          icon: const Icon(SnapSymbols.more_vert, size: 22),
          tooltip: 'More',
          onPressed: () async {
            final screenW = MediaQuery.sizeOf(context).width;
            final chosen = await _showBlurredContextMenu(
              context,
              Offset(screenW - 236, MediaQuery.paddingOf(context).top + 56),
              [
                if (currentNode != null)
                  (
                    value: 'new_folder',
                    icon: SnapSymbols.create_new_folder,
                    label: 'New Folder',
                    isDanger: false,
                    dividerBefore: false,
                  ),
                (
                  value: 'theme',
                  icon: SnapSymbols.palette_outlined,
                  label: 'Theme',
                  isDanger: false,
                  dividerBefore: currentNode != null,
                ),
                (
                  value: 'settings',
                  icon: SnapSymbols.settings_outlined,
                  label: 'Settings',
                  isDanger: false,
                  dividerBefore: false,
                ),
              ],
            );
            if (!mounted || chosen == null) return;
            if (chosen == 'new_folder') {
              await _showCreateFolderDialog();
            } else if (chosen == 'theme') {
              await _showThemeDialog();
            } else if (chosen == 'settings') {
              await _openSettings();
            }
          },
        ),
        const SizedBox(width: 4),
      ];
    }

    // 3. Normal mode inside SUBFOLDER: blurred More menu on mobile & desktop
    final currentFolderPath = _currentNode?.path;
    Future<void> openFolderMoreMenu() async {
      final screenW = MediaQuery.sizeOf(context).width;
      final showSelect = !isDesktop && _currentImages.isNotEmpty;
      final showNewFolder = currentNode != null;
      final chosen = await _showBlurredContextMenu(
        context,
        Offset(screenW - 236, MediaQuery.paddingOf(context).top + 56),
        [
          if (showSelect)
            (
              value: 'select',
              icon: SnapSymbols.checklist,
              label: 'Select Images',
              isDanger: false,
              dividerBefore: false,
            ),
          if (showNewFolder)
            (
              value: 'new_folder',
              icon: SnapSymbols.create_new_folder,
              label: 'New Folder',
              isDanger: false,
              dividerBefore: showSelect,
            ),
          (
            value: 'grid',
            icon: SnapSymbols.grid_view,
            label: 'Image Grid Layout',
            isDanger: false,
            dividerBefore: !showNewFolder && showSelect,
          ),
          (
            value: 'sort',
            icon: SnapSymbols.sort,
            label: 'Sort',
            isDanger: false,
            dividerBefore: false,
          ),
          if (currentFolderPath != null)
            (
              value: 'open_fm',
              icon: SnapSymbols.folder_open_rounded,
              label: (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
                  ? 'Open in Explorer'
                  : 'Open in File Manager',
              isDanger: false,
              dividerBefore: true,
            ),
          (
            value: 'theme',
            icon: SnapSymbols.palette_outlined,
            label: 'Theme',
            isDanger: false,
            dividerBefore: true,
          ),
          (
            value: 'settings',
            icon: SnapSymbols.settings_outlined,
            label: 'Settings',
            isDanger: false,
            dividerBefore: false,
          ),
        ],
      );
      if (!mounted || chosen == null) return;
      switch (chosen) {
        case 'select':
          setState(() => _isSelectionMode = true);
          break;
        case 'new_folder':
          await _showCreateFolderDialog();
          break;
        case 'grid':
          await _showGridDialog(width);
          break;
        case 'sort':
          await _showSortDialog();
          break;
        case 'open_fm':
          if (currentFolderPath != null) {
            await _openFolderInFileManager(currentFolderPath);
          }
          break;
        case 'theme':
          await _showThemeDialog();
          break;
        case 'settings':
          await _openSettings();
          break;
      }
    }

    if (isDesktop) {
      return [
        if (_currentImages.isNotEmpty)
          IconButton(
            tooltip: 'Select Images',
            icon: const Icon(SnapSymbols.checklist, size: 22),
            onPressed: () => setState(() => _isSelectionMode = true),
          ),
        IconButton(
          icon: const Icon(SnapSymbols.more_vert, size: 22),
          tooltip: 'More',
          onPressed: openFolderMoreMenu,
        ),
        const SizedBox(width: 8),
      ];
    } else {
      return [
        IconButton(
          icon: const Icon(SnapSymbols.more_vert, size: 22),
          tooltip: 'More',
          onPressed: openFolderMoreMenu,
        ),
        const SizedBox(width: 4),
      ];
    }
  }

  // ── Root callout quote card ────────────────────────────────────────────────

  Widget _buildRootCard(
    BuildContext context,
    dynamic sc,
    bool isDark,
    FolderNode node,
    double width,
  ) {
    final borderColor =
        isDark ? const Color(0xFF2C2C32) : sc.iconBorder;
    final bgColor =
        isDark ? const Color(0xFF0D0D10) : sc.surfaceSubtle;
    final textPrimary = isDark ? Colors.white : Colors.black;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: CustomPaint(
        painter: _DashedRoundedRectPainter(
          color: borderColor,
          radius: 12,
        ),
        child: Material(
          color: bgColor,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _openFolderInFileManager(node.path),
            hoverColor: sc.surfaceMuted,
            splashColor: sc.rippleColor,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.rootTitle.isNotEmpty
                                    ? widget.rootTitle
                                    : 'Root Folder',
                                style: AppTypography.body(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: sc.surfaceMuted,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: borderColor),
                              ),
                              child: Text(
                                'ROOT',
                                style: AppTypography.mono(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w500,
                                  color: isDark
                                      ? const Color(0xFFA1A1AA)
                                      : sc.muted,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: 'Open in File Manager',
                        child: Icon(
                          SnapSymbols.folder_open_rounded,
                          size: 17,
                          color: sc.dim,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${node.totalImageCount} ${node.totalImageCount == 1 ? 'item' : 'items'} · ${node.children.length} ${node.children.length == 1 ? 'folder' : 'folders'}',
                    style: AppTypography.mono(
                      fontSize: 11,
                      color: sc.dim,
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

  // ── Folder list (compact mobile view with focus support) ───────────────────

  Widget _buildFolderListItem(
    BuildContext context,
    dynamic sc,
    bool isDark,
    FolderNode child,
    bool isLast,
    bool isAndroid,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(builder: (context, constraints) {
          return _FocusableFolderListItem(
            childNode: child,
            sc: sc,
            isDark: isDark,
            isAndroid: isAndroid,
            maxWidth: constraints.maxWidth,
            onTap: () => _navigateToChild(child),
            onAction: (pos) => _onFolderAction(context, child, pos),
          );
        }),
        if (!isLast)
          FractionallySizedBox(
            widthFactor: MediaQuery.sizeOf(context).width >= 600 ? 1.0 : 0.78,
            child: Container(height: 1, color: sc.hairline),
          ),
      ],
    );
  }

  Widget _buildFolderList(
    BuildContext context,
    dynamic sc,
    bool isDark,
    List<FolderNode> folders,
    bool isAndroid,
  ) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) => _buildFolderListItem(
            context,
            sc,
            isDark,
            folders[index],
            index == folders.length - 1,
            isAndroid,
          ),
          childCount: folders.length,
        ),
      ),
    );
  }

  Widget _buildFolderListBox(
    BuildContext context,
    dynamic sc,
    bool isDark,
    List<FolderNode> folders,
    bool isAndroid,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < folders.length; i++)
            _buildFolderListItem(
              context,
              sc,
              isDark,
              folders[i],
              i == folders.length - 1,
              isAndroid,
            ),
        ],
      ),
    );
  }

  // ── Folder grid (compact UI-2 layout) ─────────────────────────────────────

  SliverGridDelegateWithFixedCrossAxisCount _folderGridDelegate(
    BuildContext context,
    double width,
  ) {
    final crossAxisCount = width < 360
        ? 3
        : width < 540
            ? 3
            : width < 800
                ? 4
                : width < 1100
                    ? 6
                    : 7;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: crossAxisCount,
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      mainAxisExtent:
          (98 * MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.35))
              .ceilToDouble(),
    );
  }

  Widget _buildFolderGrid(
    BuildContext context,
    dynamic sc,
    bool isDark,
    List<FolderNode> folders,
    bool isAndroid,
    double width,
  ) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      sliver: SliverGrid(
        gridDelegate: _folderGridDelegate(context, width),
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final child = folders[index];
            return _FolderGridCard(
              node: child,
              sc: sc,
              isDark: isDark,
              isAndroid: isAndroid,
              onTap: () => _navigateToChild(child),
              onAction: (pos) => _onFolderAction(context, child, pos),
            );
          },
          childCount: folders.length,
        ),
      ),
    );
  }

  Widget _buildFolderGridBox(
    BuildContext context,
    dynamic sc,
    bool isDark,
    List<FolderNode> folders,
    bool isAndroid,
    double width,
  ) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      gridDelegate: _folderGridDelegate(context, width),
      itemCount: folders.length,
      itemBuilder: (context, index) {
        final child = folders[index];
        return _FolderGridCard(
          node: child,
          sc: sc,
          isDark: isDark,
          isAndroid: isAndroid,
          onTap: () => _navigateToChild(child),
          onAction: (pos) => _onFolderAction(context, child, pos),
        );
      },
    );
  }

  // ── Image Grid Layout, Sort, Theme & Settings dialogs ──────────────────────

  Future<void> _showGridDialog(double width) async {
    final sc = context.snapgroveColors;
    final isMobile = width < 600;
    final List<int> options = isMobile ? [2, 3, 4, 5] : [3, 4, 5, 6, 7, 10, 12];
    final maxAllowed = _getMaxAllowedColumns(width);
    final currentEffective = _getEffectiveColumns(width);

    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) => StatefulBuilder(
        builder: (context, setStateDialog) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return Center(
            child: Material(
              color: Colors.transparent,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: BackdropFilter(
                  filter: AppBlur.filter(sigmaX: 20, sigmaY: 20)!,
                  child: Container(
                    width: 340,
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: AppBlur.getBackgroundColor(
                        (isDark ? const Color(0xFF0A0A0B) : Colors.white)
                            .withValues(alpha: 0.80),
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark
                            ? const Color(0x22FFFFFF)
                            : const Color(0x18000000),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.2),
                          blurRadius: 40,
                          offset: const Offset(0, 20),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Image Grid Layout',
                          style: AppTypography.heading(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Choose the number of columns',
                          textAlign: TextAlign.center,
                          style: AppTypography.body(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w400,
                            color: sc.muted,
                          ),
                        ),
                        const SizedBox(height: 24),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          alignment: WrapAlignment.center,
                          children: options.map((opt) {
                            final isDisabled = opt > maxAllowed;
                            final isActive = currentEffective == opt;
                            final bgColor = isActive
                                ? (isDark ? Colors.white : Colors.black)
                                : sc.surfaceMuted;
                            final fgColor = isActive
                                ? (isDark ? Colors.black : Colors.white)
                                : sc.muted;

                            return InkWell(
                              onTap: isDisabled
                                  ? null
                                  : () {
                                      setState(
                                          () => _userSelectedColumns = opt);
                                      if (locator
                                          .isRegistered<StorageService>()) {
                                        locator<StorageService>().write(
                                          'settings',
                                          'manage_grid_columns',
                                          opt,
                                        );
                                      }
                                      Navigator.of(ctx).pop();
                                    },
                              borderRadius: BorderRadius.circular(8),
                              child: AnimatedOpacity(
                                duration: const Duration(milliseconds: 200),
                                opacity: isDisabled ? 0.3 : 1.0,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  width: 48,
                                  height: 48,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: bgColor,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isDisabled
                                          ? Colors.transparent
                                          : (isActive
                                              ? Colors.transparent
                                              : sc.border),
                                    ),
                                  ),
                                  child: Text(
                                    '$opt',
                                    style: AppTypography.mono(
                                      fontSize: 15,
                                      fontWeight: isActive
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: fgColor,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
      transitionBuilder: (ctx, anim1, anim2, child) {
        final curve = Curves.easeOutBack.transform(anim1.value);
        return Transform.scale(
          scale: 0.9 + (0.1 * curve),
          child: Opacity(opacity: anim1.value, child: child),
        );
      },
    );
  }

  Future<void> _showSortDialog() async {
    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) => StatefulBuilder(
        builder: (context, setStateDialog) {
          final sc = context.snapgroveColors;
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final currentField = _sortField;
          final currentOrder = _sortOrder;

          return Center(
            child: Material(
              color: Colors.transparent,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: BackdropFilter(
                  filter: AppBlur.filter(sigmaX: 20, sigmaY: 20)!,
                  child: Container(
                    width: 310,
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: AppBlur.getBackgroundColor(
                        (isDark ? const Color(0xFF0A0A0B) : Colors.white)
                            .withValues(alpha: 0.80),
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark
                            ? const Color(0x22FFFFFF)
                            : const Color(0x18000000),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.2),
                          blurRadius: 40,
                          offset: const Offset(0, 20),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Sort by',
                          textAlign: TextAlign.center,
                          style: AppTypography.heading(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Column(
                          children: [
                            _ManageSortOptionTile(
                              label: 'Date Modified',
                              isActive: currentField == SortField.dateModified,
                              isFirst: true,
                              isLast: false,
                              onTap: () async {
                                setStateDialog(() {});
                                await _setSort(
                                    SortField.dateModified, currentOrder);
                              },
                            ),
                            const SizedBox(height: 2),
                            _ManageSortOptionTile(
                              label: 'Name',
                              isActive: currentField == SortField.name,
                              isFirst: false,
                              isLast: false,
                              onTap: () async {
                                setStateDialog(() {});
                                await _setSort(SortField.name, currentOrder);
                              },
                            ),
                            const SizedBox(height: 2),
                            _ManageSortOptionTile(
                              label: 'File Size',
                              isActive: currentField == SortField.size,
                              isFirst: false,
                              isLast: true,
                              onTap: () async {
                                setStateDialog(() {});
                                await _setSort(SortField.size, currentOrder);
                              },
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Divider(color: sc.border, height: 1),
                        ),
                        Text(
                          'Order by',
                          textAlign: TextAlign.center,
                          style: AppTypography.heading(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Column(
                          children: [
                            _ManageSortOptionTile(
                              label: 'Ascending',
                              isActive: currentOrder == SortOrder.ascending,
                              isFirst: true,
                              isLast: false,
                              onTap: () async {
                                setStateDialog(() {});
                                await _setSort(
                                    currentField, SortOrder.ascending);
                              },
                            ),
                            const SizedBox(height: 2),
                            _ManageSortOptionTile(
                              label: 'Descending',
                              isActive: currentOrder == SortOrder.descending,
                              isFirst: false,
                              isLast: true,
                              onTap: () async {
                                setStateDialog(() {});
                                await _setSort(
                                    currentField, SortOrder.descending);
                              },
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
        },
      ),
      transitionBuilder: (ctx, anim1, anim2, child) {
        final curve = Curves.easeOutBack.transform(anim1.value);
        return Transform.scale(
          scale: 0.9 + (0.1 * curve),
          child: Opacity(opacity: anim1.value, child: child),
        );
      },
    );
  }

  Future<void> _showThemeDialog() async {
    final appVM = locator<AppViewModel>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.2),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) => ThemeDialog(
        currentTheme: appVM.themeMode,
        onThemeChanged: appVM.setThemeMode,
      ),
      transitionBuilder: (ctx, anim1, anim2, child) {
        final curve = Curves.easeOutBack.transform(anim1.value);
        return Transform.scale(
          scale: 0.9 + (0.1 * curve),
          child: Opacity(opacity: anim1.value, child: child),
        );
      },
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const SettingsView(),
      ),
    );
    if (mounted) {
      setState(() {});
    }
  }

  double _currentGridSpacing() {
    if (!mounted) return 6.0;
    final width = MediaQuery.sizeOf(context).width;
    final effectiveColumns = _getEffectiveColumns(width);
    return (width < 600 && effectiveColumns >= 5) ? 3.0 : 6.0;
  }

  void _toggleImageSelection(String imgPath) {
    if (_fadingOutPaths.containsKey(imgPath)) return;
    setState(() {
      if (_selectedImagePaths.contains(imgPath)) {
        _selectedImagePaths.remove(imgPath);
        if (_selectedImagePaths.isEmpty) {
          _isSelectionMode = false;
          _selectionAnchorPath = null;
        } else {
          _selectionAnchorPath = imgPath;
        }
      } else {
        _selectedImagePaths.add(imgPath);
        _selectionAnchorPath = imgPath;
      }
      _selectionVersion.value++;
    });
  }

  void _selectImageRangeTo(String imgPath) {
    if (_fadingOutPaths.containsKey(imgPath)) return;
    final anchor = _selectionAnchorPath;
    if (anchor == null) {
      _toggleImageSelection(imgPath);
      return;
    }
    final anchorIdx = _currentImages.indexOf(anchor);
    final targetIdx = _currentImages.indexOf(imgPath);
    if (anchorIdx < 0 || targetIdx < 0) {
      _toggleImageSelection(imgPath);
      return;
    }
    final start = math.min(anchorIdx, targetIdx);
    final end = math.max(anchorIdx, targetIdx);
    setState(() {
      for (int i = start; i <= end; i++) {
        final path = _currentImages[i];
        if (!_fadingOutPaths.containsKey(path)) {
          _selectedImagePaths.add(path);
        }
      }
      _selectionVersion.value++;
    });
  }

  void _onDragSelectRangeChanged(int startIdx, int currentIdx) {
    if (_currentImages.isEmpty) return;
    final start =
        math.min(startIdx, currentIdx).clamp(0, _currentImages.length - 1);
    final end =
        math.max(startIdx, currentIdx).clamp(0, _currentImages.length - 1);
    final next = Set<String>.from(_preDragSelection);
    for (int i = start; i <= end; i++) {
      final path = _currentImages[i];
      if (!_fadingOutPaths.containsKey(path)) {
        next.add(path);
      }
    }
    setState(() {
      _selectedImagePaths
        ..clear()
        ..addAll(next);
      _selectionVersion.value++;
    });
  }

  void _selectAllImages() {
    setState(() {
      _selectedImagePaths.addAll(
        _currentImages.where((path) => !_fadingOutPaths.containsKey(path)),
      );
      _selectionVersion.value++;
    });
  }

  void _clearImageSelection() {
    setState(() {
      _selectedImagePaths.clear();
      _selectionAnchorPath = null;
      _selectionVersion.value++;
    });
  }

  void _openImagePreview(int index, {bool selectionPreview = false}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ImagePreviewView(
          files: _currentImages,
          initialIndex: index,
          directoryPath: widget.rootPath,
          subfolders: _rootTree?.children.map((c) => c.relPath).toList(),
          isSelectionPreview: selectionPreview,
          isPathSelected: (p) => _selectedImagePaths.contains(p),
          onToggleSelection: _toggleImageSelection,
          selectionListenable: _selectionVersion,
          onFolderCreated: (name) =>
              _fileService.createSubfolder(widget.rootPath, name),
          onFileMoved: (file, folder) async {
            final res = await _fileService.moveFilesToFolder(
                widget.rootPath, folder, [file]);
            if (res.isSuccess && locator.isRegistered<FeedbackService>()) {
              unawaited(locator<FeedbackService>().onMoveComplete());
            }
            return res.isSuccess;
          },
          onFileMovedWithResult: (file, folder) async {
            final res = await _fileService.moveFilesToFolder(
                widget.rootPath, folder, [file]);
            if (res.totalMoved > 0 && locator.isRegistered<FeedbackService>()) {
              unawaited(locator<FeedbackService>().onMoveComplete());
            }
            return res;
          },
          onUndoMove: (files, folder, {records}) =>
              _fileService.undoMoveFiles(
                  widget.rootPath, folder, files,
                  records: records),
          onFileDeleted: (file) async {
            final result = await _fileService.deleteFilesPermanently([file]);
            if (result.success && locator.isRegistered<FeedbackService>()) {
              unawaited(locator<FeedbackService>().onDeleteComplete());
            }
            return result.success;
          },
          onFileMoveToBin: (file) async {
            final result =
                await _fileService.moveToBin(widget.rootPath, [file]);
            if (result.success && locator.isRegistered<FeedbackService>()) {
              unawaited(locator<FeedbackService>().onDeleteComplete());
            }
            return result.success;
          },
        ),
      ),
    ).then((_) {
      SystemUiUtil.restoreSystemUI();
      if (mounted) {
        _loadTreeAndCurrentLevel(silent: true);
      }
    });
  }

  // ── Image tile (with PC context menu) ──────────────────────────────────────

  Widget _buildImageTile(BuildContext context, dynamic sc, int index) {
    final imgPath = _currentImages[index];
    final fadeKind = _fadingOutPaths[imgPath];
    if (fadeKind != null) {
      return _DustFadeSkeletonTile(
        key: ValueKey('dust_$imgPath'),
        kind: fadeKind,
      );
    }

    final isSelected = _selectedImagePaths.contains(imgPath);
    final isRestoring = _restoringPaths.contains(imgPath);
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final isDesktopPlatform =
        kIsWeb || defaultTargetPlatform != TargetPlatform.android;

    return _ManageFolderImageTile(
      path: imgPath,
      thumbnailManager: _thumbnailManager,
      fallbackColor: sc.surfaceMuted,
      isDesktop: isDesktopPlatform,
      isSelectionMode: _isSelectionMode,
      isSelected: isSelected,
      isRestoring: isRestoring,
      onTap: () {
        if (_isSelectionMode) {
          if (isDesktopPlatform && HardwareKeyboard.instance.isShiftPressed) {
            _selectImageRangeTo(imgPath);
          } else {
            _toggleImageSelection(imgPath);
          }
        } else {
          _openImagePreview(index);
        }
      },
      onLongPress: !isAndroid
          ? () {
              setState(() {
                _isSelectionMode = true;
                _selectedImagePaths.add(imgPath);
                _selectionAnchorPath = imgPath;
                _selectionVersion.value++;
              });
            }
          : null,
      onLongPressStart: isAndroid
          ? (details) {
              if (_fadingOutPaths.containsKey(imgPath)) return;
              _preDragSelection = Set<String>.from(_selectedImagePaths);
              setState(() {
                _isSelectionMode = true;
                _selectedImagePaths.add(imgPath);
                _selectionAnchorPath = imgPath;
                _selectionVersion.value++;
              });
              final viewportBox = _scrollViewportKey.currentContext
                  ?.findRenderObject() as RenderBox?;
              if (viewportBox != null) {
                _dragSelectController?.startDrag(
                  details.globalPosition,
                  index,
                  viewportBox,
                );
              }
            }
          : null,
      onLongPressMoveUpdate: isAndroid
          ? (details) {
              final viewportBox = _scrollViewportKey.currentContext
                  ?.findRenderObject() as RenderBox?;
              if (viewportBox != null) {
                _dragSelectController?.updateDrag(
                  details.globalPosition,
                  viewportBox,
                );
              }
            }
          : null,
      onLongPressEnd: isAndroid ? (_) => _dragSelectController?.endDrag() : null,
      onLongPressCancel:
          isAndroid ? () => _dragSelectController?.endDrag() : null,
      onSecondaryTapUp: !isAndroid
          ? (details) =>
              _showImageContextMenu(context, imgPath, details.globalPosition)
          : null,
      onToggleSelection: () {
        if (!_isSelectionMode) {
          setState(() {
            _isSelectionMode = true;
            _selectedImagePaths.add(imgPath);
            _selectionAnchorPath = imgPath;
            _selectionVersion.value++;
          });
        } else {
          _toggleImageSelection(imgPath);
        }
      },
      onQuickPreview: () =>
          _openImagePreview(index, selectionPreview: _isSelectionMode),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Focusable folder list item (for both Mobile & PC)
// ─────────────────────────────────────────────────────────────────────────────

class _FocusableFolderListItem extends StatefulWidget {
  final FolderNode childNode;
  final dynamic sc;
  final bool isDark;
  final bool isAndroid;
  final double maxWidth;
  final VoidCallback onTap;
  final void Function(Offset?) onAction;

  const _FocusableFolderListItem({
    required this.childNode,
    required this.sc,
    required this.isDark,
    required this.isAndroid,
    required this.maxWidth,
    required this.onTap,
    required this.onAction,
  });

  @override
  State<_FocusableFolderListItem> createState() =>
      _FocusableFolderListItemState();
}

class _FocusableFolderListItemState extends State<_FocusableFolderListItem> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final sc = widget.sc;
    final isDark = widget.isDark;
    final child = widget.childNode;
    final isQueue = isQueueFolderName(child.name);
    final iconColor = isQueue ? kQueueFolderColor : sc.accent;
    final label = displayFolderName(child.name);
    final hasSubfolders = child.children.isNotEmpty;
    final textPrimary = isDark ? Colors.white : Colors.black;

    return FocusableActionDetector(
      onShowFocusHighlight: (val) => setState(() => _isFocused = val),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => widget.onTap(),
        ),
      },
      child: GestureDetector(
        onLongPress:
            widget.isAndroid ? () => widget.onAction(null) : null,
        onSecondaryTapUp: !widget.isAndroid
            ? (details) => widget.onAction(details.globalPosition)
            : null,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(10),
            hoverColor: isDark
                ? const Color(0xFF111114)
                : const Color(0xFFF3F3F5),
            focusColor: Colors.transparent,
            splashColor: sc.rippleColor,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              decoration: BoxDecoration(
                color: _isFocused
                    ? sc.accent.withValues(alpha: 0.08)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: _isFocused
                    ? Border.all(color: sc.accent.withValues(alpha: 0.5))
                    : null,
              ),
              child: Row(
                children: [
                  Icon(
                    isQueue ? SnapSymbols.snooze : SnapSymbols.folder,
                    color: iconColor,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                label,
                                style: AppTypography.mono(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: isQueue ? kQueueFolderColor : textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (hasSubfolders) ...[
                              const SizedBox(width: 7),
                              Tooltip(
                                message:
                                    'Contains ${child.children.length} subfolder${child.children.length > 1 ? 's' : ''}',
                                child: Container(
                                  width: 6,
                                  height: 6,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFFACC15),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${child.totalImageCount} ${child.totalImageCount == 1 ? 'item' : 'items'} · ${child.children.length} ${child.children.length == 1 ? 'folder' : 'folders'}',
                          style: AppTypography.mono(
                            fontSize: 11,
                            color: sc.dim,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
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
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Desktop-style Folder Grid Card (with tooltip & focus support)
// ─────────────────────────────────────────────────────────────────────────────

class _FolderGridCard extends StatefulWidget {
  final FolderNode node;
  final dynamic sc;
  final bool isDark;
  final bool isAndroid;
  final VoidCallback onTap;
  final void Function(Offset?) onAction;

  const _FolderGridCard({
    required this.node,
    required this.sc,
    required this.isDark,
    required this.isAndroid,
    required this.onTap,
    required this.onAction,
  });

  @override
  State<_FolderGridCard> createState() => _FolderGridCardState();
}

class _FolderGridCardState extends State<_FolderGridCard> {
  bool _hovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final sc = widget.sc;
    final isDark = widget.isDark;
    final node = widget.node;
    final isQueue = isQueueFolderName(node.name);
    final iconColor = isQueue ? kQueueFolderColor : sc.accent;
    final label = displayFolderName(node.name);
    final hasSubfolders = node.children.isNotEmpty;
    final isHover = _hovered && !widget.isAndroid;
    final isHighlighted = isHover || _isFocused;
    final textPrimary = isDark ? Colors.white : Colors.black;

    Widget cardContent = FocusableActionDetector(
      onShowFocusHighlight: (val) => setState(() => _isFocused = val),
      onShowHoverHighlight: (val) => setState(() => _hovered = val),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => widget.onTap(),
        ),
      },
      child: GestureDetector(
        onLongPress: widget.isAndroid ? () => widget.onAction(null) : null,
        onSecondaryTapUp: !widget.isAndroid
            ? (details) => widget.onAction(details.globalPosition)
            : null,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(10),
            focusColor: Colors.transparent,
            splashColor: sc.rippleColor,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isHighlighted
                    ? (isDark ? const Color(0xFF121215) : sc.surfaceMuted)
                    : (isDark ? const Color(0xFF0B0B0D) : sc.surfaceElevated),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _isFocused
                      ? iconColor
                      : (isDark ? const Color(0xFF1F1F23) : sc.border),
                  width: _isFocused ? 1.5 : 1.0,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Icon(
                        isQueue ? SnapSymbols.snooze : SnapSymbols.folder,
                        color: iconColor,
                        size: 20,
                      ),
                      if (hasSubfolders)
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: Color(0xFFFACC15),
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: AppTypography.mono(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: isQueue ? kQueueFolderColor : textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${node.totalImageCount} ${node.totalImageCount == 1 ? 'item' : 'items'}',
                        style: AppTypography.mono(
                          fontSize: 10,
                          color: sc.dim,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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

    if (!widget.isAndroid) {
      return Tooltip(
        message: '${node.totalImageCount} items • ${node.children.length} folders',
        waitDuration: const Duration(milliseconds: 350),
        child: cardContent,
      );
    }

    return cardContent;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Android bottom sheet symmetrical action item
// ─────────────────────────────────────────────────────────────────────────────

class _BottomSheetActionItem extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _BottomSheetActionItem({
    required this.icon,
    required this.tooltip,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Info row (used in folder properties dialog)
// ─────────────────────────────────────────────────────────────────────────────

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final dynamic sc;
  final bool isMonospace;
  final int maxLines;

  const _InfoRow({
    required this.label,
    required this.value,
    required this.sc,
    this.isMonospace = false,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment:
          maxLines > 1 ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 90,
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'JetBrains Mono',
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: sc.muted,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontFamily: isMonospace ? 'JetBrains Mono' : 'Playfair Display',
              fontSize: isMonospace ? 11 : 13,
              fontWeight: isMonospace ? FontWeight.w500 : FontWeight.w600,
              color: null,
            ),
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _ManageFolderImageTile extends StatefulWidget {
  final String path;
  final ThumbnailManager thumbnailManager;
  final Color fallbackColor;
  final bool isDesktop;
  final bool isSelectionMode;
  final bool isSelected;
  final bool isRestoring;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureLongPressStartCallback? onLongPressStart;
  final GestureLongPressMoveUpdateCallback? onLongPressMoveUpdate;
  final GestureLongPressEndCallback? onLongPressEnd;
  final VoidCallback? onLongPressCancel;
  final GestureTapUpCallback? onSecondaryTapUp;
  final VoidCallback? onToggleSelection;
  final VoidCallback? onQuickPreview;

  const _ManageFolderImageTile({
    required this.path,
    required this.thumbnailManager,
    required this.fallbackColor,
    this.isDesktop = false,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.isRestoring = false,
    this.onTap,
    this.onLongPress,
    this.onLongPressStart,
    this.onLongPressMoveUpdate,
    this.onLongPressEnd,
    this.onLongPressCancel,
    this.onSecondaryTapUp,
    this.onToggleSelection,
    this.onQuickPreview,
  });

  @override
  State<_ManageFolderImageTile> createState() => _ManageFolderImageTileState();
}

class _ManageFolderImageTileState extends State<_ManageFolderImageTile> {
  String? _webUrl;
  Uint8List? _nativeBytes;
  bool _isHovered = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ManageFolderImageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _webUrl = null;
      _nativeBytes = null;
      _load();
    }
  }

  void _load() {
    final requestedPath = widget.path;
    if (kIsWeb) {
      final cachedUrl = WebImageUtils.getCachedThumbnailUrl(requestedPath);
      if (cachedUrl != null) {
        _webUrl = cachedUrl;
        return;
      }
      WebImageUtils.getThumbnail(requestedPath).then((url) {
        if (!mounted || widget.path != requestedPath) return;
        setState(() => _webUrl = url);
      }).catchError((_) {});
    } else if (Platform.isWindows || requestedPath.startsWith('content://')) {
      final cachedBytes =
          widget.thumbnailManager.getCachedThumbnail(requestedPath);
      if (cachedBytes != null) {
        _nativeBytes = cachedBytes;
        return;
      }
      widget.thumbnailManager.getThumbnail(requestedPath).then((bytes) {
        if (!mounted || widget.path != requestedPath) return;
        setState(() => _nativeBytes = bytes);
      }).catchError((_) {});
    }
  }

  Widget _fallback() => Container(color: widget.fallbackColor);

  Widget _buildThumbnail() {
    if (kIsWeb) {
      if (_webUrl != null) {
        return Image.network(
          _webUrl!,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) => _fallback(),
        );
      }
      return _fallback();
    }

    if (Platform.isWindows || widget.path.startsWith('content://')) {
      if (_nativeBytes != null) {
        return Image.memory(
          _nativeBytes!,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          cacheWidth: 350,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) => _fallback(),
        );
      }
      return _fallback();
    }

    return Image.file(
      File(widget.path),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      cacheWidth: 350,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => _fallback(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isDesktop = widget.isDesktop;
    final isSelected = widget.isSelected;
    final isSelectionMode = widget.isSelectionMode;

    final Color borderColor;
    if (isSelected) {
      borderColor = sc.accent;
    } else if (isDesktop && _isHovered) {
      borderColor = isDark
          ? const Color(0xFF32323D)
          : sc.muted.withValues(alpha: 0.45);
    } else {
      borderColor = sc.border;
    }

    final showSelectCircle =
        isSelectionMode || (isDesktop && _isHovered);
    final showQuickPreview =
        isDesktop ? _isHovered : isSelectionMode;

    Widget tile = InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onSecondaryTapUp: widget.onSecondaryTapUp,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: borderColor,
            width: isSelected ? 2.5 : 1.0,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(isSelected ? 5.5 : 7.0),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildThumbnail(),
              if (widget.isRestoring)
                Positioned.fill(
                  child: IgnorePointer(
                    child: _YellowRestoreGlowOverlay(
                      key: ValueKey('restore_${widget.path}'),
                    ),
                  ),
                ),
              if (isSelected)
                Container(color: sc.accent.withValues(alpha: 0.25)),
              if (isDesktop)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _isHovered ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 150),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(8, 18, 32, 7),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.80),
                              Colors.black.withValues(alpha: 0.30),
                              Colors.transparent,
                            ],
                          ),
                        ),
                        child: Text(
                          p.basename(widget.path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'JetBrains Mono',
                            fontSize: 10,
                            color: Colors.white.withValues(alpha: 0.90),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (showSelectCircle)
                Positioned(
                  top: 6,
                  right: 6,
                  child: GestureDetector(
                    onTap: isDesktop ? widget.onToggleSelection : null,
                    child: Container(
                      width: isDesktop ? 24 : 22,
                      height: isDesktop ? 24 : 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isSelected
                            ? sc.accent
                            : Colors.black.withValues(alpha: 0.45),
                        border: Border.all(
                          color: isSelected
                              ? Colors.transparent
                              : Colors.white.withValues(
                                  alpha: isDesktop ? 0.60 : 1.0,
                                ),
                          width: 1.5,
                        ),
                      ),
                      child: isSelected
                          ? Icon(
                              SnapSymbols.check,
                              size: 14,
                              color: isDesktop
                                  ? (isDark ? Colors.black : Colors.white)
                                  : Colors.white,
                            )
                          : null,
                    ),
                  ),
                ),
              if (isDesktop)
                Positioned(
                  bottom: 6,
                  right: 6,
                  child: IgnorePointer(
                    ignoring: !showQuickPreview,
                    child: AnimatedOpacity(
                      opacity: showQuickPreview ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 150),
                      child: GestureDetector(
                        onTap: widget.onQuickPreview,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Icon(
                            SnapSymbols.fullscreen,
                            size: 15,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else if (showQuickPreview)
                Positioned(
                  bottom: 6,
                  right: 6,
                  child: GestureDetector(
                    onTap: widget.onQuickPreview,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.70),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(
                        SnapSymbols.fullscreen,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    if (widget.onLongPressStart != null) {
      tile = GestureDetector(
        onLongPressStart: widget.onLongPressStart,
        onLongPressMoveUpdate: widget.onLongPressMoveUpdate,
        onLongPressEnd: widget.onLongPressEnd,
        onLongPressCancel: widget.onLongPressCancel,
        child: tile,
      );
    }

    if (!isDesktop) return tile;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: tile,
    );
  }
}

class _DashedRoundedRectPainter extends CustomPainter {
  final Color color;
  final double radius;

  const _DashedRoundedRectPainter({
    required this.color,
    this.radius = 12,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dashWidth = 5.0;
    const dashGap = 4.0;

    for (final metric in path.computeMetrics()) {
      double distance = 0.0;
      while (distance < metric.length) {
        final next = (distance + dashWidth).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dashWidth + dashGap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRoundedRectPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.radius != radius;
  }
}

class _ManageCreateFolderDialog extends StatefulWidget {
  const _ManageCreateFolderDialog();

  @override
  State<_ManageCreateFolderDialog> createState() =>
      _ManageCreateFolderDialogState();
}

class _ManageCreateFolderDialogState extends State<_ManageCreateFolderDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Material(
            color: Colors.transparent,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: BackdropFilter(
                filter: AppBlur.filter(sigmaX: 20, sigmaY: 20)!,
                child: Container(
                  width: 320,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppBlur.getBackgroundColor((isDark ? const Color(0xFF0A0A0B) : Colors.white).withValues(alpha: 0.88)),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isDark
                          ? const Color(0x22FFFFFF)
                          : const Color(0x18000000),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 30,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Create New Folder',
                        style: AppTypography.heading(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _controller,
                        autofocus: true,
                        textCapitalization: TextCapitalization.sentences,
                        style: AppTypography.body(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w400,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                        decoration: InputDecoration(
                          hintText: 'e.g. Work, Receipts, Memes',
                          hintStyle: AppTypography.body(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w400,
                            color: sc.muted,
                          ),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: sc.muted,
                              overlayColor: sc.menuHover,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                            child: Text(
                              'Cancel',
                              style: AppTypography.button(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: sc.muted,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  isDark ? Colors.white : Colors.black,
                              foregroundColor:
                                  isDark ? Colors.black : Colors.white,
                              overlayColor: (isDark ? Colors.black : Colors.white)
                                  .withValues(alpha: 0.12),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () => Navigator.of(context)
                                .pop(_controller.text.trim()),
                            child: Text(
                              'Create',
                              style: AppTypography.button(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.black : Colors.white,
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
        ),
      ),
    );
  }
}

class _RenameFolderDialog extends StatefulWidget {
  final String initialName;

  const _RenameFolderDialog({required this.initialName});

  @override
  State<_RenameFolderDialog> createState() => _RenameFolderDialogState();
}

class _RenameFolderDialogState extends State<_RenameFolderDialog> {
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Material(
            color: Colors.transparent,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: BackdropFilter(
                filter: AppBlur.filter(sigmaX: 20, sigmaY: 20)!,
                child: Container(
                  width: 320,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppBlur.getBackgroundColor((isDark ? const Color(0xFF0A0A0B) : Colors.white).withValues(alpha: 0.88)),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isDark
                          ? const Color(0x22FFFFFF)
                          : const Color(0x18000000),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 30,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Rename Folder',
                        style: AppTypography.heading(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _controller,
                        autofocus: true,
                        textCapitalization: TextCapitalization.sentences,
                        style: AppTypography.body(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w400,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                        decoration: InputDecoration(
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: sc.muted,
                              overlayColor: sc.menuHover,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                            child: Text(
                              'Cancel',
                              style: AppTypography.button(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: sc.muted,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  isDark ? Colors.white : Colors.black,
                              foregroundColor:
                                  isDark ? Colors.black : Colors.white,
                              overlayColor: (isDark ? Colors.black : Colors.white)
                                  .withValues(alpha: 0.12),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () => Navigator.of(context)
                                .pop(_controller.text.trim()),
                            child: Text(
                              'Save',
                              style: AppTypography.button(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.black : Colors.white,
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
        ),
      ),
    );
  }
}

class _MergeFoldersDialog extends StatefulWidget {
  final List<String> selectedRelPaths;

  const _MergeFoldersDialog({required this.selectedRelPaths});

  @override
  State<_MergeFoldersDialog> createState() => _MergeFoldersDialogState();
}

class _MergeFoldersDialogState extends State<_MergeFoldersDialog> {
  late final TextEditingController _controller;
  bool _showInfoCard = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final firstSegment = widget.selectedRelPaths.first.split('/').last;
    _controller = TextEditingController(text: '${firstSegment}_merged');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final accentFg =
        sc.accent.computeLuminance() > 0.4 ? Colors.black : Colors.white;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedRelPaths = widget.selectedRelPaths;
    final surfaceColor = isDark ? const Color(0xFF0A0A0A) : Colors.white;
    final borderColor =
        isDark ? const Color(0xFF222222) : const Color(0xFFE4E4E7);
    final hairlineColor =
        isDark ? const Color(0xFF1E1E1E) : const Color(0xFFE4E4E7);

    return AnimatedPadding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      duration: const Duration(milliseconds: 180),
      curve: AppSprings.effectsCurve,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Material(
            color: Colors.transparent,
            child: AppBlur(
              width: (MediaQuery.sizeOf(context).width - 32).clamp(0.0, 400.0),
              borderRadius: BorderRadius.circular(12),
              solidColor: surfaceColor,
              blurOpacity: 0.72,
              sigmaX: 20,
              sigmaY: 20,
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderColor),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.36),
                    blurRadius: 30,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: sc.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'MERGE ${selectedRelPaths.length} FOLDERS',
                          style: TextStyle(
                            fontFamily: 'JetBrains Mono',
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: isDark
                                ? const Color(0xFF71717A)
                                : sc.muted,
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'How Merge works',
                        child: InkWell(
                          onTap: () => setState(
                            () => _showInfoCard = !_showInfoCard,
                          ),
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              SnapSymbols.help_outline_rounded,
                              size: 19,
                              color: _showInfoCard ? sc.accent : sc.muted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Name your merged folder',
                    style: AppTypography.heading(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? const Color(0xFFF5F5F7)
                          : Colors.black,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Sources: ${selectedRelPaths.join(', ')}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.body(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w400,
                      color: isDark
                          ? const Color(0xFF8E8E93)
                          : sc.muted,
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: AppSprings.spatialDefaultCurve,
                    child: _showInfoCard
                        ? Container(
                            margin: const EdgeInsets.only(top: 12),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF141414)
                                  : const Color(0xFFF9FAFB),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: hairlineColor),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'What happens on merge',
                                  style: AppTypography.body(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: sc.accent,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '• Collects images only from selected folders & subfolders.\n'
                                  '• Places them into 1 flat folder inside Root.\n'
                                  '• Keeps original folders & non-image files untouched.\n'
                                  '• Auto-renames filename clashes; Undo restores everything.',
                                  style: AppTypography.body(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w400,
                                    height: 1.45,
                                    color: isDark
                                        ? const Color(0xFFD4D4D8)
                                        : Colors.black87,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _controller,
                    autofocus: true,
                    style: AppTypography.body(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w400,
                      color: isDark ? Colors.white : Colors.black,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Target folder name (in Root)',
                      labelStyle: AppTypography.body(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w400,
                        color: sc.muted,
                      ),
                      errorText: _errorText,
                      filled: true,
                      fillColor: isDark
                          ? const Color(0xFF141414)
                          : const Color(0xFFF4F4F5),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: borderColor),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: borderColor),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: sc.accent),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            backgroundColor: isDark
                                ? const Color(0xFF141414)
                                : const Color(0xFFF4F4F5),
                            foregroundColor:
                                isDark ? Colors.white : Colors.black,
                            overlayColor: sc.menuHover,
                            side: BorderSide(
                              color: isDark
                                  ? const Color(0xFF2A2A2A)
                                  : const Color(0xFFD4D4D8),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(
                            'Cancel',
                            style: AppTypography.button(
                              fontWeight: FontWeight.w500,
                              fontSize: 12.5,
                              color: isDark ? Colors.white : Colors.black,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: sc.accent,
                            foregroundColor: accentFg,
                            overlayColor: accentFg.withValues(alpha: 0.12),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: () {
                            final name = _controller.text.trim();
                            if (name.isEmpty) {
                              setState(() => _errorText =
                                  'Enter a target folder name');
                              return;
                            }
                            if (name.contains('/') || name.contains('\\')) {
                              setState(() =>
                                  _errorText = 'Slashes are not allowed');
                              return;
                            }
                            if (isQueueFolderName(name)) {
                              setState(() =>
                                  _errorText = 'Queue is a reserved folder');
                              return;
                            }
                            Navigator.of(context).pop(name);
                          },
                          child: Text(
                            'Merge Images',
                            style: AppTypography.button(
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                              color: accentFg,
                            ),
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
    );
  }
}

class _ManageSortOptionTile extends StatefulWidget {
  final String label;
  final bool isActive;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;

  const _ManageSortOptionTile({
    required this.label,
    required this.isActive,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
  });

  @override
  State<_ManageSortOptionTile> createState() => _ManageSortOptionTileState();
}

class _ManageSortOptionTileState extends State<_ManageSortOptionTile> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    const double outerRadius = 10.0;
    const double innerRadius = 3.5;

    final BorderRadius borderRadius;
    if (widget.isFirst && widget.isLast) {
      borderRadius = BorderRadius.circular(outerRadius);
    } else if (widget.isFirst) {
      borderRadius = const BorderRadius.only(
        topLeft: Radius.circular(outerRadius),
        topRight: Radius.circular(outerRadius),
        bottomLeft: Radius.circular(innerRadius),
        bottomRight: Radius.circular(innerRadius),
      );
    } else if (widget.isLast) {
      borderRadius = const BorderRadius.only(
        topLeft: Radius.circular(innerRadius),
        topRight: Radius.circular(innerRadius),
        bottomLeft: Radius.circular(outerRadius),
        bottomRight: Radius.circular(outerRadius),
      );
    } else {
      borderRadius = BorderRadius.circular(innerRadius);
    }

    final Color normalBg = sc.surfaceMuted;
    final Color hoverBg =
        isDark ? const Color(0xFF333333) : const Color(0xFFe5e5e5);
    final Color activeBg = isDark ? Colors.white : Colors.black;

    final Color bgColor =
        widget.isActive ? activeBg : (_isHovered ? hoverBg : normalBg);
    final Color fgColor = widget.isActive
        ? (isDark ? Colors.black : Colors.white)
        : (_isHovered ? (isDark ? Colors.white : Colors.black) : sc.muted);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          color: bgColor,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: borderRadius,
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    widget.label,
                    style: AppTypography.body(
                      fontSize: 13.5,
                      fontWeight:
                          widget.isActive ? FontWeight.w700 : FontWeight.w500,
                      color: fgColor,
                    ),
                  ),
                  if (widget.isActive)
                    Icon(
                      SnapSymbols.check,
                      size: 16,
                      color: fgColor,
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

/// 1500ms tonal shimmer skeleton tile matching [GalleryView]'s `SkeletonLoader`.
class _ManageSkeletonTile extends StatefulWidget {
  const _ManageSkeletonTile();

  @override
  State<_ManageSkeletonTile> createState() => _ManageSkeletonTileState();
}

class _ManageSkeletonTileState extends State<_ManageSkeletonTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat();
    _animation = Tween<double>(begin: -1, end: 2).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOutSine),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final baseColor = sc.surfaceMuted;
    final highlightColor = sc.surfaceElevated;

    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Container(
          decoration: BoxDecoration(
            color: baseColor,
            borderRadius: BorderRadius.circular(12),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              stops: [
                _animation.value - 0.3,
                _animation.value,
                _animation.value + 0.3,
              ],
              colors: [
                baseColor,
                highlightColor,
                baseColor,
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 1-second tonal skeleton dust-fade shown when moved/deleted tiles settle.
class _DustFadeSkeletonTile extends StatefulWidget {
  final DustFadeKind kind;

  const _DustFadeSkeletonTile({super.key, required this.kind});

  @override
  State<_DustFadeSkeletonTile> createState() => _DustFadeSkeletonTileState();
}

class _DustFadeSkeletonTileState extends State<_DustFadeSkeletonTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isMove = widget.kind == DustFadeKind.move;
    final colors = isMove
        ? const [Color(0xFFDCFCE7), Color(0xFF4ADE80), Color(0xFF16A34A)]
        : const [Color(0xFFFFE4E6), Color(0xFFFB7185), Color(0xFFE11D48)];

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        final fade = (1.0 - Curves.easeInCubic.transform(t)).clamp(0.0, 1.0);
        final scale = 1.0 - (0.10 * AppSprings.spatialDefaultCurve.transform(t));
        return Transform.scale(
          scale: scale,
          child: Opacity(
            opacity: fade,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                gradient: LinearGradient(
                  begin: Alignment(-1.0 + (t * 2.0), -1.0),
                  end: Alignment(1.0 + (t * 2.0), 1.0),
                  colors: [
                    colors[0].withValues(alpha: 0.45),
                    colors[1].withValues(alpha: 0.55),
                    colors[2].withValues(alpha: 0.35),
                  ],
                ),
                border: Border.all(
                  color: colors[2].withValues(alpha: 0.45),
                  width: 1,
                ),
              ),
              child: Center(
                child: Icon(
                  isMove
                      ? SnapSymbols.drive_file_move_outlined
                      : SnapSymbols.delete_outline_rounded,
                  size: 24,
                  color: colors[2].withValues(alpha: 0.85),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 1-second yellow tonal gradient overlay played on Undo-restored tiles.
class _YellowRestoreGlowOverlay extends StatefulWidget {
  const _YellowRestoreGlowOverlay({super.key});

  @override
  State<_YellowRestoreGlowOverlay> createState() =>
      _YellowRestoreGlowOverlayState();
}

class _YellowRestoreGlowOverlayState extends State<_YellowRestoreGlowOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        final fade = (1.0 - Curves.easeOutCubic.transform(t)).clamp(0.0, 1.0);
        return Opacity(
          opacity: fade,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment(-1.0 + (t * 2.0), -1.0),
                end: Alignment(1.0 + (t * 2.0), 1.0),
                colors: [
                  const Color(0xFFFEF08A).withValues(alpha: 0.50),
                  const Color(0xFFFACC15).withValues(alpha: 0.55),
                  const Color(0xFFF59E0B).withValues(alpha: 0.38),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DesktopSelectDropdownPill extends StatefulWidget {
  final bool allSelected;
  final bool hasSelection;
  final VoidCallback onSelectAll;
  final VoidCallback onUnselectAll;

  const _DesktopSelectDropdownPill({
    required this.allSelected,
    required this.hasSelection,
    required this.onSelectAll,
    required this.onUnselectAll,
  });

  @override
  State<_DesktopSelectDropdownPill> createState() =>
      _DesktopSelectDropdownPillState();
}

class _DesktopSelectDropdownPillState extends State<_DesktopSelectDropdownPill> {
  final GlobalKey _pillKey = GlobalKey();
  bool _isOpen = false;

  Future<void> _openMenu() async {
    final renderBox =
        _pillKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final offset = renderBox.localToGlobal(Offset.zero);
    final size = renderBox.size;
    final screenSize = MediaQuery.sizeOf(context);
    const menuWidth = 168.0;
    final left = (offset.dx + menuWidth > screenSize.width - 12)
        ? (screenSize.width - menuWidth - 12).clamp(12.0, double.infinity)
        : offset.dx.clamp(12.0, double.infinity);
    final top = offset.dy + size.height + 6;

    setState(() => _isOpen = true);

    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final selected = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Select Menu',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 140),
      transitionBuilder: (ctx, anim1, anim2, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: anim1, curve: Curves.easeOut),
          child: child,
        );
      },
      pageBuilder: (ctx, anim1, anim2) {
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => Navigator.of(ctx).pop(),
                onSecondaryTap: () => Navigator.of(ctx).pop(),
              ),
            ),
            Positioned(
              left: left,
              top: top,
              child: AppBlur(
                sigmaX: 20,
                sigmaY: 20,
                solidColor: isDark ? const Color(0xFF101014) : Colors.white,
                blurOpacity: isDark ? 0.88 : 0.92,
                borderRadius: BorderRadius.circular(12),
                width: menuWidth,
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark ? const Color(0xFF24242C) : sc.border,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color:
                          Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildMenuItem(
                      label: 'Select All',
                      textColor:
                          isDark ? const Color(0xFFE4E4E7) : Colors.black,
                      showDot: widget.allSelected,
                      dotColor: sc.accent,
                      hoverColor: sc.menuHover,
                      onTap: () => Navigator.of(ctx).pop('all'),
                    ),
                    _buildMenuItem(
                      label: 'Unselect All',
                      textColor: sc.muted,
                      showDot: !widget.hasSelection,
                      dotColor: sc.dim,
                      hoverColor: sc.menuHover,
                      onTap: () => Navigator.of(ctx).pop('none'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );

    if (!mounted) return;
    setState(() => _isOpen = false);

    if (selected == 'all') {
      widget.onSelectAll();
    } else if (selected == 'none') {
      widget.onUnselectAll();
    }
  }

  Widget _buildMenuItem({
    required String label,
    required Color textColor,
    required bool showDot,
    required Color dotColor,
    required Color hoverColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      hoverColor: hoverColor,
      child: SizedBox(
        height: 36,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: textColor,
                ),
              ),
              if (showDot)
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Tooltip(
      message: 'Selection options',
      child: Material(
        key: _pillKey,
        color: isDark ? const Color(0xFF141419) : sc.surfaceMuted,
        shape: StadiumBorder(
          side: BorderSide(
            color: isDark ? const Color(0xFF22222A) : sc.border,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _openMenu,
          hoverColor: sc.menuHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Select',
                  style: TextStyle(
                    fontFamily: 'JetBrains Mono',
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: isDark ? const Color(0xFFE4E4E7) : Colors.black,
                  ),
                ),
                const SizedBox(width: 6),
                AnimatedRotation(
                  turns: _isOpen ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 150),
                  child: Icon(
                    SnapSymbols.keyboard_arrow_down,
                    size: 14,
                    color: sc.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
