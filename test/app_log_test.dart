import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snapgrove/core/app_log.dart';
import 'package:snapgrove/core/locator.dart';
import 'package:snapgrove/services/battery_service.dart';
import 'package:snapgrove/services/notification_service.dart';
import 'package:snapgrove/services/settings_service.dart';
import 'package:snapgrove/services/storage_service.dart';
import 'package:snapgrove/theme/app_theme.dart';
import 'package:snapgrove/views/debug/debug_view.dart';
import 'package:snapgrove/views/debug/logs_debug_view.dart';
import 'package:snapgrove/views/feedback_view.dart';

class _InMemoryStorageService implements StorageService {
  final Map<String, dynamic> _data = {};

  @override
  Future<void> init() async {}

  @override
  Future<ThemeMode> getThemeMode() async => ThemeMode.system;

  @override
  Future<void> saveThemeMode(ThemeMode mode) async {}

  @override
  Future<String?> getScreenshotDir() async => null;

  @override
  Future<void> saveScreenshotDir(String path) async {}

  @override
  Future<String?> getPermanentScreenshotDir() async => null;

  @override
  Future<void> savePermanentScreenshotDir(String path) async {}

  @override
  Future<void> write(String store, String key, dynamic value) async {
    _data['${store}_$key'] = value;
  }

  @override
  Future<dynamic> read(String store, String key) async {
    return _data['${store}_$key'];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    AppLog.instance.clear();
    await Future<void>.delayed(Duration.zero);
  });

  tearDown(() async {
    AppLog.instance.clear();
    await Future<void>.delayed(Duration.zero);
  });

  group('AppLog unit tests', () {
    test('logs at all LogLevels and LogTags into entries', () {
      AppLog.d(LogTag.io, 'debug io');
      AppLog.i(LogTag.io, 'info io');
      AppLog.w(LogTag.io, 'warn io');
      AppLog.e(LogTag.io, 'error io');

      AppLog.nav('nav msg');
      AppLog.saf('saf msg');
      AppLog.bin('bin msg');
      AppLog.sort('sort msg');
      AppLog.thumb('thumb msg');
      AppLog.watch('watch msg');
      AppLog.auth('auth msg');
      AppLog.ui('ui msg');
      AppLog.settings('settings msg');
      AppLog.err('err msg');

      final entries = AppLog.instance.entries;
      expect(entries, hasLength(14));

      expect(entries[0].level, LogLevel.debug);
      expect(entries[1].level, LogLevel.info);
      expect(entries[2].level, LogLevel.warn);
      expect(entries[3].level, LogLevel.error);

      final recordedTags = entries.map((e) => e.tag).toSet();
      expect(
        recordedTags,
        containsAll(<LogTag>{
          LogTag.io,
          LogTag.nav,
          LogTag.saf,
          LogTag.bin,
          LogTag.sort,
          LogTag.thumb,
          LogTag.watch,
          LogTag.auth,
          LogTag.ui,
          LogTag.settings,
          LogTag.err,
        }),
      );
      expect(entries.last.level, LogLevel.error);
      expect(entries.last.tag, LogTag.err);
    });

    test('ring buffer caps at AppLog.maxEntries and evicts oldest entries', () {
      const totalToLog = AppLog.maxEntries + 50;
      for (var i = 1; i <= totalToLog; i++) {
        AppLog.log(LogLevel.debug, LogTag.io, 'entry-$i', null, null, false);
      }

      final entries = AppLog.instance.entries;
      expect(entries, hasLength(AppLog.maxEntries));
      expect(entries.first.message, 'entry-51');
      expect(entries.last.message, 'entry-$totalToLog');
    });

    test('truncates oversized messages, errors, and stack traces without throwing', () {
      final longMessage = 'm' * 3000;
      final longError = 'e' * 3000;
      final longStack = StackTrace.fromString('s' * 5000);

      AppLog.log(
        LogLevel.error,
        LogTag.err,
        longMessage,
        longError,
        longStack,
        false,
      );

      final entry = AppLog.instance.entries.single;
      const suffix = '... [truncated]';
      expect(entry.message.endsWith(suffix), isTrue);
      expect(entry.message.length, 2500 + suffix.length);

      expect(entry.error, isNotNull);
      expect(entry.error!.endsWith(suffix), isTrue);
      expect(entry.error!.length, 2500 + suffix.length);

      expect(entry.stackTrace, isNotNull);
      expect(entry.stackTrace!.endsWith(suffix), isTrue);
      expect(entry.stackTrace!.length, 4000 + suffix.length);
    });

    test('exportText filters accurately by tag, minLevel, and query', () {
      AppLog.log(LogLevel.debug, LogTag.saf, 'Scanning root', null, null, false);
      AppLog.log(LogLevel.info, LogTag.saf, 'Found 12 files', null, null, false);
      AppLog.log(LogLevel.warn, LogTag.bin, 'Bin nearly full', null, null, false);
      AppLog.log(
        LogLevel.error,
        LogTag.saf,
        'Permission denied',
        'SecurityException: missing URI grant',
        null,
        false,
      );

      final safOnly = AppLog.instance.exportText(tag: LogTag.saf);
      expect(safOnly, contains('Scanning root'));
      expect(safOnly, contains('Found 12 files'));
      expect(safOnly, contains('Permission denied'));
      expect(safOnly, isNot(contains('Bin nearly full')));

      final warnPlus = AppLog.instance.exportText(minLevel: LogLevel.warn);
      expect(warnPlus, contains('Bin nearly full'));
      expect(warnPlus, contains('Permission denied'));
      expect(warnPlus, isNot(contains('Scanning root')));
      expect(warnPlus, isNot(contains('Found 12 files')));

      final combined = AppLog.instance.exportText(
        tag: LogTag.saf,
        minLevel: LogLevel.info,
        query: 'securityexception',
      );
      expect(combined, contains('Permission denied'));
      expect(combined, contains('SecurityException'));
      expect(combined, isNot(contains('Found 12 files')));
    });

    test('clear empties entries and increments version after microtask', () async {
      AppLog.log(LogLevel.info, LogTag.ui, 'first', null, null, false);
      await Future<void>.delayed(Duration.zero);

      final versionBeforeClear = AppLog.instance.version.value;
      expect(AppLog.instance.entries, isNotEmpty);

      AppLog.instance.clear();
      expect(AppLog.instance.entries, isEmpty);
      // Coalesced notification runs in a microtask.
      expect(AppLog.instance.version.value, versionBeforeClear);

      await Future<void>.delayed(Duration.zero);
      expect(AppLog.instance.version.value, versionBeforeClear + 1);
    });

    test('AppLog.user marks entries userRelevant and filtered export excludes full logs', () {
      AppLog.log(LogLevel.debug, LogTag.nav, 'route push', null, null, false);
      AppLog.user(
        LogTag.io,
        'Created folder "Trips"',
        printToConsole: false,
      );
      AppLog.user(
        LogTag.bin,
        'Failed to delete file',
        level: LogLevel.error,
        error: 'FileSystemException: Access denied',
        printToConsole: false,
      );

      final entries = AppLog.instance.entries;
      expect(entries, hasLength(3));
      expect(entries[0].userRelevant, isFalse);
      expect(entries[1].userRelevant, isTrue);
      expect(entries[2].userRelevant, isTrue);

      final filtered = AppLog.instance.exportText(userRelevantOnly: true);
      expect(filtered, contains('Created folder "Trips"'));
      expect(filtered, contains('Failed to delete file'));
      expect(filtered, contains('Access denied'));
      expect(filtered, isNot(contains('route push')));

      final all = AppLog.instance.exportText();
      expect(all, contains('route push'));
    });

    test('AppLogNavigatorObserver logs didPush and didPop under LogTag.nav', () {
      final observer = AppLogNavigatorObserver();
      final homeRoute = MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/home'),
        builder: (_) => const SizedBox.shrink(),
      );
      final detailsRoute = MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/details'),
        builder: (_) => const SizedBox.shrink(),
      );

      observer.didPush(detailsRoute, homeRoute);
      observer.didPop(detailsRoute, homeRoute);

      final entries = AppLog.instance.entries;
      expect(entries, hasLength(2));
      expect(entries[0].tag, LogTag.nav);
      expect(entries[0].message, 'push /details (from /home)');
      expect(entries[1].tag, LogTag.nav);
      expect(entries[1].message, 'pop /details (back to /home)');
    });
  });

  group('LogsDebugView widget tests', () {
    Widget buildLogsApp({required ThemeData theme}) {
      return MaterialApp(
        theme: theme,
        home: const LogsDebugView(),
      );
    }

    void seedSampleLogs() {
      AppLog.log(LogLevel.debug, LogTag.nav, 'Navigated to gallery', null, null, false);
      AppLog.log(LogLevel.info, LogTag.saf, 'SAF tree loaded', null, null, false);
      AppLog.log(LogLevel.warn, LogTag.thumb, 'Thumbnail cache miss', null, null, false);
      AppLog.log(
        LogLevel.error,
        LogTag.bin,
        'Failed to move item',
        'FileSystemException: Access denied',
        StackTrace.fromString('#0 BinService.move (bin_service.dart:42)'),
        false,
      );
    }

    testWidgets('renders App Logs, tag chips, level pills, and entries in dark & light themes', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      seedSampleLogs();

      for (final theme in [AppTheme.dark(), AppTheme.light()]) {
        await tester.pumpWidget(buildLogsApp(theme: theme));
        await tester.pumpAndSettle();

        expect(find.text('App Logs'), findsOneWidget);
        expect(find.text('ALL'), findsNWidgets(2)); // Level pill + tag chip
        expect(find.text('INFO+'), findsOneWidget);
        expect(find.text('WARN+'), findsOneWidget);
        expect(find.text('ERR'), findsNWidgets(3)); // Level pill + tag chip + row badge
        expect(find.text('NAV'), findsNWidgets(2)); // Tag chip + row badge
        expect(find.text('SAF'), findsNWidgets(2));

        expect(find.text('Navigated to gallery'), findsOneWidget);
        expect(find.text('SAF tree loaded'), findsOneWidget);
        expect(find.text('Thumbnail cache miss'), findsOneWidget);
        expect(find.text('Failed to move item'), findsOneWidget);
      }
    });

    testWidgets('filters by tag, level, and search query', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      seedSampleLogs();

      await tester.pumpWidget(buildLogsApp(theme: AppTheme.dark()));
      await tester.pumpAndSettle();

      // Filter by tag SAF (first 'SAF' is the tag chip in the controls bar).
      await tester.tap(find.text('SAF').first);
      await tester.pumpAndSettle();

      expect(find.text('SAF tree loaded'), findsOneWidget);
      expect(find.text('Navigated to gallery'), findsNothing);
      expect(find.text('Failed to move item'), findsNothing);

      // Tap SAF chip again to clear tag filter.
      await tester.tap(find.text('SAF').first);
      await tester.pumpAndSettle();
      expect(find.text('Navigated to gallery'), findsOneWidget);

      // Filter by level WARN+.
      await tester.tap(find.text('WARN+'));
      await tester.pumpAndSettle();

      expect(find.text('Thumbnail cache miss'), findsOneWidget);
      expect(find.text('Failed to move item'), findsOneWidget);
      expect(find.text('Navigated to gallery'), findsNothing);
      expect(find.text('SAF tree loaded'), findsNothing);

      // Reset level to ALL (first 'ALL' is in level pills).
      await tester.tap(find.text('ALL').first);
      await tester.pumpAndSettle();
      expect(find.text('SAF tree loaded'), findsOneWidget);

      // Filter by search query.
      await tester.enterText(find.byType(TextField), 'Access denied');
      await tester.pumpAndSettle();

      expect(find.text('Failed to move item'), findsOneWidget);
      expect(find.text('SAF tree loaded'), findsNothing);
    });

    testWidgets('renders without overflow or scrollbar errors on narrow screens', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      AppLog.log(
        LogLevel.error,
        LogTag.watch,
        'A very long log message that should wrap cleanly on a narrow mobile screen without overflowing horizontally',
        'FileSystemException: A very long error detail that must also wrap safely',
        StackTrace.fromString('#0 VeryLongSymbolName.veryLongMethodName (very_long_file_name.dart:12345)'),
        false,
      );
      AppLog.user(LogTag.io, 'Created folder "Trips"', printToConsole: false);

      await tester.pumpWidget(buildLogsApp(theme: AppTheme.dark()));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('App Logs'), findsOneWidget);

      // Compact header exposes actions through the overflow menu.
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      expect(find.text('Clear logs'), findsOneWidget);
      expect(find.text('Export .log'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Clear logs'));
      await tester.pumpAndSettle();

      // Confirmation card appears before anything is deleted.
      expect(find.text('Clear all logs?'), findsOneWidget);
      expect(AppLog.instance.entries, isNotEmpty);

      await tester.tap(find.text('Clear Logs'));
      await tester.pumpAndSettle();

      expect(AppLog.instance.entries, isEmpty);
      expect(find.text('No logs recorded yet'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Reset before the binding verifies invariants at the end of the test.
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('tapping log entry with error/stackTrace expands details and Clear empties view', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      seedSampleLogs();

      await tester.pumpWidget(buildLogsApp(theme: AppTheme.light()));
      await tester.pumpAndSettle();

      expect(find.byType(SelectableText), findsNothing);

      await tester.tap(find.text('Failed to move item'));
      await tester.pumpAndSettle();

      final detailsFinder = find.byType(SelectableText);
      expect(detailsFinder, findsOneWidget);
      final detailsWidget = tester.widget<SelectableText>(detailsFinder);
      expect(detailsWidget.data, contains('Error: FileSystemException: Access denied'));
      expect(detailsWidget.data, contains('StackTrace:'));
      expect(detailsWidget.data, contains('BinService.move'));

      // Tap Clear logs button, then confirm in the confirmation card.
      await tester.tap(find.byTooltip('Clear logs'));
      await tester.pumpAndSettle();
      expect(find.text('Clear all logs?'), findsOneWidget);

      await tester.tap(find.text('Clear Logs'));
      await tester.pumpAndSettle();

      expect(AppLog.instance.entries, isEmpty);
      expect(find.text('No logs recorded yet'), findsOneWidget);
    });
  });

  group('FeedbackView and filtered logs', () {
    testWidgets('FeedbackView shows Open Logs and Write a Feedback button', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      AppLog.user(LogTag.io, 'Created folder "Trips"', printToConsole: false);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: const FeedbackView(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Feedback'), findsOneWidget);
      expect(find.text('Open Logs'), findsOneWidget);
      expect(find.text('Write a Feedback'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.byType(ElevatedButton), findsOneWidget);
    });

    testWidgets('Open Logs shows only user-relevant entries in debug builds', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      AppLog.log(LogLevel.debug, LogTag.nav, 'route push', null, null, false);
      AppLog.user(
        LogTag.io,
        'Created folder "Trips"',
        printToConsole: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: const FeedbackView(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Logs'));
      await tester.pumpAndSettle();

      expect(find.byType(LogsDebugView), findsOneWidget);
      expect(find.text('Created folder "Trips"'), findsOneWidget);
      expect(find.text('route push'), findsNothing);
      // Tag chip for NAV reflects zero filtered entries.
      expect(find.text('0'), findsWidgets);
    });
  });

  group('DebugView -> LogsDebugView navigation', () {
    setUp(() async {
      await locator.reset();
      final storage = _InMemoryStorageService();
      locator.registerSingleton<StorageService>(storage);

      final settings = SettingsService(storage);
      await settings.init();
      locator.registerSingleton<SettingsService>(settings);

      locator.registerLazySingleton<BatteryService>(() => BatteryService());
      locator.registerLazySingleton<NotificationService>(() => NotificationService());
    });

    tearDown(() async {
      await locator.reset();
    });

    testWidgets('shows App Logs (AppLog) and tapping it navigates to LogsDebugView', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: const DebugView(),
        ),
      );
      await tester.pumpAndSettle();

      final logsTile = find.text('App Logs (AppLog)');
      expect(logsTile, findsOneWidget);

      await tester.tap(logsTile);
      await tester.pumpAndSettle();

      expect(find.byType(LogsDebugView), findsOneWidget);
      expect(find.text('App Logs'), findsOneWidget);
    });
  });
}
