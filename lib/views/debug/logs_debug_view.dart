import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_log.dart';
import '../../core/locator.dart';
import '../../services/log_export_service.dart';
import '../../services/notification_service.dart';
import '../../theme/app_blur.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_typography.dart';
import '../../theme/snap_symbols.dart';
import '../widgets/delete_confirmation_sheet.dart';
import '../widgets/esc_back_scope.dart';

/// Logs viewer for live [AppLog] entries with filtering, search, and export.
///
/// In debug builds the full log is always available via Debug Tools. When
/// [userRelevantOnly] is true (used by the Feedback logs screen), only entries
/// marked [LogEntry.userRelevant] are shown — in debug this is a filtered view
/// of the full log, while in release every stored entry is already minimal.
class LogsDebugView extends StatefulWidget {
  final bool userRelevantOnly;

  const LogsDebugView({
    super.key,
    this.userRelevantOnly = false,
  });

  @override
  State<LogsDebugView> createState() => _LogsDebugViewState();
}

class _LogsDebugViewState extends State<LogsDebugView> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final Set<int> _expandedIds = <int>{};

  LogLevel? _minLevel;
  LogTag? _selectedTag;
  String _query = '';
  bool _autoScroll = true;
  int _lastSeenVersion = -1;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    final next = _searchController.text;
    if (next != _query) {
      setState(() => _query = next);
    }
  }

  List<LogEntry> _filterEntries(List<LogEntry> all) {
    final q = _query.trim().toLowerCase();
    return all.where((entry) {
      if (widget.userRelevantOnly && !entry.userRelevant) {
        return false;
      }
      if (_minLevel != null && entry.level.index < _minLevel!.index) {
        return false;
      }
      if (_selectedTag != null && entry.tag != _selectedTag) {
        return false;
      }
      if (q.isNotEmpty) {
        final inMsg = entry.message.toLowerCase().contains(q);
        final inErr = entry.error?.toLowerCase().contains(q) ?? false;
        final inStack = entry.stackTrace?.toLowerCase().contains(q) ?? false;
        final inTag = entry.tag.label.toLowerCase().contains(q);
        final inLevel = entry.level.label.toLowerCase().contains(q);
        if (!inMsg && !inErr && !inStack && !inTag && !inLevel) return false;
      }
      return true;
    }).toList(growable: false);
  }

  Map<LogTag, int> _computeTagCounts(List<LogEntry> all) {
    final counts = <LogTag, int>{
      for (final tag in LogTag.values) tag: 0,
    };
    for (final entry in all) {
      counts[entry.tag] = (counts[entry.tag] ?? 0) + 1;
    }
    return counts;
  }

  void _scheduleAutoScroll(int version) {
    if (!_autoScroll || version == _lastSeenVersion) return;
    _lastSeenVersion = version;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_autoScroll || !_scrollController.hasClients) return;
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent > 0) {
        _scrollController.animateTo(
          maxExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    if (locator.isRegistered<NotificationService>()) {
      locator<NotificationService>().showSnackBar(message, isError: isError);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            message,
            style: AppTypography.mono(fontSize: 12),
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  Future<void> _copyFilteredLogs() async {
    final filtered = _filterEntries(AppLog.instance.entries);
    if (filtered.isEmpty) {
      _showSnackBar('No matching logs to copy');
      return;
    }
    final text = filtered.map((e) => e.formattedFull).join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    final count = filtered.length;
    _showSnackBar('Copied $count log ${count == 1 ? 'entry' : 'entries'}');
  }

  Future<void> _exportLogs() async {
    final text = AppLog.instance.exportText(
      tag: _selectedTag,
      minLevel: _minLevel,
      query: _query,
      userRelevantOnly: widget.userRelevantOnly,
    );
    if (text.isEmpty) {
      _showSnackBar('No matching logs to export');
      return;
    }

    final ts = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    final result = await LogExportService.export(
      text: text,
      fileName: 'snapgrove_logs_$ts.log',
    );

    switch (result.status) {
      case LogExportStatus.saved:
        _showSnackBar('Saved to ${result.location}');
      case LogExportStatus.shared:
        _showSnackBar('Log file shared');
      case LogExportStatus.copied:
        _showSnackBar('Copied exported logs to clipboard (Web)');
      case LogExportStatus.cancelled:
        break; // User dismissed the save/share UI.
      case LogExportStatus.failed:
        _showSnackBar(
          result.message == null
              ? 'Export failed'
              : 'Export failed: ${result.message}',
          isError: true,
        );
    }
  }

  Future<void> _confirmAndClearLogs() async {
    if (!mounted) return;
    final result = await DeleteConfirmationSheet.show(
      context,
      eyebrow: 'LOGS',
      title: 'Clear all logs?',
      message: 'Every log entry is removed from memory for the rest of this '
          'session. Copy or export the logs first if you still need them.',
      binLabel: 'Clear Logs',
      primaryLabel: 'Clear Logs',
      primaryValue: 'clear',
      showSecondary: false,
      primaryDestructive: true,
    );
    if (result == 'clear' && mounted) {
      _clearLogs();
    }
  }

  Color _levelColor(LogLevel level, SnapgroveColors sc) {
    switch (level) {
      case LogLevel.debug:
        return sc.muted;
      case LogLevel.info:
        return const Color(0xFF10B981);
      case LogLevel.warn:
        return const Color(0xFFF59E0B);
      case LogLevel.error:
        return sc.deleteRed;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;

    return EscBackScope(
      child: Scaffold(
        backgroundColor: sc.surfaceSubtle,
        body: SafeArea(
          child: ValueListenableBuilder<int>(
            valueListenable: AppLog.instance.version,
            builder: (context, version, _) {
              final allEntries = widget.userRelevantOnly
                  ? AppLog.instance.entries
                      .where((entry) => entry.userRelevant)
                      .toList(growable: false)
                  : AppLog.instance.entries;
              final filtered = _filterEntries(allEntries);
              final tagCounts = _computeTagCounts(allEntries);
              _scheduleAutoScroll(version);

              return Column(
                children: [
                  _buildTopBar(
                    context: context,
                    sc: sc,
                    isDark: isDark,
                    filteredCount: filtered.length,
                    totalCount: allEntries.length,
                  ),
                  _buildControlsBar(
                    sc: sc,
                    isDark: isDark,
                    totalCount: allEntries.length,
                    tagCounts: tagCounts,
                  ),
                  Expanded(
                    child: filtered.isEmpty
                        ? _buildEmptyState(sc, allEntries.isEmpty)
                        : ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context)
                                .copyWith(scrollbars: false),
                            child: Scrollbar(
                              controller: _scrollController,
                              child: ListView.separated(
                                controller: _scrollController,
                                primary: false,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                                physics: const BouncingScrollPhysics(),
                                itemCount: filtered.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (context, index) {
                                  final entry = filtered[index];
                                  return _buildLogRow(
                                    entry: entry,
                                    sc: sc,
                                    isDark: isDark,
                                  );
                                },
                              ),
                            ),
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  void _toggleAutoScroll() {
    setState(() {
      _autoScroll = !_autoScroll;
      if (_autoScroll) {
        _lastSeenVersion = -1;
      }
    });
  }

  void _clearLogs() {
    AppLog.instance.clear();
    setState(() => _expandedIds.clear());
  }

  Widget _buildTopBar({
    required BuildContext context,
    required SnapgroveColors sc,
    required bool isDark,
    required int filteredCount,
    required int totalCount,
  }) {
    final countLabel =
        filteredCount == totalCount ? '$totalCount' : '$filteredCount/$totalCount';
    final foreground = isDark ? Colors.white : Colors.black;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: AppBlur.getBackgroundColor(
          sc.surfaceElevated.withValues(alpha: 0.85),
        ),
        border: Border(
          bottom: BorderSide(
            color: sc.hairline,
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 480;

          return Row(
            children: [
              IconButton(
                constraints: const BoxConstraints.tightFor(
                  width: 40,
                  height: 40,
                ),
                padding: EdgeInsets.zero,
                icon: Icon(
                  SnapSymbols.arrow_back,
                  color: foreground,
                ),
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).pop(),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        'App Logs',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.heading(
                          fontSize: compact ? 18 : 20,
                          fontWeight: FontWeight.w700,
                          color: foreground,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: sc.accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: sc.accent.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        countLabel,
                        style: AppTypography.mono(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: sc.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              if (compact)
                PopupMenuButton<String>(
                  tooltip: 'More actions',
                  padding: EdgeInsets.zero,
                  icon: Icon(SnapSymbols.more_vert, color: foreground),
                  onSelected: (action) {
                    switch (action) {
                      case 'auto':
                        _toggleAutoScroll();
                      case 'copy':
                        _copyFilteredLogs();
                      case 'export':
                        _exportLogs();
                      case 'clear':
                        _confirmAndClearLogs();
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem<String>(
                      value: 'auto',
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Icon(
                            _autoScroll
                                ? SnapSymbols.pause
                                : SnapSymbols.play_arrow,
                            size: 18,
                            color: sc.accent,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              _autoScroll
                                  ? 'Pause auto-scroll'
                                  : 'Resume auto-scroll',
                              style: AppTypography.body(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'copy',
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Icon(
                            SnapSymbols.content_copy,
                            size: 17,
                            color: foreground,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              'Copy filtered logs',
                              style: AppTypography.body(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'export',
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Icon(
                            SnapSymbols.download,
                            size: 18,
                            color: foreground,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              'Export .log',
                              style: AppTypography.body(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'clear',
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Icon(
                            SnapSymbols.delete_sweep,
                            size: 18,
                            color: sc.deleteRed,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              'Clear logs',
                              style: AppTypography.body(
                                fontSize: 13,
                                color: sc.deleteRed,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              else ...[
                IconButton(
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    _autoScroll ? SnapSymbols.pause : SnapSymbols.play_arrow,
                    size: 20,
                    color: _autoScroll ? sc.accent : sc.muted,
                  ),
                  tooltip:
                      _autoScroll ? 'Pause auto-scroll' : 'Resume auto-scroll',
                  onPressed: _toggleAutoScroll,
                ),
                IconButton(
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    SnapSymbols.content_copy,
                    size: 19,
                    color: foreground,
                  ),
                  tooltip: 'Copy filtered logs',
                  onPressed: _copyFilteredLogs,
                ),
                IconButton(
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    SnapSymbols.download,
                    size: 20,
                    color: foreground,
                  ),
                  tooltip: 'Export .log',
                  onPressed: _exportLogs,
                ),
                IconButton(
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    SnapSymbols.delete_sweep,
                    size: 20,
                    color: sc.deleteRed,
                  ),
                  tooltip: 'Clear logs',
                  onPressed: _confirmAndClearLogs,
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildSearchField(SnapgroveColors sc, bool isDark) {
    return SizedBox(
      height: 40,
      child: TextField(
        controller: _searchController,
        textInputAction: TextInputAction.search,
        style: AppTypography.mono(
          fontSize: 12,
          color: isDark ? Colors.white : Colors.black,
        ),
        decoration: InputDecoration(
          hintText: 'Filter by message, error, or tag...',
          hintStyle: AppTypography.mono(
            fontSize: 12,
            color: sc.muted,
          ),
          prefixIcon: Icon(
            SnapSymbols.search,
            size: 17,
            color: sc.muted,
          ),
          suffixIcon: _query.isNotEmpty
              ? IconButton(
                  icon: Icon(
                    SnapSymbols.close,
                    size: 16,
                    color: sc.muted,
                  ),
                  onPressed: () => _searchController.clear(),
                )
              : null,
          filled: true,
          fillColor: sc.surfaceElevated,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 0,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: sc.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: sc.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: sc.accent),
          ),
        ),
      ),
    );
  }

  Widget _buildControlsBar({
    required SnapgroveColors sc,
    required bool isDark,
    required int totalCount,
    required Map<LogTag, int> tagCounts,
  }) {
    final searchField = _buildSearchField(sc, isDark);
    final levelPills = _buildLevelPills(sc, isDark);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppBlur.getBackgroundColor(
          sc.surfaceMuted.withValues(alpha: 0.75),
        ),
        border: Border(
          bottom: BorderSide(
            color: sc.hairline,
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 480;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (compact) ...[
                searchField,
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: levelPills,
                ),
              ] else
                Row(
                  children: [
                    Expanded(child: searchField),
                    const SizedBox(width: 10),
                    levelPills,
                  ],
                ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  children: [
                    _buildTagChip(
                      label: 'ALL',
                      count: totalCount,
                      selected: _selectedTag == null,
                      sc: sc,
                      isDark: isDark,
                      onTap: () => setState(() => _selectedTag = null),
                    ),
                    for (final tag in LogTag.values) ...[
                      const SizedBox(width: 6),
                      _buildTagChip(
                        label: tag.label,
                        count: tagCounts[tag] ?? 0,
                        selected: _selectedTag == tag,
                        sc: sc,
                        isDark: isDark,
                        onTap: () => setState(() {
                          _selectedTag = _selectedTag == tag ? null : tag;
                        }),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLevelPills(SnapgroveColors sc, bool isDark) {
    final options = <(String, LogLevel?)>[
      ('ALL', null),
      ('INFO+', LogLevel.info),
      ('WARN+', LogLevel.warn),
      ('ERR', LogLevel.error),
    ];

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: sc.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: sc.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (label, level) in options)
            GestureDetector(
              onTap: () => setState(() => _minLevel = level),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: _minLevel == level
                        ? sc.accent.withValues(alpha: 0.16)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    label,
                    style: AppTypography.button(
                      fontSize: 11,
                      fontWeight: _minLevel == level
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: _minLevel == level ? sc.accent : sc.muted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTagChip({
    required String label,
    required int count,
    required bool selected,
    required SnapgroveColors sc,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? sc.accent.withValues(alpha: 0.16)
                : sc.surfaceElevated,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? sc.accent.withValues(alpha: 0.5) : sc.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: AppTypography.button(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? sc.accent
                      : (isDark ? Colors.white : Colors.black),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: AppTypography.mono(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: selected ? sc.accent : sc.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMetaBadge({
    required String label,
    required Color color,
    required Color background,
    FontWeight fontWeight = FontWeight.w700,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTypography.mono(
          fontSize: 10,
          fontWeight: fontWeight,
          color: color,
        ),
      ),
    );
  }

  Widget _buildLogRow({
    required LogEntry entry,
    required SnapgroveColors sc,
    required bool isDark,
  }) {
    final levelColor = _levelColor(entry.level, sc);
    final textPrimary = isDark ? Colors.white : Colors.black;
    final hasDetails =
        (entry.error != null && entry.error!.isNotEmpty) ||
        (entry.stackTrace != null && entry.stackTrace!.isNotEmpty);
    final isExpanded = _expandedIds.contains(entry.id);

    return Material(
      color: sc.surfaceElevated,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: hasDetails
            ? () {
                setState(() {
                  if (isExpanded) {
                    _expandedIds.remove(entry.id);
                  } else {
                    _expandedIds.add(entry.id);
                  }
                });
              }
            : null,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: entry.level == LogLevel.error
                  ? sc.deleteRed.withValues(alpha: 0.35)
                  : sc.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    entry.timeString,
                    style: AppTypography.mono(
                      fontSize: 10.5,
                      color: sc.muted,
                    ),
                  ),
                  const SizedBox(width: 6),
                  _buildMetaBadge(
                    label: entry.level.label,
                    color: levelColor,
                    background: levelColor.withValues(alpha: 0.14),
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: _buildMetaBadge(
                      label: entry.tag.label,
                      color: sc.muted,
                      background: sc.iconBg,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (hasDetails)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, right: 2),
                            child: Icon(
                              isExpanded
                                  ? SnapSymbols.expand_less
                                  : SnapSymbols.expand_more,
                              size: 17,
                              color: sc.muted,
                            ),
                          ),
                        Tooltip(
                          message: 'Copy log #${entry.id}',
                          child: InkResponse(
                            radius: 16,
                            onTap: () async {
                              await Clipboard.setData(
                                ClipboardData(text: entry.formattedFull),
                              );
                              _showSnackBar('Copied log #${entry.id}');
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                SnapSymbols.content_copy,
                                size: 14,
                                color: sc.muted,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: SizedBox(
                  width: double.infinity,
                  child: Text(
                    entry.message,
                    style: AppTypography.mono(
                      fontSize: 12,
                      color: textPrimary,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
              if (isExpanded && hasDetails) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: sc.surfaceSubtle,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: sc.border),
                  ),
                  child: SelectableText(
                    [
                      if (entry.error != null && entry.error!.isNotEmpty)
                        'Error: ${entry.error}',
                      if (entry.stackTrace != null &&
                          entry.stackTrace!.isNotEmpty)
                        'StackTrace:\n${entry.stackTrace}',
                    ].join('\n\n'),
                    style: AppTypography.mono(
                      fontSize: 10.5,
                      color: entry.level == LogLevel.error
                          ? sc.deleteRed
                          : sc.muted,
                      height: 1.4,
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

  Widget _buildEmptyState(SnapgroveColors sc, bool bufferEmpty) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              SnapSymbols.code,
              size: 36,
              color: sc.muted.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 12),
            Text(
              bufferEmpty ? 'No logs recorded yet' : 'No matching log entries',
              style: AppTypography.body(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: sc.muted,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              bufferEmpty
                  ? 'Events logged via AppLog will appear here in real time.'
                  : 'Try clearing the search query or adjusting level/tag filters.',
              textAlign: TextAlign.center,
              style: AppTypography.body(
                fontSize: 13,
                color: sc.dim,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
