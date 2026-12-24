import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Severity level for [AppLog] entries.
enum LogLevel {
  debug('DEBUG'),
  info('INFO'),
  warn('WARN'),
  error('ERR');

  const LogLevel(this.label);

  /// Short uppercase label displayed in formatted logs and filter badges.
  final String label;
}

/// Subsystem tag for [AppLog] entries.
enum LogTag {
  nav('NAV'),
  ui('UI'),
  io('IO'),
  saf('SAF'),
  bin('BIN'),
  sort('SORT'),
  thumb('THUMB'),
  watch('WATCH'),
  auth('AUTH'),
  settings('SETTINGS'),
  err('ERR');

  const LogTag(this.label);

  /// Short uppercase label displayed in formatted logs and tag chips.
  final String label;
}

/// Immutable record of a single log event captured by [AppLog].
class LogEntry {
  final int id;
  final DateTime timestamp;
  final LogLevel level;
  final LogTag tag;
  final String message;
  final String? error;
  final String? stackTrace;
  final bool userRelevant;

  const LogEntry({
    required this.id,
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
    this.error,
    this.stackTrace,
    this.userRelevant = false,
  });

  /// Timestamp formatted as `HH:mm:ss.SSS`.
  String get timeString {
    final h = timestamp.hour.toString().padLeft(2, '0');
    final m = timestamp.minute.toString().padLeft(2, '0');
    final s = timestamp.second.toString().padLeft(2, '0');
    final ms = timestamp.millisecond.toString().padLeft(3, '0');
    return '$h:$m:$s.$ms';
  }

  /// Single-line formatted representation: `[HH:mm:ss.SSS] [LEVEL] [TAG] message`.
  String get formattedLine =>
      '[$timeString] [${level.label}] [${tag.label}] $message';

  /// Multi-line representation including [error] and [stackTrace] when present.
  String get formattedFull {
    final buffer = StringBuffer(formattedLine);
    if (error != null && error!.isNotEmpty) {
      buffer.write('\n  Error: $error');
    }
    if (stackTrace != null && stackTrace!.isNotEmpty) {
      buffer.write('\n  StackTrace:\n$stackTrace');
    }
    return buffer.toString();
  }
}

/// Dual-mode in-memory ring-buffer logger with coalesced UI notifications.
///
/// - Debug builds (`kDebugMode == true`): full-log mode only. All verbose
///   subsystem instrumentation is captured. Minimal/user events are recorded
///   into the same full log with [LogEntry.userRelevant] set, so the Feedback
///   logs screen can show a filtered view of the full log.
/// - Release builds (`kDebugMode == false`): full-log mode is completely
///   short-circuited (zero runtime overhead). Only explicit [AppLog.user]
///   events are recorded as a stripped, end-user-friendly log without stack
///   traces or error objects.
class AppLog {
  AppLog._();

  static final AppLog instance = AppLog._();

  static const int maxEntries = 1000;
  static const int maxUserEntries = 300;
  static const int _maxMessageLength = 2500;
  static const int _maxStackTraceLength = 4000;
  static const int _maxMinimalMessageLength = 600;

  final ListQueue<LogEntry> _entries = ListQueue<LogEntry>();

  /// Increments (coalesced per microtask) whenever entries are added or cleared.
  final ValueNotifier<int> version = ValueNotifier<int>(0);

  int _nextId = 1;
  bool _notifyScheduled = false;

  /// Unmodifiable O(1) view of buffered entries in chronological order.
  List<LogEntry> get entries => UnmodifiableListView<LogEntry>(_entries);

  void _scheduleNotify() {
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      _notifyScheduled = false;
      version.value++;
    });
  }

  static String _truncate(String value, int maxLength) {
    if (value.length <= maxLength) return value;
    return '${value.substring(0, maxLength)}... [truncated]';
  }

  void _record(
    LogLevel level,
    LogTag tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
    bool printToConsole = true,
    bool userRelevant = false,
  ]) {
    final truncatedMessage = _truncate(message, _maxMessageLength);
    final errorStr = error != null ? _truncate(error.toString(), _maxMessageLength) : null;
    final stackStr = stackTrace != null
        ? _truncate(stackTrace.toString(), _maxStackTraceLength)
        : null;

    final entry = LogEntry(
      id: _nextId++,
      timestamp: DateTime.now(),
      level: level,
      tag: tag,
      message: truncatedMessage,
      error: errorStr,
      stackTrace: stackStr,
      userRelevant: userRelevant,
    );

    if (_entries.length >= maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(entry);

    if (printToConsole) {
      debugPrint(entry.formattedLine);
      if (errorStr != null && errorStr.isNotEmpty) {
        debugPrint('  Error: $errorStr');
      }
    }

    _scheduleNotify();
  }

  /// Release-mode stripped recorder used only by [AppLog.user].
  ///
  /// Drops stack traces and error objects, keeps a concise single-line message
  /// and uses a smaller ring buffer so release memory stays minimal.
  void _recordMinimal(
    LogLevel level,
    LogTag tag,
    String message, [
    Object? error,
  ]) {
    var text = message;
    if (error != null) {
      final err = error.toString();
      if (err.isNotEmpty) text = '$message: $err';
    }
    text = _truncate(text, _maxMinimalMessageLength);

    final entry = LogEntry(
      id: _nextId++,
      timestamp: DateTime.now(),
      level: level,
      tag: tag,
      message: text,
      userRelevant: true,
    );

    if (_entries.length >= maxUserEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(entry);
    _scheduleNotify();
  }

  /// Clears all buffered log entries.
  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    _scheduleNotify();
  }

  /// Exports buffered entries matching optional [tag], [minLevel], [query],
  /// and [userRelevantOnly].
  String exportText({
    LogTag? tag,
    LogLevel? minLevel,
    String? query,
    bool userRelevantOnly = false,
  }) {
    final normalizedQuery = query?.trim().toLowerCase() ?? '';
    final filtered = _entries.where((entry) {
      if (userRelevantOnly && !entry.userRelevant) return false;
      if (tag != null && entry.tag != tag) return false;
      if (minLevel != null && entry.level.index < minLevel.index) return false;
      if (normalizedQuery.isNotEmpty) {
        final inMsg = entry.message.toLowerCase().contains(normalizedQuery);
        final inErr = entry.error?.toLowerCase().contains(normalizedQuery) ?? false;
        final inStack =
            entry.stackTrace?.toLowerCase().contains(normalizedQuery) ?? false;
        final inTag = entry.tag.label.toLowerCase().contains(normalizedQuery);
        final inLevel = entry.level.label.toLowerCase().contains(normalizedQuery);
        if (!inMsg && !inErr && !inStack && !inTag && !inLevel) return false;
      }
      return true;
    });

    return filtered.map((e) => e.formattedFull).join('\n');
  }

  /// Logs an end-user relevant event.
  ///
  /// In debug builds this records a full log entry marked
  /// [LogEntry.userRelevant] (so the Feedback logs view can filter it from the
  /// full log). In release builds it records the stripped minimal entry.
  static void user(
    LogTag tag,
    String message, {
    LogLevel level = LogLevel.info,
    Object? error,
    StackTrace? stackTrace,
    bool printToConsole = true,
  }) {
    if (kDebugMode) {
      instance._record(
        level,
        tag,
        message,
        error,
        stackTrace,
        printToConsole,
        true,
      );
    } else {
      instance._recordMinimal(level, tag, message, error);
    }
  }

  /// Logs an entry at [level] with [tag]. No-op in release builds.
  static void log(
    LogLevel level,
    LogTag tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
    bool printToConsole = true,
  ]) {
    if (!kDebugMode) return;
    instance._record(level, tag, message, error, stackTrace, printToConsole);
  }

  /// Logs a [LogLevel.debug] message.
  static void d(
    LogTag tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    if (!kDebugMode) return;
    instance._record(LogLevel.debug, tag, message, error, stackTrace);
  }

  /// Logs a [LogLevel.info] message.
  static void i(
    LogTag tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    if (!kDebugMode) return;
    instance._record(LogLevel.info, tag, message, error, stackTrace);
  }

  /// Logs a [LogLevel.warn] message.
  static void w(
    LogTag tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    if (!kDebugMode) return;
    instance._record(LogLevel.warn, tag, message, error, stackTrace);
  }

  /// Logs a [LogLevel.error] message.
  static void e(
    LogTag tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
    bool printToConsole = true,
  ]) {
    if (!kDebugMode) return;
    instance._record(
      LogLevel.error,
      tag,
      message,
      error,
      stackTrace,
      printToConsole,
    );
  }

  // ── Tag shorthands ────────────────────────────────────────────────────────

  static void nav(
    String message, {
    LogLevel level = LogLevel.debug,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.nav, message, error, stackTrace);
  }

  static void ui(
    String message, {
    LogLevel level = LogLevel.debug,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.ui, message, error, stackTrace);
  }

  static void io(
    String message, {
    LogLevel level = LogLevel.debug,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.io, message, error, stackTrace);
  }

  static void saf(
    String message, {
    LogLevel level = LogLevel.debug,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.saf, message, error, stackTrace);
  }

  static void bin(
    String message, {
    LogLevel level = LogLevel.debug,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.bin, message, error, stackTrace);
  }

  static void sort(
    String message, {
    LogLevel level = LogLevel.debug,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.sort, message, error, stackTrace);
  }

  static void thumb(
    String message, {
    LogLevel level = LogLevel.debug,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.thumb, message, error, stackTrace);
  }

  static void watch(
    String message, {
    LogLevel level = LogLevel.debug,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.watch, message, error, stackTrace);
  }

  static void auth(
    String message, {
    LogLevel level = LogLevel.debug,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.auth, message, error, stackTrace);
  }

  static void settings(
    String message, {
    LogLevel level = LogLevel.debug,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.settings, message, error, stackTrace);
  }

  static void err(
    String message, {
    LogLevel level = LogLevel.error,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) return;
    instance._record(level, LogTag.err, message, error, stackTrace);
  }
}

/// Logs Navigator route transitions under [LogTag.nav] in debug builds.
class AppLogNavigatorObserver extends NavigatorObserver {
  String _routeName(Route<dynamic>? route) {
    if (route == null) return 'none';
    return route.settings.name ?? route.runtimeType.toString();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (kDebugMode) {
      AppLog.nav(
        'push ${_routeName(route)} (from ${_routeName(previousRoute)})',
      );
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (kDebugMode) {
      AppLog.nav(
        'pop ${_routeName(route)} (back to ${_routeName(previousRoute)})',
      );
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (kDebugMode) {
      AppLog.nav(
        'replace ${_routeName(oldRoute)} -> ${_routeName(newRoute)}',
      );
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    if (kDebugMode) {
      AppLog.nav(
        'remove ${_routeName(route)} (previous ${_routeName(previousRoute)})',
      );
    }
  }
}
