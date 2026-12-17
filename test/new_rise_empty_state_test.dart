import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snapgrove/core/locator.dart';
import 'package:snapgrove/services/settings_service.dart';
import 'package:snapgrove/services/storage_service.dart';
import 'package:snapgrove/theme/app_theme.dart';
import 'package:snapgrove/views/widgets/new_rise_empty_state.dart';

class _MinimalStorageService implements StorageService {
  final Map<String, dynamic> _data = {};

  @override
  Future<void> init() async {}

  @override
  Future<dynamic> read(String storeName, String key) async =>
      _data['${storeName}_$key'];

  @override
  Future<void> write(String storeName, String key, dynamic value) async {
    _data['${storeName}_$key'] = value;
  }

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
}

void main() {
  tearDown(() async {
    if (locator.isRegistered<SettingsService>()) {
      await locator.reset();
    }
  });

  testWidgets('NewRiseEmptyState renders New Rise art, message, and triggers onShown once', (tester) async {
    int shownCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: NewRiseEmptyState(
            onShown: () => shownCount++,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('All caught up!'), findsOneWidget);
    final quoteWidget = tester.widget<Text>(find.byKey(const Key('new_rise_quote')));
    expect(NewRiseEmptyState.quotes, contains(quoteWidget.data));
    expect(find.byKey(const Key('achievement_stats_card')), findsOneWidget);
    expect(find.text('0 photos organized'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
    expect(shownCount, equals(1));
  });

  testWidgets('NewRiseEmptyState supports a quote override and live organized stats', (tester) async {
    final settings = SettingsService(_MinimalStorageService());
    await settings.init();
    await settings.incrementOrganizedCount(3);
    locator.registerSingleton<SettingsService>(settings);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: NewRiseEmptyState(
            quote: 'Custom quote for testing.',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final quoteWidget = tester.widget<Text>(find.byKey(const Key('new_rise_quote')));
    expect(quoteWidget.data, equals('Custom quote for testing.'));
    expect(find.text('3 photos organized'), findsOneWidget);

    await settings.incrementOrganizedCount(1);
    await tester.pumpAndSettle();
    expect(find.text('4 photos organized'), findsOneWidget);
  });
}
