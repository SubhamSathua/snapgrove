import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../core/app_constants.dart';
import '../core/locator.dart';
import '../core/queue_utils.dart';
import '../core/system_ui_util.dart';
import '../core/url_utils.dart';
import '../models/folder_node.dart';
import '../viewmodels/gallery_view_model.dart';
import '../viewmodels/app_view_model.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../theme/app_blur.dart';
import '../theme/app_springs.dart';
import '../theme/snap_symbols.dart';
import '../services/storage_service.dart';
import '../services/file_service.dart';
import '../services/settings_service.dart';
import '../services/feedback_service.dart';
import '../services/web_image_utils.dart';
import '../services/thumbnail_manager.dart';
import '../services/notification_service.dart';
import 'image_preview_view.dart';
import 'manage_folders_view.dart';
import 'widgets/delete_confirmation_sheet.dart';
import 'widgets/folder_tree_picker_modal.dart';
import 'widgets/gallery_scroll_overlay.dart';
import 'widgets/grid_drag_select.dart';
import 'widgets/new_rise_empty_state.dart';
import 'widgets/m3_switch.dart';
import 'theme_dialog.dart';
import 'settings_view.dart';

class OrganizerGallery extends StatefulWidget {
  final String path;
  final String title;
  final bool isRoot;

  const OrganizerGallery({
    super.key,
    required this.path,
    this.title = 'Organizer Gallery',
    this.isRoot = true,
  });

  @override
  State<OrganizerGallery> createState() => _OrganizerGalleryState();
}

class _OrganizerGalleryState extends State<OrganizerGallery> with SingleTickerProviderStateMixin {
  late GalleryViewModel _viewModel;
  bool _isTransitioning = true;
  final _thumbnailManager = ThumbnailManager();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _gridSliverKey = GlobalKey();
  final GlobalKey _scrollViewportKey = GlobalKey();
  GridDragSelectController? _dragSelectController;
  Set<String> _preDragSelection = {};
  int _currentEffectiveColumns = 3;
  double _currentGridSpacing = 6.0;

  // Grid Configuration
  int? _userSelectedColumns;
  bool _hadImagesInSession = false;
  bool _playedAllCaughtUpSound = false;

  // Selection Mode (delegated to GalleryViewModel as single source of truth)
  bool get _isSelectionMode => _viewModel.isSelectionMode;

  // Floating progress card state during file moving in selection mode
  bool _isMovingFiles = false;
  String? _movingFilesStatus;

  @override
  void initState() {
    super.initState();
    SystemUiUtil.restoreSystemUI();
    _viewModel = locator<GalleryViewModel>(param1: widget.path);
    _dragSelectController = GridDragSelectController(
      scrollController: _scrollController,
      gridKey: _gridSliverKey,
      itemCount: () => _viewModel.files.length,
      crossAxisCount: () => _currentEffectiveColumns,
      mainAxisSpacing: () => _currentGridSpacing,
      crossAxisSpacing: () => _currentGridSpacing,
      horizontalPadding: 10.0,
      onRangeChanged: (startIdx, currentIdx) {
        _viewModel.applyDragSelectionRange(
          _preDragSelection,
          startIdx,
          currentIdx,
        );
      },
      onDragStateChanged: () {
        if (mounted) {
          setState(() {});
        }
      },
    );

    _loadGridPreference();

    _viewModel.loadFiles();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() => _isTransitioning = false);
      }
    });
  }

  @override
  void dispose() {
    _dragSelectController?.dispose();
    _scrollController.dispose();
    _viewModel.dispose();
    super.dispose();
  }

  Future<void> _loadGridPreference() async {
    try {
      final storage = locator<StorageService>();
      final savedCols = await storage.read('settings', 'grid_columns');
      if (savedCols is int && mounted) {
        setState(() => _userSelectedColumns = savedCols);
      }
    } catch (_) {}
  }



  void _enterSelectionMode({int? initialIndex, String? initialPath}) {
    _viewModel.enterSelectionMode(
      initialIndex: initialIndex,
      initialPath: initialPath,
    );
  }

  void _enterSelectionModeAt(int index) {
    if (!_isSelectionMode) {
      _enterSelectionMode(initialIndex: index);
    }
  }

  void _exitSelectionMode() {
    _viewModel.exitSelectionMode();
  }

  void _toggleSelection(dynamic item) {
    _viewModel.toggleSelection(item);
  }

  void _selectAll() {
    if (!_viewModel.isSelectionMode) {
      _viewModel.enterSelectionMode();
    }
    _viewModel.selectAll();
  }

  void _unselectAll() {
    _viewModel.clearSelection();
  }

  Future<void> _showContextMenu(BuildContext context, Offset position, String path) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenSize = MediaQuery.of(context).size;

    const double menuWidth = 190.0;
    const double menuHeight = 140.0;

    final left = position.dx + menuWidth > screenSize.width - 12
        ? (screenSize.width - menuWidth - 12).clamp(12.0, double.infinity)
        : position.dx;
    final top = position.dy + menuHeight > screenSize.height - 12
        ? (screenSize.height - menuHeight - 12).clamp(12.0, double.infinity)
        : position.dy;

    final selected = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Context Menu',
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
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: BackdropFilter(
                  filter: AppBlur.filter(sigmaX: 20, sigmaY: 20)!,
                  child: Container(
                    width: menuWidth,
                    decoration: BoxDecoration(
                      color: AppBlur.getBackgroundColor(
                        (isDark ? const Color(0xFF0A0A0B) : Colors.white).withValues(alpha: 0.85),
                      ),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                        width: 1.0,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.28),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Material(
                      color: Colors.transparent,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildContextMenuItem(
                            icon: SnapSymbols.select_check_box,
                            label: 'Select',
                            isDark: isDark,
                            onTap: () => Navigator.of(ctx).pop('select'),
                          ),
                          _buildContextMenuItem(
                            icon: SnapSymbols.select_all,
                            label: 'Select All',
                            isDark: isDark,
                            onTap: () => Navigator.of(ctx).pop('select_all'),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            child: Divider(
                              height: 1,
                              thickness: 1,
                              color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                            ),
                          ),
                          _buildContextMenuItem(
                            icon: SnapSymbols.preview,
                            label: 'Preview',
                            isDark: isDark,
                            onTap: () => Navigator.of(ctx).pop('preview'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );

    if (!context.mounted || selected == null) return;
    switch (selected) {
      case 'select':
        _enterSelectionMode(initialPath: path);
        break;
      case 'select_all':
        _selectAll();
        break;
      case 'preview':
        final currentIndex = _viewModel.indexOfPath(path);
        if (currentIndex == null) break;
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ImagePreviewView(
              files: _viewModel.files,
              initialIndex: currentIndex,
              directoryPath: _viewModel.path,
              subfolders: _viewModel.subfolders,
              onFolderCreated: (name) => _viewModel.createSubfolder(name),
              onFileMoved: (file, folder) async => (await _viewModel.moveFilesToFolder([file], folder)).isSuccess,
              onFileMovedWithResult: (file, folder) => _viewModel.moveFilesToFolder([file], folder),
              onUndoMove: (files, folder, {records}) => _viewModel.undoMoveFiles(files, folder, records: records),
              onFileDeleted: (file) => _viewModel.deleteFilesPermanently([file]),
              onFileMoveToBin: (file) => _viewModel.moveToBin([file]),
              onFileRenamed: _viewModel.handleFileRenamed,
              onFileMetadataChanged: _viewModel.handleFileMetadataChanged,
            ),
          ),
        ).then((_) => SystemUiUtil.restoreSystemUI());
        break;
    }
  }

  Widget _buildContextMenuItem({
    required IconData icon,
    required String label,
    required bool isDark,
    required VoidCallback onTap,
    Color? textColor,
    Color? iconColor,
    bool isEnabled = true,
  }) {
    final effectiveTextColor = isEnabled
        ? (textColor ?? (isDark ? Colors.white : Colors.black))
        : (isDark ? Colors.white38 : Colors.black38);
    final effectiveIconColor = isEnabled
        ? (iconColor ?? (isDark ? Colors.white : Colors.black))
        : (isDark ? Colors.white38 : Colors.black38);

    return InkWell(
      onTap: isEnabled ? onTap : null,
      mouseCursor: isEnabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      hoverColor: isDark ? const Color(0x22FFFFFF) : const Color(0x12000000),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 18, color: effectiveIconColor),
            const SizedBox(width: 10),
            Text(
              label,
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: effectiveTextColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSelectionMoreMenu(BuildContext context) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasSelection = _viewModel.selectedCount > 0;
    final allSelected = _viewModel.files.isNotEmpty && _viewModel.selectedCount == _viewModel.files.length;

    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Selection Menu',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 160),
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
                padding: const EdgeInsets.only(top: 52, right: 14),
                child: AppBlur(
                  borderRadius: BorderRadius.circular(12),
                  solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
                  blurOpacity: 0.85,
                  sigmaX: 20,
                  sigmaY: 20,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Container(
                    width: math.min(256.0, MediaQuery.sizeOf(ctx).width - 32.0),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Material(
                      color: Colors.transparent,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildContextMenuItem(
                            icon: allSelected ? SnapSymbols.deselect : SnapSymbols.done_all,
                            label: allSelected ? 'Deselect All' : 'Select All',
                            isDark: isDark,
                            isEnabled: _viewModel.files.isNotEmpty,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              if (allSelected) {
                                _unselectAll();
                              } else {
                                _selectAll();
                              }
                            },
                          ),
                          if (hasSelection && !allSelected)
                            _buildContextMenuItem(
                              icon: SnapSymbols.deselect,
                              label: 'Deselect All',
                              isDark: isDark,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _unselectAll();
                              },
                            ),
                          _buildContextMenuItem(
                            icon: SnapSymbols.drive_file_move_outlined,
                            label: 'Move To',
                            isDark: isDark,
                            isEnabled: hasSelection,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _showMoveToTreePicker();
                            },
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            child: Divider(
                              height: 1,
                              thickness: 1,
                              color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                            ),
                          ),
                          _buildContextMenuItem(
                            icon: SnapSymbols.folder_open,
                            label: 'Manage Folders',
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => ManageFoldersView(
                                    rootPath: widget.path,
                                    rootTitle: _getDisplayFolderName(widget.path, widget.title),
                                    initialTree: _viewModel.folderTree,
                                  ),
                                ),
                              ).then((_) async {
                                if (!mounted) return;
                                await _viewModel.loadFiles();
                              });
                            },
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            child: Divider(
                              height: 1,
                              thickness: 1,
                              color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                            ),
                          ),
                          _buildContextMenuItem(
                            icon: SnapSymbols.settings_outlined,
                            label: 'Settings',
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _openSettings();
                            },
                          ),
                        ],
                      ),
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

  /// Dynamically computes maximum allowable columns based on viewport width
  int _getMaxAllowedColumns(double width) {
    if (width < 380) return 3;
    if (width < 600) return 5;
    if (width < 900) return 7;
    if (width < 1400) return 10;
    return 12;
  }

  /// Calculates effective columns respecting screen constraints and user preference
  int _getEffectiveColumns(double width, {bool isRightPaneOpen = false}) {
    if (isRightPaneOpen) {
      return 5;
    }
    final isMobile = width < 600;
    final defaultCols = isMobile ? 3 : 7;
    final maxAllowed = _getMaxAllowedColumns(width);
    final userPref = _userSelectedColumns ?? defaultCols;
    return userPref.clamp(isMobile ? 2 : 3, maxAllowed);
  }

  Future<void> _showMoreMenuDropdown(BuildContext context, double width) async {
    final sc = context.snapgroveColors;

    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, anim1, anim2) => StatefulBuilder(
        builder: (context, setStateDropdown) {
          final isDark = Theme.of(context).brightness == Brightness.dark;

          return Stack(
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
                    padding: const EdgeInsets.only(top: 54, right: 16),
                    child: AppBlur(
                      borderRadius: BorderRadius.circular(14),
                      solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
                      blurOpacity: 0.85,
                      sigmaX: 20,
                      sigmaY: 20,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.25),
                            blurRadius: 30,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Container(
                        width: 280,
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                        child: Material(
                          type: MaterialType.transparency,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                            // Group 1: Show sub-folders, Grid Layout, Sort
                            InkWell(
                              onTap: () {
                                final nextVal = !_viewModel.includeSubfolders;
                                _viewModel.setIncludeSubfolders(nextVal);
                                setStateDropdown(() {});
                              },
                              borderRadius: BorderRadius.circular(8),
                              hoverColor: sc.menuHover,
                              splashColor: sc.rippleColor,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                child: Row(
                                  children: [
                                    Icon(
                                      SnapSymbols.snippet_folder_outlined,
                                      size: 19,
                                      color: isDark ? Colors.white70 : Colors.black87,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Show sub-folders',
                                        style: TextStyle(
                                          fontFamily: 'JetBrains Mono',
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: isDark ? Colors.white : Colors.black,
                                          decoration: TextDecoration.none,
                                        ),
                                      ),
                                    ),
                                    M3Switch(
                                      value: _viewModel.includeSubfolders,
                                      activeColor: sc.accent,
                                      onChanged: (val) {
                                        _viewModel.setIncludeSubfolders(val);
                                        setStateDropdown(() {});
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            _DropdownMenuOptionTile(
                              icon: SnapSymbols.grid_view,
                              label: 'Grid Layout',
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _showGridDialog(width);
                              },
                            ),
                            _DropdownMenuOptionTile(
                              icon: SnapSymbols.sort_rounded,
                              label: 'Sort',
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _showSortDialog();
                              },
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                              child: Divider(
                                color: isDark ? const Color(0x1FFFFFFF) : const Color(0x18000000),
                                height: 1,
                              ),
                            ),
                            // Group 2: Open Queue, Open in Explorer / File Manager (root only)
                            if (widget.isRoot) ...[
                              _DropdownMenuOptionTile(
                                icon: SnapSymbols.snooze,
                                iconColor: kQueueFolderColor,
                                label: 'Open Queue',
                                onTap: () {
                                  Navigator.of(ctx).pop();
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => ManageFoldersView(
                                        rootPath: widget.path,
                                        rootTitle: _getDisplayFolderName(widget.path, widget.title),
                                        initialRelPath: resolveExistingQueueFolderName(
                                          _viewModel.subfolders,
                                        ),
                                        initialTree: _viewModel.folderTree,
                                      ),
                                    ),
                                  ).then((_) async {
                                    if (!mounted) return;
                                    await _viewModel.loadFiles();
                                  });
                                },
                              ),
                              if (!kIsWeb)
                                _DropdownMenuOptionTile(
                                  icon: SnapSymbols.folder_open_rounded,
                                  label: (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
                                      ? 'Open in Explorer'
                                      : 'Open in File Manager',
                                  onTap: () {
                                    Navigator.of(ctx).pop();
                                    locator<FileService>().openInFileManager(widget.path);
                                  },
                                ),
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                                child: Divider(
                                  color: isDark ? const Color(0x1FFFFFFF) : const Color(0x18000000),
                                  height: 1,
                                ),
                              ),
                            ],
                            // Group 3: Theme, Settings
                            _DropdownMenuOptionTile(
                              icon: SnapSymbols.palette_outlined,
                              label: 'Theme',
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _showThemeDialog();
                              },
                            ),
                            _DropdownMenuOptionTile(
                              icon: SnapSymbols.settings_outlined,
                              label: 'Settings',
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _openSettings();
                              },
                            ),
                            _DropdownMenuOptionTile(
                              icon: SnapSymbols.open_in_new,
                              label: 'Feedback',
                              onTap: () {
                                Navigator.of(ctx).pop();
                                openExternalUrl(AppConstants.feedbackUrl);
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
      transitionBuilder: (ctx, anim1, anim2, child) {
        return FadeTransition(
          opacity: anim1,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.95, end: 1.0).animate(
              CurvedAnimation(parent: anim1, curve: Curves.easeOutCubic),
            ),
            alignment: Alignment.topRight,
            child: child,
          ),
        );
      },
    );
  }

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
                    width: MediaQuery.sizeOf(ctx).width * 0.92 > 340
                        ? 340
                        : MediaQuery.sizeOf(ctx).width * 0.92,
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: AppBlur.getBackgroundColor((isDark ? const Color(0xFF0A0A0B) : Colors.white).withValues(alpha: 0.80)),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000)),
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
                          'Grid Layout',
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
                                      setState(() => _userSelectedColumns = opt);
                                      locator<StorageService>().write('settings', 'grid_columns', opt);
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
                                          : (isActive ? Colors.transparent : sc.border),
                                    ),
                                  ),
                                  child: Text(
                                    '$opt',
                                    style: AppTypography.button(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 16,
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
          child: Opacity(
            opacity: anim1.value,
            child: child,
          ),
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
    final oldSort = _viewModel.folderSortOrder;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const SettingsView(),
      ),
    );
    if (!mounted) return;

    String newSort = oldSort;
    try {
      if (locator.isRegistered<SettingsService>()) {
        newSort = locator<SettingsService>().folderSortOrder;
      } else {
        final saved = await locator<StorageService>().read('settings', 'folder_sort_order');
        if (saved is String && saved.isNotEmpty) newSort = saved;
      }
    } catch (_) {}

    if (newSort != oldSort) {
      await _viewModel.refreshTagsSmoothly(newSortOrder: newSort);
    }
  }

  String _getDisplayFolderName(String path, String fallbackTitle) {
    if (path.isEmpty) {
      if (fallbackTitle.isNotEmpty &&
          fallbackTitle != 'Browse Gallery' &&
          fallbackTitle != 'Screenshot Folder' &&
          fallbackTitle != 'Organizer Gallery') {
        return fallbackTitle;
      }
      return 'Gallery';
    }

    // Android SAF Content URI (e.g. content://.../tree/primary%3APictures%2FScreenshots)
    if (path.startsWith('content://')) {
      try {
        final decoded = Uri.decodeFull(path);
        final lastSlash = decoded.lastIndexOf('/');
        final lastColon = decoded.lastIndexOf(':');
        String name = decoded;
        if (lastSlash != -1 || lastColon != -1) {
          final splitPoint = lastColon > lastSlash ? lastColon : lastSlash;
          name = decoded.substring(splitPoint + 1);
        }
        name = name.trim();
        if (name.isNotEmpty && name != 'tree' && name != 'document') {
          return name;
        }
      } catch (_) {}
    }

    // Standard local filesystem path (Windows, Linux, macOS, iOS) or Web directory name
    try {
      String cleanPath = path.replaceAll(r'\', '/');
      while (cleanPath.endsWith('/')) {
        cleanPath = cleanPath.substring(0, cleanPath.length - 1);
      }
      final lastSlash = cleanPath.lastIndexOf('/');
      final name = lastSlash != -1 ? cleanPath.substring(lastSlash + 1) : cleanPath;
      if (name.trim().isNotEmpty && name != '/' && name != '\\') {
        return name.trim();
      }
    } catch (_) {}

    return 'Gallery';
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
          final currentField = _viewModel.sortField;
          final currentOrder = _viewModel.sortOrder;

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
                      color: AppBlur.getBackgroundColor((isDark ? const Color(0xFF0A0A0B) : Colors.white).withValues(alpha: 0.80)),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000)),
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
                            _GroupedOptionTile(
                              label: 'Date Modified',
                              isActive: currentField == SortField.dateModified,
                              isFirst: true,
                              isLast: false,
                              onTap: () async {
                                setStateDialog(() {});
                                await _viewModel.setSort(SortField.dateModified, currentOrder);
                              },
                            ),
                            const SizedBox(height: 2),
                            _GroupedOptionTile(
                              label: 'Name',
                              isActive: currentField == SortField.name,
                              isFirst: false,
                              isLast: false,
                              onTap: () async {
                                setStateDialog(() {});
                                await _viewModel.setSort(SortField.name, currentOrder);
                              },
                            ),
                            const SizedBox(height: 2),
                            _GroupedOptionTile(
                              label: 'File Size',
                              isActive: currentField == SortField.size,
                              isFirst: false,
                              isLast: true,
                              onTap: () async {
                                setStateDialog(() {});
                                await _viewModel.setSort(SortField.size, currentOrder);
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
                            _GroupedOptionTile(
                              label: 'Ascending',
                              isActive: currentOrder == SortOrder.ascending,
                              isFirst: true,
                              isLast: false,
                              onTap: () async {
                                setStateDialog(() {});
                                await _viewModel.setSort(currentField, SortOrder.ascending);
                              },
                            ),
                            const SizedBox(height: 2),
                            _GroupedOptionTile(
                              label: 'Descending',
                              isActive: currentOrder == SortOrder.descending,
                              isFirst: false,
                              isLast: true,
                              onTap: () async {
                                setStateDialog(() {});
                                await _viewModel.setSort(currentField, SortOrder.descending);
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
          child: Opacity(
            opacity: anim1.value,
            child: child,
          ),
        );
      },
    );
  }

  Future<void> _confirmExitSelectionMode(BuildContext context) async {
    if (_viewModel.selectedCount == 0) {
      _exitSelectionMode();
      return;
    }

    final sc = context.snapgroveColors;
    final result = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 250),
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
                    color: AppBlur.getBackgroundColor((isDark ? const Color(0xFF0A0A0B) : Colors.white).withValues(alpha: 0.80)),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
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
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Your current selection of ${_viewModel.selectedCount} item(s) will be lost.',
                        textAlign: TextAlign.center,
                        style: AppTypography.body(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w400,
                          color: sc.muted,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: sc.accent,
                                foregroundColor: sc.accent.computeLuminance() > 0.4
                                    ? Colors.black
                                    : Colors.white,
                                elevation: 0,
                                shape: buttonShape,
                                padding: buttonPadding,
                              ),
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: Text(
                                'Stay',
                                style: AppTypography.button(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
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
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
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
            scale: Tween<double>(begin: 0.9, end: 1.0).animate(anim1),
            child: child,
          ),
        );
      },
    );

    if (result == true && mounted) {
      _exitSelectionMode();
    }
  }

  Future<void> _showExitConfirmation(BuildContext context) async {
    final sc = context.snapgroveColors;
    final result = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 250),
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
                    color: AppBlur.getBackgroundColor((isDark ? const Color(0xFF0A0A0B) : Colors.white).withValues(alpha: 0.80)),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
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
                        'Quit without saving?',
                        style: AppTypography.heading(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                const SizedBox(height: 12),
                Text(
                  'Your temporary selection will be lost.',
                  textAlign: TextAlign.center,
                  style: AppTypography.body(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w400,
                    color: sc.muted,
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: sc.accent,
                          foregroundColor: sc.accent.computeLuminance() > 0.4
                              ? Colors.black
                              : Colors.white,
                          elevation: 0,
                          shape: buttonShape,
                          padding: buttonPadding,
                        ),
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: Text(
                          'Stay',
                          style: AppTypography.button(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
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
                          'Quit',
                          style: AppTypography.button(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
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
            scale: Tween<double>(begin: 0.9, end: 1.0).animate(anim1),
            child: child,
          ),
        );
      },
    );
    if (result == true && context.mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          if (_isSelectionMode) {
            _confirmExitSelectionMode(context);
            return KeyEventResult.handled;
          } else {
            _showExitConfirmation(context);
            return KeyEventResult.handled;
          }
        }
        final isDesktopPlatform = kIsWeb || defaultTargetPlatform != TargetPlatform.android;
        if (_isSelectionMode && isDesktopPlatform && (ModalRoute.of(context)?.isCurrent ?? true)) {
          final isControlOrMeta = HardwareKeyboard.instance.isControlPressed ||
              HardwareKeyboard.instance.isMetaPressed;
          if (isControlOrMeta && event.logicalKey == LogicalKeyboardKey.keyA) {
            _selectAll();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.delete ||
              event.logicalKey == LogicalKeyboardKey.backspace) {
            if (_viewModel.selectedCount > 0) {
              _showDeleteConfirmationDialog();
              return KeyEventResult.handled;
            }
          }
          if (!isControlOrMeta && !HardwareKeyboard.instance.isAltPressed) {
            if (event.logicalKey == LogicalKeyboardKey.keyM) {
              if (_viewModel.selectedCount > 0) {
                _showMoveToTreePicker();
                return KeyEventResult.handled;
              }
            }
            if (event.logicalKey == LogicalKeyboardKey.keyQ) {
              final queueFolderName = _resolveQueueFolderName();
              if (_isQueueActionEnabled(queueFolderName)) {
                _moveSelectedToFolder(queueFolderName);
                return KeyEventResult.handled;
              }
            }
            final digitIndex = _digitKeyIndex(event.logicalKey);
            if (digitIndex != null) {
              final visibleFolders = _viewModel.subfolders
                  .where((f) => !isQueueFolderName(f))
                  .toList();
              if (digitIndex < visibleFolders.length) {
                final target = visibleFolders[digitIndex];
                if (_isFolderActionEnabled(target)) {
                  _moveSelectedToFolder(target);
                  return KeyEventResult.handled;
                }
              }
            }
          }
        }
        return KeyEventResult.ignored;
      },
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) async {
          if (didPop) return;
          if (_isSelectionMode) {
            await _confirmExitSelectionMode(context);
          } else {
            await _showExitConfirmation(context);
          }
        },
        child: ListenableBuilder(
          listenable: Listenable.merge([
            _viewModel,
            locator<AppViewModel>(),
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android &&
                locator.isRegistered<SettingsService>())
              locator<SettingsService>(),
          ]),
          builder: (context, child) {
            final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
            final isDark = Theme.of(context).brightness == Brightness.dark;
            final sc = context.snapgroveColors;
            final overlayStyle = SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
              statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
              systemNavigationBarContrastEnforced: false,
            );
            
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlayStyle,
              child: Scaffold(
                backgroundColor: Theme.of(context).scaffoldBackgroundColor,
                body: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final isDesktop = !isAndroid && width >= 720;
                    final useSidePane = _isSelectionMode && isDesktop;
                    final useTopPane = _isSelectionMode && !isDesktop;
                    final isAndroidTagsAtBottom = isAndroid &&
                        useTopPane &&
                        locator.isRegistered<SettingsService>() &&
                        locator<SettingsService>().isAndroidTagsAtBottom;
                    final effectiveColumns = _getEffectiveColumns(width, isRightPaneOpen: useSidePane);
                    final isLoading = _viewModel.isLoading || _isTransitioning;
                    if (!isLoading && _viewModel.files.isNotEmpty) {
                      _hadImagesInSession = true;
                      _playedAllCaughtUpSound = false;
                    }
                    final double bottomOverlayHeight = isAndroidTagsAtBottom
                        ? (_viewModel.selectedCount > 0 ? 122.0 : 74.0)
                        : (!isAndroidTagsAtBottom && _isSelectionMode && useTopPane)
                            ? 68.0
                            : 0.0;
                    final showMinimalPill = !isAndroidTagsAtBottom && _isSelectionMode && useTopPane;
                    final queueFolderName = _resolveQueueFolderName();
                    final canMoveToQueue = _isQueueActionEnabled(queueFolderName);
                    final queueTooltip = _getQueueActionTooltip(queueFolderName);

                    return Stack(
                      children: [
                        useSidePane
                            ? Column(
                                children: [
                                  _DesktopSelectionTopBar(
                                    title: _getDisplayFolderName(widget.path, widget.title),
                                    remainingCount: _viewModel.files.length,
                                    selectedCount: _viewModel.selectedCount,
                                    showManageLabel: width >= 820,
                                    onExit: _exitSelectionMode,
                                    onSelectAll: _selectAll,
                                    onUnselectAll: _unselectAll,
                                    onMoveTo: _showMoveToTreePicker,
                                    onDelete: _showDeleteConfirmationDialog,
                                    onManage: () {
                                      Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => ManageFoldersView(
                                            rootPath: widget.path,
                                            rootTitle: _getDisplayFolderName(widget.path, widget.title),
                                            initialTree: _viewModel.folderTree,
                                          ),
                                        ),
                                      ).then((_) async {
                                        if (!mounted) return;
                                        await _viewModel.loadFiles();
                                      });
                                    },
                                    onSettings: _openSettings,
                                  ),
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: _buildGalleryScrollView(
                                            context: context,
                                            width: width - 272,
                                            effectiveColumns: effectiveColumns,
                                            isLoading: isLoading,
                                            isDark: isDark,
                                            sc: sc,
                                            useTopPane: false,
                                            showSliverAppBar: false,
                                          ),
                                        ),
                                        _RightSideSelectionPane(
                                          selectedCount: _viewModel.selectedCount,
                                          subfolders: _viewModel.subfolders,
                                          folderTree: _viewModel.folderTree,
                                          isTagsLoading: _viewModel.isTagsLoading,
                                          queueFolderName: queueFolderName,
                                          canMoveToQueue: canMoveToQueue,
                                          queueTooltip: queueTooltip,
                                          onCreateFolder: _showCreateFolderDialog,
                                          onMoveToFolder: _moveSelectedToFolder,
                                          onRenameFolder: (folder, pos) => _showTagSubfoldersMenu(context, folder, pos),
                                          isFolderEnabled: _isFolderActionEnabled,
                                          getFolderTooltip: _getFolderActionTooltip,
                                          hasSubfolders: (folder) => _viewModel.folderTree?.findByRelPath(folder)?.hasChildren ?? false,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            : _buildGalleryScrollView(
                                context: context,
                                width: width,
                                effectiveColumns: effectiveColumns,
                                isLoading: isLoading,
                                isDark: isDark,
                                sc: sc,
                                useTopPane: useTopPane,
                                showTopTagsBar: !isAndroidTagsAtBottom,
                                showQueueButtonInHeader: !isAndroidTagsAtBottom,
                                extraBottomPadding: bottomOverlayHeight,
                              ),
                        if (_isMovingFiles)
                          _buildMovingProgressFloatingCard(
                            sc,
                            isDark,
                            bottomOverlayHeight: bottomOverlayHeight,
                          ),
                        AndroidFastDragScrollbar(
                          controller: _scrollController,
                          topPadding: MediaQuery.paddingOf(context).top + 56,
                          bottomPadding: MediaQuery.paddingOf(context).bottom + bottomOverlayHeight,
                        ),
                        DirectionalJumpButton(
                          controller: _scrollController,
                          bottomOffset: MediaQuery.paddingOf(context).bottom + 18 + bottomOverlayHeight,
                          rightOffset: isAndroid ? 34 : (useSidePane ? 290 : 18),
                        ),
                        if (isAndroid &&
                            MediaQuery.paddingOf(context).bottom > 0 &&
                            !isAndroidTagsAtBottom)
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
                                solidColor: Theme.of(context).scaffoldBackgroundColor,
                                blurOpacity: isDark ? 0.85 : 0.92,
                                decoration: BoxDecoration(
                                  border: Border(
                                    top: BorderSide(
                                      color: isDark ? const Color(0x1FFFFFFF) : const Color(0x18000000),
                                      width: 0.9,
                                    ),
                                  ),
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ),
                        if (isAndroidTagsAtBottom)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: AppBlur(
                              solidColor: Theme.of(context).scaffoldBackgroundColor,
                              blurOpacity: isDark ? 0.85 : 0.92,
                              sigmaX: 20,
                              sigmaY: 20,
                              borderRadius: BorderRadius.zero,
                              decoration: BoxDecoration(
                                border: Border(
                                  top: BorderSide(
                                    color: isDark ? const Color(0x1FFFFFFF) : const Color(0x18000000),
                                    width: 0.9,
                                  ),
                                ),
                              ),
                              child: SafeArea(
                                top: false,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        height: 40,
                                        child: _HorizontalChipsBar(
                                          subfolders: _viewModel.subfolders,
                                          isTagsLoading: _viewModel.isTagsLoading,
                                          onMoveToFolder: _moveSelectedToFolder,
                                          onRenameFolder: (folder, pos) => _showTagSubfoldersMenu(context, folder, pos),
                                          isFolderEnabled: _isFolderActionEnabled,
                                          getFolderTooltip: _getFolderActionTooltip,
                                          hasSubfolders: (folder) => _viewModel.folderTree?.findByRelPath(folder)?.hasChildren ?? false,
                                        ),
                                      ),
                                      if (_viewModel.selectedCount > 0)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 8),
                                          child: Row(
                                            children: [
                                              _CircularDeleteButton(
                                                size: 40,
                                                backgroundColor: isDark ? const Color(0xFF1E1E26) : const Color(0xFFEAEAEF),
                                                borderColor: isDark ? const Color(0xFF2C2C36) : sc.border,
                                                iconColor: sc.deleteRed,
                                                onTap: _showDeleteConfirmationDialog,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Container(
                                                  padding: const EdgeInsets.all(3),
                                                  decoration: BoxDecoration(
                                                    color: isDark ? const Color(0xFF1E1E26) : const Color(0xFFEAEAEF),
                                                    border: Border.all(
                                                      color: isDark ? const Color(0xFF2C2C36) : sc.border,
                                                    ),
                                                    borderRadius: BorderRadius.circular(999),
                                                  ),
                                                  child: Row(
                                                    children: [
                                                      Expanded(
                                                        flex: 10,
                                                        child: Tooltip(
                                                          message: queueTooltip ?? 'Move to Queue',
                                                          child: Material(
                                                            color: Colors.transparent,
                                                            borderRadius: BorderRadius.circular(999),
                                                            clipBehavior: Clip.antiAlias,
                                                            child: InkWell(
                                                              onTap: canMoveToQueue
                                                                  ? () => _moveSelectedToFolder(queueFolderName)
                                                                  : null,
                                                              child: SizedBox(
                                                                height: 36,
                                                                child: Row(
                                                                  mainAxisAlignment: MainAxisAlignment.center,
                                                                  children: [
                                                                    Icon(
                                                                      SnapSymbols.snooze,
                                                                      size: 14,
                                                                      color: canMoveToQueue
                                                                          ? kQueueFolderColor
                                                                          : kQueueFolderColor.withValues(alpha: 0.4),
                                                                    ),
                                                                    const SizedBox(width: 6),
                                                                    Text(
                                                                      'Queue',
                                                                      style: TextStyle(
                                                                        fontFamily: 'JetBrains Mono',
                                                                        fontSize: 11.5,
                                                                        fontWeight: FontWeight.w600,
                                                                        color: canMoveToQueue
                                                                            ? kQueueFolderColor
                                                                            : kQueueFolderColor.withValues(alpha: 0.4),
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                      Expanded(
                                                        flex: 14,
                                                        child: Material(
                                                          color: sc.accent,
                                                          borderRadius: BorderRadius.circular(999),
                                                          clipBehavior: Clip.antiAlias,
                                                          child: InkWell(
                                                            onTap: _showMoveToTreePicker,
                                                            child: SizedBox(
                                                              height: 36,
                                                              child: Row(
                                                                mainAxisAlignment: MainAxisAlignment.center,
                                                                children: [
                                                                  const Icon(
                                                                    SnapSymbols.drive_file_move_outline,
                                                                    size: 14,
                                                                    color: Colors.white,
                                                                  ),
                                                                  const SizedBox(width: 6),
                                                                  Text(
                                                                    'Move (${_viewModel.selectedCount})',
                                                                    style: const TextStyle(
                                                                      fontFamily: 'JetBrains Mono',
                                                                      fontSize: 11.5,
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
                          )
                        else if (showMinimalPill)
                          Positioned(
                            left: 16,
                            right: 16,
                            bottom: 16 + MediaQuery.paddingOf(context).bottom,
                            child: Center(
                              child: AppBlur(
                                solidColor: Theme.of(context).scaffoldBackgroundColor,
                                blurOpacity: isDark ? 0.85 : 0.92,
                                sigmaX: 20,
                                sigmaY: 20,
                                borderRadius: BorderRadius.circular(999),
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: isDark ? const Color(0x1FFFFFFF) : const Color(0x18000000),
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
                                      blurRadius: 20,
                                      offset: const Offset(0, 8),
                                    ),
                                  ],
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _CircularDeleteButton(
                                      size: 36,
                                      backgroundColor: Colors.transparent,
                                      iconColor: _viewModel.selectedCount > 0
                                          ? sc.deleteRed
                                          : sc.deleteRed.withValues(alpha: 0.35),
                                      onTap: _viewModel.selectedCount > 0
                                          ? _showDeleteConfirmationDialog
                                          : null,
                                    ),
                                    const SizedBox(width: 4),
                                    Material(
                                      color: _viewModel.selectedCount > 0
                                          ? sc.accent
                                          : sc.accent.withValues(alpha: 0.4),
                                      borderRadius: BorderRadius.circular(999),
                                      clipBehavior: Clip.antiAlias,
                                      child: InkWell(
                                        onTap: _viewModel.selectedCount > 0
                                            ? _showMoveToTreePicker
                                            : null,
                                        child: SizedBox(
                                          height: 36,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 20),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Icon(
                                                  SnapSymbols.drive_file_move_outline,
                                                  size: 15,
                                                  color: Colors.white,
                                                ),
                                                const SizedBox(width: 8),
                                                Text(
                                                  'Move ${_viewModel.selectedCount}',
                                                  style: const TextStyle(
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
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  int? _digitKeyIndex(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit1 || key == LogicalKeyboardKey.numpad1) return 0;
    if (key == LogicalKeyboardKey.digit2 || key == LogicalKeyboardKey.numpad2) return 1;
    if (key == LogicalKeyboardKey.digit3 || key == LogicalKeyboardKey.numpad3) return 2;
    if (key == LogicalKeyboardKey.digit4 || key == LogicalKeyboardKey.numpad4) return 3;
    if (key == LogicalKeyboardKey.digit5 || key == LogicalKeyboardKey.numpad5) return 4;
    if (key == LogicalKeyboardKey.digit6 || key == LogicalKeyboardKey.numpad6) return 5;
    if (key == LogicalKeyboardKey.digit7 || key == LogicalKeyboardKey.numpad7) return 6;
    if (key == LogicalKeyboardKey.digit8 || key == LogicalKeyboardKey.numpad8) return 7;
    if (key == LogicalKeyboardKey.digit9 || key == LogicalKeyboardKey.numpad9) return 8;
    return null;
  }

  Widget _buildGalleryScrollView({
    required BuildContext context,
    required double width,
    required int effectiveColumns,
    required bool isLoading,
    required bool isDark,
    required SnapgroveColors sc,
    required bool useTopPane,
    bool showSliverAppBar = true,
    bool showTopTagsBar = true,
    bool showQueueButtonInHeader = true,
    double extraBottomPadding = 0,
  }) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final double gridSpacing = (screenWidth < 600 && effectiveColumns >= 5) ? 3.0 : 6.0;
    _currentEffectiveColumns = effectiveColumns;
    _currentGridSpacing = gridSpacing;
    final queueFolderName = _resolveQueueFolderName();
    final canMoveToQueue = _isQueueActionEnabled(queueFolderName);
    final queueTooltip = _getQueueActionTooltip(queueFolderName);
    final itemWidth = (width - 20 - (effectiveColumns - 1) * gridSpacing) / effectiveColumns;
    final rowsNeeded = itemWidth > 0 ? ((screenHeight / itemWidth).ceil() + 1).clamp(4, 15) : 8;
    final skeletonCount = effectiveColumns * rowsNeeded;

    return CustomScrollView(
      key: _scrollViewportKey,
      controller: _scrollController,
      physics: (_dragSelectController?.isDragging ?? false)
          ? const NeverScrollableScrollPhysics()
          : const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      scrollCacheExtent: const ScrollCacheExtent.pixels(1500),
      slivers: [
        if (useTopPane)
          SliverPersistentHeader(
            pinned: true,
            delegate: _UnifiedMobileSelectionHeaderDelegate(
              selectedCount: _viewModel.selectedCount,
              totalFiles: _viewModel.files.length,
              subfolders: _viewModel.subfolders,
              isTagsLoading: _viewModel.isTagsLoading,
              queueFolderName: queueFolderName,
              canMoveToQueue: canMoveToQueue,
              queueTooltip: queueTooltip,
              topPadding: MediaQuery.paddingOf(context).top,
              onExit: () => _confirmExitSelectionMode(context),
              onSelectAll: _selectAll,
              onDeselectAll: _unselectAll,
              onMore: () => _showSelectionMoreMenu(context),
              onCreateFolder: _showCreateFolderDialog,
              onMoveToFolder: _moveSelectedToFolder,
              onRenameFolder: (folder, pos) => _showTagSubfoldersMenu(context, folder, pos),
              isFolderEnabled: _isFolderActionEnabled,
              getFolderTooltip: _getFolderActionTooltip,
              hasSubfolders: (folder) => _viewModel.folderTree?.findByRelPath(folder)?.hasChildren ?? false,
              showTagsBar: showTopTagsBar,
              showQueueButton: showQueueButtonInHeader,
              backgroundColor: Theme.of(context).scaffoldBackgroundColor,
              borderColor: sc.border,
              textColor: isDark ? Colors.white : Colors.black,
              mutedColor: sc.muted,
              accentColor: sc.accent,
            ),
          )
        else if (showSliverAppBar)
          SliverAppBar(
            expandedHeight: _isSelectionMode ? kToolbarHeight : ((width < 400) ? 132.0 : 136.0),
            floating: false,
            pinned: true,
            elevation: 0,
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            systemOverlayStyle: SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
              statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
              systemNavigationBarContrastEnforced: false,
            ),
            leading: Center(
              child: _RoundBackButton(
                onTap: () => _isSelectionMode ? _confirmExitSelectionMode(context) : _showExitConfirmation(context),
              ),
            ),
            actions: [
              if (!isLoading)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_viewModel.files.isNotEmpty) ...[
                      Tooltip(
                        message: 'Select images',
                        child: _IconSquare(
                          icon: SnapSymbols.select_check_box,
                          onTap: () => _enterSelectionMode(),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Tooltip(
                      message: 'Manage Folders (tags)',
                      child: _IconSquare(
                        icon: SnapSymbols.folder_open,
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ManageFoldersView(
                                rootPath: widget.path,
                                rootTitle: _getDisplayFolderName(widget.path, widget.title),
                                initialTree: _viewModel.folderTree,
                              ),
                            ),
                          ).then((_) async {
                            if (!mounted) return;
                            await _viewModel.loadFiles();
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Tooltip(
                      message: 'Options',
                      child: _IconSquare(
                        icon: SnapSymbols.more_vert,
                        onTap: () => _showMoreMenuDropdown(context, width),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          flexibleSpace: SizedBox.expand(
            child: AppBlur(
              borderRadius: BorderRadius.zero,
              sigmaX: 20,
              sigmaY: 20,
              decoration: BoxDecoration(
                color: AppBlur.getBackgroundColor(
                  Theme.of(context).scaffoldBackgroundColor.withValues(alpha: isDark ? 0.85 : 0.92),
                ),
                border: _isSelectionMode
                    ? Border(
                        bottom: BorderSide(
                          color: isDark ? const Color(0x1FFFFFFF) : const Color(0x18000000),
                        ),
                      )
                    : null,
              ),
              child: !_isSelectionMode
                  ? LayoutBuilder(
                    builder: (context, constraints) {
                      final topPadding = MediaQuery.paddingOf(context).top;
                      final double currentHeight = constraints.maxHeight;
                      final double minHeight = kToolbarHeight + topPadding;
                      final double maxHeight = ((width < 400) ? 132.0 : 136.0) + topPadding;
                      final double delta = (maxHeight - minHeight).abs();
                      final double t = delta > 0 ? ((currentHeight - minHeight) / delta).clamp(0.0, 1.0) : 0.0;

                      final double expandedOpacity = Curves.easeIn.transform((t - 0.25).clamp(0.0, 0.75) / 0.75);
                      final double collapsedOpacity = Curves.easeOut.transform((0.35 - t).clamp(0.0, 0.35) / 0.35);

                      final folderName = _getDisplayFolderName(widget.path, widget.title);
                      final double rightPad = (isLoading || _viewModel.files.isEmpty) ? 110.0 : 160.0;

                      return IgnorePointer(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // Collapsed Title (Header row between Back button and Action buttons)
                            if (collapsedOpacity > 0.01)
                              Positioned(
                                top: topPadding,
                                left: 56.0,
                                right: rightPad,
                                height: kToolbarHeight,
                                child: Opacity(
                                  opacity: collapsedOpacity,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      folderName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.heading(
                                        fontSize: 16.0,
                                        fontWeight: FontWeight.w700,
                                        color: isDark ? Colors.white : Colors.black,
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                            // Expanded Title (Below top action row, spanning full width as marked in user's image)
                            if (expandedOpacity > 0.01)
                              Positioned(
                                left: 20.0,
                                right: 20.0,
                                bottom: 12.0,
                                child: Opacity(
                                  opacity: expandedOpacity,
                                  child: Text(
                                    folderName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTypography.heading(
                                      fontSize: width < 380 ? 20.0 : (width < 600 ? 22.0 : 26.0),
                                      fontWeight: FontWeight.w700,
                                      height: 1.15,
                                      color: isDark ? Colors.white : Colors.black,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  )
                : const SizedBox.expand(),
            ),
          ),
        ),
        if (isLoading && _viewModel.files.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: effectiveColumns,
                mainAxisSpacing: gridSpacing,
                crossAxisSpacing: gridSpacing,
                childAspectRatio: 1.0,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => const SkeletonLoader(),
                childCount: skeletonCount,
              ),
            ),
          )
        else if (_viewModel.files.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: (_hadImagesInSession || _viewModel.subfolders.isNotEmpty)
                ? NewRiseEmptyState(
                    onShown: () {
                      if (!_playedAllCaughtUpSound) {
                        _playedAllCaughtUpSound = true;
                        if (locator.isRegistered<FeedbackService>()) {
                          unawaited(locator<FeedbackService>().onAllCaughtUp());
                        }
                      }
                    },
                  )
                : Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(SnapSymbols.photo_library_outlined,
                            size: 48, color: sc.muted.withValues(alpha: 0.5)),
                        const SizedBox(height: 16),
                        Text(
                          'No screenshots found.',
                          style: TextStyle(
                              fontFamily: 'Playfair Display',
                              color: sc.muted,
                              fontSize: 16,
                              fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            sliver: SliverGrid(
              key: _gridSliverKey,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: effectiveColumns,
                mainAxisSpacing: gridSpacing,
                crossAxisSpacing: gridSpacing,
                childAspectRatio: 1.0,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final path = _viewModel.files[index];
                  final subfolderTag = _viewModel.getSubfolderTag(path);
                  final isAndroidPlatform =
                      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
                  return _GalleryItem(
                    key: ValueKey<String>(path),
                    path: path,
                    subfolderTag: subfolderTag,
                    thumbnailManager: _thumbnailManager,
                    isSelectionMode: _isSelectionMode,
                    isSelected: _viewModel.isPathSelected(path),
                    dustFadeKind: _viewModel.fadingKindFor(path),
                    isRestoring: _viewModel.isRestoringPath(path),
                    onSelectionTap: () {
                      if (_isSelectionMode &&
                          (kIsWeb || defaultTargetPlatform != TargetPlatform.android) &&
                          HardwareKeyboard.instance.isShiftPressed) {
                        _viewModel.selectRangeTo(path);
                      } else {
                        _toggleSelection(path);
                      }
                    },
                    onOpenPreview: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ImagePreviewView(
                            files: _viewModel.files,
                            initialIndex: index,
                            directoryPath: _viewModel.path,
                            subfolders: _viewModel.subfolders,
                            isSelectionPreview: _isSelectionMode,
                            isPathSelected: _viewModel.isPathSelected,
                            onToggleSelection: _toggleSelection,
                            selectionListenable: _viewModel,
                            onFolderCreated: (name) => _viewModel.createSubfolder(name),
                            onFileMoved: (file, folder) async => (await _viewModel.moveFilesToFolder([file], folder)).isSuccess,
                            onFileMovedWithResult: (file, folder) => _viewModel.moveFilesToFolder([file], folder),
                            onUndoMove: (files, folder, {records}) => _viewModel.undoMoveFiles(files, folder, records: records),
                            onFileDeleted: (file) => _viewModel.deleteFilesPermanently([file]),
                            onFileMoveToBin: (file) => _viewModel.moveToBin([file]),
                            onFileRenamed: _viewModel.handleFileRenamed,
                            onFileMetadataChanged: _viewModel.handleFileMetadataChanged,
                          ),
                        ),
                      ).then((_) => SystemUiUtil.restoreSystemUI());
                    },
                    onLongPress: isAndroidPlatform
                        ? null
                        : () {
                            if (_isSelectionMode) {
                              _toggleSelection(path);
                            } else {
                              _enterSelectionMode(initialPath: path);
                            }
                          },
                    onLongPressStart: isAndroidPlatform
                        ? (details) {
                            final viewportObj = _scrollViewportKey
                                .currentContext
                                ?.findRenderObject();
                            if (viewportObj is! RenderBox ||
                                !viewportObj.attached) {
                              return;
                            }
                            _preDragSelection =
                                Set<String>.from(_viewModel.selectedPaths);
                            _enterSelectionModeAt(index);
                            _dragSelectController?.startDrag(
                              details.globalPosition,
                              index,
                              viewportObj,
                              topEdgeZone:
                                  MediaQuery.paddingOf(context).top + 100,
                              bottomEdgeZone:
                                  MediaQuery.paddingOf(context).bottom +
                                      extraBottomPadding +
                                      60,
                            );
                          }
                        : null,
                    onLongPressMoveUpdate: isAndroidPlatform
                        ? (details) {
                            final viewportObj = _scrollViewportKey
                                .currentContext
                                ?.findRenderObject();
                            if (viewportObj is! RenderBox ||
                                !viewportObj.attached) {
                              return;
                            }
                            _dragSelectController?.updateDrag(
                              details.globalPosition,
                              viewportObj,
                            );
                          }
                        : null,
                    onLongPressEnd: isAndroidPlatform
                        ? (_) => _dragSelectController?.endDrag()
                        : null,
                    onLongPressCancel: isAndroidPlatform
                        ? () => _dragSelectController?.endDrag()
                        : null,
                    onRightClick: (position) => _showContextMenu(context, position, path),
                  );
                },
                childCount: _viewModel.files.length,
                findChildIndexCallback: (Key key) {
                  if (key is ValueKey<String>) {
                    return _viewModel.indexOfPath(key.value);
                  }
                  return null;
                },
                addAutomaticKeepAlives: false,
                addRepaintBoundaries: true,
              ),
            ),
          ),
        if (!isLoading && _viewModel.files.isNotEmpty)
          SliverToBoxAdapter(
            child: _buildGalleryFooter(context, sc, isDark),
          ),
        if (extraBottomPadding > 0)
          SliverToBoxAdapter(
            child: SizedBox(height: extraBottomPadding),
          ),
      ],
    );
  }

  Widget _buildGalleryFooter(BuildContext context, SnapgroveColors sc, bool isDark) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final fileCount = _viewModel.files.length;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 28, 16, 75.0 + bottomInset),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: isDark ? const Color(0x1AFFFFFF) : const Color(0x0F000000),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark ? const Color(0x18FFFFFF) : const Color(0x12000000),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    SnapSymbols.check,
                    size: 14,
                    color: sc.muted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'All caught up',
                    style: TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: sc.muted,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '$fileCount ${fileCount == 1 ? 'image' : 'images'}',
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 11,
                color: sc.muted.withValues(alpha: 0.7),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Show dialog to create a new folder
  Future<void> _showCreateFolderDialog() async {
    final result = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) => const _CreateFolderDialog(),
      transitionBuilder: (ctx, anim1, anim2, child) {
        final curve = Curves.easeOutBack.transform(anim1.value);
        return Transform.scale(
          scale: 0.9 + (0.1 * curve),
          child: Opacity(opacity: anim1.value, child: child),
        );
      },
    );

    if (result != null && result.isNotEmpty) {
      final success = await _viewModel.createSubfolder(result);
      if (!mounted) return;
      if (success) {
        locator<NotificationService>().showSnackBar('Folder "$result" created');
      } else {
        locator<NotificationService>().showSnackBar('Failed to create folder "$result"', isError: true);
      }
    }
  }

  bool _isFolderActionEnabled(String folderName) {
    final selectedFiles = _viewModel.getSelectedFiles();
    if (selectedFiles.isEmpty) return false;
    final bool isMovingToRoot = (folderName == 'ROOT' || folderName.isEmpty);
    if (isMovingToRoot) {
      return selectedFiles.any((f) => _viewModel.getSubfolderTag(f) != null);
    } else {
      return selectedFiles.any((f) {
        final tag = _viewModel.getSubfolderTag(f);
        return tag == null || tag.toLowerCase() != folderName.toLowerCase();
      });
    }
  }

  String _resolveQueueFolderName() =>
      resolveExistingQueueFolderName(_viewModel.subfolders);

  bool _isQueueActionEnabled(String queueFolderName) {
    final selectedFiles = _viewModel.getSelectedFiles();
    if (selectedFiles.isEmpty) return false;
    return selectedFiles.any((f) {
      final tag = _viewModel.getSubfolderTag(f);
      return tag == null || tag.toLowerCase() != queueFolderName.toLowerCase();
    });
  }

  String? _getQueueActionTooltip(String queueFolderName) {
    final selectedFiles = _viewModel.getSelectedFiles();
    if (selectedFiles.isEmpty) return null;
    if (_isQueueActionEnabled(queueFolderName)) return null;
    return 'All selected images are already in Queue';
  }

  String? _getFolderActionTooltip(String folderName) {
    final selectedFiles = _viewModel.getSelectedFiles();
    if (selectedFiles.isEmpty) return null;
    final enabled = _isFolderActionEnabled(folderName);
    if (enabled) return null;
    if (folderName == 'ROOT' || folderName.isEmpty) {
      return 'All selected images are already in root';
    }
    return 'All selected images are already in ${displayFolderName(folderName)}';
  }

  Future<void> _showMoveToTreePicker() async {
    final selectedFiles = _viewModel.getSelectedFiles();
    if (selectedFiles.isEmpty) return;

    final tree = _viewModel.folderTree;
    final currentTags = selectedFiles.map((f) => _viewModel.getSubfolderTag(f) ?? 'ROOT').toList();
    final chosenRelPath = await FolderTreePickerModal.show(
      context,
      rootNode: tree,
      currentSelectedTags: currentTags,
      showRootOption: false,
    );
    if (chosenRelPath != null && mounted) {
      await _moveSelectedToFolder(chosenRelPath, skipSubfolderPrompt: true);
    }
  }

  // Move selected files to the specified folder
  Future<bool> _moveSelectedToFolder(
    String folderName, {
    bool skipSubfolderPrompt = false,
    Offset? anchorPosition,
  }) async {
    final selectedFiles = _viewModel.getSelectedFiles();
    if (selectedFiles.isEmpty) return false;

    // Check if the target folder has children
    if (!skipSubfolderPrompt && locator<SettingsService>().isTagTapShowsTree) {
      final tree = _viewModel.folderTree;
      final matchingNode = tree?.findByRelPath(folderName);
      if (matchingNode != null && matchingNode.hasChildren) {
        final currentTags = selectedFiles.map((f) => _viewModel.getSubfolderTag(f) ?? 'ROOT').toList();
        final chosenRelPath = await FolderTreePickerModal.show(
          context,
          rootNode: tree,
          currentFolderName: folderName,
          currentSelectedTags: currentTags,
          scopeToCurrentFolder: true,
          showRootOption: false,
          anchorPosition: anchorPosition,
        );
        if (chosenRelPath == null) return false;
        return _moveSelectedToFolder(chosenRelPath, skipSubfolderPrompt: true);
      }
    }

    final bool isMovingToRoot = (folderName == 'ROOT' || folderName.isEmpty);
    final displayTargetName = displayFolderName(folderName);
    final filesToMove = selectedFiles.where((f) {
      final currentTag = _viewModel.getSubfolderTag(f);
      if (isMovingToRoot) {
        return currentTag != null;
      } else {
        return currentTag == null || currentTag.toLowerCase() != folderName.toLowerCase();
      }
    }).toList();

    if (filesToMove.isEmpty) {
      locator<NotificationService>().showSnackBar(
        isMovingToRoot ? 'Selected images are already in root' : 'Selected images are already in $displayTargetName',
      );
      return false;
    }

    _exitSelectionMode();

    final count = filesToMove.length;
    setState(() {
      _isMovingFiles = true;
      _movingFilesStatus = 'Moving $count ${count == 1 ? "file" : "files"} to $displayTargetName...';
    });

    bool moved = false;
    try {
      final result = await _viewModel.moveFilesToFolder(
        filesToMove,
        folderName,
        animateDustFade: true,
      );
      final bottomToastOffset = (_isSelectionMode &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android &&
              locator.isRegistered<SettingsService>() &&
              locator<SettingsService>().isAndroidTagsAtBottom)
          ? 72.0
          : null;
      final displayTarget = displayTargetName;

      if ((result.isSuccess || result.isPartial) && mounted) {
        moved = true;
        final movedCount = result.totalMoved;
        final movedSourcesSnapshot = result.movedSources;
        final msgText = result.isPartial
            ? 'Moved $movedCount ${movedCount == 1 ? "file" : "files"} to $displayTarget (${result.totalFailed} failed)'
            : 'Moved $movedCount ${movedCount == 1 ? "file" : "files"} to $displayTarget';
        locator<NotificationService>().showSnackBar(
          msgText,
          richMessage: NotificationService.buildBoldUnderlinedSpan(
            'Moved $movedCount ${movedCount == 1 ? "file" : "files"} to ',
            displayTarget,
            suffix: result.isPartial ? ' (${result.totalFailed} failed)' : '',
          ),
          bottomOffset: bottomToastOffset,
          actionLabel: 'Undo',
          onAction: () async {
            if (mounted) {
              setState(() {
                _isMovingFiles = true;
                _movingFilesStatus = 'Restoring $movedCount ${movedCount == 1 ? "file" : "files"}...';
              });
            }
            try {
              final undoSuccess = await _viewModel.undoMoveFiles(
                filesToMove,
                folderName,
                records: result.succeededRecords,
              );
              if (!mounted) return;
              if (undoSuccess) {
                // Preserve selection on Undo & play 1s yellow tonal restore highlight
                _viewModel.selectRestoredPaths(movedSourcesSnapshot);
                _viewModel.markRestoredPaths(movedSourcesSnapshot);
                locator<NotificationService>().showSnackBar(
                  'Restored $movedCount ${movedCount == 1 ? "file" : "files"} from $displayTarget',
                  richMessage: NotificationService.buildBoldUnderlinedSpan(
                    'Restored $movedCount ${movedCount == 1 ? "file" : "files"} from ',
                    displayTarget,
                  ),
                  bottomOffset: bottomToastOffset,
                );
              } else {
                locator<NotificationService>().showSnackBar(
                  'Failed to undo move',
                  isError: true,
                  bottomOffset: bottomToastOffset,
                );
              }
            } finally {
              if (mounted) {
                setState(() {
                  _isMovingFiles = false;
                  _movingFilesStatus = null;
                });
              }
            }
          },
          duration: const Duration(seconds: 6),
        );
      } else if (mounted) {
        locator<NotificationService>().showSnackBar(
          'Failed to move files',
          isError: true,
          bottomOffset: bottomToastOffset,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isMovingFiles = false;
          _movingFilesStatus = null;
        });
      }
    }
    return moved;
  }

  Widget _buildMovingProgressFloatingCard(
    SnapgroveColors sc,
    bool isDark, {
    double bottomOverlayHeight = 0,
  }) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Positioned(
      bottom: 16 + bottomInset + bottomOverlayHeight,
      left: 16,
      right: 16,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 380),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: (isDark ? const Color(0xFF0A0A0B) : Colors.white).withValues(alpha: 0.95),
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
                        _movingFilesStatus ?? 'Moving files...',
                        style: const TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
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

  Future<void> _showTagSubfoldersMenu(BuildContext context, String folder, Offset? position) async {
    final selectedFiles = _viewModel.getSelectedFiles();
    final currentTags = selectedFiles
        .map((f) => _viewModel.getSubfolderTag(f) ?? 'ROOT')
        .toList();
    final chosenRelPath = await FolderTreePickerModal.show(
      context,
      rootNode: _viewModel.folderTree,
      currentFolderName: folder,
      currentSelectedTags: currentTags,
      scopeToCurrentFolder: true,
      showRootOption: false,
      anchorPosition: position,
    );
    if (chosenRelPath == null || !mounted) return;
    await _moveSelectedToFolder(chosenRelPath, skipSubfolderPrompt: true);
  }

  String _describeFailedFiles(List<String> failed) {
    final names = failed
        .map((f) => p.basename(f).replaceAll('%2F', '/').split('/').last)
        .toList();
    if (names.isEmpty) return '';
    if (names.length <= 3) return names.join(', ');
    return '${names.take(3).join(', ')} +${names.length - 3} more';
  }

  Future<void> _showDeleteConfirmationDialog() async {
    final selectedFiles = _viewModel.getSelectedFiles();
    if (selectedFiles.isEmpty) return;

    final count = selectedFiles.length;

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

    final String singleName = count == 1
        ? p.basename(selectedFiles.first).replaceAll('%2F', '/').split('/').last
        : '';
    final String truncatedSingleName = AppConstants.truncateFileName(singleName, maxLength: 28);
    final String message = kIsWeb
        ? (count == 1
            ? 'Are you sure you want to permanently delete "$truncatedSingleName"?'
            : '$count files are being deleted permanently.')
        : (count == 1
            ? '"$truncatedSingleName" is being moved to the $destinationName.'
            : '$count files are being moved to the $destinationName.');

    final choice = await DeleteConfirmationSheet.show(
      context,
      title: count == 1 ? 'Delete image?' : 'Delete $count files?',
      message: message,
      binLabel: !kIsWeb && Platform.isWindows ? 'Recycle Bin' : 'Bin',
    );

    if (choice == 'bin' && mounted) {
      final success = await _viewModel.moveToBin(
        selectedFiles,
        animateDustFade: true,
      );
      final result = _viewModel.lastDeleteResult;
      if (success) {
        _exitSelectionMode();
        final settings = locator<SettingsService>();
        final isOtherPc = !kIsWeb && (defaultTargetPlatform == TargetPlatform.linux || defaultTargetPlatform == TargetPlatform.macOS);
        if (isOtherPc && !settings.binFirstMoveDone && !settings.isBinPasswordSet) {
          settings.markBinFirstMoveDone();
          locator<NotificationService>().showSnackBar(
            'Moved $count ${count == 1 ? "file" : "files"} to $destinationName',
            actionLabel: 'Set Bin Password',
            onAction: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const SettingsView(highlightBinAuth: true),
                ),
              );
            },
            duration: const Duration(seconds: 6),
          );
        } else {
          locator<NotificationService>().showSnackBar(
            'Moved $count ${count == 1 ? "file" : "files"} to $destinationName',
          );
        }
      } else if (result != null && result.anySucceeded) {
        final failedNames = _describeFailedFiles(result.failed);
        locator<NotificationService>().showSnackBar(
          'Moved ${result.succeeded.length} of $count to $destinationName. Failed: $failedNames',
          isError: true,
          duration: const Duration(seconds: 6),
        );
      } else {
        final failedNames = _describeFailedFiles(result?.failed ?? const []);
        locator<NotificationService>().showSnackBar(
          failedNames.isEmpty
              ? 'Failed to move files to $destinationName'
              : 'Failed to move to $destinationName: $failedNames',
          isError: true,
          duration: const Duration(seconds: 6),
        );
      }
    } else if (choice == 'permanent' && mounted) {
      final success = await _viewModel.deleteFilesPermanently(
        selectedFiles,
        animateDustFade: true,
      );
      final result = _viewModel.lastDeleteResult;
      if (success) {
        _exitSelectionMode();
        locator<NotificationService>().showSnackBar(
          'Permanently deleted $count ${count == 1 ? "file" : "files"}',
        );
      } else if (result != null && result.anySucceeded) {
        final failedNames = _describeFailedFiles(result.failed);
        locator<NotificationService>().showSnackBar(
          'Deleted ${result.succeeded.length} of $count. Failed: $failedNames',
          isError: true,
          duration: const Duration(seconds: 6),
        );
      } else {
        final failedNames = _describeFailedFiles(result?.failed ?? const []);
        locator<NotificationService>().showSnackBar(
          failedNames.isEmpty ? 'Failed to delete files' : 'Failed to delete: $failedNames',
          isError: true,
          duration: const Duration(seconds: 6),
        );
      }
    }
  }
}

class _RoundBackButton extends StatelessWidget {
  final VoidCallback onTap;

  const _RoundBackButton({
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    final iconColor = isDark ? Colors.white : Colors.black;
    final isDesktopOrWeb = kIsWeb || Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    final message = isDesktopOrWeb ? 'Back (Esc)' : 'Back';

    return Tooltip(
      message: message,
      child: SizedBox(
        width: 36,
        height: 36,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            mouseCursor: SystemMouseCursors.click,
            customBorder: const CircleBorder(),
            onTap: onTap,
            hoverColor: sc.menuHover,
            splashColor: sc.rippleColor,
            highlightColor: sc.rippleColor.withValues(alpha: 0.15),
            child: Center(
              child: Icon(
                SnapSymbols.arrow_back_ios_new,
                size: 20,
                color: iconColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IconSquare extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _IconSquare({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fgColor = isDark ? Colors.white : Colors.black;
    final childWidget = Icon(icon, size: 20, color: fgColor);

    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
      ),
      child: Material(
        color: sc.surfaceMuted,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          hoverColor: sc.menuHover,
          splashColor: sc.rippleColor,
          highlightColor: sc.rippleColor.withValues(alpha: 0.15),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Center(child: childWidget),
          ),
        ),
      ),
    );
  }
}

class _GroupedOptionTile extends StatefulWidget {
  final String label;
  final bool isActive;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;

  const _GroupedOptionTile({
    required this.label,
    required this.isActive,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
  });

  @override
  State<_GroupedOptionTile> createState() => _GroupedOptionTileState();
}

class _GroupedOptionTileState extends State<_GroupedOptionTile> {
  bool _isHovered = false;
  bool _isFocused = false;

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
    final Color hoverBg = isDark ? const Color(0xFF333333) : const Color(0xFFe5e5e5);
    final Color activeBg = isDark ? Colors.white : Colors.black;

    final Color bgColor = widget.isActive
        ? activeBg
        : ((_isHovered || _isFocused) ? hoverBg : normalBg);

    final Color fgColor = widget.isActive
        ? (isDark ? Colors.black : Colors.white)
        : (widget.isActive || _isHovered || _isFocused ? (isDark ? Colors.white : Colors.black) : sc.muted);

    final Color ripple = widget.isActive
        ? (isDark ? Colors.black.withValues(alpha: 0.2) : Colors.white.withValues(alpha: 0.2))
        : sc.rippleColor;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: widget.isActive
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.12),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: bgColor,
          borderRadius: borderRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            onFocusChange: (focused) => setState(() => _isFocused = focused),
            splashColor: ripple,
            highlightColor: ripple.withValues(alpha: 0.15),
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    widget.label,
                    style: AppTypography.body(
                      fontWeight: FontWeight.w400,
                      fontSize: 13.5,
                      color: fgColor,
                    ),
                  ),
                  if (widget.isActive) ...[
                    const SizedBox(width: 6),
                    Icon(
                      SnapSymbols.check,
                      size: 14,
                      color: fgColor,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GalleryItem extends StatefulWidget {
  final String path;
  final String? subfolderTag;
  final ThumbnailManager thumbnailManager;
  final bool isSelectionMode;
  final bool isSelected;
  final DustFadeKind? dustFadeKind;
  final bool isRestoring;
  final VoidCallback? onSelectionTap;
  final VoidCallback? onOpenPreview;
  final VoidCallback? onLongPress;
  final GestureLongPressStartCallback? onLongPressStart;
  final GestureLongPressMoveUpdateCallback? onLongPressMoveUpdate;
  final GestureLongPressEndCallback? onLongPressEnd;
  final VoidCallback? onLongPressCancel;
  final void Function(Offset)? onRightClick;

  const _GalleryItem({
    super.key,
    required this.path, 
    this.subfolderTag,
    required this.thumbnailManager,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.dustFadeKind,
    this.isRestoring = false,
    this.onSelectionTap,
    this.onOpenPreview,
    this.onLongPress,
    this.onLongPressStart,
    this.onLongPressMoveUpdate,
    this.onLongPressEnd,
    this.onLongPressCancel,
    this.onRightClick,
  });

  @override
  State<_GalleryItem> createState() => _GalleryItemState();
}

class _GalleryItemState extends State<_GalleryItem> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    if (widget.dustFadeKind != null) {
      return _DustFadeSkeletonTile(kind: widget.dustFadeKind!);
    }

    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bool activeSelection = widget.isSelectionMode && widget.isSelected;
    final Color hoverOverlayColor = isDark
        ? Colors.white.withValues(alpha: 0.3)
        : Colors.black.withValues(alpha: 0.3);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (widget.isSelectionMode) {
            widget.onSelectionTap?.call();
          } else {
            widget.onOpenPreview?.call();
          }
        },
        onLongPress: widget.onLongPress,
        onLongPressStart: widget.onLongPressStart,
        onLongPressMoveUpdate: widget.onLongPressMoveUpdate,
        onLongPressEnd: widget.onLongPressEnd,
        onLongPressCancel: widget.onLongPressCancel,
        onSecondaryTapUp: widget.onRightClick != null
            ? (details) => widget.onRightClick!(details.globalPosition)
            : null,
        child: Container(
          decoration: BoxDecoration(
            color: sc.surfaceElevated,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: activeSelection ? sc.accent : sc.border,
              width: activeSelection ? 2.5 : 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(activeSelection ? 5.5 : 7.0),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _GalleryThumbnail(
                  path: widget.path,
                  thumbnailManager: widget.thumbnailManager,
                ),
                if (widget.subfolderTag != null && widget.subfolderTag!.isNotEmpty)
                  Positioned(
                    top: 0,
                    left: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.70),
                        borderRadius: const BorderRadius.only(
                          bottomRight: Radius.circular(8),
                        ),
                      ),
                      child: Text(
                        widget.subfolderTag!,
                        style: const TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ),
                IgnorePointer(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 180),
                    opacity: (_isHovered && !activeSelection) ? 1.0 : 0.0,
                    child: Container(
                      color: hoverOverlayColor,
                    ),
                  ),
                ),
                if (widget.isRestoring)
                  const Positioned.fill(
                    child: IgnorePointer(
                      child: _YellowRestoreGlowOverlay(),
                    ),
                  ),
                if (activeSelection)
                  Container(
                    color: sc.accent.withValues(alpha: 0.25),
                  ),
                if (activeSelection)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Icon(
                      SnapSymbols.check_circle,
                      size: 22,
                      color: sc.accent,
                      shadows: const [
                        Shadow(
                          color: Colors.black87,
                          blurRadius: 6,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                if (widget.isSelectionMode && widget.onOpenPreview != null)
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onOpenPreview,
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Align(
                          alignment: Alignment.bottomRight,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 6, right: 6),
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
                      ),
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

class _GalleryThumbnail extends StatefulWidget {
  final String path;
  final ThumbnailManager thumbnailManager;

  const _GalleryThumbnail({
    required this.path,
    required this.thumbnailManager,
  });

  @override
  State<_GalleryThumbnail> createState() => _GalleryThumbnailState();
}

class _GalleryThumbnailState extends State<_GalleryThumbnail> {
  String? _webUrl;
  Uint8List? _nativeBytes;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _loadThumbnail();
  }

  @override
  void didUpdateWidget(covariant _GalleryThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _loadThumbnail();
    }
  }

  void _loadThumbnail() {
    final requestedPath = widget.path;
    if (kIsWeb) {
      final cachedUrl = WebImageUtils.getCachedThumbnailUrl(requestedPath);
      if (cachedUrl != null) {
        _webUrl = cachedUrl;
        _isError = false;
        return;
      }
      _isError = false;
      WebImageUtils.getThumbnail(requestedPath).then((url) {
        if (!mounted || widget.path != requestedPath) return;
        setState(() {
          _webUrl = url;
          _isError = (url == null);
        });
      }).catchError((_) {
        if (!mounted || widget.path != requestedPath) return;
        setState(() {
          _isError = true;
        });
      });
    } else if (Platform.isWindows || requestedPath.startsWith('content://')) {
      final cachedBytes = widget.thumbnailManager.getCachedThumbnail(requestedPath);
      if (cachedBytes != null) {
        _nativeBytes = cachedBytes;
        _isError = false;
        return;
      }
      _isError = false;
      widget.thumbnailManager.getThumbnail(requestedPath).then((bytes) {
        if (!mounted || widget.path != requestedPath) return;
        setState(() {
          _nativeBytes = bytes;
          _isError = (bytes == null);
        });
      }).catchError((_) {
        if (!mounted || widget.path != requestedPath) return;
        setState(() {
          _nativeBytes = null;
          _isError = true;
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      if (_webUrl != null) {
        return Image.network(
          _webUrl!,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) => _ErrorPlaceholder(),
        );
      }
      if (_isError) return _ErrorPlaceholder();
      return const SkeletonLoader(isThumbnail: true);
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
          errorBuilder: (context, error, stackTrace) => _ErrorPlaceholder(),
        );
      }
      if (_isError) return _ErrorPlaceholder();
      return const SkeletonLoader(isThumbnail: true);
    }

    return Image.file(
      File(widget.path),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      cacheWidth: 350,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => _ErrorPlaceholder(),
    );
  }
}

class _UnifiedMobileSelectionHeaderDelegate extends SliverPersistentHeaderDelegate {
  final int selectedCount;
  final int totalFiles;
  final List<String> subfolders;
  final bool isTagsLoading;
  final String queueFolderName;
  final bool canMoveToQueue;
  final String? queueTooltip;
  final double topPadding;
  final VoidCallback onExit;
  final VoidCallback onSelectAll;
  final VoidCallback onDeselectAll;
  final VoidCallback onMore;
  final VoidCallback onCreateFolder;
  final Future<bool> Function(String, {Offset? anchorPosition}) onMoveToFolder;
  final void Function(String folder, Offset? position)? onRenameFolder;
  final bool Function(String folder) isFolderEnabled;
  final String? Function(String folder) getFolderTooltip;
  final bool Function(String folder)? hasSubfolders;
  final bool showTagsBar;
  final bool showQueueButton;
  final Color backgroundColor;
  final Color borderColor;
  final Color textColor;
  final Color mutedColor;
  final Color accentColor;

  _UnifiedMobileSelectionHeaderDelegate({
    required this.selectedCount,
    required this.totalFiles,
    required this.subfolders,
    this.isTagsLoading = false,
    required this.queueFolderName,
    required this.canMoveToQueue,
    this.queueTooltip,
    required this.topPadding,
    required this.onExit,
    required this.onSelectAll,
    required this.onDeselectAll,
    required this.onMore,
    required this.onCreateFolder,
    required this.onMoveToFolder,
    this.onRenameFolder,
    required this.isFolderEnabled,
    required this.getFolderTooltip,
    this.hasSubfolders,
    this.showTagsBar = true,
    this.showQueueButton = true,
    required this.backgroundColor,
    required this.borderColor,
    required this.textColor,
    required this.mutedColor,
    required this.accentColor,
  });

  double get _height => topPadding + 52.0 + (showTagsBar ? 48.0 : 0.0);

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AppBlur(
      borderRadius: BorderRadius.zero,
      decoration: BoxDecoration(
        color: AppBlur.getBackgroundColor(backgroundColor.withValues(alpha: isDark ? 0.85 : 0.92)),
        border: Border(
          bottom: BorderSide(color: isDark ? const Color(0x1FFFFFFF) : const Color(0x18000000)),
        ),
      ),
      child: Container(
        height: _height,
        padding: EdgeInsets.only(top: topPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Row 1: Actions Header
            SizedBox(
              height: 52.0,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    _RoundBackButton(onTap: onExit),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text.rich(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '$selectedCount ',
                              style: TextStyle(
                                fontFamily: 'JetBrains Mono',
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: textColor,
                              ),
                            ),
                            TextSpan(
                              text: 'selected',
                              style: TextStyle(
                                fontFamily: 'JetBrains Mono',
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: mutedColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (showQueueButton) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: queueTooltip ?? 'Move to Queue',
                        child: Material(
                          color: canMoveToQueue
                              ? kQueueFolderColor
                              : mutedColor.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(8),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: canMoveToQueue
                                ? () => onMoveToFolder(queueFolderName)
                                : null,
                            child: SizedBox(
                              height: 34,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      SnapSymbols.snooze,
                                      size: 16,
                                      color: canMoveToQueue
                                          ? const Color(0xFF0A0A0B)
                                          : mutedColor.withValues(alpha: 0.4),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      'Queue',
                                      style: TextStyle(
                                        fontFamily: 'JetBrains Mono',
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: canMoveToQueue
                                            ? const Color(0xFF0A0A0B)
                                            : mutedColor.withValues(alpha: 0.4),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    Tooltip(
                      message: 'Create folder',
                      child: Material(
                        color: const Color(0xFFf89838),
                        borderRadius: BorderRadius.circular(8),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: onCreateFolder,
                          splashColor: Colors.black.withValues(alpha: 0.25),
                          highlightColor: Colors.black.withValues(alpha: 0.12),
                          child: const SizedBox(
                            width: 34,
                            height: 34,
                            child: Icon(
                              SnapSymbols.create_new_folder_outlined,
                              size: 18,
                              color: Colors.black,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'More options',
                      icon: Icon(
                        SnapSymbols.more_vert,
                        size: 20,
                        color: textColor,
                      ),
                      onPressed: onMore,
                    ),
                  ],
                ),
              ),
            ),
            // Row 2: Tags horizontal chips bar (full width)
            if (showTagsBar)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                child: SizedBox(
                  height: 40,
                  child: _HorizontalChipsBar(
                    subfolders: subfolders,
                    isTagsLoading: isTagsLoading,
                    onMoveToFolder: onMoveToFolder,
                    onRenameFolder: onRenameFolder,
                    isFolderEnabled: isFolderEnabled,
                    getFolderTooltip: getFolderTooltip,
                    hasSubfolders: hasSubfolders,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _UnifiedMobileSelectionHeaderDelegate oldDelegate) {
    return oldDelegate.selectedCount != selectedCount ||
        oldDelegate.totalFiles != totalFiles ||
        oldDelegate.isTagsLoading != isTagsLoading ||
        oldDelegate.queueFolderName != queueFolderName ||
        oldDelegate.canMoveToQueue != canMoveToQueue ||
        oldDelegate.queueTooltip != queueTooltip ||
        oldDelegate.topPadding != topPadding ||
        oldDelegate.showTagsBar != showTagsBar ||
        oldDelegate.showQueueButton != showQueueButton ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.subfolders != subfolders;
  }
}

class _CircularDeleteButton extends StatefulWidget {
  final double size;
  final Color backgroundColor;
  final Color? borderColor;
  final Color iconColor;
  final VoidCallback? onTap;

  const _CircularDeleteButton({
    required this.size,
    required this.backgroundColor,
    this.borderColor,
    required this.iconColor,
    required this.onTap,
  });

  @override
  State<_CircularDeleteButton> createState() => _CircularDeleteButtonState();
}

class _CircularDeleteButtonState extends State<_CircularDeleteButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isEnabled = widget.onTap != null;
    final effectiveIconColor =
        isEnabled && _isHovered ? sc.deleteRed : widget.iconColor;

    return Tooltip(
      message: 'Delete selected',
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: Material(
          color: widget.backgroundColor,
          shape: CircleBorder(
            side: widget.borderColor != null
                ? BorderSide(color: widget.borderColor!)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            hoverColor: sc.deleteRed.withValues(alpha: 0.12),
            splashColor: sc.deleteRed.withValues(alpha: 0.18),
            onTap: widget.onTap,
            child: SizedBox(
              width: widget.size,
              height: widget.size,
              child: Icon(
                SnapSymbols.delete_outline,
                size: 16,
                color: effectiveIconColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HorizontalChipsBar extends StatefulWidget {
  final List<String> subfolders;
  final bool isTagsLoading;
  final Future<bool> Function(String, {Offset? anchorPosition}) onMoveToFolder;
  final void Function(String folder, Offset? position)? onRenameFolder;
  final bool Function(String folder) isFolderEnabled;
  final String? Function(String folder) getFolderTooltip;
  final bool Function(String folder)? hasSubfolders;

  const _HorizontalChipsBar({
    required this.subfolders,
    this.isTagsLoading = false,
    required this.onMoveToFolder,
    this.onRenameFolder,
    required this.isFolderEnabled,
    required this.getFolderTooltip,
    this.hasSubfolders,
  });

  @override
  State<_HorizontalChipsBar> createState() => _HorizontalChipsBarState();
}

class _HorizontalChipsBarState extends State<_HorizontalChipsBar> {
  final ScrollController _scrollController = ScrollController();
  bool _canScrollLeft = false;
  bool _canScrollRight = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateScrollIndicators);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateScrollIndicators());
  }

  @override
  void didUpdateWidget(covariant _HorizontalChipsBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateScrollIndicators());
  }

  @override
  void dispose() {
    _scrollController.removeListener(_updateScrollIndicators);
    _scrollController.dispose();
    super.dispose();
  }

  void _updateScrollIndicators() {
    if (!_scrollController.hasClients) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final current = _scrollController.offset;
    final canLeft = current > 4;
    final canRight = (maxScroll - current) > 4;

    if (canLeft != _canScrollLeft || canRight != _canScrollRight) {
      if (mounted) {
        setState(() {
          _canScrollLeft = canLeft;
          _canScrollRight = canRight;
        });
      }
    }
  }

  void _scroll(double delta) {
    if (!_scrollController.hasClients) return;
    final target = (_scrollController.offset + delta).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _buildSkeletonChips(BuildContext context, SnapgroveColors sc, bool isDark) {
    return ListView.separated(
      key: const ValueKey('tags_skeleton_chips'),
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 2),
      itemCount: 4,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (_, index) {
        final widths = [72.0, 88.0, 78.0, 96.0];
        final w = widths[index % widths.length];
        return _SkeletonChip(width: w, isRoot: index == 0);
      },
    );
  }

  Widget _buildRealChips(BuildContext context, SnapgroveColors sc, bool isDark, Color bgColor) {
    final visibleTags =
        widget.subfolders.where((f) => !isQueueFolderName(f)).toList();
    return Stack(
      key: ValueKey('tags_real_${visibleTags.join("_")}'),
      children: [
        Listener(
          onPointerSignal: (pointerSignal) {
            if (pointerSignal is PointerScrollEvent && _scrollController.hasClients) {
              final delta = pointerSignal.scrollDelta.dy != 0
                  ? pointerSignal.scrollDelta.dy
                  : pointerSignal.scrollDelta.dx;
              _scroll(delta);
            }
          },
          child: ListView.separated(
            controller: _scrollController,
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            padding: EdgeInsets.only(
              left: _canScrollLeft ? 32 : 2,
              right: _canScrollRight ? 32 : 2,
            ),
            itemCount: visibleTags.length + (widget.isFolderEnabled('ROOT') ? 1 : 0),
            separatorBuilder: (context, index) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final showRoot = widget.isFolderEnabled('ROOT');
              if (showRoot && index == 0) {
                return _ActionChip(
                  label: 'ROOT',
                  isRoot: true,
                  isEnabled: true,
                  tooltip: widget.getFolderTooltip('ROOT'),
                  onTap: () => widget.onMoveToFolder('ROOT'),
                );
              }
              final folder = visibleTags[showRoot ? index - 1 : index];
              final isEnabled = widget.isFolderEnabled(folder);
              return _ActionChip(
                label: displayFolderName(folder),
                isQueue: isQueueFolderName(folder),
                hasSubfolders: widget.hasSubfolders?.call(folder) ?? false,
                isEnabled: isEnabled,
                tooltip: widget.getFolderTooltip(folder),
                onTapAt: isEnabled ? (pos) => widget.onMoveToFolder(folder, anchorPosition: pos) : null,
                onRename: (pos) => widget.onRenameFolder?.call(folder, pos),
              );
            },
          ),
        ),
        if (_canScrollLeft)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: Center(
              child: _GalleryScrollArrow(
                direction: AxisDirection.left,
                onTap: () => _scroll(-140),
              ),
            ),
          ),
        if (_canScrollRight)
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            child: Center(
              child: _GalleryScrollArrow(
                direction: AxisDirection.right,
                onTap: () => _scroll(140),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = Theme.of(context).scaffoldBackgroundColor;

    return SizedBox(
      height: 40,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 320),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          return FadeTransition(opacity: animation, child: child);
        },
        child: (widget.isTagsLoading && widget.subfolders.isEmpty)
            ? _buildSkeletonChips(context, sc, isDark)
            : _buildRealChips(context, sc, isDark, bgColor),
      ),
    );
  }
}

class _GalleryScrollArrow extends StatefulWidget {
  final AxisDirection direction;
  final VoidCallback onTap;

  const _GalleryScrollArrow({
    required this.direction,
    required this.onTap,
  });

  @override
  State<_GalleryScrollArrow> createState() => _GalleryScrollArrowState();
}

class _GalleryScrollArrowState extends State<_GalleryScrollArrow> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isLeft = widget.direction == AxisDirection.left;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;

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
              ? (isDark ? const Color(0xFF3E3E3E) : sc.surfaceMuted).withValues(alpha: 0.95)
              : (isDark ? const Color(0xFF222222) : sc.surfaceElevated).withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: _isHovered
                ? (isDark ? const Color(0x66FFFFFF) : sc.accent.withValues(alpha: 0.45))
                : (isDark ? const Color(0x28FFFFFF) : sc.border),
          ),
        ),
        child: Material(
          color: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: widget.onTap,
            hoverColor: Colors.transparent,
            splashColor: sc.rippleColor,
            child: Center(
              child: Icon(
                isLeft ? SnapSymbols.chevron_left : SnapSymbols.chevron_right,
                size: 18,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopSelectionTopBar extends StatefulWidget {
  final String title;
  final int remainingCount;
  final int selectedCount;
  final bool showManageLabel;
  final VoidCallback onExit;
  final VoidCallback onSelectAll;
  final VoidCallback onUnselectAll;
  final VoidCallback onMoveTo;
  final VoidCallback onDelete;
  final VoidCallback onManage;
  final VoidCallback onSettings;

  const _DesktopSelectionTopBar({
    required this.title,
    required this.remainingCount,
    required this.selectedCount,
    required this.showManageLabel,
    required this.onExit,
    required this.onSelectAll,
    required this.onUnselectAll,
    required this.onMoveTo,
    required this.onDelete,
    required this.onManage,
    required this.onSettings,
  });

  @override
  State<_DesktopSelectionTopBar> createState() => _DesktopSelectionTopBarState();
}

class _DesktopSelectionTopBarState extends State<_DesktopSelectionTopBar> {
  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topPadding = MediaQuery.paddingOf(context).top;
    final hasSelection = widget.selectedCount > 0;
    final allSelected = widget.remainingCount > 0 && widget.selectedCount == widget.remainingCount;

    return AppBlur(
      sigmaX: 20,
      sigmaY: 20,
      solidColor: Theme.of(context).scaffoldBackgroundColor,
      blurOpacity: isDark ? 0.85 : 0.92,
      borderRadius: BorderRadius.zero,
      height: 56 + topPadding,
      padding: EdgeInsets.only(top: topPadding, left: 16, right: 16),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: isDark ? const Color(0x1FFFFFFF) : const Color(0x18000000),
          ),
        ),
      ),
      child: Row(
        children: [
          // Left: Exit Selection + Title + remaining · SELECTED
          Expanded(
            child: Row(
              children: [
                _RoundBackButton(onTap: widget.onExit),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.heading(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : Colors.black,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${widget.remainingCount} left',
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 11,
                          color: sc.dim,
                        ),
                      ),
                      TextSpan(
                        text: ' · ',
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 11,
                          color: sc.dim,
                        ),
                      ),
                      TextSpan(
                        text: '${widget.selectedCount} SELECTED',
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.4,
                          color: hasSelection ? sc.accent : sc.dim,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),

          // Right: Select Dropdown + Grouped [ Move To | Delete ] Pill + Manage + Settings
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _DesktopSelectDropdownPill(
                allSelected: allSelected,
                hasSelection: hasSelection,
                onSelectAll: widget.onSelectAll,
                onUnselectAll: widget.onUnselectAll,
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF141419) : sc.surfaceMuted,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isDark ? const Color(0xFF22222A) : sc.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Opacity(
                      opacity: hasSelection ? 1.0 : 0.35,
                      child: Material(
                        color: sc.accent,
                        borderRadius: BorderRadius.circular(999),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: hasSelection ? widget.onMoveTo : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  SnapSymbols.drive_file_move_outline,
                                  size: 14,
                                  color: sc.accent.computeLuminance() > 0.4
                                      ? Colors.black
                                      : Colors.white,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Move To',
                                  style: TextStyle(
                                    fontFamily: 'JetBrains Mono',
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: sc.accent.computeLuminance() > 0.4
                                        ? Colors.black
                                        : Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Opacity(
                      opacity: hasSelection ? 1.0 : 0.35,
                      child: Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: hasSelection ? widget.onDelete : null,
                          hoverColor: sc.deleteRed.withValues(alpha: 0.12),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
              Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: widget.onManage,
                  hoverColor: sc.menuHover,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          SnapSymbols.folder_open_rounded,
                          size: 15,
                          color: sc.muted,
                        ),
                        if (widget.showManageLabel) ...[
                          const SizedBox(width: 6),
                          Text(
                            'Manage',
                            style: TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontSize: 11.5,
                              color: sc.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Tooltip(
                message: 'Settings',
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: widget.onSettings,
                      hoverColor: sc.menuHover,
                      child: Center(
                        child: Icon(
                          SnapSymbols.settings_outlined,
                          size: 17,
                          color: sc.muted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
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

    return Material(
      key: _pillKey,
      color: isDark ? const Color(0xFF121216) : sc.surfaceMuted,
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
              const SizedBox(width: 4),
              AnimatedRotation(
                turns: _isOpen ? 0.5 : 0.0,
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  SnapSymbols.keyboard_arrow_down,
                  size: 15,
                  color: sc.dim,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RightSideSelectionPane extends StatelessWidget {
  final int selectedCount;
  final List<String> subfolders;
  final FolderNode? folderTree;
  final bool isTagsLoading;
  final String queueFolderName;
  final bool canMoveToQueue;
  final String? queueTooltip;
  final VoidCallback onCreateFolder;
  final Future<bool> Function(String, {Offset? anchorPosition}) onMoveToFolder;
  final void Function(String folder, Offset? position)? onRenameFolder;
  final bool Function(String folder) isFolderEnabled;
  final String? Function(String folder) getFolderTooltip;
  final bool Function(String folder)? hasSubfolders;

  const _RightSideSelectionPane({
    required this.selectedCount,
    required this.subfolders,
    this.folderTree,
    this.isTagsLoading = false,
    required this.queueFolderName,
    required this.canMoveToQueue,
    this.queueTooltip,
    required this.onCreateFolder,
    required this.onMoveToFolder,
    this.onRenameFolder,
    required this.isFolderEnabled,
    required this.getFolderTooltip,
    this.hasSubfolders,
  });

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final queueCount = folderTree?.findByRelPath(queueFolderName)?.totalImageCount;
    final visibleTags = subfolders.where((f) => !isQueueFolderName(f)).toList();

    return AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      curve: AppSprings.spatialDefaultCurve,
      width: 272,
      decoration: BoxDecoration(
        color: sc.surfaceElevated,
        border: Border(
          left: BorderSide(
            color: sc.border,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Actions Block: New Folder + Queue
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: sc.border,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Material(
                  color: const Color(0xFFF59E0B),
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onCreateFolder,
                    splashColor: Colors.black.withValues(alpha: 0.2),
                    highlightColor: Colors.black.withValues(alpha: 0.1),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            SnapSymbols.create_new_folder_outlined,
                            size: 15,
                            color: Color(0xFF0A0A0B),
                          ),
                          SizedBox(width: 8),
                          Text(
                            'New Folder',
                            style: TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0A0A0B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Tooltip(
                  message: queueTooltip ?? 'Move to Queue (Q)',
                  child: Opacity(
                    opacity: canMoveToQueue ? 1.0 : 0.45,
                    child: Material(
                      color: kQueueFolderColor,
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: canMoveToQueue
                            ? () => onMoveToFolder(queueFolderName)
                            : null,
                        splashColor: Colors.black.withValues(alpha: 0.2),
                        highlightColor: Colors.black.withValues(alpha: 0.1),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    SnapSymbols.snooze,
                                    size: 14,
                                    color: Color(0xFF0A0A0B),
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'Queue',
                                    style: TextStyle(
                                      fontFamily: 'JetBrains Mono',
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF0A0A0B),
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (queueCount != null) ...[
                                    Text(
                                      '$queueCount',
                                      style: TextStyle(
                                        fontFamily: 'JetBrains Mono',
                                        fontSize: 10,
                                        color: const Color(0xFF0A0A0B).withValues(alpha: 0.75),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      'Q',
                                      style: TextStyle(
                                        fontFamily: 'JetBrains Mono',
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF0A0A0B),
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
              ],
            ),
          ),

          // Destination Folders Section
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'FOLDERS (${visibleTags.length})',
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 10,
                          letterSpacing: 1.2,
                          color: sc.dim,
                        ),
                      ),
                      if (selectedCount > 0)
                        Text(
                          'Keys 1–9',
                          style: TextStyle(
                            fontFamily: 'JetBrains Mono',
                            fontSize: 9.5,
                            color: sc.dim,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 320),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) {
                        return FadeTransition(opacity: animation, child: child);
                      },
                      child: (isTagsLoading && subfolders.isEmpty)
                          ? GridView.builder(
                              key: const ValueKey('grid_skeleton_chips'),
                              physics: const NeverScrollableScrollPhysics(),
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                                childAspectRatio: 1.65,
                              ),
                              itemCount: 4,
                              itemBuilder: (context, index) {
                                return _SkeletonChip(
                                  width: double.infinity,
                                  isRoot: index == 0,
                                );
                              },
                            )
                          : _FolderGridScrollbar(
                              key: ValueKey('grid_real_${subfolders.join("_")}'),
                              builder: (context, scrollController) {
                                  final showRoot = isFolderEnabled('ROOT');
                                  return GridView.builder(
                                    controller: scrollController,
                                    primary: false,
                                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 2,
                                      mainAxisSpacing: 8,
                                      crossAxisSpacing: 8,
                                      childAspectRatio: 1.65,
                                    ),
                                    itemCount: visibleTags.length + (showRoot ? 1 : 0),
                                    itemBuilder: (context, index) {
                                      if (showRoot && index == 0) {
                                        return _DesktopFolderCard(
                                          label: 'ROOT',
                                          isEnabled: true,
                                          hasSubfolders: false,
                                          showKeyHint: false,
                                          tooltip: getFolderTooltip('ROOT'),
                                          onTap: (_) => onMoveToFolder('ROOT'),
                                        );
                                      }
                                      final tagIndex = showRoot ? index - 1 : index;
                                      final folder = visibleTags[tagIndex];
                                      final isEnabled = isFolderEnabled(folder);
                                      final itemCount = folderTree?.findByRelPath(folder)?.totalImageCount;
                                      return _DesktopFolderCard(
                                        label: displayFolderName(folder),
                                        itemCount: itemCount,
                                        keyHint: selectedCount > 0 && tagIndex < 9 ? '${tagIndex + 1}' : null,
                                        showKeyHint: selectedCount > 0 && tagIndex < 9,
                                        hasSubfolders: hasSubfolders?.call(folder) ?? false,
                                        isEnabled: isEnabled,
                                        tooltip: getFolderTooltip(folder),
                                        onTap: isEnabled
                                            ? (pos) => onMoveToFolder(folder, anchorPosition: pos)
                                            : null,
                                        onSecondaryTap: (pos) => onRenameFolder?.call(folder, pos),
                                      );
                                    },
                                  );
                              },
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderGridScrollbar extends StatefulWidget {
  final Widget Function(BuildContext context, ScrollController controller) builder;

  const _FolderGridScrollbar({
    super.key,
    required this.builder,
  });

  @override
  State<_FolderGridScrollbar> createState() => _FolderGridScrollbarState();
}

class _FolderGridScrollbarState extends State<_FolderGridScrollbar> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scrollbar(
      controller: _controller,
      thumbVisibility: true,
      child: widget.builder(context, _controller),
    );
  }
}

class _DesktopFolderCard extends StatefulWidget {
  final String label;
  final int? itemCount;
  final String? keyHint;
  final bool showKeyHint;
  final bool hasSubfolders;
  final bool isEnabled;
  final String? tooltip;
  final void Function(Offset? position)? onTap;
  final void Function(Offset position)? onSecondaryTap;

  const _DesktopFolderCard({
    required this.label,
    this.itemCount,
    this.keyHint,
    this.showKeyHint = false,
    this.hasSubfolders = false,
    required this.isEnabled,
    this.tooltip,
    this.onTap,
    this.onSecondaryTap,
  });

  @override
  State<_DesktopFolderCard> createState() => _DesktopFolderCardState();
}

class _DesktopFolderCardState extends State<_DesktopFolderCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final enabled = widget.isEnabled && widget.onTap != null;

    final card = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: GestureDetector(
          onSecondaryTapUp: widget.onSecondaryTap != null
              ? (details) => widget.onSecondaryTap!(details.globalPosition)
              : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _isHovered && enabled
                  ? sc.surfaceElevated
                  : sc.surfaceMuted,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _isHovered && enabled
                    ? sc.muted.withValues(alpha: 0.45)
                    : sc.border,
              ),
            ),
            child: InkWell(
              onTap: enabled
                  ? () {
                      final box = context.findRenderObject() as RenderBox?;
                      final pos = box?.localToGlobal(box.size.center(Offset.zero));
                      widget.onTap?.call(pos);
                    }
                  : null,
              onLongPress: widget.onSecondaryTap != null
                  ? () {
                      final box = context.findRenderObject() as RenderBox?;
                      final pos = box?.localToGlobal(box.size.center(Offset.zero));
                      if (pos != null) widget.onSecondaryTap!(pos);
                    }
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Icon(
                        SnapSymbols.folder_outlined,
                        size: 14,
                        color: _isHovered && enabled
                            ? (isDark ? Colors.white : Colors.black)
                            : sc.dim,
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.hasSubfolders)
                            Container(
                              width: 6,
                              height: 6,
                              margin: EdgeInsets.only(
                                right: widget.showKeyHint && widget.keyHint != null ? 4 : 0,
                              ),
                              decoration: const BoxDecoration(
                                color: Color(0xFFFACC15),
                                shape: BoxShape.circle,
                              ),
                            ),
                          if (widget.showKeyHint && widget.keyHint != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(
                                color: sc.surfaceElevated,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                widget.keyHint!,
                                style: TextStyle(
                                  fontFamily: 'JetBrains Mono',
                                  fontSize: 9,
                                  color: _isHovered && enabled
                                      ? (isDark ? Colors.white : Colors.black)
                                      : sc.muted,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'JetBrains Mono',
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: _isHovered && enabled
                                ? (isDark ? Colors.white : Colors.black)
                                : (isDark ? Colors.white : Colors.black).withValues(alpha: 0.87),
                          ),
                        ),
                      ),
                      if (widget.itemCount != null) ...[
                        const SizedBox(width: 4),
                        Text(
                          '${widget.itemCount}',
                          style: TextStyle(
                            fontFamily: 'JetBrains Mono',
                            fontSize: 9.5,
                            color: sc.dim,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null) {
      return Tooltip(message: widget.tooltip!, child: card);
    }
    return card;
  }
}

class _SkeletonChip extends StatefulWidget {
  final double width;
  final bool isRoot;

  const _SkeletonChip({
    required this.width,
    this.isRoot = false,
  });

  @override
  State<_SkeletonChip> createState() => _SkeletonChipState();
}

class _SkeletonChipState extends State<_SkeletonChip> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
    _animation = Tween<double>(begin: -1.0, end: 2.0).animate(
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
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final Color baseColor;
    final Color highlightColor;
    final Color borderColor;

    if (widget.isRoot) {
      baseColor = const Color(0xFFf89838).withValues(alpha: isDark ? 0.12 : 0.08);
      highlightColor = const Color(0xFFf89838).withValues(alpha: isDark ? 0.28 : 0.20);
      borderColor = const Color(0xFFf89838).withValues(alpha: 0.35);
    } else {
      baseColor = isDark ? const Color(0xFF222222) : const Color(0xFFE8E8E8);
      highlightColor = isDark ? const Color(0xFF333333) : const Color(0xFFF5F5F5);
      borderColor = isDark ? const Color(0x18FFFFFF) : const Color(0x12000000);
    }

    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Container(
          width: widget.width,
          height: 32,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              stops: [
                (_animation.value - 0.3).clamp(0.0, 1.0),
                _animation.value.clamp(0.0, 1.0),
                (_animation.value + 0.3).clamp(0.0, 1.0),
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

class _ActionChip extends StatefulWidget {
  final String label;
  final VoidCallback? onTap;
  final Future<bool> Function(Offset?)? onTapAt;
  final bool isRoot;
  final bool isQueue;
  final bool hasSubfolders;
  final bool isEnabled;
  final String? tooltip;
  final void Function(Offset?)? onRename;

  const _ActionChip({
    required this.label,
    this.onTap,
    this.onTapAt,
    this.isRoot = false,
    this.isQueue = false,
    this.hasSubfolders = false,
    this.isEnabled = true,
    this.tooltip,
    this.onRename,
  });

  @override
  State<_ActionChip> createState() => _ActionChipState();
}

class _ActionChipState extends State<_ActionChip> {
  bool _isHovered = false;
  bool _showClickedTick = false;
  Timer? _tickTimer;
  Offset? _lastTapGlobalPos;

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }

  void _triggerClickedTick() {
    _tickTimer?.cancel();
    setState(() => _showClickedTick = true);
    _tickTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _showClickedTick = false);
    });
  }

  Future<void> _handleTap() async {
    if (locator.isRegistered<FeedbackService>()) {
      unawaited(locator<FeedbackService>().onTagClick());
    }
    if (widget.onTapAt != null) {
      final box = context.findRenderObject() as RenderBox?;
      final anchor = _lastTapGlobalPos ?? box?.localToGlobal(Offset(0, box.size.height + 6));
      final confirmed = await widget.onTapAt!(anchor);
      if (confirmed && mounted) {
        _triggerClickedTick();
      }
    } else {
      _triggerClickedTick();
      widget.onTap?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isPcOrWeb = kIsWeb || defaultTargetPlatform != TargetPlatform.android;
    final bool isEnabled = widget.isEnabled && (widget.onTap != null || widget.onTapAt != null);

    final Color defaultBg;
    final Color hoverBg;
    final Color defaultBorder;
    final Color hoverBorder;
    final Color contentColor;

    if (widget.isRoot) {
      if (!isEnabled) {
        defaultBg = const Color(0xFFf89838).withValues(alpha: isDark ? 0.06 : 0.04);
        hoverBg = const Color(0xFFf89838).withValues(alpha: isDark ? 0.06 : 0.04);
        defaultBorder = const Color(0xFFf89838).withValues(alpha: 0.25);
        hoverBorder = const Color(0xFFf89838).withValues(alpha: 0.25);
        contentColor = (isDark ? const Color(0xFFf89838) : const Color(0xFFd97818)).withValues(alpha: 0.35);
      } else {
        defaultBg = const Color(0xFFf89838).withValues(alpha: isDark ? 0.22 : 0.16);
        hoverBg = const Color(0xFFf89838).withValues(alpha: isDark ? 0.35 : 0.28);
        defaultBorder = const Color(0xFFf89838);
        hoverBorder = const Color(0xFFf89838);
        contentColor = isDark ? const Color(0xFFf89838) : const Color(0xFFd97818);
      }
    } else {
      if (!isEnabled) {
        defaultBg = isDark ? const Color(0xFF0A0A0B).withValues(alpha: 0.4) : const Color(0xFFF0F0F0).withValues(alpha: 0.4);
        hoverBg = isDark ? const Color(0xFF0A0A0B).withValues(alpha: 0.4) : const Color(0xFFF0F0F0).withValues(alpha: 0.4);
        defaultBorder = isDark ? const Color(0x10FFFFFF) : const Color(0x0C000000);
        hoverBorder = isDark ? const Color(0x10FFFFFF) : const Color(0x0C000000);
        contentColor = (isDark ? Colors.white70 : Colors.black87).withValues(alpha: 0.3);
      } else {
        defaultBg = isDark ? const Color(0xFF1a1a1a).withValues(alpha: 0.75) : const Color(0xFFf3f3f3).withValues(alpha: 0.75);
        hoverBg = isDark ? const Color(0xFF282828).withValues(alpha: 0.85) : const Color(0xFFe5e5e5).withValues(alpha: 0.85);
        defaultBorder = isDark ? const Color(0x22FFFFFF) : const Color(0x18000000);
        hoverBorder = isDark ? const Color(0x44FFFFFF) : const Color(0x33000000);
        contentColor = isDark ? Colors.white70 : Colors.black87;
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
          curve: AppSprings.spatialFastBouncyCurve,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: AppSprings.effectsCurve,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: _isHovered ? hoverBorder : defaultBorder,
          ),
          boxShadow: (_isHovered && isEnabled)
              ? [
                  BoxShadow(
                    color: widget.isRoot
                        ? const Color(0xFFf89838).withValues(alpha: 0.2)
                        : Colors.black.withValues(alpha: 0.08),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: (isEnabled && isPcOrWeb && !widget.isRoot && widget.onRename != null)
              ? (details) => widget.onRename!(details.globalPosition)
              : null,
          child: Material(
            color: _isHovered ? hoverBg : defaultBg,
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
              highlightColor: const Color(0xFFf89838).withValues(alpha: 0.18),
              hoverColor: Colors.transparent,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      widget.isRoot
                          ? SnapSymbols.home_outlined
                          : (widget.isQueue ? SnapSymbols.snooze : SnapSymbols.folder_outlined),
                      size: 14,
                      color: widget.isQueue
                          ? (isEnabled ? kQueueFolderColor : kQueueFolderColor.withValues(alpha: 0.35))
                          : contentColor,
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
                          fontWeight: FontWeight.w700,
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

class _DropdownMenuOptionTile extends StatefulWidget {
  final IconData icon;
  final Color? iconColor;
  final String label;
  final VoidCallback onTap;

  const _DropdownMenuOptionTile({
    required this.icon,
    this.iconColor,
    required this.label,
    required this.onTap,
  });

  @override
  State<_DropdownMenuOptionTile> createState() => _DropdownMenuOptionTileState();
}

class _DropdownMenuOptionTileState extends State<_DropdownMenuOptionTile> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Material(
        color: _isHovered ? sc.menuHover : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(8),
          splashColor: sc.rippleColor,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              children: [
                Icon(
                  widget.icon,
                  size: 19,
                  color: widget.iconColor ?? (isDark ? Colors.white70 : Colors.black87),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.label,
                    style: TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : Colors.black,
                    ),
                  ),
                ),
                Icon(
                  SnapSymbols.chevron_right,
                  size: 18,
                  color: sc.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SkeletonLoader extends StatefulWidget {
  final bool isThumbnail;
  const SkeletonLoader({super.key, this.isThumbnail = false});

  @override
  State<SkeletonLoader> createState() => _SkeletonLoaderState();
}

class _SkeletonLoaderState extends State<SkeletonLoader> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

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
            borderRadius: widget.isThumbnail ? null : BorderRadius.circular(12),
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

class _ErrorPlaceholder extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    return Container(
      color: sc.surfaceMuted,
      child: Center(child: Icon(SnapSymbols.broken_image, color: sc.muted)),
    );
  }
}

/// 1-second tonal skeleton dust-fade shown when moved/deleted tiles settle.
class _DustFadeSkeletonTile extends StatefulWidget {
  final DustFadeKind kind;

  const _DustFadeSkeletonTile({required this.kind});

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
    final sc = context.snapgroveColors;
    final isMove = widget.kind == DustFadeKind.move;
    final colors = isMove
        ? const [Color(0xFFDCFCE7), Color(0xFF4ADE80), Color(0xFF16A34A)]
        : [
            sc.deleteRed.withValues(alpha: 0.25),
            sc.deleteRed.withValues(alpha: 0.65),
            sc.deleteRed,
          ];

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
  const _YellowRestoreGlowOverlay();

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

class _CreateFolderDialog extends StatefulWidget {
  const _CreateFolderDialog();

  @override
  State<_CreateFolderDialog> createState() => _CreateFolderDialogState();
}

class _CreateFolderDialogState extends State<_CreateFolderDialog> {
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
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: AppBlur.getBackgroundColor((isDark ? const Color(0xFF0A0A0B) : Colors.white).withValues(alpha: 0.80)),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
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
                        'Create New Folder',
                        style: AppTypography.heading(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _controller,
                        autofocus: true,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: 'Folder name',
                          hintStyle: AppTypography.body(
                            fontSize: 14,
                            fontWeight: FontWeight.w400,
                            color: sc.muted,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: sc.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: sc.accent),
                          ),
                        ),
                        style: AppTypography.body(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                        ),
                        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
                      ),
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          Expanded(
                            child: TextButton(
                              style: ButtonStyle(
                                shape: WidgetStatePropertyAll(
                                  RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                overlayColor: WidgetStateProperty.resolveWith((states) {
                                  if (states.contains(WidgetState.pressed)) {
                                    return sc.rippleColor.withValues(alpha: 0.18);
                                  }
                                  if (states.contains(WidgetState.hovered) ||
                                      states.contains(WidgetState.focused)) {
                                    return sc.surfaceMuted.withValues(alpha: 0.85);
                                  }
                                  return null;
                                }),
                              ),
                              onPressed: () => Navigator.of(context).pop(),
                              child: Text(
                                'Cancel',
                                style: AppTypography.button(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: sc.muted,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: sc.accent,
                                foregroundColor: sc.accent.computeLuminance() > 0.4
                                    ? Colors.black
                                    : Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ).copyWith(
                                overlayColor: WidgetStateProperty.resolveWith((states) {
                                  if (states.contains(WidgetState.pressed)) {
                                    return Colors.black.withValues(alpha: 0.16);
                                  }
                                  if (states.contains(WidgetState.hovered) ||
                                      states.contains(WidgetState.focused)) {
                                    return Colors.black.withValues(alpha: 0.08);
                                  }
                                  return null;
                                }),
                              ),
                              onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
                              child: Text(
                                'Create',
                                style: AppTypography.button(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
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
        ),
      ),
    );
  }
}
