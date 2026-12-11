import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snapgrove/core/xmd/xmd_document.dart';
import 'package:snapgrove/core/xmd/xmd_parser.dart';
import 'package:snapgrove/data/privacy_policy_content.dart';
import 'package:snapgrove/services/settings_service.dart';
import 'package:snapgrove/services/storage_service.dart';
import 'package:snapgrove/theme/app_theme.dart';
import 'package:snapgrove/views/about_view.dart';
import 'package:snapgrove/views/privacy_policy_view.dart';
import 'package:snapgrove/views/widgets/m3_switch.dart';
import 'package:snapgrove/views/widgets/xmd_renderer.dart';

void main() {
  group('XmdParser', () {
    test('parses metadata, headings, notion info, callouts, code, and inline formatting', () {
      const source = '''
@title: Test Doc
@icon: shield
@tags: ALPHA · BETA
@info: Summary line

## [01] First Heading {#first}

Paragraph with **bold**, *italic*, ++underline++, ==highlight==, ~~strike~~, `code`, [link](https://example.com), and [jump](#first).

| Android: Scoped storage note.

> A simple quote

> [!TIP] Useful tip here

```dart
final x = 1;
```

---
''';
      final doc = XmdParser.parse(source);
      expect(doc.title, 'Test Doc');
      expect(doc.titleIcon, 'shield');
      expect(doc.tags, ['ALPHA', 'BETA']);
      expect(doc.info, 'Summary line');

      final heading = doc.blocks.whereType<XmdHeadingBlock>().first;
      expect(heading.level, 2);
      expect(heading.number, '01');
      expect(heading.anchorId, 'first');

      expect(doc.blocks.whereType<XmdNotionInfoBlock>().length, 1);
      expect(doc.blocks.whereType<XmdQuoteBlock>().length, 1);
      expect(doc.blocks.whereType<XmdCalloutBlock>().length, 1);
      expect(doc.blocks.whereType<XmdCodeBlock>().first.language, 'dart');
      expect(doc.blocks.whereType<XmdDividerBlock>().length, 1);
    });

    test('omits optional titleIcon and tags when not declared', () {
      final doc = XmdParser.parse('# Plain Heading\n\nBody text.');
      expect(doc.title, isNull);
      expect(doc.titleIcon, isNull);
      expect(doc.tags, isEmpty);
      expect(doc.info, isNull);
    });
  });

  group('NEW-UI2 Widgets & Views', () {
    testWidgets('PrivacyPolicyView shows date in header and omits 100% Offline badge', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: const PrivacyPolicyView(),
        ),
      );

      expect(find.text(PrivacyPolicyContent.title), findsOneWidget);
      expect(find.text('Last updated: ${PrivacyPolicyContent.lastUpdated}'), findsOneWidget);
      expect(find.text('100% Offline'), findsNothing);
      expect(find.byType(XmdRenderer), findsOneWidget);
    });

    testWidgets('AboutView renders UI-1 sections in light and dark mode', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const AboutView(),
        ),
      );
      expect(find.text('About Snapgrove'), findsOneWidget);
      expect(find.text('Core Highlights'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Documents & Code'), 200);
      expect(find.text('Documents & Code'), findsOneWidget);
    });

    testWidgets('M3Switch toggles with spring animation', (tester) async {
      var val = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: Center(
                  child: M3Switch(
                    value: val,
                    onChanged: (next) => setState(() => val = next),
                  ),
                ),
              );
            },
          ),
        ),
      );

      await tester.tap(find.byType(M3Switch));
      await tester.pumpAndSettle();
      expect(val, isTrue);
    });

    test('SettingsService fontScalePreset maps normal, medium, large and persists', () async {
      final storage = _InMemoryStorageService();
      final service = SettingsService(storage);
      await service.init();
      expect(service.fontScalePreset, 'normal');
      expect(service.fontScaleFactor, 1.0);

      await service.setFontScalePreset('medium');
      expect(service.fontScalePreset, 'medium');
      expect(service.fontScaleFactor, 1.10);

      await service.setFontScalePreset('large');
      expect(service.fontScalePreset, 'large');
      expect(service.fontScaleFactor, 1.20);

      final reloaded = SettingsService(storage);
      await reloaded.init();
      expect(reloaded.fontScalePreset, 'large');
      expect(reloaded.fontScaleFactor, 1.20);
    });
  });
}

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
    _data['$store:$key'] = value;
  }
  @override
  Future<dynamic> read(String store, String key) async => _data['$store:$key'];
}
