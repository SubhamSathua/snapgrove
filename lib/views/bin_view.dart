import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_log.dart';
import '../core/locator.dart';
import '../services/bin_service.dart';
import '../theme/app_blur.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../theme/snap_symbols.dart';
import '../viewmodels/app_view_model.dart';
import '../viewmodels/bin_view_model.dart';
import 'bin_preview_view.dart';
import 'widgets/delete_confirmation_sheet.dart';
import 'widgets/esc_back_scope.dart';

class BinView extends StatefulWidget {
  final String? targetDirectory;

  const BinView({
    super.key,
    this.targetDirectory,
  });

  @override
  State<BinView> createState() => _BinViewState();
}

class _BinViewState extends State<BinView> {
  late BinViewModel _viewModel;
  final ScrollController _gridScrollController = ScrollController();
  bool _isExplicitSelectionMode = false;

  bool get _inSelectionMode =>
      _isExplicitSelectionMode || _viewModel.isSelectionMode;

  @override
  void initState() {
    super.initState();
    _viewModel = locator<BinViewModel>();
    _viewModel.loadBin();
  }

  @override
  void dispose() {
    _gridScrollController.dispose();
    super.dispose();
  }

  void _exitSelectionMode() {
    setState(() => _isExplicitSelectionMode = false);
    _viewModel.clearSelection();
  }

  Future<void> _openWindowsRecycleBin() async {
    try {
      await Process.run('explorer.exe', ['shell:RecycleBinFolder']);
    } catch (e, st) {
      AppLog.user(
        LogTag.bin,
        'Failed to open Windows Recycle Bin',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
    }
  }

  Future<void> _confirmEmptyFullBin() async {
    final count = _viewModel.allFiles.length;
    final result = await DeleteConfirmationSheet.show(
      context,
      eyebrow: 'PERMANENT ACTION',
      title: 'Empty Recycle Bin?',
      message:
          'All $count items in the bin will be permanently deleted. This cannot be undone.',
      binLabel: 'Empty',
      primaryLabel: 'Empty ($count)',
      primaryValue: 'permanent',
      primaryDestructive: true,
      showSecondary: false,
    );

    if (result == 'permanent') {
      await _viewModel.emptyFullBin();
      if (mounted) {
        setState(() => _isExplicitSelectionMode = false);
      }
    }
  }

  Future<void> _confirmDeleteSelected() async {
    final count = _viewModel.selectedCount;
    final result = await DeleteConfirmationSheet.show(
      context,
      eyebrow: 'PERMANENT ACTION',
      title: 'Delete $count ${count == 1 ? 'screenshot' : 'screenshots'}?',
      message:
          'These items will be permanently removed from your device and cannot be recovered.',
      binLabel: 'Delete',
      primaryLabel: 'Delete ($count)',
      primaryValue: 'permanent',
      primaryDestructive: true,
      showSecondary: false,
    );

    if (result == 'permanent') {
      await _viewModel.deleteSelectedFiles();
      if (mounted) {
        setState(() => _isExplicitSelectionMode = false);
      }
    }
  }

  Future<void> _restoreSelected() async {
    String? target = widget.targetDirectory;
    if (target == null || target.isEmpty) {
      if (locator.isRegistered<AppViewModel>()) {
        final appVm = locator<AppViewModel>();
        target = appVm.screenshotDir ?? appVm.permanentScreenshotDir;
      }
    }
    await _viewModel.restoreSelectedFiles(targetDirectory: target);
    if (mounted) {
      setState(() => _isExplicitSelectionMode = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListenableBuilder(
      listenable: _viewModel,
      builder: (context, _) {
        final inSelectMode = _inSelectionMode;

        return EscBackScope(
          onBack: _viewModel.isRestoring
              ? null
              : () {
                  if (inSelectMode) {
                    _exitSelectionMode();
                  } else {
                    Navigator.of(context).pop();
                  }
                },
          child: PopScope(
            canPop: !_viewModel.isRestoring && !inSelectMode,
            onPopInvokedWithResult: (didPop, result) {
              if (didPop) return;
              if (_viewModel.isRestoring) return;
              if (inSelectMode) {
                _exitSelectionMode();
              }
            },
            child: Scaffold(
              backgroundColor:
                  isDark ? Colors.black : Theme.of(context).scaffoldBackgroundColor,
              body: Focus(
                autofocus: true,
                onKeyEvent: (FocusNode node, KeyEvent event) {
                  if (event is KeyDownEvent) {
                    final isMetaOrCtrl = HardwareKeyboard.instance.isControlPressed ||
                        HardwareKeyboard.instance.isMetaPressed;
                    if (isMetaOrCtrl && event.logicalKey == LogicalKeyboardKey.keyA) {
                      if (!_viewModel.isRestoring && _viewModel.files.isNotEmpty) {
                        if (_viewModel.isAllSelected) {
                          _viewModel.clearSelection();
                        } else {
                          _viewModel.selectAll();
                        }
                        return KeyEventResult.handled;
                      }
                    } else if (event.logicalKey == LogicalKeyboardKey.delete ||
                        event.logicalKey == LogicalKeyboardKey.backspace) {
                      if (!_viewModel.isRestoring && _viewModel.selectedCount > 0) {
                        _confirmDeleteSelected();
                        return KeyEventResult.handled;
                      }
                    }
                  }
                  return KeyEventResult.ignored;
                },
                child: Column(
                children: [
                  _buildTopAppBar(sc, isDark, inSelectMode),
                  Expanded(
                    child: Stack(
                      children: [
                        if (_viewModel.isLoading && !_viewModel.isRestoring)
                          Center(
                            child: CircularProgressIndicator(
                              color: sc.accent,
                              strokeWidth: 2,
                            ),
                          )
                        else
                          IgnorePointer(
                            ignoring: _viewModel.isRestoring,
                            child: _buildBody(sc, isDark),
                          ),
                        if (_viewModel.selectedCount > 0 && !_viewModel.isRestoring)
                          _buildFloatingActionDock(sc, isDark),
                        if (_viewModel.isRestoring)
                          _buildRestoringProgressCard(sc, isDark),
                      ],
                    ),
                  ),
                ],
              ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopAppBar(
    SnapgroveColors sc,
    bool isDark,
    bool inSelectMode,
  ) {
    final isWindows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final hasFiles = _viewModel.files.isNotEmpty;
    final btnBg = isDark ? const Color(0xFF141418) : sc.surfaceMuted;
    final btnHover = isDark ? const Color(0xFF1E1E24) : sc.border;
    final iconColor = isDark ? const Color(0xFFD4D4D8) : Colors.black87;
    final titleColor = isDark ? Colors.white : Colors.black;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? Colors.black : Colors.white,
        border: Border(
          bottom: BorderSide(color: sc.hairline, width: 1),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: inSelectMode
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          _CircleIconButton(
                            icon: SnapSymbols.close,
                            iconSize: 16,
                            bgColor: btnBg,
                            hoverColor: btnHover,
                            iconColor: iconColor,
                            tooltip: 'Exit selection',
                            onTap: _viewModel.isRestoring
                                ? null
                                : _exitSelectionMode,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '${_viewModel.selectedCount} Selected',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.heading(
                                fontSize: 21,
                                fontWeight: FontWeight.w600,
                                color: titleColor,
                                height: 1.0,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _viewModel.isRestoring
                          ? null
                          : () {
                              if (_viewModel.isAllSelected) {
                                _viewModel.clearSelection();
                              } else {
                                _viewModel.selectAll();
                              }
                            },
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        _viewModel.isAllSelected ? 'Deselect All' : 'Select All',
                        style: AppTypography.mono(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: _viewModel.isRestoring ? sc.muted : sc.accent,
                        ),
                      ),
                    ),
                  ],
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          _CircleIconButton(
                            icon: SnapSymbols.arrow_back_ios_new,
                            iconSize: 16,
                            bgColor: btnBg,
                            hoverColor: btnHover,
                            iconColor: iconColor,
                            tooltip: 'Back',
                            onTap: _viewModel.isRestoring
                                ? null
                                : () => Navigator.of(context).pop(),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Recycle Bin',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.heading(
                                fontSize: 21,
                                fontWeight: FontWeight.w600,
                                color: titleColor,
                                height: 1.0,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isWindows) ...[
                          _RoundedIconButton(
                            icon: SnapSymbols.open_in_new,
                            iconSize: 15,
                            bgColor: btnBg,
                            hoverColor: btnHover,
                            iconColor: iconColor,
                            tooltip: 'Open Windows Recycle Bin',
                            onTap: _openWindowsRecycleBin,
                          ),
                          if (hasFiles) const SizedBox(width: 6),
                        ],
                        if (hasFiles) ...[
                          _RoundedIconButton(
                            icon: SnapSymbols.checklist,
                            iconSize: 16,
                            bgColor: btnBg,
                            hoverColor: btnHover,
                            iconColor: iconColor,
                            tooltip: 'Start selecting',
                            onTap: _viewModel.isRestoring
                                ? null
                                : () => setState(
                                      () => _isExplicitSelectionMode = true,
                                    ),
                          ),
                          const SizedBox(width: 6),
                          TextButton(
                            onPressed: _viewModel.isRestoring
                                ? null
                                : _confirmEmptyFullBin,
                            style: ButtonStyle(
                              padding: const WidgetStatePropertyAll(
                                EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                              ),
                              minimumSize: const WidgetStatePropertyAll(Size.zero),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: WidgetStatePropertyAll(
                                RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              overlayColor: WidgetStatePropertyAll(
                                sc.deleteRed.withValues(alpha: 0.08),
                              ),
                              foregroundColor: WidgetStateProperty.resolveWith(
                                (states) {
                                  if (states.contains(WidgetState.disabled)) {
                                    return sc.deleteRed.withValues(alpha: 0.45);
                                  }
                                  return sc.deleteRed;
                                },
                              ),
                            ),
                            child: Text(
                              'Empty',
                              style: AppTypography.mono(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildBody(SnapgroveColors sc, bool isDark) {
    final isWindows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    if (_viewModel.allFiles.isEmpty) {
      if (isWindows) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: sc.surfaceMuted,
                    shape: BoxShape.circle,
                    border: Border.all(color: sc.border),
                  ),
                  child: Center(
                    child: Icon(
                      SnapSymbols.delete_outline,
                      size: 40,
                      color: sc.accent,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Windows Recycle Bin',
                  style: AppTypography.heading(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'On Windows, deleted screenshots are securely sent\nto your Windows Recycle Bin.',
                  textAlign: TextAlign.center,
                  style: AppTypography.body(
                    fontSize: 12.5,
                    color: sc.muted,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 22),
                OutlinedButton.icon(
                  onPressed: _openWindowsRecycleBin,
                  icon: const Icon(SnapSymbols.open_in_new, size: 16),
                  label: Text(
                    'Open Windows Recycle Bin',
                    style: AppTypography.mono(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: sc.accent,
                    side: BorderSide(color: sc.accent.withValues(alpha: 0.5)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }

      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF121216) : sc.surfaceMuted,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Center(
                  child: Icon(
                    SnapSymbols.check,
                    size: 26,
                    color: sc.accent,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Bin is spotless.',
                style: AppTypography.heading(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Deleted screenshots stay here for 30 days before being permanently erased.',
                textAlign: TextAlign.center,
                style: AppTypography.body(
                  fontSize: 12.5,
                  color: isDark ? const Color(0xFF71717A) : sc.muted,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final files = _viewModel.files;

    return Column(
      children: [
        if (files.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF050506) : sc.surfaceSubtle,
              border: Border(
                bottom: BorderSide(color: sc.hairline, width: 1),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.access_time_rounded,
                      size: 13,
                      color: isDark ? const Color(0xFF5A5A62) : sc.dim,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Auto-deleted after 30 days',
                      style: AppTypography.body(
                        fontSize: 11.5,
                        color: isDark ? const Color(0xFF71717A) : sc.muted,
                      ),
                    ),
                  ],
                ),
                Text(
                  '${files.length} ${files.length == 1 ? 'item' : 'items'}',
                  style: AppTypography.mono(
                    fontSize: 10,
                    color: isDark ? const Color(0xFF5A5A62) : sc.dim,
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: _buildFilesGrid(sc, isDark),
        ),
      ],
    );
  }

  Widget _buildFilesGrid(SnapgroveColors sc, bool isDark) {
    final files = _viewModel.files;

    if (files.isEmpty) {
      return Center(
        child: Text(
          'No items in this category',
          style: AppTypography.mono(
            fontSize: 14,
            color: sc.muted,
          ),
        ),
      );
    }

    final width = MediaQuery.sizeOf(context).width;
    final crossAxisCount = width > 900 ? 5 : (width > 600 ? 4 : 3);
    final isDesktop = kIsWeb ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux;

    final grid = GridView.builder(
      controller: _gridScrollController,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 112),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
        childAspectRatio: 9 / 15,
      ),
      itemCount: files.length,
      itemBuilder: (context, index) {
        final file = files[index];
        final isSelected = _viewModel.selectedFilePaths.contains(file.path);

        return _BinThumbnailTile(
          key: ValueKey<String>(file.path),
          file: file,
          isSelected: isSelected,
          onTap: () {
            if (_inSelectionMode) {
              _viewModel.toggleSelection(file.path);
            } else {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => BinPreviewView(
                    viewModel: _viewModel,
                    initialIndex: index,
                    targetDirectory: widget.targetDirectory,
                  ),
                ),
              );
            }
          },
          onCheckboxTap: () {
            _viewModel.toggleSelection(file.path);
          },
          onLongPress: () {
            _viewModel.toggleSelection(file.path);
          },
        );
      },
    );

    if (isDesktop) {
      return Scrollbar(
        controller: _gridScrollController,
        thumbVisibility: true,
        child: grid,
      );
    }
    return grid;
  }

  Widget _buildFloatingActionDock(SnapgroveColors sc, bool isDark) {
    final count = _viewModel.selectedCount;
    final dockBg = isDark ? const Color(0xFF0E0E11) : Colors.white;
    final dockBorder = isDark ? const Color(0xFF26262C) : sc.border;

    return Positioned(
      left: 12,
      right: 12,
      bottom: 12 + MediaQuery.paddingOf(context).bottom,
      child: AppBlur(
        solidColor: dockBg,
        blurOpacity: 0.94,
        sigmaX: 14,
        sigmaY: 14,
        borderRadius: BorderRadius.circular(16),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: dockBorder),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.75 : 0.16),
              blurRadius: 32,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Row(
          children: [
            Expanded(
              flex: 10,
              child: TextButton.icon(
                onPressed: _viewModel.isRestoring ? null : _confirmDeleteSelected,
                style: ButtonStyle(
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(vertical: 11, horizontal: 12),
                  ),
                  shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  overlayColor: WidgetStatePropertyAll(
                    sc.deleteRed.withValues(alpha: 0.08),
                  ),
                  foregroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.disabled)) {
                      return sc.deleteRed.withValues(alpha: 0.45);
                    }
                    return sc.deleteRed;
                  }),
                ),
                icon: const Icon(SnapSymbols.delete_outline, size: 15),
                label: Text(
                  'Delete ($count)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.mono(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              flex: 14,
              child: ElevatedButton.icon(
                onPressed: _viewModel.isRestoring ? null : _restoreSelected,
                style: ElevatedButton.styleFrom(
                  backgroundColor: sc.accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    vertical: 11,
                    horizontal: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(SnapSymbols.restore_rounded, size: 15),
                label: Text(
                  'Restore ($count)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.mono(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRestoringProgressCard(SnapgroveColors sc, bool isDark) {
    final current = _viewModel.restoreCurrent;
    final total = _viewModel.restoreTotal;
    final progress = total > 0 ? (current / total).clamp(0.0, 1.0) : null;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Positioned(
      bottom: 16 + bottomInset,
      left: 16,
      right: 16,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 380),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: (isDark ? const Color(0xFF0A0A0B) : Colors.white)
                  .withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: sc.accent.withValues(alpha: 0.5),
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
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        total > 0
                            ? 'Restoring $current of $total files...'
                            : 'Restoring files...',
                        style: AppTypography.mono(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (total > 0)
                      Text(
                        '${((progress ?? 0) * 100).toInt()}%',
                        style: AppTypography.mono(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: sc.accent,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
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
}

class _CircleIconButton extends StatelessWidget {
  final IconData icon;
  final double iconSize;
  final Color bgColor;
  final Color hoverColor;
  final Color iconColor;
  final String tooltip;
  final VoidCallback? onTap;

  const _CircleIconButton({
    required this.icon,
    required this.iconSize,
    required this.bgColor,
    required this.hoverColor,
    required this.iconColor,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: bgColor,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: hoverColor,
          child: SizedBox(
            width: 32,
            height: 32,
            child: Center(
              child: Icon(icon, size: iconSize, color: iconColor),
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundedIconButton extends StatelessWidget {
  final IconData icon;
  final double iconSize;
  final Color bgColor;
  final Color hoverColor;
  final Color iconColor;
  final String tooltip;
  final VoidCallback? onTap;

  const _RoundedIconButton({
    required this.icon,
    required this.iconSize,
    required this.bgColor,
    required this.hoverColor,
    required this.iconColor,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: hoverColor,
          child: SizedBox(
            width: 32,
            height: 32,
            child: Center(
              child: Icon(icon, size: iconSize, color: iconColor),
            ),
          ),
        ),
      ),
    );
  }
}

class _BinThumbnailTile extends StatefulWidget {
  final BinFileInfo file;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onCheckboxTap;
  final VoidCallback onLongPress;

  const _BinThumbnailTile({
    super.key,
    required this.file,
    required this.isSelected,
    required this.onTap,
    required this.onCheckboxTap,
    required this.onLongPress,
  });

  @override
  State<_BinThumbnailTile> createState() => _BinThumbnailTileState();
}

class _BinThumbnailTileState extends State<_BinThumbnailTile> {
  Uint8List? _decryptedBytes;
  bool _isLoading = true;
  bool _isHovered = false;

  @override
  void initState() {
    super.initState();
    _loadBytes();
  }

  @override
  void didUpdateWidget(covariant _BinThumbnailTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path) {
      _decryptedBytes = null;
      _isLoading = true;
      _loadBytes();
    }
  }

  Future<void> _loadBytes() async {
    final requestedPath = widget.file.path;
    try {
      final bytes = await locator<BinService>().readDecryptedFile(requestedPath);
      if (!mounted || widget.file.path != requestedPath) return;
      setState(() {
        _decryptedBytes = bytes;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted || widget.file.path != requestedPath) return;
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final days = widget.file.daysRemaining;
    final expiringSoon = days <= 7;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0D0D10) : sc.surfaceMuted,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: widget.isSelected
                  ? sc.accent
                  : (_isHovered ? sc.accent.withValues(alpha: 0.6) : sc.border),
              width: widget.isSelected ? 2 : 1,
            ),
          ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.isSelected ? 10 : 11),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Thumbnail image with animated scale & opacity when selected
              AnimatedScale(
                scale: widget.isSelected ? 0.96 : 1.0,
                duration: const Duration(milliseconds: 150),
                child: AnimatedOpacity(
                  opacity: widget.isSelected ? 0.90 : 1.0,
                  duration: const Duration(milliseconds: 150),
                  child: _isLoading
                      ? Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: sc.accent,
                          ),
                        )
                      : (_decryptedBytes != null
                          ? Image.memory(
                              _decryptedBytes!,
                              fit: BoxFit.cover,
                              cacheWidth: 300,
                              errorBuilder: (context, error, stackTrace) =>
                                  Center(
                                child: Icon(
                                  SnapSymbols.broken_image_outlined,
                                  color: sc.muted,
                                  size: 28,
                                ),
                              ),
                            )
                          : Center(
                              child: Icon(
                                SnapSymbols.broken_image_outlined,
                                color: sc.muted,
                                size: 28,
                              ),
                            )),
                ),
              ),

              // Bottom Gradient Scrim with Days & Folder Badge
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(6, 24, 6, 6),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.90),
                          Colors.black.withValues(alpha: 0.55),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.70),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '${days}d',
                            style: AppTypography.mono(
                              fontSize: 9,
                              fontWeight: FontWeight.w500,
                              color: expiringSoon
                                  ? const Color(0xFFFBBF24)
                                  : const Color(0xFFD4D4D8),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            widget.file.folderName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.mono(
                              fontSize: 9,
                              color: const Color(0xFFA1A1AA),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Top-Left 24x24 Circular Selection Checkbox
              Positioned(
                top: 6,
                left: 6,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onCheckboxTap,
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: widget.isSelected
                          ? sc.accent
                          : Colors.black.withValues(alpha: 0.55),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: widget.isSelected
                            ? Colors.transparent
                            : Colors.white.withValues(alpha: 0.40),
                        width: 1,
                      ),
                    ),
                    child: widget.isSelected
                        ? const Center(
                            child: Icon(
                              SnapSymbols.check,
                              size: 12,
                              color: Colors.white,
                            ),
                          )
                        : null,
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
