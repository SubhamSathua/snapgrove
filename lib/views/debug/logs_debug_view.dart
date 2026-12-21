import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_log.dart';
import '../../core/locator.dart';
import '../../services/notification_service.dart';
import '../../theme/app_blur.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_typography.dart';
import '../../theme/snap_symbols.dart';
import '../widgets/esc_back_scope.dart';

/// Debug-only viewer for live [AppLog] entries with filtering, search, and export.
class LogsDebugView extends StatefulWidget {
  const LogsDebugView({super.key});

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
    );
    if (text.isEmpty) {
      _showSnackBar('No matching logs to export');
      return;
    }

    if (kIsWeb) {
      await Clipboard.setData(ClipboardData(text: text));
      _showSnackBar('Copied exported logs to clipboard (Web)');
      return;
    }

    try {
      final ts = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      await Share.shareXFiles(
        [
          XFile.fromData(
            Uint8List.fromList(utf8.encode(text)),
            name: 'snapgrove_logs_$ts.log',
            mimeType: 'text/plain',
          ),
        ],
        subject: 'Snapgrove App Logs',
      );
    } catch (e) {
      _showSnackBar('Export failed: $e', isError: true);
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
              final allEntries = AppLog.instance.entries;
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
                        : ListView.separated(
                            controller: _scrollController,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            physics: const BouncingScrollPhysics(),
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 6),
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
                ],
              );
            },
          ),
        ),
      ),
    );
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

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
      child: Row(
        children: [
          IconButton(
            icon: Icon(
              SnapSymbols.arrow_back,
              color: isDark ? Colors.white : Colors.black,
            ),
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 6),
          Text(
            'App Logs',
            style: AppTypography.heading(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : Colors.black,
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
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
          const Spacer(),
          IconButton(
            icon: Icon(
              _autoScroll ? SnapSymbols.pause : SnapSymbols.play_arrow,
              size: 20,
              color: _autoScroll ? sc.accent : sc.muted,
            ),
            tooltip: _autoScroll ? 'Pause auto-scroll' : 'Resume auto-scroll',
            onPressed: () {
              setState(() {
                _autoScroll = !_autoScroll;
                if (_autoScroll) {
                  _lastSeenVersion = -1;
                }
              });
            },
          ),
          IconButton(
            icon: Icon(
              SnapSymbols.content_copy,
              size: 19,
              color: isDark ? Colors.white : Colors.black,
            ),
            tooltip: 'Copy filtered logs',
            onPressed: _copyFilteredLogs,
          ),
          IconButton(
            icon: Icon(
              SnapSymbols.download,
              size: 20,
              color: isDark ? Colors.white : Colors.black,
            ),
            tooltip: 'Export .log',
            onPressed: _exportLogs,
          ),
          IconButton(
            icon: Icon(
              SnapSymbols.delete_sweep,
              size: 20,
              color: sc.deleteRed,
            ),
            tooltip: 'Clear logs',
            onPressed: () {
              AppLog.instance.clear();
              setState(() => _expandedIds.clear());
            },
          ),
        ],
      ),
    );
  }

  Widget _buildControlsBar({
    required SnapgroveColors sc,
    required bool isDark,
    required int totalCount,
    required Map<LogTag, int> tagCounts,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: TextField(
                    controller: _searchController,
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
                ),
              ),
              const SizedBox(width: 10),
              _buildLevelPills(sc, isDark),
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
                const SizedBox(width: 6),
                for (final tag in LogTag.values) ...[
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
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ],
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

  Widget _buildLogRow({
    required LogEntry entry,
    required SnapgroveColors sc,
    required bool isDark,
  }) {
    final levelColor = _levelColor(entry.level, sc);
    final hasDetails =
        (entry.error != null && entry.error!.isNotEmpty) ||
        (entry.stackTrace != null && entry.stackTrace!.isNotEmpty);
    final isExpanded = _expandedIds.contains(entry.id);

    return Material(
      color: sc.surfaceElevated,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.timeString,
                    style: AppTypography.mono(
                      fontSize: 10.5,
                      color: sc.muted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: levelColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      entry.level.label,
                      style: AppTypography.mono(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: levelColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: sc.iconBg,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      entry.tag.label,
                      style: AppTypography.mono(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: sc.muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      entry.message,
                      style: AppTypography.mono(
                        fontSize: 11.5,
                        color: isDark ? Colors.white : Colors.black,
                        height: 1.35,
                      ),
                    ),
                  ),
                  if (hasDetails) ...[
                    const SizedBox(width: 4),
                    Icon(
                      isExpanded
                          ? SnapSymbols.expand_less
                          : SnapSymbols.expand_more,
                      size: 17,
                      color: sc.muted,
                    ),
                  ],
                  const SizedBox(width: 4),
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () async {
                      await Clipboard.setData(
                        ClipboardData(text: entry.formattedFull),
                      );
                      _showSnackBar('Copied log #${entry.id}');
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        SnapSymbols.content_copy,
                        size: 14,
                        color: sc.muted,
                      ),
                    ),
                  ),
                ],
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
