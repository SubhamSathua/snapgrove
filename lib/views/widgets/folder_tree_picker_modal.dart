import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/queue_utils.dart';
import '../../models/folder_node.dart';
import '../../theme/app_blur.dart';
import '../../theme/app_springs.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_typography.dart';
import '../../theme/snap_symbols.dart';

class FolderTreePickerModal extends StatefulWidget {
  final FolderNode? rootNode;
  final String? currentFolderName;
  final List<String> currentSelectedTags;
  final ValueChanged<String>? onFolderSelected;
  final bool multiSelect;
  final bool showRootOption;
  final String? title;
  final String? confirmLabel;
  final int minSelectionCount;
  final ValueChanged<List<String>>? onMultiSelected;
  final bool scopeToCurrentFolder;
  final bool isPopover;
  final bool isCenteredDialog;

  const FolderTreePickerModal({
    super.key,
    required this.rootNode,
    this.currentFolderName,
    this.currentSelectedTags = const [],
    this.onFolderSelected,
    this.multiSelect = false,
    this.showRootOption = true,
    this.title,
    this.confirmLabel,
    this.minSelectionCount = 1,
    this.onMultiSelected,
    this.scopeToCurrentFolder = false,
    this.isPopover = false,
    this.isCenteredDialog = false,
  });

  static Future<String?> show(
    BuildContext context, {
    required FolderNode? rootNode,
    String? currentFolderName,
    List<String> currentSelectedTags = const [],
    bool scopeToCurrentFolder = false,
    bool showRootOption = true,
    String? title,
    Offset? anchorPosition,
  }) {
    final isDesktopOrWeb =
        kIsWeb || defaultTargetPlatform != TargetPlatform.android;
    if (isDesktopOrWeb && anchorPosition != null) {
      return showGeneralDialog<String>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss',
        barrierColor: Colors.black.withValues(alpha: 0.14),
        transitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (ctx, anim1, anim2) {
          final size = MediaQuery.sizeOf(ctx);
          final popoverWidth = (size.width - 24.0).clamp(0.0, 310.0);
          final maxPopoverHeight = (size.height * 0.65).clamp(200.0, 360.0);
          final left = anchorPosition.dx
              .clamp(12.0, (size.width - popoverWidth - 12.0).clamp(12.0, size.width));
          final fitsBelow = anchorPosition.dy + maxPopoverHeight + 16 <= size.height;
          final top = fitsBelow
              ? anchorPosition.dy.clamp(12.0, size.height - 12.0)
              : (anchorPosition.dy - maxPopoverHeight)
                  .clamp(12.0, (size.height - maxPopoverHeight - 12.0).clamp(12.0, size.height));

          return Stack(
            children: [
              Positioned(
                left: left,
                top: top,
                width: popoverWidth,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxPopoverHeight),
                  child: FolderTreePickerModal(
                    rootNode: rootNode,
                    currentFolderName: currentFolderName,
                    currentSelectedTags: currentSelectedTags,
                    scopeToCurrentFolder: scopeToCurrentFolder,
                    showRootOption: showRootOption,
                    title: title,
                    isPopover: true,
                    onFolderSelected: (relPath) => Navigator.of(ctx).pop(relPath),
                  ),
                ),
              ),
            ],
          );
        },
        transitionBuilder: AppSprings.dialogTransitionBuilder,
      );
    }

    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => FolderTreePickerModal(
        rootNode: rootNode,
        currentFolderName: currentFolderName,
        currentSelectedTags: currentSelectedTags,
        scopeToCurrentFolder: scopeToCurrentFolder,
        showRootOption: showRootOption,
        title: title,
        onFolderSelected: (relPath) => Navigator.of(ctx).pop(relPath),
      ),
    );
  }

  static Future<List<String>?> showMultiSelect(
    BuildContext context, {
    required FolderNode? rootNode,
    String title = 'Merge Folders',
    String confirmLabel = 'Merge',
    int minSelectionCount = 2,
  }) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 600 &&
        (kIsWeb || defaultTargetPlatform != TargetPlatform.android);
    if (isDesktop) {
      return showGeneralDialog<List<String>>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss',
        barrierColor: Colors.black.withValues(alpha: 0.45),
        transitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (ctx, anim1, anim2) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FolderTreePickerModal(
                rootNode: rootNode,
                multiSelect: true,
                showRootOption: false,
                title: title,
                confirmLabel: confirmLabel,
                minSelectionCount: minSelectionCount,
                isCenteredDialog: true,
                onMultiSelected: (relPaths) => Navigator.of(ctx).pop(relPaths),
              ),
            ),
          );
        },
        transitionBuilder: AppSprings.dialogTransitionBuilder,
      );
    }

    return showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => FolderTreePickerModal(
        rootNode: rootNode,
        multiSelect: true,
        showRootOption: false,
        title: title,
        confirmLabel: confirmLabel,
        minSelectionCount: minSelectionCount,
        onMultiSelected: (relPaths) => Navigator.of(ctx).pop(relPaths),
      ),
    );
  }

  /// Removes any path whose ancestor is already in [selectedPaths].
  static List<String> deduplicateSelectedRelPaths(Iterable<String> selectedPaths) {
    final sorted = selectedPaths
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList()
      ..sort((a, b) => a.length.compareTo(b.length));

    final List<String> result = [];
    for (final candidate in sorted) {
      final candLower = candidate.toLowerCase();
      final hasSelectedAncestor = result.any((parent) {
        final pLower = parent.toLowerCase();
        return candLower == pLower || candLower.startsWith('$pLower/');
      });
      if (!hasSelectedAncestor) {
        result.add(candidate);
      }
    }
    return result;
  }

  @override
  State<FolderTreePickerModal> createState() => _FolderTreePickerModalState();
}

class _FolderTreePickerModalState extends State<FolderTreePickerModal> {
  String? _selectedRelPath;
  final Set<String> _selectedRelPaths = {};
  final Set<String> _expandedRelPaths = {};

  bool get _isPc =>
      kIsWeb || Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  @override
  void initState() {
    super.initState();
    if (widget.currentFolderName != null && widget.currentFolderName!.isNotEmpty) {
      _expandedRelPaths.add(widget.currentFolderName!);
    }
  }

  void _collapseAll() {
    setState(() {
      _expandedRelPaths.clear();
    });
  }

  bool _isFolderDisabled(String relPath) {
    if (relPath == 'ROOT' || relPath.isEmpty) {
      return widget.currentSelectedTags.isNotEmpty &&
          widget.currentSelectedTags.every((t) => t == 'ROOT');
    }
    return widget.currentSelectedTags.isNotEmpty &&
        widget.currentSelectedTags.every((t) => t.toLowerCase() == relPath.toLowerCase());
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final showRoot = widget.showRootOption && !_isFolderDisabled('ROOT');

    final content = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: widget.isPopover ? 310 : 460,
        maxHeight: widget.isPopover
            ? 360
            : MediaQuery.of(context).size.height * 0.72,
      ),
      child: Material(
        color: Colors.transparent,
        child: AppBlur(
          borderRadius: BorderRadius.circular(widget.isPopover ? 14 : 18),
          solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
          blurOpacity: 0.88,
          sigmaX: 20,
          sigmaY: 20,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.isPopover ? 14 : 18),
            border: Border.all(
              color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 30,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header with Collapse All + Cancel (Close)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
                      child: Row(
                        children: [
                          Icon(
                            SnapSymbols.drive_file_move_outlined,
                            color: sc.accent,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.title ?? 'Move To',
                                  style: AppTypography.heading(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (widget.multiSelect && widget.minSelectionCount > 1) ...[
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      Icon(
                                        SnapSymbols.info_outline_rounded,
                                        size: 13,
                                        color: sc.muted,
                                      ),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: Text(
                                          'Select at least ${widget.minSelectionCount} folders to merge',
                                          style: AppTypography.body(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w400,
                                            color: sc.muted,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Tooltip(
                            message: 'Collapse all',
                            child: IconButton(
                              icon: Icon(
                                SnapSymbols.collapse_all,
                                size: 20,
                                color: _expandedRelPaths.isEmpty
                                    ? sc.muted.withValues(alpha: 0.35)
                                    : (isDark ? Colors.white70 : Colors.black87),
                              ),
                              onPressed: _expandedRelPaths.isEmpty ? null : _collapseAll,
                            ),
                          ),
                          Tooltip(
                            message: 'Cancel',
                            child: IconButton(
                              icon: Icon(
                                SnapSymbols.close,
                                size: 20,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ),
                        ],
                      ),
                    ),

                    Divider(
                      height: 1,
                      color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                    ),

                    // Tree View
                    Flexible(
                      child: widget.rootNode == null || widget.rootNode!.children.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  'No folders created yet',
                                  style: AppTypography.body(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w400,
                                    color: sc.muted,
                                  ),
                                ),
                              ),
                            )
                          : ListView(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              shrinkWrap: true,
                              children: () {
                                final scopedNode = (widget.scopeToCurrentFolder &&
                                        widget.currentFolderName != null)
                                    ? widget.rootNode?.findByRelPath(widget.currentFolderName!)
                                    : null;
                                if (scopedNode != null) {
                                  return _buildChildrenList([scopedNode], 0, sc, isDark);
                                }
                                return <Widget>[
                                  if (showRoot)
                                    _buildTreeNode(
                                      name: 'ROOT',
                                      relPath: 'ROOT',
                                      depth: 0,
                                      isRoot: true,
                                      hasChildren: false,
                                      isExpanded: false,
                                      sc: sc,
                                      isDark: isDark,
                                    ),
                                  ..._buildChildrenList(widget.rootNode!.children, 0, sc, isDark),
                                ];
                              }(),
                            ),
                    ),

                    Divider(
                      height: 1,
                      color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                    ),

                    // Bottom Actions: Cancel & Move/Merge
                    Builder(
                      builder: (_) {
                        final dedupedMulti = widget.multiSelect
                            ? FolderTreePickerModal.deduplicateSelectedRelPaths(
                                _selectedRelPaths,
                              )
                            : const <String>[];
                        final canConfirmMulti =
                            dedupedMulti.length >= widget.minSelectionCount;
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                style: TextButton.styleFrom(
                                  foregroundColor: sc.muted,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 10),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: Text(
                                  'Cancel',
                                  style: AppTypography.button(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonal(
                                style: FilledButton.styleFrom(
                                  backgroundColor:
                                      sc.accent.withValues(alpha: 0.18),
                                  foregroundColor: sc.accent,
                                  disabledBackgroundColor:
                                      sc.muted.withValues(alpha: 0.10),
                                  disabledForegroundColor:
                                      sc.muted.withValues(alpha: 0.4),
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 20, vertical: 10),
                                ),
                                onPressed: widget.multiSelect
                                    ? (canConfirmMulti
                                        ? () => widget.onMultiSelected
                                            ?.call(dedupedMulti)
                                        : null)
                                    : (_selectedRelPath != null
                                        ? () => widget.onFolderSelected
                                            ?.call(_selectedRelPath!)
                                        : null),
                                child: Text(
                                  widget.multiSelect
                                      ? '${widget.confirmLabel ?? 'Merge'}${dedupedMulti.isNotEmpty ? ' (${dedupedMulti.length})' : ''}'
                                      : (widget.confirmLabel ?? 'Move'),
                                  style: AppTypography.button(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
    );
    if (widget.isPopover || widget.isCenteredDialog) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).pop(),
      child: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: content,
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildChildrenList(
    List<FolderNode> nodes,
    int depth,
    SnapgroveColors sc,
    bool isDark,
  ) {
    final List<Widget> list = [];
    for (final node in nodes) {
      final isExpanded = _expandedRelPaths.contains(node.relPath);
      list.add(
        _buildTreeNode(
          name: node.name,
          relPath: node.relPath,
          depth: depth,
          isRoot: false,
          hasChildren: node.hasChildren,
          isExpanded: isExpanded,
          sc: sc,
          isDark: isDark,
          childCount: node.children.length,
          imageCount: node.totalImageCount,
        ),
      );
      if (node.hasChildren && isExpanded) {
        list.addAll(_buildChildrenList(node.children, depth + 1, sc, isDark));
      }
    }
    return list;
  }

  Widget _buildTreeNode({
    required String name,
    required String relPath,
    required int depth,
    required bool isRoot,
    required bool hasChildren,
    required bool isExpanded,
    required SnapgroveColors sc,
    required bool isDark,
    int childCount = 0,
    int imageCount = 0,
  }) {
    final isQueue = !isRoot && depth == 0 && isQueueFolderName(name);
    final displayName = isQueue ? kQueueDisplayName : name;
    final isSelected = widget.multiSelect
        ? _selectedRelPaths.contains(relPath)
        : _selectedRelPath == relPath;
    final isDisabled =
        _isFolderDisabled(relPath) || (widget.multiSelect && isQueue);

    const rootAccentColor = Color(0xFFF59E0B);
    const rootSelectedForeground = Color(0xFF111111);
    final bool isSingleSelected = isSelected && !widget.multiSelect;
    final Color selectedBgColor = widget.multiSelect
        ? sc.accent.withValues(alpha: 0.14)
        : (isRoot
            ? rootAccentColor
            : (isQueue ? kQueueFolderColor : sc.accent));
    final Color contentColor = isSingleSelected
        ? (isRoot
            ? rootSelectedForeground
            : (isQueue ? const Color(0xFF0A0A0B) : Colors.white))
        : (isDisabled
            ? sc.muted.withValues(alpha: 0.4)
            : (isRoot
                ? rootAccentColor
                : (isQueue
                    ? kQueueFolderColor
                    : (isDark ? Colors.white : Colors.black87))));
    final Color folderIconColor = isQueue
        ? (isSingleSelected
            ? const Color(0xFF0A0A0B)
            : (isDisabled
                ? kQueueFolderColor.withValues(alpha: 0.4)
                : kQueueFolderColor))
        : contentColor;

    void toggleMultiCheck() {
      if (isDisabled) return;
      setState(() {
        if (_selectedRelPaths.contains(relPath)) {
          _selectedRelPaths.remove(relPath);
        } else {
          _selectedRelPaths.add(relPath);
        }
      });
    }

    Widget row = InkWell(
      onTap: () {
        if (widget.multiSelect) {
          toggleMultiCheck();
          return;
        }
        setState(() {
          if (!isDisabled) {
            _selectedRelPath = relPath;
          }
          // Clicking a folder with subfolders expands it, and clicking again does NOT collapse it
          if (hasChildren) {
            _expandedRelPaths.add(relPath);
          }
        });
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 1),
        padding: EdgeInsets.fromLTRB(2 + (depth.clamp(0, 6) * 18.0), 2, 12, 2),
        decoration: BoxDecoration(
          color: isSelected ? selectedBgColor : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            // Rotating > chevron (toggles expand/collapse)
            if (hasChildren)
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    setState(() {
                      if (isExpanded) {
                        _expandedRelPaths.remove(relPath);
                      } else {
                        _expandedRelPaths.add(relPath);
                      }
                    });
                  },
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(
                      child: AnimatedRotation(
                        turns: isExpanded ? 0.25 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        curve: AppSprings.spatialFastCurve,
                        child: Icon(
                          SnapSymbols.chevron_right,
                          size: 18,
                          color: isSingleSelected
                              ? (isRoot ? rootSelectedForeground : Colors.white)
                              : sc.muted,
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else
              const SizedBox(width: 40, height: 40),

            if (widget.multiSelect) ...[
              SizedBox(
                width: 22,
                height: 22,
                child: Checkbox(
                  value: isSelected,
                  onChanged: isDisabled ? null : (_) => toggleMultiCheck(),
                  activeColor: sc.accent,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],

            Icon(
              isRoot
                  ? SnapSymbols.home_outlined
                  : (isQueue
                      ? SnapSymbols.snooze
                      : (hasChildren ? SnapSymbols.folder : SnapSymbols.folder_outlined)),
              size: 18,
              color: folderIconColor,
            ),
            const SizedBox(width: 10),

            Expanded(
              child: Text(
                displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.body(
                  fontSize: 13.5,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                  color: contentColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (_isPc && !isRoot) {
      row = Tooltip(
        message: '$imageCount file${imageCount == 1 ? '' : 's'}, $childCount folder${childCount == 1 ? '' : 's'}',
        waitDuration: const Duration(milliseconds: 350),
        child: row,
      );
    }

    return row;
  }
}
