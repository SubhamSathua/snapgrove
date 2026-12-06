import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snapgrove/services/file_service.dart';

void main() {
  group('FileServiceImpl.listNonImageFiles', () {
    late Directory tempDir;
    late FileServiceImpl fileService;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('snapgrove_nonimg_');
      fileService = FileServiceImpl();
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('finds non-image files recursively while ignoring images', () async {
      await File(p.join(tempDir.path, 'shot1.png')).writeAsBytes([1, 2, 3]);
      await File(p.join(tempDir.path, 'shot2.jpg')).writeAsBytes([1, 2, 3]);
      await File(p.join(tempDir.path, 'notes.txt')).writeAsString('hello');

      final subDir = Directory(p.join(tempDir.path, 'nested'));
      await subDir.create(recursive: true);
      await File(p.join(subDir.path, 'clip.mp4')).writeAsBytes([4, 5, 6]);
      await File(p.join(subDir.path, 'doc.pdf')).writeAsBytes([7, 8, 9]);
      await File(p.join(subDir.path, 'shot3.webp')).writeAsBytes([1, 2, 3]);

      final nonImages = await fileService.listNonImageFiles(tempDir.path);
      nonImages.sort();

      expect(
        nonImages.map((e) => e.replaceAll('\\', '/')).toList(),
        equals(['nested/clip.mp4', 'nested/doc.pdf', 'notes.txt']),
      );
    });
  });
}
