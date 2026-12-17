import 'package:flutter_test/flutter_test.dart';
import 'package:snapgrove/services/bin_service.dart';
import 'package:snapgrove/services/notification_service.dart';
import 'package:snapgrove/viewmodels/bin_view_model.dart';

class _FakeBinService extends BinService {
  List<BinFileInfo> files = [];

  @override
  Future<List<BinFileInfo>> listAllFiles() async => List.of(files);

  @override
  Future<List<BinFolderInfo>> listFolders() async => [];
}

BinFileInfo _binFile(String name, String folder) => BinFileInfo(
      path: '/bin/$folder/$name',
      originalName: name,
      folderName: folder,
      sizeBytes: 10,
      deletedDate: DateTime(2026, 12, 1),
      daysRemaining: 20,
    );

void main() {
  group('BinViewModel filter chip fallback', () {
    test('clears active filter when its folder disappears after reload', () async {
      final work = _binFile('work.png', 'Work');
      final meme = _binFile('meme.png', 'Memes');
      final service = _FakeBinService()..files = [work, meme];
      final vm = BinViewModel(service, NotificationService());

      await vm.loadBin();
      vm.setFilter('Work');
      expect(vm.activeFilter, 'Work');
      expect(vm.files, [work]);

      service.files = [meme];
      await vm.loadBin();

      expect(vm.activeFilter, isNull);
      expect(vm.files, [meme]);
      expect(vm.filterChips.map((c) => c.folderName), [null, 'Memes']);
    });

    test('keeps active filter when its folder still exists', () async {
      final work = _binFile('work.png', 'Work');
      final meme = _binFile('meme.png', 'Memes');
      final service = _FakeBinService()..files = [work, meme];
      final vm = BinViewModel(service, NotificationService());

      await vm.loadBin();
      vm.setFilter('Work');

      service.files = [work, meme, _binFile('work2.png', 'Work')];
      await vm.loadBin();

      expect(vm.activeFilter, 'Work');
      expect(vm.files.length, 2);
    });
  });
}
