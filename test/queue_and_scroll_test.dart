import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snapgrove/core/queue_utils.dart';
import 'package:snapgrove/models/folder_node.dart';
import 'package:snapgrove/services/settings_service.dart';
import 'package:snapgrove/services/storage_service.dart';
import 'package:snapgrove/theme/app_theme.dart';
import 'package:snapgrove/views/widgets/gallery_scroll_overlay.dart';

class _MemStorage implements StorageService {
  @override
  Future<void> init() async {}
  @override
  Future<dynamic> read(String storeName, String key) async => null;
  @override
  Future<void> write(String storeName, String key, dynamic value) async {}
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
  group('Queue (__queue__) utils & pinning', () {
    test('detects __queue__ case-insensitively and ignores legacy formats', () {
      expect(isQueueFolderName('__queue__'), isTrue);
      expect(isQueueFolderName('__QUEUE__'), isTrue);
      expect(isQueueFolderName('_queue'), isFalse);
      expect(isQueueFolderName('Queue'), isFalse);
      expect(isQueueFolderName('Work'), isFalse);
      expect(displayFolderName('__queue__'), equals('Queue'));
      expect(displayFolderName('_queue'), equals('_queue'));
      expect(displayFolderName('Queue'), equals('Queue'));
      expect(displayFolderName('Work'), equals('Work'));
      expect(resolveExistingQueueFolderName(['Work', '__queue__']), equals('__queue__'));
      expect(resolveExistingQueueFolderName(['Work', '_queue']), equals('__queue__'));
      expect(resolveExistingQueueFolderName(['Work']), equals('__queue__'));
    });

    test('SettingsService.sortFolderNodes pins __queue__ at index 0 for all sort orders', () async {
      final settings = SettingsService(_MemStorage());
      await settings.init();

      final nodes = [
        const FolderNode(name: 'Alpha', path: '/a', relPath: 'Alpha', totalImageCount: 50),
        const FolderNode(name: '__queue__', path: '/q', relPath: '__queue__', totalImageCount: 1),
        const FolderNode(name: 'Zeta', path: '/z', relPath: 'Zeta', totalImageCount: 20),
      ];

      await settings.setFolderSortOrder('name_asc');
      settings.sortFolderNodes(nodes);
      expect(nodes.first.name, equals('__queue__'));
      expect(nodes.skip(1).map((n) => n.name), equals(['Alpha', 'Zeta']));

      await settings.setFolderSortOrder('items_desc');
      settings.sortFolderNodes(nodes);
      expect(nodes.first.name, equals('__queue__'));
      expect(nodes.skip(1).map((n) => n.name), equals(['Alpha', 'Zeta']));
    });
  });

  group('DirectionalJumpButton', () {
    testWidgets('shows Bottom on scroll down and Top on scroll up, and jumps cleanly', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Stack(
              children: [
                ListView.builder(
                  controller: controller,
                  itemCount: 100,
                  itemBuilder: (_, i) => SizedBox(height: 80, child: Text('Item $i')),
                ),
                DirectionalJumpButton(controller: controller),
              ],
            ),
          ),
        ),
      );

      // Scroll down -> shows Bottom
      controller.jumpTo(500);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Bottom'), findsOneWidget);

      // Tap Bottom -> jumps to maxScrollExtent
      await tester.tap(find.text('Bottom'));
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(controller.position.maxScrollExtent, 1.0));

      // Scroll up -> shows Top
      controller.jumpTo(controller.position.maxScrollExtent - 500);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Top'), findsOneWidget);

      // Tap Top -> jumps to 0
      await tester.tap(find.text('Top'));
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(0.0, 1.0));
    });
  });
}
