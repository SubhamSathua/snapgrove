import 'package:flutter/material.dart';
import '../../models/folder_node.dart';
import '../../services/notification_service.dart';
import '../../core/locator.dart';
import '../../theme/app_blur.dart';
import '../../theme/app_theme.dart';
import '../../theme/snap_symbols.dart';

/// Live-updating popup menu listing subfolders of a long-held tag chip.
/// Shows a toast if the tag has no subfolders.
class TagSubfoldersMenu {
  static Future<void> show(
    BuildContext context, {
    required String folder,
    Offset? position,
    required FolderNode? Function() getRootNode,
    Listenable? listenable,
    required void Function(String targetRelPath) onMoveToFolder,
    bool Function(String relPath)? isFolderEnabled,
  }) async {
    final initialRoot = getRootNode();
    final initialNode = initialRoot?.findByRelPath(folder);

    if (initialNode == null || !initialNode.hasChildren) {
      locator<NotificationService>().showSnackBar('No subfolders in "$folder"');
      return;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenSize = MediaQuery.of(context).size;
    final pos = position ?? Offset(screenSize.width / 2 - 110, screenSize.height * 0.25);

    const double menuWidth = 220.0;
    const double maxMenuHeight = 280.0;

    final left = pos.dx + menuWidth > screenSize.width - 12
        ? (screenSize.width - menuWidth - 12).clamp(12.0, double.infinity)
        : pos.dx.clamp(12.0, double.infinity);
    final top = pos.dy + maxMenuHeight > screenSize.height - 24
        ? (screenSize.height - maxMenuHeight - 24).clamp(12.0, double.infinity)
        : pos.dy.clamp(12.0, double.infinity);

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Subfolder Menu',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 150),
      transitionBuilder: (ctx, anim1, anim2, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: anim1, curve: Curves.easeOut),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.95, end: 1.0).animate(
              CurvedAnimation(parent: anim1, curve: Curves.easeOutCubic),
            ),
            child: child,
          ),
        );
      },
      pageBuilder: (ctx, anim1, anim2) {
        Widget buildMenuContent() {
          final currentRoot = getRootNode();
          final currentNode = currentRoot?.findByRelPath(folder);
          final sc = ctx.snapgroveColors;

          final flatChildren = <_FlattenedSubfolder>[];
          if (currentNode != null) {
            void flatten(List<FolderNode> nodes, int depth) {
              for (final child in nodes) {
                flatChildren.add(_FlattenedSubfolder(node: child, depth: depth));
                if (child.hasChildren) {
                  flatten(child.children, depth + 1);
                }
              }
            }

            flatten(currentNode.children, 0);
          }

          return ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: maxMenuHeight),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                  child: Text(
                    '$folder subfolders',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: sc.muted,
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                ),
                if (flatChildren.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'No subfolders',
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 12,
                        color: sc.muted,
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      shrinkWrap: true,
                      itemCount: flatChildren.length,
                      itemBuilder: (context, index) {
                        final entry = flatChildren[index];
                        final enabled = isFolderEnabled?.call(entry.node.relPath) ?? true;
                        return InkWell(
                          onTap: enabled
                              ? () {
                                  Navigator.of(ctx).pop();
                                  onMoveToFolder(entry.node.relPath);
                                }
                              : null,
                          hoverColor: sc.menuHover,
                          splashColor: sc.rippleColor,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              12.0 + (entry.depth * 14.0),
                              8,
                              12,
                              8,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  SnapSymbols.folder_outlined,
                                  size: 16,
                                  color: enabled
                                      ? (isDark ? Colors.white70 : Colors.black87)
                                      : sc.muted.withValues(alpha: 0.4),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    entry.node.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: 'JetBrains Mono',
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: enabled
                                          ? (isDark ? Colors.white : Colors.black)
                                          : sc.muted.withValues(alpha: 0.4),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        }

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
                width: menuWidth,
                borderRadius: BorderRadius.circular(12),
                solidColor: isDark ? const Color(0xFF1E1E1E) : Colors.white,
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
                child: listenable != null
                    ? ListenableBuilder(
                        listenable: listenable,
                        builder: (_, _) => buildMenuContent(),
                      )
                    : buildMenuContent(),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FlattenedSubfolder {
  final FolderNode node;
  final int depth;

  const _FlattenedSubfolder({required this.node, required this.depth});
}
